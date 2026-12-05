extends RefCounted
## One activation owns variables. All stacks and values are local to one entry.

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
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

func setup(program: Dictionary, board: RefCounted, actions: Dictionary, info: Dictionary = {}, event_sink: Callable = Callable()) -> void:
	_program = program.duplicate(true)
	_board = board
	_actions = actions.duplicate(true)
	identity = info.duplicate(true)
	_event_sink = event_sink
	_variables.clear()
	for key in _program.variables: _variables[key] = _program.variables[key].default
	_trace_seq = 0
	_trace = {"graph_id": String(_program.get("id", "")), "last_event": "", "last_exec_msec": 0,
		"last_node_id": "", "exec_seq": 0, "nodes": {}, "flow_edges": {}, "data_edges": {}}
	active = true
	last_error = ""

func hot_swap_program(program: Dictionary, board: RefCounted = null, actions: Dictionary = {}) -> bool:
	if _busy or not active: return false
	if program.is_empty(): return false
	var old_vars := _variables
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
	_trace = {"graph_id": String(_program.get("id", "")), "last_event": "", "last_exec_msec": 0,
		"last_node_id": "", "exec_seq": _trace_seq, "nodes": {}, "flow_edges": {}, "data_edges": {}}
	last_error = ""
	return true

func variables() -> Dictionary:
	return _variables.duplicate(true)

func debug_trace() -> Dictionary:
	if _trace.is_empty(): return {}
	return _trace.duplicate(true)

func execute(event: String, payload: Dictionary = {}) -> Dictionary:
	if _busy: return {"ok": false, "error": "Recursive blueprint entry", "emitted": []}
	if not active: return {"ok": true, "emitted": []}
	last_error = ""
	if not _program.events.has(event): return {"ok": true, "emitted": []}
	var signature: Dictionary = _program.events[event]
	if payload.size() != signature.size(): return _failure("Event argument count mismatch: " + event)
	for key in signature:
		if not Types.matches(payload.get(key), signature[key]): return _failure("Event argument type mismatch: " + event)
	if not _program.entries.has(event): return {"ok": true, "emitted": []}
	_busy = true
	var emitted: Array[Dictionary] = []
	var index: int = _program.entries[event]
	var work := 0
	var trace_now: int = 0
	var trace_order: int = 0
	if trace_enabled:
		_trace_seq += 1
		trace_now = Time.get_ticks_msec()
		_trace["last_event"] = event
		_trace["last_exec_msec"] = trace_now
		_trace["exec_seq"] = _trace_seq
	while index >= 0 and last_error.is_empty():
		var op: Dictionary = _program.code[index]
		var values := {}
		work += 1 + op.evaluation.size()
		if work > maxi(1, instruction_budget):
			last_error = "Instruction budget exceeded at " + String(op.id)
			if trace_enabled: _record_trace_node(String(op.id), trace_now, trace_order, event, "", last_error)
			break
		for dependency in op.evaluation:
			var node: Dictionary = _program.code[dependency]
			var args := _inputs(node, values)
			if not last_error.is_empty():
				if trace_enabled: _record_trace_node(String(node.id), trace_now, trace_order, event, "", last_error)
				break
			var value: Variant
			match node.type:
				"constant": value = node.config.value
				"read": value = _board.read(node.config.key)
				"variable": value = _variables[node.config.key]
				"argument": value = payload[node.config.key]
				"add": value = args.a + args.b
				"less": value = args.a < args.b
				"equal": value = args.a == args.b
			if not Types.matches(value, node.value_type):
				last_error = "Invalid computed value at " + String(node.id)
				if trace_enabled: _record_trace_node(String(node.id), trace_now, trace_order, event, "", last_error)
				break
			values[dependency] = value
			if trace_enabled:
				_record_trace_node(String(node.id), trace_now, trace_order, event, _format_trace_value(value))
				_record_data_edges(node, args, trace_now, trace_order)
		if not last_error.is_empty(): break
		var args := _inputs(op, values)
		if not last_error.is_empty():
			if trace_enabled: _record_trace_node(String(op.id), trace_now, trace_order, event, "", last_error)
			break
		if trace_enabled:
			_record_data_edges(op, args, trace_now, trace_order)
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
					var raw_defaults: Variant = op.get("defaults", {})
					var call_args: Dictionary = raw_defaults.duplicate(true) if raw_defaults is Dictionary else {}
					for input_port in args:
						call_args[input_port] = args[input_port]
					var result: Variant = handler.call(call_args.duplicate(true), identity.duplicate(true))
					if not result is bool: last_error = "Business handler must return bool: " + String(op.config.action)
					else: port = "success" if result else "failure"
		var next_index: int = op.next.get(port, -1)
		if trace_enabled:
			var op_id := String(op.id)
			_record_trace_node(op_id, trace_now, trace_order, event, "", last_error)
			_trace["last_node_id"] = op_id
			if last_error.is_empty() and next_index >= 0:
				var to_id := String(_program.code[next_index].id)
				var edge_key := "%s|%s|%s" % [op_id, port, to_id]
				_trace.flow_edges[edge_key] = {
					"from": op_id,
					"from_port": port,
					"to": to_id,
					"time_msec": trace_now,
					"seq": _trace_seq,
					"order": trace_order,
				}
			trace_order += 1
		index = next_index
	_busy = false
	return {"ok": last_error.is_empty(), "error": last_error, "emitted": emitted, "instructions": work}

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
