extends RefCounted
## One activation owns variables. All stacks and values are local to one entry.

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
const LOG_LEVELS = {"debug": Log.Level.DEBUG, "info": Log.Level.INFO,
	"warn": Log.Level.WARN, "error": Log.Level.ERROR}

var active: bool = true
var last_error: String = ""
var instruction_budget: int = 10000
var identity: Dictionary = {}
var trace_enabled: bool = false
var _program: Dictionary
var _board: RefCounted
var _actions: Dictionary
var _variables: Dictionary = {}
var _busy: bool = false
var _event_sink: Callable
var _trace_seq: int = 0
var _trace: Dictionary = {}
var _hold_states: Dictionary = {}
## Stable node ID -> control state. Only live delays have a slot.
var _node_states: Dictionary = {}

func setup(program: Dictionary, board: RefCounted, actions: Dictionary, info: Dictionary = {}, event_sink: Callable = Callable()) -> void:
	_program = program.duplicate(true)
	_board = board
	_actions = actions.duplicate(true)
	identity = info.duplicate(true)
	_event_sink = event_sink
	_variables.clear()
	for key in _program.variables: _variables[key] = _program.variables[key].default
	_hold_states.clear()
	_node_states.clear()
	_trace_seq = 0
	_trace = {"graph_id": String(_program.get("id", "")), "last_event": "", "last_exec_msec": 0,
		"last_node_id": "", "exec_seq": 0, "nodes": {}, "flow_edges": {}, "data_edges": {}}
	active = true
	last_error = ""

func hot_swap_program(program: Dictionary, board: RefCounted = null, actions: Dictionary = {}) -> bool:
	if _busy or not active: return false
	if program.is_empty(): return false
	var old_vars := _variables
	var old_hold_states := _hold_states
	_program = program.duplicate(true)
	if board != null:
		_board = board
	if not actions.is_empty():
		_actions = actions.duplicate(true)
	var next_vars := {}
	for key in _program.variables:
		var decl: Dictionary = _program.variables[key]
		if old_vars.has(key) and Types.matches(old_vars[key], decl.type):
			next_vars[key] = old_vars[key]
		else:
			next_vars[key] = decl.default
	_variables = next_vars
	var next_hold_states := {}
	for listener in _listeners_bucket("input"):
		if String(listener.get("mode", "")) != "hold":
			continue
		var node_id := String(listener.get("node_id", ""))
		var action := StringName(listener.get("action", &""))
		if old_hold_states.has(node_id):
			var prev: Dictionary = old_hold_states[node_id]
			if StringName(prev.get("action", &"")) == action:
				next_hold_states[node_id] = {
					"action": action,
					"elapsed": float(prev.get("elapsed", 0.0)),
					"triggered": bool(prev.get("triggered", false)),
				}
	_hold_states = next_hold_states
	var next_states := {}
	for index in _program.code.size():
		var op: Dictionary = _program.code[index]
		if _node_states.has(op.id) and _node_states[op.id].type == op.type:
			var state: Dictionary = _node_states[op.id]
			state.node_index = index
			next_states[op.id] = state
	_node_states = next_states
	_trace = {"graph_id": String(_program.get("id", "")), "last_event": "", "last_exec_msec": 0,
		"last_node_id": "", "exec_seq": _trace_seq, "nodes": {}, "flow_edges": {}, "data_edges": {}}
	last_error = ""
	return true

func variables() -> Dictionary:
	return _variables.duplicate(true)

func debug_trace() -> Dictionary:
	if _trace.is_empty(): return {}
	return _trace.duplicate(true)

func reset_hold_state(action: StringName) -> void:
	if action.is_empty(): return
	for node_id in _hold_states.keys():
		var state: Dictionary = _hold_states[node_id]
		if StringName(state.get("action", &"")) == action:
			state["elapsed"] = 0.0
			state["triggered"] = false

func step_hold_listeners(delta: float, held_actions: Dictionary) -> Array[Dictionary]:
	var triggered_list: Array[Dictionary] = []
	if not active: return triggered_list
	for raw_listener in _listeners_bucket("input"):
		if not raw_listener is Dictionary: continue
		var listener: Dictionary = raw_listener
		if String(listener.get("mode", "")) != "hold":
			continue
		var node_id := String(listener.get("node_id", ""))
		var action := StringName(listener.get("action", &""))
		var hold_seconds: float = float(listener.get("hold_seconds", 0.0))
		if not _hold_states.has(node_id):
			_hold_states[node_id] = {"action": action, "elapsed": 0.0, "triggered": false}
		var state: Dictionary = _hold_states[node_id]
		var is_held := held_actions.has(action) or held_actions.has(String(action))
		if is_held:
			if not bool(state.get("triggered", false)):
				var elapsed: float = float(state.get("elapsed", 0.0)) + delta
				state["elapsed"] = elapsed
				var eps: float = minf(1e-6, hold_seconds * 1e-4)
				if elapsed + eps >= hold_seconds:
					state["triggered"] = true
					triggered_list.append(listener)
		else:
			state["elapsed"] = 0.0
			state["triggered"] = false
	return triggered_list

func matching_input_listeners(action: StringName, mode: String) -> Array[Dictionary]:
	var matched: Array[Dictionary] = []
	if not active: return matched
	for raw_listener in _listeners_bucket("input"):
		if not raw_listener is Dictionary: continue
		var listener: Dictionary = raw_listener
		if StringName(listener.get("action", &"")) == action and String(listener.get("mode", "")) == mode:
			matched.append(listener)
	return matched

func matching_tag_listeners(tag_id: StringName, phase: String) -> Array[Dictionary]:
	var matched: Array[Dictionary] = []
	if not active: return matched
	for raw_listener in _listeners_bucket("tag"):
		if not raw_listener is Dictionary: continue
		var listener: Dictionary = raw_listener
		if StringName(listener.get("tag_id", &"")) == tag_id and String(listener.get("phase", "")) == phase:
			matched.append(listener)
	return matched

func matching_custom_event_listeners(event_key: StringName, timing: String) -> Array[Dictionary]:
	var matched: Array[Dictionary] = []
	if not active: return matched
	for raw_listener in _listeners_bucket("custom_event"):
		if not raw_listener is Dictionary: continue
		var listener: Dictionary = raw_listener
		if StringName(listener.get("event_key", &"")) == event_key and String(listener.get("timing", "")) == timing:
			matched.append(listener)
	return matched

func _listeners_bucket(key: String) -> Array:
	if _program.is_empty(): return []
	var listeners: Variant = _program.get("listeners")
	if not listeners is Dictionary: return []
	var items: Variant = listeners.get(key)
	return items if items is Array else []

func step_cooldowns(delta: float) -> void:
	if not active: return
	for id in _node_states:
		var state: Dictionary = _node_states[id]
		if state.type == "cooldown":
			state.remaining = _remaining(state.remaining, delta)

static func _remaining(seconds: float, delta: float) -> float:
	# Avoid an extra tick for roundoff at a boundary (e.g. ten 0.1 s steps).
	return 0.0 if seconds <= delta + delta * 1e-12 else seconds - delta

func step_delay_timers(delta: float) -> bool:
	if not active or _node_states.is_empty(): return true
	if _busy: return false
	# Snapshot due slots before any completion can cancel, replace or add a timer.
	var due: Array[Dictionary] = []
	for id in _node_states:
		var state: Dictionary = _node_states[id]
		if state.type != "delay": continue
		state.remaining = _remaining(state.remaining, delta)
		if state.remaining == 0.0: due.append(state)
	if due.size() > 1:
		due.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.node_index < b.node_index)
	for timer in due:
		if not active: break
		var op: Dictionary = _program.code[timer.node_index]
		if not is_same(_node_states.get(op.id), timer): continue
		_node_states.erase(op.id)
		if not op.next.has("completed"): continue
		last_error = ""
		var result := _execute_from_index(op.next.completed, "delay:%s:completed" % op.id,
			{}, _target_port(op, "completed"))
		if trace_enabled:
			_record_flow_edge(op, "completed", _trace.last_exec_msec, 0)
		if not result.ok: return false
	return true

func execute(event: String, payload: Dictionary = {}) -> Dictionary:
	if _busy: return {"ok": false, "error": "Recursive blueprint entry", "emitted": []}
	if not active: return {"ok": true, "emitted": []}
	last_error = ""
	if not _program.events.has(event): return {"ok": true, "emitted": []}
	var signature: Dictionary = _program.events[event]
	if payload.size() != signature.size(): return _failure("Event argument count mismatch: " + event)
	for key in signature:
		if not Types.matches(payload.get(key), signature[key]): return _failure("Event argument type mismatch: " + event)
	var result := {"ok": true, "emitted": []}
	if _program.entries.has(event):
		result = _execute_from_index(_program.entries[event], event, payload)
	if event == "exit": _node_states.clear()
	return result

func execute_node(start_index: int, trace_event: String) -> Dictionary:
	if _busy: return {"ok": false, "error": "Recursive blueprint entry", "emitted": []}
	if not active: return {"ok": true, "emitted": []}
	last_error = ""
	if _program.is_empty() or start_index < 0 or start_index >= _program.code.size():
		return _failure("Invalid blueprint node index: %d" % start_index)
	return _execute_from_index(start_index, trace_event, {})

func _execute_from_index(start_index: int, trace_event: String, payload: Dictionary = {}, start_port: String = "@in") -> Dictionary:
	_busy = true
	var emitted: Array[Dictionary] = []
	var pending: Array[Dictionary] = [{"node": start_index, "port": start_port}]
	var work := 0
	var trace_now: int = 0
	var trace_order: int = 0
	if trace_enabled:
		_trace_seq += 1
		trace_now = Time.get_ticks_msec()
		_trace["last_event"] = trace_event
		_trace["last_exec_msec"] = trace_now
		_trace["exec_seq"] = _trace_seq
	while not pending.is_empty() and last_error.is_empty() and active:
		var step: Dictionary = pending.pop_back()
		var index: int = step.node
		var op: Dictionary = _program.code[index]
		if trace_enabled and step.has("source"):
			_record_flow_edge(step.source, step.output, trace_now, trace_order - 1)
		# Auxiliary inputs only change state. They never read a duration or event payload.
		var primary: bool = step.port == "@in"
		work += 1
		if primary: work += op.evaluation.size()
		if work > maxi(1, instruction_budget):
			last_error = "Instruction budget exceeded at " + String(op.id)
			if trace_enabled: _record_trace_node(String(op.id), trace_now, trace_order, trace_event, "", last_error)
			break
		var args := _evaluate_inputs(op, payload, trace_event, trace_now, trace_order) if primary else {}
		if not last_error.is_empty(): break
		var port := "out"
		match op.type:
			"write":
				if not _board.write(op.config.key, args.value): last_error = _board.last_error
			"set_variable": _variables[op.config.key] = args.value
			"branch": port = "true" if args.condition else "false"
			"emit":
				emitted.append({"name": op.config.event, "payload": args.duplicate(true)})
				if _event_sink.is_valid() and not _event_sink.call(op.config.event, args):
					last_error = "Event enqueue failed at " + String(op.id)
			"call":
				var handler: Callable = _actions[op.config.action].handler
				if not handler.is_valid():
					last_error = "Business handler was released: " + String(op.config.action)
				else:
					var result: Variant = handler.call(args.duplicate(true), identity.duplicate(true))
					if not result is bool: last_error = "Business handler must return bool: " + String(op.config.action)
					else: port = "success" if result else "failure"
			"sequence":
				for n in range(int(op.config.get("count", 2)) - 1, -1, -1):
					_push_next(pending, op, "then_%d" % n)
				port = ""
			"switch":
				var hit: int = op.config.cases.find(args.value)
				port = "default" if hit < 0 else "case_%d" % hit
			"do_once", "flip_flop", "gate", "cooldown", "delay":
				port = _control_port(op, index, step.port, args)
			"log":
				var tag: String = op.config.get("tag", "")
				Log.log_entry(LOG_LEVELS[op.config.get("level", "info")], "BP",
					tag if not tag.is_empty() else "Graph", "BP_LOG", args.message,
					{"graph_id": String(_program.get("id", "")), "node_id": String(op.id)})
		if trace_enabled:
			_record_trace_node(String(op.id), trace_now, trace_order, trace_event, "", last_error)
			_trace["last_node_id"] = String(op.id)
			trace_order += 1
		if last_error.is_empty() and not port.is_empty():
			_push_next(pending, op, port)
	_busy = false
	return {"ok": last_error.is_empty(), "error": last_error, "emitted": emitted, "instructions": work}

func _control_port(op: Dictionary, index: int, input: String, args: Dictionary) -> String:
	var state: Dictionary = _node_states.get(op.id, {})
	if op.type in ["cooldown", "delay"]:
		if input != "@in":
			_node_states.erase(op.id)
			return ""
		if not is_finite(args.duration) or args.duration < 0.0:
			last_error = "Invalid %s duration at %s: expected finite, non-negative seconds" % [op.type, op.id]
			return ""
		if op.type == "cooldown":
			if state.get("remaining", 0.0) > 0.0: return "on_cooldown"
		elif not state.is_empty() and op.config.get("retrigger_mode", "ignore") == "ignore":
			return ""
		_node_states[op.id] = {"type": op.type, "node_index": index, "remaining": args.duration}
		return "ready" if op.type == "cooldown" else ""

	if state.is_empty():
		state = {"type": op.type, "node_index": index}
		if op.type == "flip_flop": state.next_b = false
		else: state.closed = op.config.get("start_closed", false)
		_node_states[op.id] = state
	if op.type == "flip_flop":
		var output := "b" if state.next_b else "a"
		state.next_b = not state.next_b
		return output
	match input:
		"reset", "open": state.closed = false
		"close": state.closed = true
		"toggle": state.closed = not state.closed
		"@in":
			if not state.closed:
				if op.type == "do_once": state.closed = true
				return "out"
	return ""

static func _target_port(op: Dictionary, output: String) -> String:
	return op.get("next_ports", {}).get(output, "@in")

func _push_next(pending: Array[Dictionary], op: Dictionary, output: String) -> void:
	if not op.next.has(output): return
	var step := {"node": op.next[output], "port": _target_port(op, output)}
	if trace_enabled:
		step.source = op
		step.output = output
	pending.append(step)

func _record_flow_edge(op: Dictionary, output: String, time_msec: int, order: int) -> void:
	var to_id := String(_program.code[op.next[output]].id)
	var edge_key := "%s|%s|%s" % [op.id, output, to_id]
	_trace.flow_edges[edge_key] = {
		"from": String(op.id), "from_port": output, "to": to_id, "to_port": _target_port(op, output),
		"time_msec": time_msec, "seq": _trace_seq, "order": order,
	}

func _evaluate_inputs(op: Dictionary, payload: Dictionary, trace_event: String, trace_now: int, trace_order: int) -> Dictionary:
	var values := {}
	for dependency in op.evaluation:
		var node: Dictionary = _program.code[dependency]
		var args := _inputs(node, values)
		var value: Variant
		if last_error.is_empty():
			value = _pure_value(node, args, payload)
			if last_error.is_empty() and not Types.matches(value, node.value_type):
				last_error = "Invalid computed value at " + String(node.id)
		if not last_error.is_empty():
			if trace_enabled: _record_trace_node(String(node.id), trace_now, trace_order, trace_event, "", last_error)
			return {}
		values[dependency] = value
		if trace_enabled:
			_record_trace_node(String(node.id), trace_now, trace_order, trace_event, _format_trace_value(value))
			_record_data_edges(node, args, trace_now, trace_order)
	var result := _inputs(op, values)
	if trace_enabled:
		if last_error.is_empty(): _record_data_edges(op, result, trace_now, trace_order)
		else: _record_trace_node(String(op.id), trace_now, trace_order, trace_event, "", last_error)
	return result

func _pure_value(node: Dictionary, args: Dictionary, payload: Dictionary) -> Variant:
	match node.type:
		"constant": return node.config.value
		"read": return _board.read(node.config.key)
		"variable": return _variables[node.config.key]
		"argument": return payload.get(node.config.key)
		"add": return args.a + args.b
		"sub": return args.a - args.b
		"mul": return args.a * args.b
		"div", "mod":
			if args.b == 0:
				last_error = "%s by zero at %s" % [node.type, node.id]
				return null
			# The signed minimum divided by -1 overflows native integer division.
			if node.value_type == TYPE_INT and args.b == -1 and args.a == (-9223372036854775807 - 1):
				if node.type == "mod": return 0
				last_error = "Integer division overflow at " + String(node.id)
				return null
			if node.type == "div": return args.a / args.b
			if node.value_type == TYPE_FLOAT: return fmod(args.a, args.b)
			return args.a % args.b
		"math_unary":
			match node.config.op:
				"abs": return abs(args.value)
				"neg": return -args.value
				"floor": return floorf(args.value)
				"ceil": return ceilf(args.value)
				"round": return roundf(args.value)
				"sqrt":
					if args.value < 0.0:
						last_error = "Negative sqrt input at " + String(node.id)
						return null
					return sqrt(args.value)
		"math_minmax":
			return min(args.a, args.b) if node.config.op == "min" else max(args.a, args.b)
		"clamp", "random_range":
			var low: Variant = min(args.min, args.max)
			var high: Variant = max(args.min, args.max)
			if node.type == "clamp": return clamp(args.value, low, high)
			if node.value_type == TYPE_INT: return randi_range(low, high)
			return randf_range(low, high)
		"lerp": return lerpf(args.a, args.b, args.weight)
		"less": return args.a < args.b
		"less_equal": return args.a <= args.b
		"greater": return args.a > args.b
		"greater_equal": return args.a >= args.b
		"equal": return args.a == args.b
		"not_equal": return args.a != args.b
		"logic_and": return args.a and args.b
		"logic_or": return args.a or args.b
		"logic_not": return not args.value
		"select": return args.a if args.condition else args.b
	return null

func _record_trace_node(node_id: String, time_msec: int, order: int, event: String, value_text: String = "", error_text: String = "") -> void:
	_trace.nodes[node_id] = {
		"time_msec": time_msec,
		"seq": _trace_seq,
		"order": order,
		"event": event,
		"value": value_text,
		"error": error_text.substr(0, 128) if not error_text.is_empty() else "",
	}

func _record_data_edges(node: Dictionary, args: Dictionary, time_msec: int, order: int) -> void:
	var to_id := String(node.id)
	for port in node.inputs:
		var source_index: int = node.inputs[port]
		var from_id := String(_program.code[source_index].id)
		var port_name := String(port)
		var edge_key := "%s|%s|%s" % [from_id, to_id, port_name]
		_trace.data_edges[edge_key] = {
			"from": from_id,
			"to": to_id,
			"to_port": port_name,
			"value": _format_trace_value(args.get(port)),
			"time_msec": time_msec,
			"seq": _trace_seq,
			"order": order,
		}

static func _format_trace_value(value: Variant) -> String:
	if value is bool: return "true" if value else "false"
	if value is int: return str(value)
	if value is float:
		var rounded := snappedf(value, 0.001)
		return str(rounded)
	if value is Vector2:
		return "%.2f, %.2f" % [value.x, value.y]
	if value is Vector3:
		return "%.2f, %.2f, %.2f" % [value.x, value.y, value.z]
	if value is String:
		var text: String = (value as String).replace("\n", " ")
		return "\"%s\"" % (text.substr(0, 48) + "…" if text.length() > 48 else text)
	return str(value).substr(0, 64)

func _inputs(node: Dictionary, values: Dictionary) -> Dictionary:
	var result := {}
	if node.has("defaults"): result.merge(node.defaults)
	if node.has("inline_inputs"): result.merge(node.inline_inputs, true)
	var conversions: Dictionary = node.get("conversions", {})
	for port in node.inputs:
		var value: Variant = values[node.inputs[port]]
		if not conversions.has(port):
			result[port] = value
			continue
		var converted: Dictionary = Types.convert(value, conversions[port].to)
		if not converted.ok:
			last_error = "Data conversion failed at %s.%s: %s" % [node.id, port, converted.error]
			return {}
		result[port] = converted.value
	return result

func _failure(message: String) -> Dictionary:
	last_error = message
	return {"ok": false, "error": message, "emitted": []}
