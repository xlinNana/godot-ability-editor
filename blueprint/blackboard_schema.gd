@tool
class_name PXBlackboardSchema
extends Resource

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
## key -> {type: Variant.Type, default: value, writable: bool}
@export var fields: Dictionary = {}
## Display order saved separately because text resources sort dictionary keys.
@export_storage var field_order: Array = []

func ordered_keys() -> Array:
	var remaining := fields.duplicate()
	var keys: Array = []
	for key in field_order:
		if remaining.erase(key):
			keys.append(key)
	keys.append_array(remaining.keys())
	return keys

func validate() -> PackedStringArray:
	return Types.declarations(fields)
