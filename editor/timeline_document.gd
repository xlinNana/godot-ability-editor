@tool
extends RefCounted
## One synchronous request. Only an external FSM is a write target, never its
## containing scene or other files that happen to be dirty in the same tab.

const Copy = preload("res://addons/ability_editor/editor/document_copy.gd")
const Store = preload("res://addons/ability_editor/editor/document_store.gd")
const Binding = preload("res://addons/ability_editor/editor/prefab_binding.gd")
const FsmEditor = preload("res://addons/ability_editor/editor/fsm_editor.gd")
const Definition = preload("res://addons/ability_editor/resources/fsm_definition.gd")
const Operations = preload("res://addons/ability_editor/editor/timeline_operations.gd")
const Values = preload("res://addons/ability_editor/editor/timeline_values.gd")

var _workspace: Node
var _editor: Control
var _definition: Definition
var _profile: Resource
var _path := ""
var _prefab := ""
var _node := ""
var _state := ""
var _hash := ""
var _revision := 0
var _dirty := false
var _conflict := false
var _blocked := false
var _saved: Array[String] = []


func execute(operation: String, params: Dictionary, workspace: Node) -> Dictionary:
	_workspace = workspace
	var failure := _resolve(params, operation in ["get", "validate"])
	if not failure.is_empty(): return failure
	if not _state.is_empty() and _definition.find_state(_state) == null:
		return _fail("STATE_NOT_FOUND", "找不到状态：" + _state)
	match operation:
		"get":
			var result := _result()
			result.states = Operations.snapshot(_definition, _state, _paths())
			return result
		"validate":
			var errors := _validate(_definition, _state)
			var result := _result()
			result.ok = errors.is_empty()
			result.errors = Array(errors)
			return result
		"save":
			if _editor == null: return _result()
			var errors := _validate(_definition)
			if not errors.is_empty(): return _fail("VALIDATION_FAILED", "\n".join(errors))
			return _commit(_definition, _paths(), {}, true)
		"apply":
			return _apply(params)
	return _fail("INVALID_PARAMS", "未知请求")


func _resolve(params: Dictionary, reading: bool) -> Dictionary:
	for key in ["fsm_path", "prefab_path", "node_path", "state_id"]:
		if params.has(key) and not params[key] is String:
			return _fail("INVALID_PARAMS", key + " 必须是字符串")
	_path = params.get("fsm_path", "")
	_prefab = params.get("prefab_path", "")
	_node = params.get("node_path", "")
	_state = params.get("state_id", "")
	if not _prefab.is_empty():
		if not _valid_path(_prefab, ["tscn", "scn"]) or not FileAccess.file_exists(_prefab):
			return _fail("INVALID_PARAMS", "无效的预制体路径：" + _prefab)
		var binding := Binding.new()
		_profile = binding.bind_file(_prefab, NodePath(_node))
		if _profile == null: return _fail("PREFAB_ERROR", binding.last_error)
		_node = String(binding.node_path)
		var referenced := binding.source_file_for(_profile.fsm)
		if not _path.is_empty() and Store.file_key(_path) != Store.file_key(referenced):
			return _fail("INVALID_PARAMS", "fsm_path 与预制体绑定不一致")
		_path = referenced
	if not _valid_path(_path, ["res", "tres"]):
		return _fail("INVALID_PARAMS", "请提供 res:// 下的外置 FSM 文件或引用它的预制体")
	var opened := _workspace != null and _resolve_open()
	_refresh_version()
	if not reading:
		var failure := _check_version(params)
		if not failure.is_empty(): return failure
	if opened:
		# A rejected write must not clear the history of a clean but stale draft.
		if reading and not _dirty and not _blocked and _conflict:
			_workspace.sync_external(_path)
			_refresh_version()
		return {}
	if _hash.is_empty(): return _fail("FILE_NOT_FOUND", "无法读取 FSM：" + _path)
	_definition = ResourceLoader.load(_path, "", ResourceLoader.CACHE_MODE_IGNORE) as Definition
	if _definition == null: return _fail("INVALID_DOCUMENT", "文件不是 PXFsmDefinition：" + _path)
	if Copy.disk_hash(_path) != _hash: return _version_error()
	return {}


func _resolve_open() -> bool:
	_definition = _workspace.store.resource_for(_path) as Definition
	if _definition == null: return false
	_path = _workspace.store.path_for(_definition)
	for owner in _workspace.owners:
		if owner.definition != _definition: continue
		owner.commit_pending_edits()
		var binding: RefCounted = owner.prefab_binding
		if _editor == null or _matches_prefab(binding): _editor = owner
	if _editor == null: return false
	_blocked = _workspace.saving_prefab
	for key in _workspace.documents_for_file(_path):
		if _workspace._waiting_for_dialog(key): _blocked = true
	var binding: RefCounted = _editor.prefab_binding
	if _prefab.is_empty() or _matches_prefab(binding):
		_profile = _editor.entity_profile
		if binding != null:
			_prefab = binding.scene_path
			_node = String(binding.node_path)
	return true


func _matches_prefab(binding: RefCounted) -> bool:
	return binding != null and binding.scene_path == _prefab and String(binding.node_path) == _node


static func _valid_path(path: String, extensions: Array) -> bool:
	return path.begins_with("res://") and path == path.simplify_path() and not path.contains("::") \
		and path.get_extension().to_lower() in extensions


func _paths() -> Dictionary:
	return _workspace.store.paths if _editor != null else {}


func _refresh_version() -> void:
	if _editor == null:
		_hash = Copy.disk_hash(_path)
		return
	var state: Dictionary = _workspace.external_state(_path)
	_hash = state.disk_hash
	_revision = state.revision
	_dirty = state.dirty
	_conflict = state.conflict or state.baseline_hash != _hash


func _check_version(params: Dictionary) -> Dictionary:
	if not params.get("expected_hash") is String or params.expected_hash.is_empty():
		return _fail("INVALID_PARAMS", "必须提供查询所得的 expected_hash")
	if params.has("expected_revision") and not Values.is_integer(params.expected_revision):
		return _fail("INVALID_PARAMS", "expected_revision 必须是整数")
	if _conflict or _hash != params.expected_hash or (_editor != null and params.get("expected_revision", _revision) != _revision):
		return _version_error()
	if _blocked: return _fail("DOCUMENT_BUSY", "该文档正在保存或等待弹窗确认")
	return {}


func _version_error() -> Dictionary:
	_refresh_version()
	var result := _fail("VERSION_CONFLICT", "文件或草稿版本已变化，请重新获取快照并核对修改")
	result.current_hash = _hash
	result.current_revision = _revision
	result.conflicts = [_path]
	return result


func _result() -> Dictionary:
	return {"ok": true, "fsm_path": _path, "prefab_path": _prefab, "node_path": _node,
		"is_open_in_workspace": _editor != null, "disk_hash": _hash, "draft_revision": _revision,
		"dirty": _dirty, "conflict": _conflict, "saved_paths": _saved, "errors": [],
		"conflicts": [_path] if _conflict else []}


func _fail(code: String, message: String) -> Dictionary:
	var result := _result()
	result.ok = false
	result.code = code
	result.message = message
	result.errors = Array(message.split("\n"))
	return result


func _validate(candidate: Definition, state_id: String = "") -> PackedStringArray:
	if not state_id.is_empty():
		var state := candidate.find_state(state_id)
		if not state.is_concrete():
			return PackedStringArray() if state.action == null else PackedStringArray(["虚拟状态不能持有动作"])
		var single := Definition.new()
		single.states.append(state)
		single.initial_state = state.id
		candidate = single
	if candidate == _definition and _editor != null and _profile == _editor.entity_profile:
		return _editor.validate_document()
	# Use the same schema, blend, blueprint and overlap checks without binding
	# the candidate to the visible editor or instantiating a workspace window.
	var validator := FsmEditor.new()
	validator.definition = candidate
	validator.entity_profile = _profile
	var errors := validator.validate_document()
	validator.free()
	return errors


func _apply(params: Dictionary) -> Dictionary:
	if not params.get("operations") is Array or not params.get("auto_save", true) is bool:
		return _fail("INVALID_PARAMS", "operations 必须是数组，auto_save 必须是布尔值")
	var save: bool = params.get("auto_save", _editor == null)
	var copies := {}
	var cloned := Copy.clone(_definition, copies)
	var draft: Definition = cloned.draft
	var paths: Dictionary = cloned.external
	# Workspace resources deliberately have no resource_path. Restore the
	# file boundaries on the isolated copies before comparing or saving them.
	var originals := {}
	var external := _paths()
	for id in copies:
		var original := instance_from_id(id) as Resource
		originals[copies[id]] = original
		if original != _definition and external.has(original): paths[copies[id]] = external[original]
	var errors := Operations.apply(draft, params.operations, _state)
	if not errors.is_empty(): return _fail("INVALID_OPERATION", "\n".join(errors))
	for dependency in paths:
		if Copy.file_signature(dependency, paths) != Copy.file_signature(originals[dependency], _paths()):
			return _fail("EXTERNAL_DEPENDENCY", "该操作会修改 FSM 之外的文件：" + paths[dependency])
	errors = _validate(draft)
	if not errors.is_empty(): return _fail("VALIDATION_FAILED", "\n".join(errors))
	if _editor == null and not save:
		var preview := _result()
		preview.preview = true
		preview.states = Operations.snapshot(draft, _state, paths)
		return preview
	return _commit(draft, paths, originals, save)


func _commit(draft: Definition, paths: Dictionary, originals: Dictionary, save: bool) -> Dictionary:
	var initial_hash := _hash
	var initial_revision := _revision
	_refresh_version()
	if _hash != initial_hash or _revision != initial_revision or _conflict: return _version_error()
	var signature := Copy.file_signature(draft, paths)
	var changed := draft != _definition and signature != Copy.file_signature(_definition, _paths())
	var edits := _batch(originals) if changed and _editor != null else []
	if save and (changed or _dirty):
		for state in draft.states:
			if state == null or state.action == null: continue
			for item in state.action.intervals:
				if item != null and item.behavior is FsmEditor.BlueprintBehavior:
					var graph: Resource = item.behavior.graph
					var target: String = paths.get(graph, graph.resource_path) if graph != null else ""
					if not _valid_path(target, ["res", "tres"]):
						return _fail("SAVE_FAILED", "请先在编辑器中为内嵌动作蓝图选择独立文件")
		var failure := _write_verified(draft, paths)
		if not failure.is_empty(): return failure
	if _editor != null:
		# No history entry or change notification is published until all
		# operations, validation and any requested write have succeeded.
		if not edits.is_empty():
			for edit in edits:
				edit.changes = _workspace.prepare_changes(_editor, edit.changes)
			_editor._edit_batch(edits, "MCP 编辑时间轴", _definition)
		if not _saved.is_empty():
			if draft != _definition: _workspace.store._accept(_definition, _hash, signature)
			for record in _workspace.records.values():
				if record.root == _definition: record.baseline = signature
			_workspace._refresh_all()
			_editor.report_save_status("已保存：" + _path)
		_refresh_version()
	if not _saved.is_empty() and Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().update_file(_path)
	return _result()


# Keep existing states, clips, items and behaviors alive for open timelines and
# previous undo actions. Only newly inserted or replaced resources need adoption.
static func _batch(originals: Dictionary) -> Array:
	var result := []
	for copy in originals:
		var fields: Array
		if copy is FsmEditor.State: fields = ["action"]
		elif copy is Operations.Clip: fields = Operations.CLIP_FIELDS + ["tracks", "intervals", "events"]
		elif copy is Operations.Track: fields = Operations.TRACK_FIELDS
		elif copy is Operations.Interval: fields = Operations.INTERVAL_FIELDS + ["behavior"]
		elif copy is Operations.FrameEvent: fields = Operations.EVENT_FIELDS + ["behavior"]
		elif copy is Values.Behavior:
			fields = []
			for property in copy.get_property_list():
				if property.name != &"script" and property.usage & PROPERTY_USAGE_STORAGE: fields.append(property.name)
		else: continue
		var source: Resource = originals[copy]
		var changes := {}
		for field in fields:
			var value: Variant = copy.get(field)
			if value is Resource: value = originals.get(value, value)
			elif value is Array:
				value = value.duplicate()
				for index in range(value.size()):
					if value[index] is Resource: value[index] = originals.get(value[index], value[index])
			var old: Variant = source.get(field)
			if typeof(value) != typeof(old) or value != old: changes[field] = value
		if not changes.is_empty(): result.append({"object": source, "changes": changes})
	return result


func _write_verified(draft: Definition, paths: Dictionary) -> Dictionary:
	# The serializer may report success and still fail the independent readback.
	# Restore only our own write, never a subsequent external version.
	var before := FileAccess.get_file_as_bytes(_path)
	if before.is_empty(): return _fail("SAVE_FAILED", "无法备份原文件：" + _path)
	var cached := ResourceLoader.get_cached_ref(_path)
	var previous := cached.duplicate(false) if cached != null else null
	var report := {}
	var message := ""
	if _editor != null and draft == _definition:
		# Keep the full dependency map for serialization but only authorize this FSM.
		var result: Dictionary = _workspace.store.save_external(paths, {draft: _path}, {}, report)
		if not result.conflicts.is_empty(): return _version_error()
		if not result.ok: message = result.error
	else:
		var error := Copy.save_dependencies_preserving_cache(paths, {draft: _path}, {_path: _hash}, report)
		if error == ERR_BUSY: return _version_error()
		if error != OK: message = "写入或验签失败：%s (%s)" % [_path, error_string(error)]
	if not message.is_empty():
		var written: String = report.get("written_hash", "")
		if written != _hash and report.has("written_hash") and Copy.disk_hash(_path) == written:
			var file := FileAccess.open(_path, FileAccess.WRITE)
			if file != null:
				file.store_buffer(before)
				file.close()
			if Copy.disk_hash(_path) != _hash:
				message += "\n无法还原原文件，请检查磁盘。"
			elif cached != null and Copy.file_signature(cached) != Copy.file_signature(previous):
				if cached.copy_from_resource(previous) != OK: message += "\n无法还原原缓存。"
		_refresh_version()
		return _fail("SAVE_FAILED", message)
	if not report.verified.has(draft): return {}
	_hash = report.verified[draft].disk_hash
	_saved.append(_path)
	return {}

