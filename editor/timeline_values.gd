@tool
extends RefCounted
## JSON boundary for timeline resources. Never assign script or arbitrary object fields.

const Behavior = preload("res://addons/ability_editor/resources/action_behavior.gd")
const Track = preload("res://addons/ability_editor/resources/action_track.gd")
const Interval = preload("res://addons/ability_editor/resources/action_interval.gd")
const BUILTINS := {
	"movement_policy": preload("res://addons/ability_editor/resources/behaviors/movement_policy.gd"),
	"velocity_change": preload("res://addons/ability_editor/resources/behaviors/velocity_change.gd"),
	"capture_animation_velocity": preload("res://addons/ability_editor/resources/behaviors/capture_animation_velocity.gd"),
	"apply_animation_velocity": preload("res://addons/ability_editor/resources/behaviors/apply_animation_velocity.gd"),
	"system_state": preload("res://addons/ability_editor/resources/behaviors/system_state.gd"),
	"action_tag": preload("res://addons/ability_editor/resources/behaviors/action_tag.gd"),
	"send_event": preload("res://addons/ability_editor/resources/behaviors/send_event.gd"),
	"character_event": preload("res://addons/ability_editor/resources/behaviors/character_event.gd"),
	"blueprint": preload("res://addons/ability_editor/blueprint/interval_behavior.gd"),
}
const DEFAULT_INTERVAL := {
	Track.Kind.BEHAVIOR: "movement_policy", Track.Kind.STATE: "system_state",
	Track.Kind.TAG: "action_tag", Track.Kind.BLUEPRINT: "blueprint",
}


static func fields(resource: Resource, names: Array) -> Dictionary:
	var result := {}
	for key in names: result[key] = _json(resource.get(key), {}, {})
	return result


static func describe(resource: Resource, paths: Dictionary, ancestors: Dictionary = {}) -> Variant:
	if resource == null: return null
	var script: Script = resource.get_script()
	var label := resource.get_class()
	if script != null:
		label = String(script.get_global_name())
		if label.is_empty(): label = script.resource_path.get_file().get_basename()
	var data := {"class_name": label, "script_path": script.resource_path if script != null else ""}
	var path: String = paths.get(resource, resource.resource_path)
	if not path.is_empty() and not path.contains("::"):
		data.resource_path = path
		if not ancestors.is_empty(): return data
	if ancestors.has(resource):
		data.cycle = true
		return data
	ancestors[resource] = true
	var properties := {}
	for property in resource.get_property_list():
		if property.name != &"script" and property.usage & PROPERTY_USAGE_STORAGE:
			properties[String(property.name)] = _json(resource.get(property.name), paths, ancestors)
	ancestors.erase(resource)
	data.properties = properties
	return data


static func _json(value: Variant, paths: Dictionary, ancestors: Dictionary) -> Variant:
	if typeof(value) in [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING]: return value
	if value is Resource: return describe(value, paths, ancestors)
	if value is Array or typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
		var items := []
		for item in value: items.append(_json(item, paths, ancestors))
		return items
	if value is Dictionary:
		var result := {}
		for key in value: result[str(key)] = _json(value[key], paths, ancestors)
		return result
	if value is NodePath or value is StringName: return String(value)
	if value is Vector2: return [value.x, value.y]
	if value is Vector3: return [value.x, value.y, value.z]
	if value is Vector4: return [value.x, value.y, value.z, value.w]
	if value is Color: return [value.r, value.g, value.b, value.a]
	return JSON.from_native(value)


static func set_behavior(item: Resource, spec: Variant, kind: int) -> String:
	if spec is String: spec = {"type": spec}
	if not spec is Dictionary: return "behavior 必须是类型名或对象"
	var properties: Variant = spec.get("properties", {})
	if not properties is Dictionary: return "behavior.properties 必须是对象"
	for key in spec:
		if key not in ["type", "script_path", "class_name", "properties"]:
			return "未知行为字段：%s" % key
	var current: Behavior = item.behavior
	var selector: Variant = spec.get("script_path", spec.get("type", spec.get("class_name")))
	if selector != null and (not selector is String or selector.is_empty()): return "行为类型必须是非空字符串"
	if selector == null and current == null:
		selector = DEFAULT_INTERVAL.get(kind, "") if item is Interval else "send_event"
	if selector != null:
		var script := _behavior_script(selector)
		if script == null: return "行为类型无效或无法实例化：%s" % selector
		if item is Interval and not script.call(&"supports_interval"):
			return "该行为仅支持帧事件：%s" % selector
		if current == null or current.get_script() != script:
			current = script.new()
			if script == BUILTINS.send_event:
				current.event_name = &"custom_event" if item is Interval else &"action_event"
	if current == null: return "缺少行为类型"
	var error := patch(current, properties)
	if not error.is_empty(): return "behavior.properties." + error
	item.behavior = current
	return ""


static func _behavior_script(selector: String) -> Script:
	var script: Script = BUILTINS.get(selector)
	if script == null:
		var path := selector
		if not path.begins_with("res://"):
			for entry in ProjectSettings.get_global_class_list():
				if entry["class"] == selector:
					path = entry.path
					break
		if not _project_file(path, ["gd"]): return null
		script = ResourceLoader.load(path) as Script
	if script == null or not script.can_instantiate(): return null
	var base := script
	while base != null and base != Behavior:
		for method in base.get_script_method_list():
			if method.name == &"_init" and method.args.size() > method.default_args.size(): return null
		base = base.get_base_script()
	return script if base == Behavior and script != Behavior else null


static func _project_file(path: String, extensions: Array) -> bool:
	return path.begins_with("res://") and path == path.simplify_path() \
		and path.get_extension().to_lower() in extensions and ResourceLoader.exists(path)


static func is_integer(value: Variant) -> bool:
	# JSON.parse_string uses floats even for integer literals.
	return value is int or (value is float and is_finite(value) and value == floor(value) and absf(value) < 9007199254740992.0)


static func patch(resource: Resource, changes: Dictionary, allowed: Array = []) -> String:
	var stored := {}
	for property in resource.get_property_list():
		if property.name != &"script" and property.usage & PROPERTY_USAGE_STORAGE:
			stored[String(property.name)] = property
	for key in changes:
		if not stored.has(key) or (not allowed.is_empty() and key not in allowed):
			return "%s 不是可编辑的存储字段" % key
		var property: Dictionary = stored[key]
		var value: Variant = changes[key]
		if value == null and property.type in [TYPE_OBJECT, TYPE_NIL]:
			resource.set(key, null)
			continue
		var converted: Variant = _convert(value, property, resource.get(key))
		if converted == null:
			return "%s 的值无效，应为 %s" % [key, type_string(property.type)]
		resource.set(key, converted)
	return ""


static func _convert(value: Variant, property: Dictionary, previous: Variant) -> Variant:
	match property.type:
		TYPE_INT:
			if property.get("hint") == PROPERTY_HINT_ENUM:
				var index := 0
				for choice in String(property.hint_string).split(","):
					if choice.contains(":"): index = int(choice.get_slice(":", 1))
					if value is String and value.to_upper().replace("_", " ") == choice.get_slice(":", 0).to_upper(): return index
					if is_integer(value) and value == index: return index
					index += 1
				return null
			if is_integer(value): return int(value)
		TYPE_FLOAT:
			if (value is int or value is float) and is_finite(value): return float(value)
		TYPE_STRING_NAME:
			if value is String: return StringName(value)
		TYPE_NODE_PATH:
			if value is String: return NodePath(value)
		TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4, TYPE_COLOR:
			if not value is Array: return null
			for n in value:
				if not (n is int or n is float) or not is_finite(n): return null
			if property.type == TYPE_VECTOR2 and value.size() == 2: return Vector2(value[0], value[1])
			if property.type == TYPE_VECTOR3 and value.size() == 3: return Vector3(value[0], value[1], value[2])
			if property.type == TYPE_VECTOR4 and value.size() == 4: return Vector4(value[0], value[1], value[2], value[3])
			if property.type == TYPE_COLOR and value.size() == 4: return Color(value[0], value[1], value[2], value[3])
		TYPE_OBJECT:
			return _resource_value(value, property, previous)
		TYPE_ARRAY:
			if not value is Array: return null
			if previous == null or not previous.is_typed(): return value.duplicate(true)
			var array: Array = previous.duplicate()
			array.clear()
			for element in value:
				var converted: Variant = _convert(element, {"type": array.get_typed_builtin()}, null)
				if converted == null: return null
				array.append(converted)
			return array
		TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY:
			if not value is Array: return null
			for element in value:
				if property.type == TYPE_PACKED_STRING_ARRAY:
					if not element is String: return null
				elif property.type in [TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY]:
					if not (element is int or element is float) or not is_finite(element): return null
				elif not is_integer(element): return null
				elif property.type == TYPE_PACKED_BYTE_ARRAY and (element < 0 or element > 255): return null
				elif property.type == TYPE_PACKED_INT32_ARRAY and (element < -2147483648 or element > 2147483647): return null
			return type_convert(value, property.type)
		TYPE_DICTIONARY:
			if value is Dictionary and (previous == null or not previous.is_typed()): return value.duplicate(true)
		_:
			if property.type == TYPE_NIL or typeof(value) == property.type: return value
	return null


static func _resource_value(value: Variant, property: Dictionary, previous: Variant) -> Resource:
	var expected: String = property.get("hint_string", "")
	if expected.is_empty(): return null
	if value is String: value = {"resource_path": value}
	if not value is Dictionary: return null
	if value.has("resource_path"):
		if value.has("properties"): return null
		var path: Variant = value.resource_path
		if not path is String or not _project_file(path, ["tres", "res"]): return null
		var reference := ResourceLoader.load(path)
		if reference == null: return null
		if reference.is_class(expected): return reference
		var script: Script = reference.get_script()
		while script != null:
			if script.get_global_name() == expected: return reference
			script = script.get_base_script()
		return null
	# An embedded shape can be changed without mutating cached external resources.
	if expected == "Shape3D" and value.get("properties") is Dictionary:
		var shape: Shape3D
		var label: Variant = value.get("class_name", "")
		if not label is String: return null
		if previous is Shape3D and (label.is_empty() or previous.is_class(label)):
			shape = previous.duplicate()
		elif ClassDB.is_parent_class(label, "Shape3D") and ClassDB.can_instantiate(label):
			shape = ClassDB.instantiate(label)
		if shape != null and patch(shape, value.properties).is_empty(): return shape
	return null
