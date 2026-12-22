@tool
extends RefCounted
## Record external dependency destinations while editing isolated deep copies.
const Log = preload("res://addons/ability_editor/core/px_log.gd")


static func clone(source: Resource, copies: Dictionary = {}) -> Dictionary:
	var external := {}
	var draft: Resource = _clone_value(source, source, external, copies)
	return {"draft": draft, "external": external}

static func _clone_value(value: Variant, root: Resource, external: Dictionary, copies: Dictionary) -> Variant:
	if value is Script or value is PackedScene: return value
	if value is Resource:
		var path: String = value.resource_path
		if is_import(value): return value
		if copies.has(value.get_instance_id()): return copies[value.get_instance_id()]
		var draft: Resource = value.duplicate(false)
		copies[value.get_instance_id()] = draft
		if value != root and path.begins_with("res://") and not path.contains("::"): external[draft] = path
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				draft.set(property.name, _clone_value(value.get(property.name), root, external, copies))
		return draft
	if value is Array:
		var result: Array = value.duplicate()
		for index in range(value.size()): result[index] = _clone_value(value[index], root, external, copies)
		return result
	if value is Dictionary:
		var result: Dictionary = value.duplicate()
		for key in value: result[key] = _clone_value(value[key], root, external, copies)
		return result
	return value

static func _pair(source: Variant, draft: Variant, root: Resource, external: Dictionary, visited: Dictionary) -> void:
	if source is Resource and draft is Resource:
		if visited.has(source.get_instance_id()): return
		visited[source.get_instance_id()] = true
		if source != root and source.resource_path.begins_with("res://") and not source.resource_path.contains("::"):
			external[draft] = source.resource_path
			if not editable_file(source.resource_path): return
		for property in source.get_property_list():
			if property.name == "script" or (property.usage & PROPERTY_USAGE_STORAGE) == 0: continue
			_pair(source.get(property.name), draft.get(property.name), root, external, visited)
	elif source is Array and draft is Array:
		for i in range(source.size()): _pair(source[i], draft[i], root, external, visited)
	elif source is Dictionary and draft is Dictionary:
		for key in source: _pair(source[key], draft[key], root, external, visited)

static func disk_hash(path: String) -> String:
	return FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


# A file's content includes references by path, never the contents of other files.
static func file_signature(root: Resource, paths: Dictionary = {}) -> String:
	return var_to_str(_stored(root, root, {}, paths)).sha256_text()


static func _stored(value: Variant, root: Resource, visited: Dictionary, paths: Dictionary) -> Variant:
	if value is Script: return {"script_file": value.resource_path}
	if value is PackedScene: return {"scene": value.resource_path if not value.resource_path.is_empty() else str(value.get_instance_id())}
	if value is Resource:
		var path: String = paths.get(value, value.resource_path)
		if value != root and path.begins_with("res://") and (not path.contains("::") or is_import(value)):
			return {"file": path.simplify_path().to_lower()}
		if visited.has(value.get_instance_id()): return "<cycle>"
		var branch := visited.duplicate()
		branch[value.get_instance_id()] = true
		var result := {"script": value.get_script().resource_path if value.get_script() != null else value.get_class()}
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				result[property.name] = _stored(value.get(property.name), root, branch, paths)
		return result
	if value is Array:
		var result: Array = []
		for item in value: result.append(_stored(item, root, visited, paths))
		return result
	if value is Dictionary:
		var result := {}
		for key in value: result[key] = _stored(value[key], root, visited, paths)
		return result
	return value


static func compatible(target: Resource, source: Resource) -> bool:
	return target != null and source != null and target.get_class() == source.get_class() \
		and target.get_script() == source.get_script()


# CACHE_MODE_REPLACE can leave fields omitted by the serializer at their old
# values. Resource::copy_from is bound as copy_from_resource in Godot 4.7.
static func synchronize_cache(path: String, disk: Resource, expected: String, previous: Resource = null) -> Resource:
	var signature := file_signature(disk) if disk != null else ""
	if signature != expected:
		Log.error("EDITOR", "DocumentCopy", "SIGNATURE_MISMATCH", "外置文件读回验签失败", {
			"path": path, "expected_signature": expected, "disk_signature": signature,
		})
		return null
	var cached := ResourceLoader.load(path)
	if previous != null and previous != cached: return null
	if not compatible(cached, disk) or cached.resource_path != path: return null
	if cached.copy_from_resource(disk) != OK: return null
	var cache_signature := file_signature(cached)
	Log.info("EDITOR", "DocumentCopy", "CACHE_SYNC", "复核外置资源缓存", {
		"path": path, "disk_signature": expected, "cache_signature": cache_signature,
		"preserved": previous == null or previous == cached,
	})
	if cache_signature != expected or cached.resource_path != path or ResourceLoader.get_cached_ref(path) != cached:
		return null
	return cached


static func save_dependencies(external: Dictionary) -> Error:
	return save_dependencies_preserving_cache(external, external)


# external describes all links for serialization. Only dirty_only is writable.
# Record each verified success even if a later file cannot be saved.
static func save_dependencies_preserving_cache(external: Dictionary, dirty_only: Dictionary = {},
		expected_hashes: Dictionary = {}, report: Dictionary = {}) -> Error:
	report["verified"] = {}
	if dirty_only.is_empty(): return OK
	var remaining := dirty_only.keys()
	for resource in remaining:
		var path: String = dirty_only[resource]
		if resource is PackedScene or path.contains("::") or path.get_extension().to_lower() not in ["tres", "res"]:
			report["path"] = path
			return ERR_INVALID_PARAMETER
	var cached_map := {}
	for _pass in range(remaining.size() + 1):
		if remaining.is_empty(): return OK
		for resource in remaining.duplicate():
			var dependent := false
			for other in remaining:
				if other != resource and _references(resource, other, {}): dependent = true
			if dependent: continue
			var path: String = dirty_only[resource]
			report["path"] = path
			var materialized: Resource = _clone_for_save(resource, resource, external, cached_map, {})
			var expected := file_signature(resource, external)
			if file_signature(materialized) != expected: return ERR_INVALID_DATA
			var cached := ResourceLoader.get_cached_ref(path)
			if cached != null and not compatible(cached, resource): return ERR_INVALID_DATA
			var before := disk_hash(path)
			if expected_hashes.has(path) and expected_hashes[path] != before: return ERR_BUSY
			if before.is_empty() and FileAccess.file_exists(path): return ERR_FILE_CANT_READ
			var result := ResourceSaver.save(materialized, path)
			var after := disk_hash(path)
			report["written_hash"] = after
			Log.info("EDITOR", "DocumentCopy", "FILE_SAVE", "写入外置资源", {
				"path": path, "hash_before": before, "hash_after": after,
				"draft_signature": expected, "result": error_string(result),
			})
			if result != OK: return result
			if after.is_empty(): return ERR_FILE_CANT_READ
			var disk := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			var verified := synchronize_cache(path, disk, expected, cached)
			if verified == null or disk_hash(path) != after: return ERR_FILE_CORRUPT
			cached_map[resource] = verified
			report.verified[resource] = {"path": path, "disk_hash": after, "signature": expected}
			remaining.erase(resource)
	return ERR_CYCLIC_LINK


static func _clone_for_save(value: Variant, root: Resource, external: Dictionary, cached_map: Dictionary, copies: Dictionary) -> Variant:
	if value is Script or value is PackedScene: return value
	if value is Resource:
		if is_import(value): return value
		if value != root:
			if cached_map.has(value): return cached_map[value]
			if external.has(value):
				var ext_path: String = external[value]
				if ResourceLoader.exists(ext_path):
					var loaded := ResourceLoader.load(ext_path)
					if loaded != null: return loaded
			var path: String = value.resource_path
			if path.begins_with("res://") and not path.contains("::"): return value
		if copies.has(value.get_instance_id()): return copies[value.get_instance_id()]
		var draft: Resource = value.duplicate(false)
		copies[value.get_instance_id()] = draft
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				draft.set(property.name, _clone_for_save(value.get(property.name), root, external, cached_map, copies))
		return draft
	if value is Array:
		var result: Array = value.duplicate()
		for index in range(value.size()): result[index] = _clone_for_save(value[index], root, external, cached_map, copies)
		return result
	if value is Dictionary:
		var result: Dictionary = value.duplicate()
		for key in value: result[key] = _clone_for_save(value[key], root, external, cached_map, copies)
		return result
	return value

static func _references(value: Variant, target: Resource, visited: Dictionary) -> bool:
	if value is Script or value is PackedScene: return false
	if value is Resource:
		if is_import(value): return false
		if visited.has(value.get_instance_id()): return false
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if property.name == "script" or (property.usage & PROPERTY_USAGE_STORAGE) == 0: continue
			var item: Variant = value.get(property.name)
			if (item is Resource and item == target) or _references(item, target, visited): return true
	elif value is Array:
		for item in value:
			if (item is Resource and item == target) or _references(item, target, visited): return true
	elif value is Dictionary:
		for item in value.values():
			if (item is Resource and item == target) or _references(item, target, visited): return true
	return false


static func is_import(resource: Resource) -> bool:
	var path := resource.resource_path
	return path.begins_with("res://") and not editable_file(path.get_slice("::", 0))


static func editable_file(path: String) -> bool:
	return path.get_extension().to_lower() in ["tres", "res", "tscn", "scn"]


static func _replace_imports(value: Variant, replacements: Dictionary, visited: Dictionary) -> Variant:
	if value is PackedScene: return value
	if value is Resource:
		if replacements.has(value): return replacements[value]
		if visited.has(value.get_instance_id()): return value
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				var current: Variant = value.get(property.name)
				if current is Resource or current is Array or current is Dictionary:
					value.set(property.name, _replace_imports(current, replacements, visited))
	elif value is Array:
		for index in range(value.size()): value[index] = _replace_imports(value[index], replacements, visited)
	elif value is Dictionary:
		for key in value: value[key] = _replace_imports(value[key], replacements, visited)
	return value
