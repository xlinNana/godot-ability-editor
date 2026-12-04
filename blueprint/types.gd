@tool
extends RefCounted
## v1 uses immutable value types. Data connections may apply the explicit conversions below.

const SUPPORTED = [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR3]
const FIELD_DRAG_KIND := &"projectx_blackboard_field"
const TYPE_NAMES := {
	TYPE_BOOL: "bool",
	TYPE_INT: "int",
	TYPE_FLOAT: "float",
	TYPE_STRING: "String",
	TYPE_VECTOR2: "Vector2",
	TYPE_VECTOR3: "Vector3",
}
## float cannot represent every int, and floats at or above 2^63 are outside int.
const INT_MIN_AS_FLOAT := -9223372036854775808.0
const INT_MAX_AS_FLOAT_EXCLUSIVE := 9223372036854775808.0

static func matches(value: Variant, type: int) -> bool:
	if type not in SUPPORTED or typeof(value) != type: return false
	if type == TYPE_FLOAT: return is_finite(value)
	if type == TYPE_VECTOR2 or type == TYPE_VECTOR3: return value.is_finite()
	return true

static func identifier(value: Variant) -> bool:
	return (value is String or value is StringName) and not String(value).is_empty()

static func declarations(fields: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	for key in fields:
		if not identifier(key) or not fields[key] is Dictionary:
			errors.append("Invalid field declaration: %s" % key)
			continue
		var field: Dictionary = fields[key]
		if not field.get("type") is int or not matches(field.get("default"), field.get("type", TYPE_NIL)):
			errors.append("Invalid field type/default: %s" % key)
		if not field.get("writable", true) is bool:
			errors.append("Invalid field write permission: %s" % key)
	return errors

static func type_name(type: int) -> String:
	return TYPE_NAMES.get(type, "Variant")

## Editor-facing compatibility rule: the same supported type is always direct,
## and only the conversions implemented by convert() are permitted.
static func can_convert(source_type: int, target_type: int) -> bool:
	if source_type not in SUPPORTED or target_type not in SUPPORTED: return false
	if source_type == target_type: return true
	if target_type == TYPE_STRING: return true
	match source_type:
		TYPE_INT: return target_type == TYPE_FLOAT or target_type == TYPE_BOOL
		TYPE_FLOAT: return target_type == TYPE_INT or target_type == TYPE_BOOL
		TYPE_BOOL: return target_type == TYPE_INT or target_type == TYPE_FLOAT
		TYPE_VECTOR2: return target_type == TYPE_VECTOR3
		TYPE_VECTOR3: return target_type == TYPE_VECTOR2
	return false

static func requires_conversion(source_type: int, target_type: int) -> bool:
	return source_type != target_type and can_convert(source_type, target_type)

## Editor-facing resolved port type; TYPE_NIL means the connection is invalid.
static func converted_type(source_type: int, target_type: int) -> int:
	return target_type if can_convert(source_type, target_type) else TYPE_NIL

static func conversion_label(source_type: int, target_type: int) -> String:
	return "%s → %s" % [type_name(source_type), type_name(target_type)]

## Runtime conversion for one data edge. Success carries the target-typed value;
## failure leaves the current instruction unexecuted and reports why.
static func convert(value: Variant, target_type: int) -> Dictionary:
	var source_type := typeof(value)
	if not matches(value, source_type):
		return _conversion_failure("Source value is not a supported finite value")
	if source_type == target_type:
		return {"ok": true, "value": value, "error": ""}
	if not can_convert(source_type, target_type):
		return _conversion_failure("Unsupported data conversion: " + conversion_label(source_type, target_type))
	if target_type == TYPE_STRING:
		return {"ok": true, "value": str(value), "error": ""}
	match source_type:
		TYPE_INT:
			if target_type == TYPE_FLOAT: return {"ok": true, "value": float(value), "error": ""}
			if target_type == TYPE_BOOL: return {"ok": true, "value": value != 0, "error": ""}
		TYPE_FLOAT:
			if target_type == TYPE_BOOL: return {"ok": true, "value": value != 0.0, "error": ""}
			if target_type == TYPE_INT:
				var floored: float = floor(value)
				if floored < INT_MIN_AS_FLOAT or floored >= INT_MAX_AS_FLOAT_EXCLUSIVE:
					return _conversion_failure("float value is outside the int range")
				return {"ok": true, "value": int(floored), "error": ""}
		TYPE_BOOL:
			if target_type == TYPE_INT: return {"ok": true, "value": 1 if value else 0, "error": ""}
			if target_type == TYPE_FLOAT: return {"ok": true, "value": 1.0 if value else 0.0, "error": ""}
		TYPE_VECTOR2:
			if target_type == TYPE_VECTOR3:
				return {"ok": true, "value": Vector3(value.x, value.y, 0.0), "error": ""}
		TYPE_VECTOR3:
			if target_type == TYPE_VECTOR2:
				return {"ok": true, "value": Vector2(value.x, value.y), "error": ""}
	return _conversion_failure("Unsupported data conversion: " + conversion_label(source_type, target_type))

static func _conversion_failure(message: String) -> Dictionary:
	return {"ok": false, "value": null, "error": message}
