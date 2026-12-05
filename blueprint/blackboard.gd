extends RefCounted
## The FSM receives a value projection, never the writable backing dictionary.

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
var last_error: String = ""
var _fields: Dictionary = {}
var _values: Dictionary = {}

func setup(schema: Resource) -> bool:
	last_error = ""
	if schema == null or not schema.validate().is_empty():
		last_error = "Invalid blackboard schema"
		return false
	_fields = schema.fields.duplicate(true)
	_values.clear()
	for key in _fields: _values[key] = _fields[key].default
	return true


func migrate_schema(schema: Resource, parameters: Dictionary = {}) -> bool:
	last_error = ""
	if schema == null or not schema.validate().is_empty():
		last_error = "Invalid blackboard schema"
		return false
	var old_fields := _fields
	var old_values := _values
	var next_fields: Dictionary = schema.fields.duplicate(true)
	var next_values := {}
	for key in next_fields:
		var field: Dictionary = next_fields[key]
		if old_values.has(key) and Types.matches(old_values[key], field.type):
			next_values[key] = old_values[key]
		else:
			next_values[key] = field.default
	for old_key in old_fields:
		if not next_fields.has(old_key):
			parameters.erase(StringName(old_key))
	_fields = next_fields
	_values = next_values
	if not parameters.is_empty() or not _values.is_empty():
		publish(parameters)
	return true

func fields() -> Dictionary:
	return _fields.duplicate(true)

func read(key: String) -> Variant:
	return _values.get(key)

func write(key: String, value: Variant, host: bool = false) -> bool:
	last_error = ""
	if not _fields.has(key) or (not host and not _fields[key].get("writable", true)):
		last_error = "Unknown or read-only blackboard field: %s" % key
		return false
	if not Types.matches(value, _fields[key].type):
		last_error = "Blackboard type mismatch: %s" % key
		return false
	_values[key] = value
	return true

func publish(parameters: Dictionary) -> void:
	for key in _values: parameters[StringName(key)] = _values[key]

func import_feedback(parameters: Dictionary) -> bool:
	# Only host-owned fields are imported. Graph-owned values are authoritative.
	for key in _fields:
		if not _fields[key].get("writable", true) and parameters.has(StringName(key)):
			if not write(key, parameters[StringName(key)], true): return false
	return true
