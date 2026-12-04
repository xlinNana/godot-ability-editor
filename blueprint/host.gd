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
	if not blackboard.import_feedback(_context.parameters):
		_fail(blackboard.last_error)
		return false
	var name := "physics" if physics else "frame"
	_dispatch(name, {"delta": delta}, 0)
	flush()
	blackboard.publish(_context.parameters)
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
	_queue.append({"name": String(name), "payload": payload.duplicate(true), "execution": target_execution, "session": session, "activation": target_activation})
	return true

func flush() -> void:
	if _dispatching or _stopped: return
	_dispatching = true
	var count := 0
	while not _queue.is_empty() and last_error.is_empty():
		if count >= maxi(1, event_budget):
			_fail("Blueprint event dispatch budget exceeded")
			break
		var event: Dictionary = _queue.pop_front()
		count += 1
		if event.session == session: _dispatch(event.name, event.payload, event.execution, event.activation)
	_dispatching = false
	if _context != null: blackboard.publish(_context.parameters)

func active_actions() -> Array:
	return _action_receivers().map(func(instance: RefCounted) -> Dictionary: return instance.identity.duplicate(true))

func program_ids() -> Array:
	return _programs.keys()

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

func _dispatch(name: String, payload: Dictionary, execution: int, activation: int = 0) -> void:
	# Snapshot prevents callbacks from delivering this event to newly entered graphs.
	var receivers: Array = _action_receivers()
	if execution == 0: receivers.push_front(_role)
	for receiver in receivers:
		if receiver == null or not receiver.active: continue
		if execution != 0 and receiver.identity.execution_id != execution: continue
		if activation != 0 and receiver.identity.get("activation", 0) != activation: continue
		_run(receiver, name, payload)
		if not last_error.is_empty(): break

func _run(instance: RefCounted, event: String, payload: Dictionary = {}) -> void:
	var was_dispatching := _dispatching
	_dispatching = true
	var result: Dictionary = instance.execute(event, payload)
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
