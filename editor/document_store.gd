@tool
extends RefCounted
## One editable resource per file, shared by all open document views.

const Copy = preload("res://addons/ability_editor/editor/document_copy.gd")
const Graph = preload("res://addons/ability_editor/blueprint/graph_definition.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
var resources: Dictionary = {}
var paths: Dictionary = {}
var baselines: Dictionary = {}
var _versions: Dictionary = {}
var embedded_sources: Dictionary = {}
var embedded_baselines: Dictionary = {}
const UNSAVED_EMBEDDED = "<unsaved embedded resource>"


static func file_key(path: String) -> String:
	return path.simplify_path().to_lower()


func adopt(root: Resource, path: String, external: Dictionary, live_source: Resource = null) -> Dictionary:
	# Register identities before comparing signatures so nested files are
	# represented by their paths on both sides, including on the first open.
	var fresh := {}
	var replacements := {}
	if not path.is_empty():
		if resource_for(path) == null:
			_register(root, path)
			fresh[root] = path
		root = resource_for(path)
	for draft in external:
		var dependency_path: String = external[draft]
		if not Copy.editable_file(dependency_path) or draft is PackedScene: continue
		if resource_for(dependency_path) == null:
			_register(draft, dependency_path)
			fresh[draft] = dependency_path
		if draft != resource_for(dependency_path): replacements[draft] = resource_for(dependency_path)
	if not replacements.is_empty(): root = _rewrite(root, replacements, {})
	for draft in fresh:
		if draft != root and not Copy._references(root, draft, {}):
			forget_external(draft)
			continue
		_open_external(draft, fresh[draft], live_source)
	var mapped := {}
	for draft in external:
		var canonical := resource_for(external[draft])
		if canonical != null: mapped[canonical] = external[draft]
	# A stale parent may have gained or removed external references on disk.
	if not fresh.is_empty():
		mapped.clear()
		for resource in paths:
			if resource != root and Copy._references(root, resource, {}): mapped[resource] = paths[resource]
	return {"root": root, "external": mapped}


func _register(draft: Resource, path: String) -> void:
	if paths.has(draft): forget_external(draft)
	var key := file_key(path)
	resources[key] = draft
	paths[draft] = path
	baselines[key] = ""
	_versions[key] = {"disk_hash": "", "signature": "", "revision": 0, "conflict": false}


func forget_external(resource: Resource) -> void:
	var key := file_key(path_for(resource))
	if resources.get(key) == resource:
		resources.erase(key)
		baselines.erase(key)
		_versions.erase(key)
	paths.erase(resource)


func resource_for(path: String) -> Resource:
	return resources.get(file_key(path))


func path_for(resource: Resource) -> String:
	return paths.get(resource, "")


func _open_external(draft: Resource, path: String, live_source: Resource) -> void:
	var before := Copy.disk_hash(path)
	if before.is_empty() and not FileAccess.file_exists(path):
		# A cached file deleted before the first open is not a new document.
		if ResourceLoader.has_cached(path): _conflict(path, before)
		_observe(draft)
		return
	var disk := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if before.is_empty() or not Copy.compatible(draft, disk):
		_conflict(path, before)
		return
	var cached := ResourceLoader.get_cached_ref(path)
	var draft_signature := file_signature(draft)
	var disk_signature := file_signature(disk)
	var cache_signature := file_signature(cached) if cached != null else ""
	# A separate live object is evidence of an edit outside the cache. A
	# stale cached object alone must never become an unsaved local draft.
	var independent := live_source != null and live_source != cached and draft_signature != cache_signature \
		and (cached == null or not Copy._references(live_source, cached, {}))
	Log.info("EDITOR", "DocumentStore", "FILE_OPEN", "对比外置资源与磁盘", {
		"path": path, "disk_hash": before, "draft_signature": draft_signature,
		"cache_signature": cache_signature, "disk_signature": disk_signature,
		"independent_live": independent,
	})
	if cached != null and cache_signature != disk_signature:
		if Copy.synchronize_cache(path, disk, disk_signature, cached) == null:
			_conflict(path, before)
			return
	if before != Copy.disk_hash(path):
		_conflict(path, before)
		return
	if draft_signature != disk_signature and not independent:
		if not _restore(draft, disk, []) or file_signature(draft) != disk_signature:
			_conflict(path, before)
			return
	_accept(draft, before, disk_signature)


func _accept(resource: Resource, disk_hash: String, signature: String) -> void:
	var key := file_key(path_for(resource))
	baselines[key] = signature
	_versions[key].disk_hash = disk_hash
	_versions[key].conflict = false
	_observe(resource)


# Subresources do not always emit changed. Observe the signature on dirty
# checks and queries so Inspector edits and undo/redo also advance revision.
func _observe(resource: Resource) -> String:
	var signature := file_signature(resource)
	var version: Dictionary = _versions[file_key(path_for(resource))]
	if version.signature != signature:
		version.signature = signature
		version.revision += 1
	return signature


func _conflict(path: String, current_hash: String) -> void:
	var version: Dictionary = _versions.get(file_key(path), {})
	if version.get("conflict", false): return
	version.conflict = true
	Log.warn("EDITOR", "DocumentStore", "EXTERNAL_CONFLICT", "外置文件版本冲突，已阻止写入", {
		"path": path, "baseline_hash": version.get("disk_hash", ""), "disk_hash": current_hash,
	})


func external_state(path: String) -> Dictionary:
	var resource := resource_for(path)
	if resource == null: return {}
	var key := file_key(path)
	var version: Dictionary = _versions[key]
	var dirty := is_dirty(resource)
	var current := Copy.disk_hash(path_for(resource))
	return {"path": path_for(resource), "disk_hash": current, "baseline_hash": version.disk_hash,
		"signature": baselines[key], "draft_signature": version.signature, "revision": version.revision,
		"dirty": dirty, "conflict": version.conflict or (dirty and current != version.disk_hash)}


func sync_external(path: String, discard_local: bool = false) -> Dictionary:
	var result := {"ok": false, "reloaded": false, "conflict": false, "error": ""}
	var resource := resource_for(path)
	if resource == null:
		result.error = "未打开外置文件：" + path
		return result
	path = path_for(resource)
	var version: Dictionary = _versions[file_key(path)]
	var current := Copy.disk_hash(path)
	if not discard_local and current == version.disk_hash \
			and not (current.is_empty() and (version.conflict or FileAccess.file_exists(path))):
		version.conflict = false
		result.ok = true
		return result
	if (discard_local or not is_dirty(resource)) and revert(resource):
		result.ok = true
		result.reloaded = true
		return result
	_conflict(path, current)
	result.conflict = true
	result.error = ("外置文件发生冲突：" if not discard_local and is_dirty(resource) else "无法从磁盘重载：") + path
	return result


func verify_live_reference(path: String, live: Resource) -> bool:
	var key := file_key(path)
	if not resources.has(key) or live == null: return false
	var signature := file_signature(live)
	# An independently loaded live resource may be the only remaining strong
	# reference. Reacquire the cache root if the engine already released it.
	var cached := ResourceLoader.load(path) if FileAccess.file_exists(path) else null
	var matches: bool = live.resource_path == path and cached != null and cached.resource_path == path \
		and signature == baselines[key] and (live == cached or file_signature(cached) == signature) \
		and Copy.disk_hash(path) == _versions[key].disk_hash
	Log.info("EDITOR", "DocumentStore", "LIVE_VERIFY", "复核场景外置引用", {
		"path": path, "live_signature": signature, "disk_signature": baselines[key], "matches": matches,
	})
	return matches


func dirty_files(files: Dictionary) -> Dictionary:
	var targets := {}
	var staged := false
	for resource in files:
		if path_for(resource) != files[resource]:
			staged = true
			targets[resource] = files[resource]
		elif is_dirty(resource):
			targets[resource] = files[resource]
	# Extracting an embedded graph changes the serialized parent even if its
	# in-memory properties have not been edited since opening the document.
	if staged:
		for resource in files:
			if not targets.has(resource) and Copy.file_signature(resource, files) != baselines[file_key(files[resource])]:
				targets[resource] = files[resource]
	return targets


func save_external(external: Dictionary, targets: Dictionary, force_hashes: Dictionary = {},
		report: Dictionary = {}) -> Dictionary:
	var result := {"ok": false, "saved": [], "error": "", "conflicts": []}
	var expected := {}
	var dirty := {}
	var destinations := {}
	for resource in targets:
		var path: String = targets[resource]
		var canonical := resource_for(path)
		if (canonical != null and canonical != resource) or destinations.has(file_key(path)):
			result.error = "目标文件已由其他草稿使用：" + path
			return result
		destinations[file_key(path)] = resource
		if canonical != null and not is_dirty(resource) and Copy.file_signature(resource, external) == baselines[file_key(path)]: continue
		var version: Dictionary = _versions.get(file_key(path), {})
		var before := Copy.disk_hash(path)
		var authorized: bool = force_hashes.has(path) and force_hashes[path] == before
		if not authorized and (before != version.get("disk_hash", "") or version.get("conflict", false)):
			_conflict(path, before)
			result.conflicts.append(path)
		expected[path] = before
		dirty[resource] = path
	if not result.conflicts.is_empty():
		result.error = "外置文件发生冲突：" + ", ".join(result.conflicts)
		return result
	var error := Copy.save_dependencies_preserving_cache(external, dirty, expected, report)
	for resource in report.verified:
		var saved: Dictionary = report.verified[resource]
		if resource_for(saved.path) == null: _register(resource, saved.path)
		_accept(resource, saved.disk_hash, saved.signature)
		result.saved.append(saved.path)
	if error != OK:
		var failed_path: String = report.get("path", "")
		if error == ERR_BUSY:
			_conflict(failed_path, Copy.disk_hash(failed_path))
			result.conflicts.append(failed_path)
		result.error = "外置文件写入或验签失败：%s (%s)" % [failed_path, error_string(error)]
		Log.error("EDITOR", "DocumentStore", "SAVE_FAILED", result.error, {"saved": result.saved})
		return result
	result.ok = true
	return result


func remember_embedded(resource: Resource, saved: Resource = null) -> void:
	if resource == null or not path_for(resource).is_empty() or embedded_baselines.has(resource): return
	embedded_sources[resource] = _saved_copy(saved) if saved != null else null
	embedded_baselines[resource] = file_signature(saved) if saved != null else UNSAVED_EMBEDDED


func is_dirty(resource: Resource) -> bool:
	var path := path_for(resource)
	if path.is_empty():
		return embedded_baselines.has(resource) and file_signature(resource) != embedded_baselines[resource]
	return _observe(resource) != baselines.get(file_key(path), "") or not FileAccess.file_exists(path)


func dirty_dependencies(root: Resource) -> Array[Resource]:
	var result: Array[Resource] = []
	for resource in paths:
		if resource != root and Copy._references(root, resource, {}) and is_dirty(resource): result.append(resource)
	return result


func mark_saved(root: Resource, include_dependencies: bool = true) -> void:
	# External baselines are advanced by verified writes in save_external only.
	for resource in embedded_baselines:
		if resource == root or (include_dependencies and Copy._references(root, resource, {})):
			embedded_sources[resource] = _saved_copy(resource)
			embedded_baselines[resource] = file_signature(resource)


func revert(resource: Resource, retained: Array[Resource] = [], fallback: Resource = null) -> bool:
	var path := path_for(resource)
	if not path.is_empty():
		var disk_hash := Copy.disk_hash(path)
		if disk_hash.is_empty(): return false
		var disk := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if not Copy.compatible(resource, disk): return false
		var signature := file_signature(disk)
		var cached := ResourceLoader.get_cached_ref(path)
		if Copy.synchronize_cache(path, disk, signature, cached) == null or Copy.disk_hash(path) != disk_hash:
			return false
		if not _restore(resource, disk, retained): return false
		if retained.is_empty() and file_signature(resource) != signature: return false
		Log.info("EDITOR", "DocumentStore", "FILE_RELOAD", "已从磁盘重载外置资源", {
			"path": path, "hash_before": _versions[file_key(path)].disk_hash, "hash_after": disk_hash,
			"disk_signature": signature, "draft_signature": file_signature(resource),
		})
		_accept(resource, disk_hash, signature)
	else:
		var loaded: Resource = fallback if fallback != null else embedded_sources.get(resource)
		if not _restore(resource, loaded, retained): return false
		if embedded_baselines.has(resource):
			embedded_sources[resource] = _saved_copy(loaded)
			embedded_baselines[resource] = file_signature(loaded)
	resource.emit_changed()
	return true


func _restore(resource: Resource, loaded: Resource, retained: Array[Resource]) -> bool:
	if not Copy.compatible(resource, loaded): return false
	var copy := Copy.clone(loaded)
	var replacements := {}
	_collect_canonical_pairs(loaded, copy.draft, replacements, {})
	replacements.erase(copy.draft)
	for draft in copy.external:
		var dep_path: String = copy.external[draft]
		if resource_for(dep_path) == null:
			_register(draft, dep_path)
			_open_external(draft, dep_path, null)
		replacements[draft] = resource_for(dep_path)
	_collect_retained(copy.draft, retained, replacements, {})
	var restored: Resource = _rewrite(copy.draft, replacements, {})
	return resource.copy_from_resource(restored) == OK


func _saved_copy(source: Resource) -> Resource:
	var copy := Copy.clone(source)
	var replacements := {}
	for draft in copy.external:
		var key := file_key(copy.external[draft])
		if resources.has(key): replacements[draft] = resources[key]
	_collect_canonical_pairs(source, copy.draft, replacements, {})
	replacements.erase(copy.draft)
	return _rewrite(copy.draft, replacements, {})


func _collect_canonical_pairs(source: Variant, draft: Variant, replacements: Dictionary, visited: Dictionary) -> void:
	if source is Script or source is PackedScene: return
	if source is Resource and draft is Resource:
		if Copy.is_import(source): return
		if visited.has(source.get_instance_id()): return
		visited[source.get_instance_id()] = true
		if paths.has(source): replacements[draft] = source
		for property in source.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				_collect_canonical_pairs(source.get(property.name), draft.get(property.name), replacements, visited)
	elif source is Array and draft is Array:
		for index in range(source.size()): _collect_canonical_pairs(source[index], draft[index], replacements, visited)
	elif source is Dictionary and draft is Dictionary:
		for key in source: _collect_canonical_pairs(source[key], draft[key], replacements, visited)


func _collect_retained(value: Variant, retained: Array[Resource], replacements: Dictionary, visited: Dictionary) -> void:
	if value is Script or value is PackedScene or retained.is_empty(): return
	if value is Resource:
		if Copy.is_import(value): return
		if visited.has(value.get_instance_id()): return
		visited[value.get_instance_id()] = true
		# External dependencies keep the canonical draft selected above.
		if not replacements.has(value):
			for candidate in retained:
				if candidate == null or candidate.get_script() != value.get_script(): continue
				var matches: bool = value is Graph and candidate is Graph and value.graph_id == candidate.graph_id
				if not value is Graph:
					matches = not value.resource_scene_unique_id.is_empty() and value.resource_scene_unique_id == candidate.resource_scene_unique_id
				if matches:
					replacements[value] = candidate
					break
		for property in value.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				_collect_retained(value.get(property.name), retained, replacements, visited)
	elif value is Array:
		for item in value: _collect_retained(item, retained, replacements, visited)
	elif value is Dictionary:
		for item in value.values(): _collect_retained(item, retained, replacements, visited)


func file_signature(root: Resource) -> String:
	return Copy.file_signature(root, paths)


func _rewrite(value: Variant, replacements: Dictionary, visited: Dictionary) -> Variant:
	if value is Script or value is PackedScene: return value
	if value is Resource:
		if replacements.has(value): return replacements[value]
		if Copy.is_import(value): return value
		if visited.has(value.get_instance_id()): return value
		visited[value.get_instance_id()] = true
		for property in value.get_property_list():
			if property.name == &"script" or (property.usage & PROPERTY_USAGE_STORAGE) == 0: continue
			var current: Variant = value.get(property.name)
			if current is Resource or current is Array or current is Dictionary:
				value.set(property.name, _rewrite(current, replacements, visited))
	elif value is Array:
		for index in range(value.size()): value[index] = _rewrite(value[index], replacements, visited)
	elif value is Dictionary:
		for key in value: value[key] = _rewrite(value[key], replacements, visited)
	return value
