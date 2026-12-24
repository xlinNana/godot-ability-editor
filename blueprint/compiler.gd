@tool
extends RefCounted
## Compile IDs to indices; precompute a nonrecursive data-evaluation plan per op.

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const InputMapping = preload("res://addons/ability_editor/runtime/input_map.gd")
const TagCatalog = preload("res://addons/ability_editor/resources/tag_catalog_access.gd")
const ARITHMETIC = ["add", "sub", "mul", "div", "mod"]
const COMPARISONS = ["less", "less_equal", "greater", "greater_equal", "equal", "not_equal"]
const UNARY_OPS = ["abs", "neg", "floor", "ceil", "round", "sqrt"]
const LOG_LEVELS = ["debug", "info", "warn", "error"]
const TYPED_OPERANDS = ["math_unary", "math_minmax", "clamp", "random_range", "select"] + ARITHMETIC + COMPARISONS
const PURE = ["constant", "read", "variable", "argument", "lerp", "logic_and", "logic_or", "logic_not"] + TYPED_OPERANDS
const LISTENERS = ["listen_input", "listen_tag", "listen_custom_event"]
const CONTROL = ["branch", "sequence", "switch", "do_once", "flip_flop", "gate", "cooldown", "delay"]
const FLOW = ["entry", "write", "set_variable", "call", "emit", "log"] + LISTENERS + CONTROL
const INPUT_MODES = ["pressed", "released", "hold"]
const TAG_PHASES = ["added", "removed", "refreshed"]
const CUSTOM_EVENT_TIMINGS = ["begin", "tick", "end"]
const RESERVED = {"enter": {}, "exit": {"reason": TYPE_STRING},
	"physics": {"delta": TYPE_FLOAT}, "frame": {"delta": TYPE_FLOAT}}
var errors: PackedStringArray = []

static func category(node_type: String) -> String:
	if node_type == "entry" or node_type in LISTENERS: return "event"
	if node_type in CONTROL: return "control"
	if node_type in ["read", "write", "variable", "set_variable", "argument", "constant"]: return "variable"
	if node_type in PURE: return "data"
	return "business"

static func exec_inputs(node: Dictionary) -> Array:
	var kind: String = node.type
	if kind not in FLOW or kind == "entry" or kind in LISTENERS: return []
	match kind:
		"do_once", "cooldown": return ["@in", "reset"]
		"gate": return ["@in", "open", "close", "toggle"]
		"delay": return ["@in", "cancel"]
	return ["@in"]

## Shared with the editor, where configs can be temporarily incomplete or invalid.
static func exec_outputs(node: Dictionary) -> Array:
	var config: Dictionary = node.get("config", {})
	match node.type:
		"branch": return ["true", "false"]
		"call": return ["success", "failure"]
		"sequence":
			var count: Variant = config.get("count", 2)
			var ports := []
			for i in range(clampi(count, 2, 8) if count is int else 2):
				ports.append("then_%d" % i)
			return ports
		"switch":
			var cases: Variant = config.get("cases", [])
			var ports := []
			if cases is Array:
				for i in range(mini(cases.size(), 16)):
					ports.append("case_%d" % i)
			ports.append("default")
			return ports
		"flip_flop": return ["a", "b"]
		"cooldown": return ["ready", "on_cooldown"]
		"delay": return ["completed"]
	return ["out"] if node.type in FLOW else []

func compile(graph: Resource, fields: Dictionary, actions: Dictionary = {}) -> Dictionary:
	errors.clear()
	if graph == null:
		errors.append("Graph is required")
		return {}
	if graph.format_version != 1 or graph.graph_id.is_empty(): errors.append("Invalid graph ID/version")
	errors.append_array(Types.declarations(fields))
	errors.append_array(Types.declarations(graph.variables))
	var events: Dictionary = RESERVED.duplicate(true)
	for name in graph.events:
		if not Types.identifier(name) or events.has(name) or not graph.events[name] is Dictionary:
			errors.append("Invalid or reserved event: %s" % name)
			continue
		events[name] = graph.events[name].duplicate(true)
	for name in events:
		for key in events[name]:
			if not Types.identifier(key) or not events[name][key] is int or events[name][key] not in Types.SUPPORTED:
				errors.append("Invalid event field: %s.%s" % [name, key])
	if graph.nodes.size() > 4096: errors.append("Graph exceeds 4096 nodes")
	if not errors.is_empty(): return {}
	var code: Array[Dictionary] = []
	var ids := {}
	for source in graph.nodes:
		if not Types.identifier(source.get("id")) or ids.has(source.get("id")):
			errors.append("Missing or duplicate node ID")
			continue
		if source.get("type", "") not in PURE and source.get("type", "") not in FLOW:
			errors.append("Unknown node type: %s" % source.id)
		if not source.get("config", {}) is Dictionary or not source.get("inputs", {}) is Dictionary or not source.get("next", {}) is Dictionary:
			errors.append("Invalid node containers: %s" % source.id)
		ids[source.id] = code.size()
		var copy := {}
		copy.assign(source.duplicate(true))
		code.append(copy)
	if not errors.is_empty(): return {}
	var entries := {}
	var listeners := {"input": [], "tag": [], "custom_event": []}
	for node in code:
		_compile_config(node)
		node["category"] = category(node.type)
		node["pure"] = node.type in PURE
		node["value_type"] = _output_type(node, fields, graph.variables)
		node["defaults"] = resolve_input_defaults(node, actions)
		_compile_next(node, ids, code)
		if node.type == "entry":
			var name: Variant = node.config.get("event", "")
			if not Types.identifier(name) or not events.has(name) or entries.has(name): _error(node, "Invalid or duplicate entry")
			else: entries[name] = ids[node.id]
		elif node.type == "listen_input":
			_compile_input_listener(node, ids[node.id], listeners.input)
		elif node.type == "listen_tag":
			_compile_tag_listener(node, ids[node.id], listeners.tag)
		elif node.type == "listen_custom_event":
			_compile_custom_event_listener(node, ids[node.id], listeners.custom_event)
	# Lifecycle entries are optional; an empty graph is a valid no-op.
	if not errors.is_empty(): return {}
	for node in code:
		var ports := _input_types(node, fields, graph.variables, actions, events)
		_compile_inputs(node, ports, ids, code)
	if not errors.is_empty(): return {}
	# Kahn ordering detects both data cycles and unsupported raw control cycles.
	var data_order := _order(code, true)
	_order(code, false)
	if not errors.is_empty(): return {}
	var completions := []
	for node in code:
		if node.pure: continue
		if node.type == "delay" and node.next_ports.get("completed") == "@in":
			completions.append(node.next.completed)
		var needed := {}
		var pending: Array = node.inputs.values()
		while not pending.is_empty():
			var index: int = pending.pop_back()
			if needed.has(index): continue
			needed[index] = true
			pending.append_array(code[index].inputs.values())
		node["evaluation"] = data_order.filter(func(index: int) -> bool: return needed.has(index))
	for event in entries:
		_check_paths(code, [entries[event]], "Argument is not declared by reachable event %s" % event,
			events[event], event == "exit")
	for group in [listeners.input, listeners.tag, listeners.custom_event]:
		for item in group:
			_check_paths(code, [item.node_index], "Argument is not available in listener %s" % item.node_id)
	_check_paths(code, completions, "Argument is not available downstream of delay.completed")
	if not errors.is_empty(): return {}
	return {"version": 1, "id": graph.graph_id, "code": code, "entries": entries, "listeners": listeners,
		"events": events, "variables": graph.variables.duplicate(true), "fields": fields.duplicate(true)}

func _compile_config(node: Dictionary) -> void:
	# Use untyped dictionaries for compiled fields even if the source is typed.
	var config := {}
	config.assign(node.get("config", {}))
	node["config"] = config
	match node.type:
		"sequence":
			config["count"] = config.get("count", 2)
			if not config.count is int or config.count < 2 or config.count > 8:
				_error(node, "Sequence count must be an integer from 2 to 8")
		"switch":
			var value_type: Variant = config.get("value_type")
			var cases: Variant = config.get("cases")
			if not value_type is int or value_type not in [TYPE_INT, TYPE_STRING]:
				_error(node, "Switch value_type must be int or String")
			elif not cases is Array or cases.size() > 16:
				_error(node, "Switch cases must be an Array of at most 16 items")
			else:
				var seen := {}
				for item in cases:
					if not Types.matches(item, value_type):
						_error(node, "Invalid switch case type")
						continue
					if seen.has(item):
						_error(node, "Duplicate switch case: %s" % item)
					seen[item] = true
		"do_once", "gate":
			config["start_closed"] = config.get("start_closed", false)
			if not config.start_closed is bool:
				_error(node, "start_closed must be a bool")
		"delay":
			config["retrigger_mode"] = config.get("retrigger_mode", "ignore")
			if config.retrigger_mode not in ["ignore", "reset"]:
				_error(node, "Invalid delay retrigger_mode")
		"log":
			config["level"] = config.get("level", "info")
			config["tag"] = config.get("tag", "")
			if config.level not in LOG_LEVELS: _error(node, "Invalid log level")
			if not config.tag is String: _error(node, "Log tag must be a String")

func _compile_next(node: Dictionary, ids: Dictionary, code: Array[Dictionary]) -> void:
	var edges: Dictionary = node.get("next", {})
	node["next"] = {}
	node["next_ports"] = {}
	var outputs := exec_outputs(node)
	for port in edges:
		var edge: Variant = edges[port]
		var target: Variant = edge.get("node") if edge is Dictionary else edge
		var inlet: Variant = edge.get("port") if edge is Dictionary else "@in"
		if port not in outputs or not Types.identifier(target) or not ids.has(target):
			_error(node, "Unknown execution port or destination")
			continue
		var index: int = ids[target]
		var inputs := exec_inputs(code[index])
		if inputs.is_empty():
			_error(node, "Execution target must be an operation")
			continue
		if not Types.identifier(inlet) or inlet not in inputs:
			_error(node, "Invalid execution input port: %s.%s" % [target, inlet])
			continue
		node.next[port] = index
		node.next_ports[port] = String(inlet)

func _compile_inputs(node: Dictionary, ports: Dictionary, ids: Dictionary, code: Array[Dictionary]) -> void:
	var wired: Dictionary = node.get("inputs", {})
	var literals: Variant = node.config.get("input_values", {})
	node["inputs"] = {}
	node["inline_inputs"] = {}
	node["conversions"] = {}
	if not literals is Dictionary:
		_error(node, "input_values must be a Dictionary")
		return
	for port in wired:
		if not ports.has(port):
			_error(node, "Unknown input port: %s" % str(port))
			continue
		var reference: Variant = wired[port]
		if not Types.identifier(reference) or not ids.has(reference):
			_error(node, "Unknown input port or data source")
			continue
		var index: int = ids[reference]
		var source: Dictionary = code[index]
		if not source.pure:
			_error(node, "Data source must be a pure node at %s" % port)
			continue
		node.inputs[port] = index
		var target_type: int = ports[port]
		if source.value_type == target_type: continue
		if not Types.can_convert(source.value_type, target_type):
			_error(node, "Data type mismatch at %s: %s" % [port,
				Types.conversion_label(source.value_type, target_type)])
			continue
		# Each edge converts independently, without mutating a shared cached value.
		node.conversions[port] = {"from": source.value_type, "to": target_type}
	for port in literals:
		if not ports.has(port):
			_error(node, "Unknown input port: %s" % str(port))
			continue
		if wired.has(port): continue
		var value: Variant = literals[port]
		var target_type: int = ports[port]
		if Types.matches(value, target_type):
			node.inline_inputs[port] = value
		elif Types.can_convert(typeof(value), target_type):
			var converted := Types.convert(value, target_type)
			if converted.ok:
				node.inline_inputs[port] = converted.value
			else:
				_error(node, "Invalid inline input %s: %s" % [port, converted.error])
		else:
			_error(node, "Invalid inline input %s: %s" % [port, Types.conversion_label(typeof(value), target_type)])
	for port in ports:
		if not wired.has(port) and not literals.has(port) and not node.defaults.has(port):
			_error(node, "Missing required input port: %s" % port)

## Auxiliary inputs terminate immediately without evaluating any data. A timer
## completion starts a separate path with no payload, even for zero duration.
func _sync_targets(node: Dictionary) -> Array:
	var targets := []
	if node.type == "delay": return targets
	for port in node.next:
		if node.next_ports[port] == "@in":
			targets.append(node.next[port])
	return targets

func _check_paths(code: Array[Dictionary], pending: Array, argument_error: String,
		signature: Dictionary = {}, exiting: bool = false) -> void:
	var visited := {}
	while not pending.is_empty():
		var index: int = pending.pop_back()
		if visited.has(index): continue
		visited[index] = true
		var node: Dictionary = code[index]
		if exiting and node.type == "delay":
			_error(node, "The exit entry cannot trigger delay.@in")
		for dependency in node.evaluation:
			var source: Dictionary = code[dependency]
			if source.type == "argument" and signature.get(source.config.key) != source.value_type:
				_error(source, argument_error)
		pending.append_array(_sync_targets(node))

func _compile_input_listener(node: Dictionary, node_index: int, bucket: Array) -> void:
	var ok := true
	var raw_action: Variant = node.config.get("action", "")
	if not Types.identifier(raw_action) or not InputMapping.has_action(StringName(raw_action)):
		_error(node, "Invalid or unknown input action: %s" % str(raw_action))
		ok = false
	var raw_mode: Variant = node.config.get("mode", "")
	var mode_str := String(raw_mode) if (raw_mode is String or raw_mode is StringName) else ""
	if mode_str not in INPUT_MODES:
		_error(node, "Invalid input listener mode: %s" % str(raw_mode))
		ok = false
	var hold_seconds := 0.0
	if mode_str == "hold":
		var raw_hold: Variant = node.config.get("hold_seconds", 0.0)
		if typeof(raw_hold) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(raw_hold)) or float(raw_hold) <= 0.0:
			_error(node, "Hold duration must be a finite positive number")
			ok = false
		else:
			hold_seconds = float(raw_hold)
	if ok:
		bucket.append({
			"node_index": node_index,
			"node_id": String(node.id),
			"action": StringName(raw_action),
			"mode": mode_str,
			"hold_seconds": hold_seconds,
		})

func _compile_tag_listener(node: Dictionary, node_index: int, bucket: Array) -> void:
	var ok := true
	var raw_tag_id: Variant = node.config.get("tag_id", "")
	if not Types.identifier(raw_tag_id):
		_error(node, "Tag ID is required")
		ok = false
	elif TagCatalog.catalog() == null:
		_error(node, "Tag catalog is unavailable")
		ok = false
	elif not TagCatalog.has_tag(StringName(raw_tag_id)):
		_error(node, "Unknown tag ID: %s" % String(raw_tag_id))
		ok = false
	var raw_phase: Variant = node.config.get("phase", "")
	var phase_str := String(raw_phase) if (raw_phase is String or raw_phase is StringName) else ""
	if phase_str not in TAG_PHASES:
		_error(node, "Invalid tag listener phase: %s" % str(raw_phase))
		ok = false
	if ok:
		bucket.append({
			"node_index": node_index,
			"node_id": String(node.id),
			"tag_id": StringName(raw_tag_id),
			"phase": phase_str,
		})

func _compile_custom_event_listener(node: Dictionary, node_index: int, bucket: Array) -> void:
	var ok := true
	var raw_key: Variant = node.config.get("event_key", "")
	var key_str := String(raw_key).strip_edges() if Types.identifier(raw_key) else ""
	if key_str.is_empty():
		_error(node, "Custom event keyword is required")
		ok = false
	var raw_timing: Variant = node.config.get("timing", "")
	var timing_str := String(raw_timing) if (raw_timing is String or raw_timing is StringName) else ""
	if timing_str not in CUSTOM_EVENT_TIMINGS:
		_error(node, "Invalid custom event listener timing: %s" % str(raw_timing))
		ok = false
	if ok:
		bucket.append({
			"node_index": node_index,
			"node_id": String(node.id),
			"event_key": StringName(key_str),
			"timing": timing_str,
		})

func _error(node: Dictionary, message: String) -> void:
	errors.append("%s: %s" % [node.id, message])

## Editor-facing port resolution. Compatibility itself lives in Types.can_convert().
func resolve_output_type(node: Dictionary, fields: Dictionary, variables: Dictionary) -> int:
	return _output_type(node, fields, variables)

func resolve_input_types(node: Dictionary, fields: Dictionary, variables: Dictionary,
		actions: Dictionary = {}, events: Dictionary = {}) -> Dictionary:
	return _input_types(node, fields, variables, actions, events)

func resolve_input_defaults(node: Dictionary, actions: Dictionary = {}) -> Dictionary:
	if node.get("type") == "log": return {"message": ""}
	if node.get("type") != "call": return {}
	var action_name: Variant = node.get("config", {}).get("action")
	if not actions.has(action_name): return {}
	var raw_defaults: Variant = actions[action_name].get("defaults", {})
	# Runtime merges additional ports of potentially unrelated types into this map.
	var defaults := {}
	if raw_defaults is Dictionary: defaults.assign(raw_defaults)
	return defaults

func _output_type(node: Dictionary, fields: Dictionary, variables: Dictionary) -> int:
	# Raw editor nodes are not required to carry containers that compiling fills in.
	var config: Dictionary = node.get("config", {})
	match node.type:
		"constant":
			var value: Variant = config.get("value")
			if not Types.matches(value, typeof(value)):
				_error(node, "Unsupported constant")
				return TYPE_NIL
			return typeof(value)
		"read", "variable":
			var declarations: Dictionary = fields if node.type == "read" else variables
			if not declarations.has(config.get("key")): _error(node, "Unknown field")
			return declarations.get(config.get("key"), {}).get("type", TYPE_NIL)
		"argument":
			var type: Variant = config.get("value_type", TYPE_NIL)
			if not type is int or type not in Types.SUPPORTED:
				_error(node, "Invalid value type")
				return TYPE_NIL
			if not Types.identifier(config.get("key")):
				_error(node, "Argument key required")
				return TYPE_NIL
			return type
		"lerp": return TYPE_FLOAT
		"logic_and", "logic_or", "logic_not": return TYPE_BOOL
	if node.type in COMPARISONS:
		if _operand_type(node, config) == TYPE_NIL: return TYPE_NIL
		return TYPE_BOOL
	if node.type in TYPED_OPERANDS:
		return _operand_type(node, config)
	return TYPE_NIL

## Input and output resolution share these rules, including for raw editor nodes.
func _operand_type(node: Dictionary, config: Dictionary) -> int:
	var type: Variant = config.get("value_type")
	var any_supported: bool = node.type in ["equal", "not_equal", "select"]
	if not type is int or type not in Types.SUPPORTED or (not any_supported and type not in [TYPE_INT, TYPE_FLOAT]):
		_error(node, "Invalid comparison type" if node.type in COMPARISONS else "Invalid value type")
		return TYPE_NIL
	if node.type == "math_unary":
		var op: Variant = config.get("op")
		if op not in UNARY_OPS or (type != TYPE_FLOAT and op not in ["abs", "neg"]):
			_error(node, "Invalid unary operation for value type")
			return TYPE_NIL
	if node.type == "math_minmax" and config.get("op") not in ["min", "max"]:
		_error(node, "Invalid min/max operation")
		return TYPE_NIL
	return type

func _input_types(node: Dictionary, fields: Dictionary, variables: Dictionary, actions: Dictionary, events: Dictionary) -> Dictionary:
	# Config is optional on raw graph nodes (e.g. branch); compiled nodes always
	# carry it because compile() normalizes every container before typing.
	var config: Dictionary = node.get("config", {})
	if node.type in TYPED_OPERANDS:
		var type := _operand_type(node, config)
		if type == TYPE_NIL: return {}
		match node.type:
			"math_unary": return {"value": type}
			"clamp": return {"value": type, "min": type, "max": type}
			"random_range": return {"min": type, "max": type}
			"select": return {"condition": TYPE_BOOL, "a": type, "b": type}
		return {"a": type, "b": type}
	match node.type:
		"write", "set_variable":
			var declarations: Dictionary = fields if node.type == "write" else variables
			if not declarations.has(config.get("key")):
				_error(node, "Unknown write field")
				return {}
			if not declarations[config.key].get("writable", true):
				_error(node, "Read-only field")
				return {}
			return {"value": declarations[config.key].type}
		"branch": return {"condition": TYPE_BOOL}
		"lerp": return {"a": TYPE_FLOAT, "b": TYPE_FLOAT, "weight": TYPE_FLOAT}
		"logic_and", "logic_or": return {"a": TYPE_BOOL, "b": TYPE_BOOL}
		"logic_not": return {"value": TYPE_BOOL}
		"switch":
			var type: Variant = config.get("value_type")
			if type is int and type in [TYPE_INT, TYPE_STRING]: return {"value": type}
			return {}
		"cooldown", "delay": return {"duration": TYPE_FLOAT}
		"log": return {"message": TYPE_STRING}
		"call":
			if not actions.has(config.get("action")):
				_error(node, "Unregistered action")
				return {}
			return actions[config.action].inputs.duplicate()
		"emit":
			if not events.has(config.get("event")) or RESERVED.has(config.get("event")):
				_error(node, "Unknown or reserved emitted event")
				return {}
			return events[config.event].duplicate()
	return {}

func _order(code: Array[Dictionary], pure: bool) -> Array:
	var degrees := {}
	var outgoing := {}
	var order: Array = []
	for i in range(code.size()):
		if code[i].pure == pure:
			degrees[i] = 0
			outgoing[i] = []
	for i in degrees:
		if pure:
			for source in code[i].inputs.values():
				outgoing[source].append(i)
				degrees[i] += 1
		else:
			for target in _sync_targets(code[i]):
				outgoing[i].append(target)
				degrees[target] += 1
	var ready: Array = []
	for i in degrees:
		if degrees[i] == 0: ready.append(i)
	var cursor := 0
	while cursor < ready.size():
		var index: int = ready[cursor]
		cursor += 1
		order.append(index)
		for target in outgoing[index]:
			degrees[target] -= 1
			if degrees[target] == 0: ready.append(target)
	if order.size() != degrees.size():
		errors.append("Cyclic data dependency" if pure else "Raw control cycles require future structured loop nodes")
	return order
