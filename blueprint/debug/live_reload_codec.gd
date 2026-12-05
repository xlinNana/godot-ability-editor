@tool
extends RefCounted
## Pure-data serialization & temp staging helpers for debug-only live draft hot reload.
## Never writes to res://; staged complex resources live under user://projectx_live_drafts/.

const Graph = preload("res://addons/ability_editor/blueprint/graph_definition.gd")
const Schema = preload("res://addons/ability_editor/blueprint/blackboard_schema.gd")
const STAGING_DIR := "user://projectx_live_drafts"


static func serialize_graph(graph: Resource) -> Dictionary:
	if graph == null:
		return {}
	return {
		"format_version": int(graph.get("format_version")),
		"graph_id": String(graph.get("graph_id")),
		"display_name": String(graph.get("display_name")),
		"variables": (graph.get("variables") as Dictionary).duplicate(true) if graph.get("variables") is Dictionary else {},
		"events": (graph.get("events") as Dictionary).duplicate(true) if graph.get("events") is Dictionary else {},
		"nodes": _dup_nodes(graph.get("nodes")),
		"resource_path": String(graph.resource_path),
	}


static func deserialize_graph(data: Dictionary) -> Resource:
	if data.is_empty():
		return null
	var graph := Graph.new()
	graph.format_version = int(data.get("format_version", 1))
	graph.graph_id = StringName(String(data.get("graph_id", "")))
	graph.display_name = String(data.get("display_name", ""))
	var raw_vars: Variant = data.get("variables", {})
	graph.variables = raw_vars.duplicate(true) if raw_vars is Dictionary else {}
	var raw_events: Variant = data.get("events", {})
	graph.events = raw_events.duplicate(true) if raw_events is Dictionary else {}
	var typed_nodes: Array[Dictionary] = []
	var raw_nodes: Variant = data.get("nodes", [])
	if raw_nodes is Array:
		for item in raw_nodes:
			if item is Dictionary:
				typed_nodes.append(item.duplicate(true))
	graph.nodes = typed_nodes
	return graph


static func serialize_schema(schema: Resource) -> Dictionary:
	if schema == null:
		return {}
	var fields: Variant = schema.get("fields")
	var order: Variant = schema.get("field_order")
	var order_arr: Array[String] = []
	if order is Array or order is PackedStringArray:
		for key in order:
			order_arr.append(String(key))
	return {
		"fields": fields.duplicate(true) if fields is Dictionary else {},
		"field_order": order_arr,
	}


static func deserialize_schema(data: Dictionary) -> Resource:
	if data.is_empty():
		return null
	var schema := Schema.new()
	var raw_fields: Variant = data.get("fields", {})
	schema.fields = raw_fields.duplicate(true) if raw_fields is Dictionary else {}
	var order := PackedStringArray()
	var raw_order: Variant = data.get("field_order", [])
	if raw_order is Array:
		for item in raw_order:
			order.append(String(item))
	schema.field_order = order
	return schema


static func stage_resource(resource: Resource, tag: String) -> String:
	if resource == null:
		return ""
	var abs_dir := ProjectSettings.globalize_path(STAGING_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var clean_tag := tag.replace("/", "_").replace("\\", "_").replace(":", "_")
	var file_path := "%s/%s_%d_%d.tres" % [STAGING_DIR, clean_tag, Time.get_ticks_msec(), randi() % 100000]
	var detached := _clone_detached(resource, {}) as Resource
	if detached == null:
		return ""
	var err := ResourceSaver.save(detached, file_path)
	if err != OK:
		return ""
	return file_path


static func load_staged_resource(path: String) -> Resource:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if loaded == null:
		return null
	return loaded.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)


static func delete_staged_file(path: String) -> void:
	if path.is_empty() or not path.begins_with(STAGING_DIR):
		return
	var abs_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)


static func cleanup_staging_dir() -> void:
	var abs_dir := ProjectSettings.globalize_path(STAGING_DIR)
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.ends_with(".tres"):
			dir.remove(entry)
		entry = dir.get_next()
	dir.list_dir_end()


static func _clone_detached(value: Variant, copies: Dictionary) -> Variant:
	if value is Script or value is PackedScene:
		return value
	if value is Resource:
		var res := value as Resource
		var path: String = res.resource_path
		if path.begins_with("res://") and not path.contains("::") and not _is_editable_resource_ext(path):
			return res
		var oid: int = res.get_instance_id()
		if copies.has(oid):
			return copies[oid]
		var copy: Resource = res.duplicate(false)
		# Strip resource_path so every editable sub-resource (including unsaved graphs/actions)
		# is embedded inline in the staged .tres without touching res:// cache or files.
		copy.resource_path = ""
		copies[oid] = copy
		for property in res.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				copy.set(property.name, _clone_detached(res.get(property.name), copies))
		return copy
	if value is Array:
		var out: Array = value.duplicate()
		for i in range(out.size()):
			out[i] = _clone_detached(out[i], copies)
		return out
	if value is Dictionary:
		var out := {}
		for k in value:
			out[k] = _clone_detached(value[k], copies)
		return out
	return value


static func _is_editable_resource_ext(path: String) -> bool:
	return path.get_extension().to_lower() in ["tres", "res", "tscn", "scn"]


static func _dup_nodes(raw: Variant) -> Array:
	var out: Array = []
	if raw is Array:
		for item in raw:
			if item is Dictionary:
				out.append(item.duplicate(true))
	return out
