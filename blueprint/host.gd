extends RefCounted
## Per-entity scheduler. Call update before runner.advance and flush after it.
## Queues belong to one entity; there is no cross-entity delivery API yet.

const Compiler = preload("res://addons/ability_editor/blueprint/compiler.gd")
const Board = preload("res://addons/ability_editor/blueprint/blackboard.gd")
const Instance = preload("res://addons/ability_editor/blueprint/instance.gd")
const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
var blackboard := Board.new()
var last_error: String = ""
var event_budget: int = 256
var instruction_budget: int = 10000
var session: int = 0
var trace_enabled: bool = false
var _runner: Node
var _programs: Dictionary = {}
var _source_graphs: Dictionary = {}
var _actions: Dictionary = {}
var _role: RefCounted
var _action: RefCounted
var _queue: Array[Dictionary] = []
var _dispatching: bool = false
var _stopped: bool = true
var _exiting_action: bool = false
var _schema: Resource
var _context: RefCounted
var _events: Dictionary = {}
var _intervals: Dictionary = {}
var _next_activation: int = 0
var _recent_traces: Dictionary = {}

func configure(runner: Node, schema: Resource, graphs: Dictionary, registry: RefCounted) -> bool:
	if _runner != null or not blackboard.setup(schema):
		last_error = "Host already configured or invalid blackboard schema"
		return false
	_actions = registry.snapshot()
	_schema = schema.duplicate(true)
	var compiler := Compiler.new()
	for id in graphs:
		var program := compiler.compile(graphs[id], blackboard.fields(), _actions)
		if program.is_empty() or program.id != id:
			last_error = "Graph %s: %s" % [id, "; ".join(compiler.errors)]
			Log.error("BP", "Host", "BP_COMPILE_FAILED", last_error, {"graph_id": String(id)})
			return false
		_programs[id] = program
		_source_graphs[id] = graphs[id].duplicate(true)
		for name in program.events:
			if _events.has(name) and _events[name] != program.events[name]:
				last_error = "Conflicting event signature: " + String(name)
				return false
			_events[name] = program.events[name].duplicate()
	_runner = runner
	_runner.action_activated.connect(_on_action_started)
	_runner.action_deactivated.connect(_on_action_ended)
	_runner.stopped.connect(_on_stopped)
	return true

func start(role_id: StringName = &"", entity_context: RefCounted = null) -> bool:
	stop()
	_context = entity_context if entity_context != null else _runner.context
	session += 1
	last_error = ""
	_stopped = false
	_recent_traces.clear()
	if OS.is_debug_build() and EngineDebugger.is_active():
		trace_enabled = true
	if _context != null: _context.capabilities[&"blueprints"] = self
	blackboard.setup(_schema)
	if _context != null and not blackboard.import_feedback(_context.parameters):
		_fail(blackboard.last_error)
		return false
	if not role_id.is_empty():
		_role = _create(role_id, 0)
		if _role == null: return false
		_run(_role, "enter")
	flush()
	return last_error.is_empty()

func stop(reason: String = "stopped") -> void:
	if _stopped: return
	_stopped = true
	_end_action(reason)
	for token in _intervals.keys(): end_interval(token, reason)
	if _role != null:
		var previous := _role
		_role = null
		_run(previous, "exit", {"reason": reason})
		previous.active = false
	_queue.clear()
	if _context != null and _context.capabilities.get(&"blueprints") == self:
		_context.capabilities.erase(&"blueprints")

func update(delta: float, physics: bool = true) -> bool:
	if _stopped: return false
	if _dispatching:
		_fail("Recursive blueprint update")
		return false
	if not is_finite(delta) or delta < 0:
		_fail("Invalid blueprint delta")
		return false
	if _context != null and not blackboard.import_feedback(_context.parameters):
		_fail(blackboard.last_error)
		return false
	if physics:
		# Snapshot once, in the same role / action / track order used by events.
		# A completion can start a cooldown, so age existing cooldowns first.
		var receivers := _all_receivers()
		for receiver in receivers:
			receiver.step_cooldowns(delta)
		_dispatching = true
		for receiver in receivers:
			if not receiver.active: continue
			if not receiver.step_delay_timers(delta):
				_fail(receiver.last_error)
				break
			if _stopped or not last_error.is_empty(): break
		_dispatching = false
		if _stopped or not last_error.is_empty(): return false
	if physics and _context != null:
		if _context.has_method("take_blueprint_input_events"):
			var input_events: Array = _context.take_blueprint_input_events()
			for ev in input_events:
				var action := StringName(ev.get("action", &""))
				var mode_str := String(ev.get("mode", ""))
				if mode_str == "released":
					for receiver in _all_receivers():
						if receiver != null and receiver.active:
							receiver.reset_hold_state(action)
				if not _enqueue_input_event(action, mode_str):
					break
		if last_error.is_empty() and not _stopped:
			flush()
		if last_error.is_empty() and not _stopped and _context.has_method("held_inputs"):
			var held: Dictionary = _context.held_inputs()
			for receiver in _all_receivers():
				if receiver == null or not receiver.active: continue
				var triggered: Array[Dictionary] = receiver.step_hold_listeners(delta, held)
				for listener in triggered:
					if not receiver.active or _stopped or not last_error.is_empty(): break
					_run_node(receiver, int(listener.node_index), "input:%s:hold" % String(listener.action))
				if _stopped or not last_error.is_empty(): break
		if last_error.is_empty() and not _stopped:
			_dispatch("physics", {"delta": delta}, 0)
			flush()
	else:
		var name := "physics" if physics else "frame"
		_dispatch(name, {"delta": delta}, 0)
		flush()
	if _context != null: blackboard.publish(_context.parameters)
	return last_error.is_empty()

func send_event(name: StringName, payload: Dictionary = {}, target_execution: int = 0, expected_session: int = -1, target_activation: int = 0) -> bool:
	if _stopped or (expected_session >= 0 and expected_session != session): return false
	# A numeric execution ID alone can collide after a new Context is created.
	if target_execution != 0 and expected_session < 0: return false
	if Compiler.RESERVED.has(name): return false
	if not _events.has(name): return false
	var signature: Dictionary = _events[name]
	if payload.size() != signature.size(): return false
	for key in signature:
		if not Types.matches(payload.get(key), signature[key]): return false
	if target_execution != 0 and not _has_execution(target_execution): return false
	if target_activation != 0 and (target_execution == 0 or not _intervals.has(target_activation) or _intervals[target_activation].identity.execution_id != target_execution): return false
	if _queue.size() >= maxi(1, event_budget):
		_fail("Blueprint event queue overflow")
		return false
	_queue.append({"kind": "event", "name": String(name), "payload": payload.duplicate(true), "execution": target_execution, "session": session, "activation": target_activation})
	return true

func enqueue_tag_change(tag_id: StringName, phase: StringName) -> bool:
	if _stopped or tag_id.is_empty(): return false
	var phase_str := String(phase)
	if phase_str not in Compiler.TAG_PHASES: return false
	if _queue.size() >= maxi(1, event_budget):
		_fail("Blueprint event queue overflow")
		return false
	_queue.append({"kind": "tag", "tag_id": tag_id, "phase": phase_str, "session": session})
	return true

func enqueue_custom_event(event_key: StringName, timing: StringName) -> bool:
	if _stopped: return false
	var key_str := String(event_key).strip_edges()
	if key_str.is_empty(): return false
	var timing_str := String(timing)
	if timing_str not in Compiler.CUSTOM_EVENT_TIMINGS: return false
	if _queue.size() >= maxi(1, event_budget):
		_fail("Blueprint event queue overflow")
		return false
	_queue.append({"kind": "custom_event", "event_key": StringName(key_str), "timing": timing_str, "session": session})
	return true

func _enqueue_input_event(action: StringName, mode: String) -> bool:
	if _stopped or action.is_empty() or mode not in Compiler.INPUT_MODES: return false
	if _queue.size() >= maxi(1, event_budget):
		_fail("Blueprint event queue overflow")
		return false
	_queue.append({"kind": "input", "action": action, "mode": mode, "session": session})
	return true

func flush() -> void:
	if _dispatching or _stopped: return
	_dispatching = true
	var count := 0
	while not _queue.is_empty() and last_error.is_empty() and not _stopped:
		if count >= maxi(1, event_budget):
			_fail("Blueprint event dispatch budget exceeded")
			break
		var event: Dictionary = _queue.pop_front()
		count += 1
		if int(event.get("session", -1)) != session: continue
		var kind := String(event.get("kind", "event"))
		match kind:
			"event":
				_dispatch(String(event.name), event.payload, int(event.execution), int(event.activation))
			"input":
				_dispatch_input(StringName(event.action), String(event.mode))
			"tag":
				_dispatch_tag(StringName(event.tag_id), String(event.phase))
			"custom_event":
				_dispatch_custom_event(StringName(event.event_key), String(event.timing))
	_dispatching = false
	if _context != null: blackboard.publish(_context.parameters)

func active_actions() -> Array:
	return _action_receivers().map(func(instance: RefCounted) -> Dictionary: return instance.identity.duplicate(true))

func program_ids() -> Array:
	return _programs.keys()

func is_dispatching() -> bool:
	return _dispatching

func compile_candidate(graphs: Dictionary, new_schema: Resource = null, partial: bool = false) -> Dictionary:
	if _runner == null:
		return {"ok": false, "error": "Blueprint host is not configured"}
	if _dispatching:
		return {"ok": false, "error": "Blueprint host is currently dispatching"}
	var candidate_fields: Dictionary = blackboard.fields()
	if new_schema != null:
		var schema_errors: PackedStringArray = new_schema.validate()
		if not schema_errors.is_empty():
			return {"ok": false, "error": "; ".join(schema_errors)}
		candidate_fields = new_schema.fields.duplicate(true)
	var merged_sources := {}
	if partial:
		for existing_id in _source_graphs:
			merged_sources[existing_id] = _source_graphs[existing_id]
	for id in graphs:
		if graphs[id] == null: continue
		merged_sources[id] = graphs[id]
	var compiler := Compiler.new()
	var next_programs := {}
	var next_events := {}
	for id in merged_sources:
		var source_graph: Resource = merged_sources[id]
		var program := compiler.compile(source_graph, candidate_fields, _actions)
		if program.is_empty() or program.id != id:
			return {"ok": false, "error": "Graph %s: %s" % [id, "; ".join(compiler.errors)]}
		next_programs[id] = program
		for name in program.events:
			if next_events.has(name) and next_events[name] != program.events[name]:
				return {"ok": false, "error": "Conflicting event signature: " + String(name)}
			next_events[name] = program.events[name].duplicate()
	var copied_sources := {}
	for id in merged_sources:
		copied_sources[id] = merged_sources[id].duplicate(true)
	return {"ok": true, "error": "", "programs": next_programs, "events": next_events, "sources": copied_sources}

func apply_compiled_reload(compiled: Dictionary, new_schema: Resource = null, role_id: StringName = &"", preserve_role_if_empty: bool = true) -> Dictionary:
	if _runner == null or _dispatching:
		return {"ok": false, "error": "Blueprint host is busy or not configured"}
	if not bool(compiled.get("ok", false)):
		return {"ok": false, "error": str(compiled.get("error", "Invalid compiled reload payload"))}
	if new_schema != null:
		var next_schema := new_schema.duplicate(true)
		var params: Dictionary = _context.parameters if _context != null else {}
		if not blackboard.migrate_schema(next_schema, params):
			return {"ok": false, "error": blackboard.last_error}
		_schema = next_schema
	_programs = compiled.programs
	_events = compiled.events
	_source_graphs = compiled.sources
	if _context != null:
		blackboard.import_feedback(_context.parameters)
		blackboard.publish(_context.parameters)
	var effective_role_id := role_id
	if effective_role_id.is_empty() and preserve_role_if_empty and _role != null:
		effective_role_id = _role.identity.get("graph_id", &"")
	if _role != null:
		var current_role_id: StringName = _role.identity.get("graph_id", &"")
		if effective_role_id == current_role_id and _programs.has(current_role_id):
			_role.hot_swap_program(_programs[current_role_id], blackboard, _actions)
		else:
			var previous_role := _role
			_role = null
			if not _stopped:
				_run(previous_role, "exit", {"reason": "hot_reload_removed"})
			_remember_trace(previous_role)
			previous_role.active = false
	if _role == null and not _stopped and not effective_role_id.is_empty() and _programs.has(effective_role_id):
		_role = _create(effective_role_id, 0)
		if _role != null:
			_run(_role, "enter")
	if _action != null:
		var act_gid: StringName = _action.identity.get("graph_id", &"")
		if _programs.has(act_gid):
			_action.hot_swap_program(_programs[act_gid], blackboard, _actions)
		else:
			_end_action("hot_reload_removed")
	for token in _intervals.keys():
		var inst: RefCounted = _intervals[token]
		var iv_gid: StringName = inst.identity.get("graph_id", &"")
		if _programs.has(iv_gid):
			inst.hot_swap_program(_programs[iv_gid], blackboard, _actions)
		else:
			end_interval(token, &"hot_reload_removed")
	var valid_queue: Array[Dictionary] = []
	for queued in _queue:
		if int(queued.get("session", -1)) != session: continue
		var kind := String(queued.get("kind", "event"))
		match kind:
			"event":
				var ev_name: String = str(queued.get("name", ""))
				if not _events.has(ev_name): continue
				var sig: Dictionary = _events[ev_name]
				var payload: Dictionary = queued.get("payload", {})
				if payload.size() != sig.size(): continue
				var ok := true
				for key in sig:
					if not Types.matches(payload.get(key), sig[key]):
						ok = false
						break
				if ok: valid_queue.append(queued)
			"input":
				var action := StringName(queued.get("action", &""))
				var mode := String(queued.get("mode", ""))
				if not action.is_empty() and mode in Compiler.INPUT_MODES:
					valid_queue.append(queued)
			"tag":
				var tag_id := StringName(queued.get("tag_id", &""))
				var phase := String(queued.get("phase", ""))
				if not tag_id.is_empty() and phase in Compiler.TAG_PHASES:
					valid_queue.append(queued)
			"custom_event":
				var event_key := StringName(String(queued.get("event_key", &"")).strip_edges())
				var timing := String(queued.get("timing", ""))
				if not event_key.is_empty() and timing in Compiler.CUSTOM_EVENT_TIMINGS:
					valid_queue.append(queued)
	_queue = valid_queue
	if _context != null:
		blackboard.publish(_context.parameters)
	return {"ok": last_error.is_empty(), "error": last_error, "reloaded_graphs": _programs.size()}

func hot_reload(graphs: Dictionary, new_schema: Resource = null, role_id: StringName = &"", partial: bool = false, preserve_role_if_empty: bool = true) -> Dictionary:
	var compiled := compile_candidate(graphs, new_schema, partial)
	if not bool(compiled.get("ok", false)):
		return compiled
	return apply_compiled_reload(compiled, new_schema, role_id, preserve_role_if_empty)

func _action_receivers() -> Array:
	var result: Array = _intervals.values()
	result.sort_custom(func(a: RefCounted, b: RefCounted) -> bool:
		if a.identity.track != b.identity.track: return a.identity.track < b.identity.track
		return String(a.identity.item_id) < String(b.identity.item_id))
	if _action != null: result.push_front(_action)
	return result

func _has_execution(execution: int) -> bool:
	return _action_receivers().any(func(instance: RefCounted) -> bool: return instance.identity.execution_id == execution)

func begin_interval(graph_id: StringName, info: Dictionary) -> Variant:
	if _stopped or _context == null or info.execution_id != _context.active_execution_id: return null
	var instance := _create(graph_id, info.execution_id)
	if instance == null: return null
	_next_activation += 1
	instance.identity.merge({"activation": _next_activation, "item_id": info.item_id,
		"track": info.track, "iteration": info.iteration, "action_id": info.action_id}, true)
	_intervals[_next_activation] = instance
	_run(instance, "enter")
	return _next_activation

func end_interval(token: int, reason: StringName = &"interval_ended") -> void:
	if not _intervals.has(token): return
	var previous: RefCounted = _intervals[token]
	_intervals.erase(token)
	_run(previous, "exit", {"reason": String(reason)})
	_remember_trace(previous)
	previous.active = false

func role_variables() -> Dictionary:
	return {} if _role == null else _role.variables()

func action_variables(activation: int = 0) -> Dictionary:
	var instance: RefCounted = _intervals.get(activation) if activation != 0 else _action
	return {} if instance == null else instance.variables()

func debug_snapshot() -> Dictionary:
	var traces: Dictionary = {}
	var now := Time.get_ticks_msec()
	for graph_id in _recent_traces.keys():
		var cached: Dictionary = _recent_traces[graph_id]
		if now - int(cached.get("last_exec_msec", 0)) > 4000:
			_recent_traces.erase(graph_id)
			continue
		var copy: Dictionary = cached.duplicate(true)
		copy["active"] = false
		traces[graph_id] = copy
	if _role != null:
		var role_trace: Dictionary = _role.debug_trace()
		if not role_trace.is_empty():
			role_trace["active"] = true
			role_trace["kind"] = "object"
			traces[String(_role.identity.get("graph_id", ""))] = role_trace
	var active_items: Array[Dictionary] = []
	for receiver in _action_receivers():
		var info: Dictionary = receiver.identity.duplicate(true)
		info["graph_id"] = String(info.get("graph_id", ""))
		info["action_id"] = String(info.get("action_id", ""))
		info["item_id"] = String(info.get("item_id", ""))
		info["variables"] = _sanitize_variables(receiver.variables())
		active_items.append(info)
		var act_trace: Dictionary = receiver.debug_trace()
		if not act_trace.is_empty():
			act_trace["active"] = true
			act_trace["kind"] = "interval" if info.has("activation") else "action"
			act_trace["activation"] = int(info.get("activation", 0))
			traces[String(info.graph_id)] = act_trace
	return {
		"session": session,
		"role_graph_id": String(_role.identity.get("graph_id", "")) if _role != null else "",
		"role_variables": _sanitize_variables(role_variables()),
		"active_actions": active_items,
		"traces": traces,
	}

func _remember_trace(instance: RefCounted) -> void:
	if not trace_enabled or instance == null: return
	var trace: Dictionary = instance.debug_trace()
	var gid := String(instance.identity.get("graph_id", ""))
	if gid.is_empty() or trace.is_empty(): return
	trace["active"] = false
	_recent_traces[gid] = trace

static func _sanitize_variables(vars: Dictionary) -> Dictionary:
	var out := {}
	var count := 0
	for key in vars:
		if count >= 128: break
		var val: Variant = vars[key]
		if typeof(val) not in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR3]: continue
		out[String(key)] = val.substr(0, 512) if val is String else val
		count += 1
	return out

func _create(id: StringName, execution: int) -> RefCounted:
	if not _programs.has(id):
		_fail("Unregistered graph: " + String(id))
		return null
	var instance := Instance.new()
	instance.instruction_budget = instruction_budget
	instance.trace_enabled = trace_enabled
	instance.setup(_programs[id], blackboard, _actions, {"session": session,
		"runner_id": _runner.get_instance_id(), "execution_id": execution, "graph_id": id}, send_event)
	return instance

func _all_receivers() -> Array:
	var receivers: Array = _action_receivers()
	if _role != null: receivers.push_front(_role)
	return receivers

func _dispatch(name: String, payload: Dictionary, execution: int, activation: int = 0) -> void:
	# Snapshot prevents callbacks from delivering this event to newly entered graphs.
	var receivers: Array = _action_receivers()
	if execution == 0: receivers.push_front(_role)
	for receiver in receivers:
		if receiver == null or not receiver.active: continue
		if execution != 0 and receiver.identity.execution_id != execution: continue
		if activation != 0 and receiver.identity.get("activation", 0) != activation: continue
		_run(receiver, name, payload)
		if _stopped or not last_error.is_empty(): break

func _dispatch_input(action: StringName, mode: String) -> void:
	var trace_label := "input:%s:%s" % [String(action), mode]
	for receiver in _all_receivers():
		if receiver == null or not receiver.active: continue
		for listener in receiver.matching_input_listeners(action, mode):
			if not receiver.active or _stopped or not last_error.is_empty(): break
			_run_node(receiver, int(listener.node_index), trace_label)
		if _stopped or not last_error.is_empty(): break

func _dispatch_tag(tag_id: StringName, phase: String) -> void:
	var trace_label := "tag:%s:%s" % [String(tag_id), phase]
	for receiver in _all_receivers():
		if receiver == null or not receiver.active: continue
		for listener in receiver.matching_tag_listeners(tag_id, phase):
			if not receiver.active or _stopped or not last_error.is_empty(): break
			_run_node(receiver, int(listener.node_index), trace_label)
		if _stopped or not last_error.is_empty(): break

func _dispatch_custom_event(event_key: StringName, timing: String) -> void:
	var trace_label := "custom_event:%s:%s" % [String(event_key), timing]
	for receiver in _all_receivers():
		if receiver == null or not receiver.active: continue
		for listener in receiver.matching_custom_event_listeners(event_key, timing):
			if not receiver.active or _stopped or not last_error.is_empty(): break
			_run_node(receiver, int(listener.node_index), trace_label)
		if _stopped or not last_error.is_empty(): break

func _run(instance: RefCounted, event: String, payload: Dictionary = {}) -> void:
	var was_dispatching := _dispatching
	_dispatching = true
	var result: Dictionary = instance.execute(event, payload)
	_dispatching = was_dispatching
	if not result.ok:
		_fail(result.error)
		return
	if _context != null: blackboard.publish(_context.parameters)

func _run_node(instance: RefCounted, node_index: int, trace_event: String) -> void:
	var was_dispatching := _dispatching
	_dispatching = true
	var result: Dictionary = instance.execute_node(node_index, trace_event)
	_dispatching = was_dispatching
	if not result.ok:
		_fail(result.error)
		return
	if _context != null: blackboard.publish(_context.parameters)

func _on_action_started(_action_id: StringName, graph_id: StringName, execution: int) -> void:
	if _stopped or graph_id.is_empty(): return
	_action = _create(graph_id, execution)
	if _action != null: _run(_action, "enter")

func _on_action_ended(_action_id: StringName, execution: int, reason: StringName) -> void:
	for token in _intervals.keys():
		if _intervals[token].identity.execution_id == execution: end_interval(token, reason)
	if _action != null and _action.identity.execution_id == execution: _end_action(String(reason))

func _end_action(reason: String) -> void:
	if _action == null or _exiting_action: return
	_exiting_action = true
	var previous := _action
	_action = null
	_run(previous, "exit", {"reason": reason})
	_remember_trace(previous)
	previous.active = false
	_exiting_action = false

func _on_stopped(reason: StringName) -> void:
	stop(String(reason))

func _fail(message: String) -> void:
	if not last_error.is_empty(): return
	last_error = message
	Log.error("BP", "Host", "BP_RUNTIME_FAILED", message, {"session": session})
	_queue.clear()
	if _context != null: _context.fail(message)
