@tool
extends RefCounted
## Compile IDs to indices; precompute a nonrecursive data-evaluation plan per op.

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const InputMapping = preload("res://addons/ability_editor/runtime/input_map.gd")
const TagCatalog = preload("res://addons/ability_editor/resources/tag_catalog_access.gd")
const PURE = ["constant", "read", "variable", "argument", "add", "less", "equal"]
const LISTENERS = ["listen_input", "listen_tag", "listen_custom_event"]
const FLOW = ["entry", "listen_input", "listen_tag", "listen_custom_event", "write", "set_variable", "branch", "call", "emit"]
const INPUT_MODES = ["pressed", "released", "hold"]
const TAG_PHASES = ["added", "removed", "refreshed"]
const CUSTOM_EVENT_TIMINGS = ["begin", "tick", "end"]
const RESERVED = {"enter": {}, "exit": {"reason": TYPE_STRING},
	"physics": {"delta": TYPE_FLOAT}, "frame": {"delta": TYPE_FLOAT}}
var errors: PackedStringArray = []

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
		if source.get("type", "") not in PURE + FLOW:
			errors.append("Unknown node type: %s" % source.id)
		if not source.get("config", {}) is Dictionary or not source.get("inputs", {}) is Dictionary or not source.get("next", {}) is Dictionary:
			errors.append("Invalid node containers: %s" % source.id)
		ids[source.id] = code.size()
		code.append(source.duplicate(true))
	if not errors.is_empty(): return {}
	var entries := {}
	var listeners := {"input": [], "tag": [], "custom_event": []}
	for node in code:
		node["config"] = node.get("config", {})
		node["inputs"] = node.get("inputs", {})
		node["next"] = node.get("next", {})
		node["pure"] = node.type in PURE
		node["value_type"] = _output_type(node, fields, graph.variables)
		var ports := _input_types(node, fields, graph.variables, actions, events)
		if node.type == "call" and actions.has(node.config.get("action")):
			var raw_defaults: Variant = actions[node.config.action].get("defaults", {})
			var defaults: Dictionary = raw_defaults if raw_defaults is Dictionary else {}
			node["defaults"] = defaults.duplicate(true)
			for port in ports:
				if not node.inputs.has(port) and not defaults.has(port):
					_error(node, "Missing required input port: %s" % String(port))
		elif node.inputs.size() != ports.size():
			_error(node, "Input port count mismatch")
		for port in node.inputs:
			var reference: Variant = node.inputs[port]
			if not ports.has(port):
				_error(node, "Unknown input port: %s" % String(port))
				continue
			if not Types.identifier(reference) or not ids.has(reference):
				_error(node, "Unknown input port or data source")
				continue
			node.inputs[port] = ids[reference]
		var exits: Array = [] if node.pure else (["true", "false"] if node.type == "branch" else (["success", "failure"] if node.type == "call" else ["out"]))
		for port in node.next:
			var target: Variant = node.next[port]
			if port not in exits or not Types.identifier(target) or not ids.has(target):
				_error(node, "Unknown execution port or destination")
				continue
			node.next[port] = ids[target]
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
		node["conversions"] = {}
		for port in node.inputs:
			var source: Dictionary = code[node.inputs[port]]
			if not source.pure:
				_error(node, "Data source must be a pure node at %s" % port)
				continue
			var target_type: int = ports[port]
			if source.value_type == target_type: continue
			if not Types.can_convert(source.value_type, target_type):
				_error(node, "Data type mismatch at %s: %s" % [port,
					Types.conversion_label(source.value_type, target_type)])
				continue
			# The edge itself owns the conversion, so one output can feed ports
			# with different target types without mutating the cached source value.
			node.conversions[port] = {"from": source.value_type, "to": target_type}
		for target in node.next.values():
			if code[target].pure or code[target].type == "entry" or code[target].type in LISTENERS:
				_error(node, "Execution target must be an operation")
	if not errors.is_empty(): return {}
	# Kahn ordering detects both data cycles and unsupported raw control cycles.
	var data_order := _order(code, true)
	_order(code, false)
	if not errors.is_empty(): return {}
	for node in code:
		if node.pure: continue
		var needed := {}
		var pending: Array = node.inputs.values()
		while not pending.is_empty():
			var index: int = pending.pop_back()
			if needed.has(index): continue
			needed[index] = true
			pending.append_array(code[index].inputs.values())
		node["evaluation"] = data_order.filter(func(index: int) -> bool: return needed.has(index))
	for event in entries:
		var pending: Array = [entries[event]]
		var visited := {}
		while not pending.is_empty():
			var index: int = pending.pop_back()
			if visited.has(index): continue
			visited[index] = true
			var node: Dictionary = code[index]
			for dependency in node.evaluation:
				var source: Dictionary = code[dependency]
				if source.type == "argument" and events[event].get(source.config.key) != source.value_type:
					_error(source, "Argument is not declared by reachable event %s" % event)
			pending.append_array(node.next.values())
	for group in [listeners.input, listeners.tag, listeners.custom_event]:
		for item in group:
			var pending: Array = [item.node_index]
			var visited := {}
			while not pending.is_empty():
				var index: int = pending.pop_back()
				if visited.has(index): continue
				visited[index] = true
				var node: Dictionary = code[index]
				for dependency in node.evaluation:
					var source: Dictionary = code[dependency]
					if source.type == "argument":
						_error(source, "Argument is not available in listener %s" % item.node_id)
				pending.append_array(node.next.values())
	if not errors.is_empty(): return {}
	return {"version": 1, "id": graph.graph_id, "code": code, "entries": entries, "listeners": listeners,
		"events": events, "variables": graph.variables.duplicate(true), "fields": fields.duplicate(true)}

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
	if String(node.get("type", "")) != "call": return {}
	var action_name: Variant = node.get("config", {}).get("action")
	if not actions.has(action_name): return {}
	var raw_defaults: Variant = actions[action_name].get("defaults", {})
	return raw_defaults.duplicate(true) if raw_defaults is Dictionary else {}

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
		"add":
			return _add_value_type(node, config)
		"less", "equal":
			# A bool output is only connectable when the operand config passes
			# the same validation used by input-port resolution.
			if _comparison_operand_type(node, config) == TYPE_NIL: return TYPE_NIL
			return TYPE_BOOL
	return TYPE_NIL

## Add accepts only numeric ports; output and input resolution share this rule.
func _add_value_type(node: Dictionary, config: Dictionary) -> int:
	var type: Variant = config.get("value_type", TYPE_NIL)
	if not type is int or type not in Types.SUPPORTED or type not in [TYPE_INT, TYPE_FLOAT]:
		_error(node, "Invalid value type")
		return TYPE_NIL
	return type

## Comparisons resolve bool output, but only for a config their inputs accept.
func _comparison_operand_type(node: Dictionary, config: Dictionary) -> int:
	var type: Variant = config.get("value_type", TYPE_NIL)
	if not type is int or type not in Types.SUPPORTED or (node.type == "less" and type not in [TYPE_INT, TYPE_FLOAT]):
		_error(node, "Invalid comparison type")
		return TYPE_NIL
	return type

func _input_types(node: Dictionary, fields: Dictionary, variables: Dictionary, actions: Dictionary, events: Dictionary) -> Dictionary:
	# Config is optional on raw graph nodes (e.g. branch); compiled nodes always
	# carry it because compile() normalizes every container before typing.
	var config: Dictionary = node.get("config", {})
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
		"add":
			# Share the compiler's value-type validation so an invalid raw config
			# cannot expose ports that a compile would reject.
			var type: int = _add_value_type(node, config)
			if type == TYPE_NIL: return {}
			return {"a": type, "b": type}
		"less", "equal":
			# Share config validation with output resolution so an invalid raw
			# node cannot advertise a bool output that its inputs reject.
			var type: int = _comparison_operand_type(node, config)
			if type == TYPE_NIL: return {}
			return {"a": type, "b": type}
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
			for target in code[i].next.values():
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
