@tool
extends Node
## Native, tabbed views over shared file drafts and file-scoped undo histories.

const FsmEditor = preload("res://addons/ability_editor/editor/fsm_editor.gd")
const DockManager = preload("res://addons/ability_editor/editor/dock/dock_manager.gd")
const DockTree = preload("res://addons/ability_editor/editor/dock/dock_tree.gd")
const DockHostWindow = preload("res://addons/ability_editor/editor/dock/dock_host_window.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/ability_editor/editor/icon_library.gd")
const TagBridge = preload("res://addons/ability_editor/editor/tag_bridge.gd")
const InputMapEditor = preload("res://addons/ability_editor/editor/input_map_editor.gd")
const AnimationBlendEditor = preload("res://addons/ability_editor/editor/animation_blend_editor.gd")
const EntityMonitor = preload("res://addons/ability_editor/blueprint/debug/entity_monitor_window.gd")
const LiveCodec = preload("res://addons/ability_editor/blueprint/debug/live_reload_codec.gd")
const BlueprintInterval = preload("res://addons/ability_editor/blueprint/interval_behavior.gd")
const BlueprintView = preload("res://addons/ability_editor/blueprint/editor/document_view.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
const Signature = preload("res://addons/ability_editor/editor/document_signature.gd")
const Store = preload("res://addons/ability_editor/editor/document_store.gd")
const PrefabBinding = preload("res://addons/ability_editor/editor/prefab_binding.gd")
const Profile = preload("res://addons/ability_editor/resources/entity_profile.gd")
const Definition = preload("res://addons/ability_editor/resources/fsm_definition.gd")
const Graph = preload("res://addons/ability_editor/blueprint/graph_definition.gd")
const Copy = preload("res://addons/ability_editor/editor/document_copy.gd")
const PropertyPanel = preload("res://addons/ability_editor/editor/property_panel.gd")

const TAB_BLACKBOARD := "panel:blackboard"
const TAB_ENTITY_MONITOR := "tool:entity_monitor"
const TAB_INPUT_MAP := "tool:input_map"
const TAB_ANIMATION_BLEND := "tool:animation_blend"

const ROLE_DOCUMENT := DockManager.ROLE_DOCUMENT
const ROLE_BLACKBOARD := "blackboard"
const ROLE_ACTION_TIMELINE := "action_timeline"
const ROLE_BLEND_SPACE := "blend_space"
const ROLE_ENTITY_MONITOR := "entity_monitor"
const ROLE_INPUT_MAP := "input_map"
const ROLE_ANIMATION_BLEND := "animation_blend"

signal runtime_actor_selected(actor_key: String)
signal entity_monitor_requested(actor_key: String)
signal input_map_changed

var undo_manager: EditorUndoRedoManager
var dock_manager: DockManager
## Optional override set before entering the tree. Includes deferred and exit saves.
var layout_file_path: String = ""
var document_window: Window
var property_panel: Control
var _property_drawer: Control
var blackboard_host: MarginContainer
var active_blackboard: Control
var _active_blackboard_home: WeakRef
var _blackboard_placeholder: Label
var _sidebar_switching: bool = false
var _last_properties: Dictionary = {}
var entity_monitor_panel: Control
var input_map_panel: Control
var animation_blend_panel: Control
var _tool_parking: Control
var _save_button: Button
var _save_all_button: Button
var _reload_button: Button
var _panels_menu: MenuButton
# Keep existing editor integrations referring to the same unified main window.
var fsm_window: Window:
	get: return document_window
var blueprint_window: Window:
	get: return document_window
var store := Store.new()
var records: Dictionary = {}
var histories: Dictionary = {}
var owners: Array[Control] = []
var inspection_owner: Control
var _syncing: bool = false
var _close_dialog: ConfirmationDialog
var _pending_close: String = ""
var _reload_dialog: ConfirmationDialog
var _pending_reload: String = ""
var _conflict_dialog: ConfirmationDialog
var _pending_conflict: Dictionary = {}
var _external_sync_queued := false
var _checking_files := false
var _save_dialog: EditorFileDialog
var _pending_save: String = ""
var _switch_scene_dialog: ConfirmationDialog
var _pending_switch_save: Dictionary = {}
var _awaiting_scene_switch: bool = false
var _scene_switch_elapsed: float = 0.0
var _edit_sequence: int = 0
var _scope_revision: int = 0
var _scope_cache_revision: int = -1
var _scope_cache: Dictionary = {}
var _open_resource_cache: Dictionary = {}
var _inspector_ctx_key: Array = []
var _inspector_ctx_cache: Dictionary = {}
var _inspection_contexts: Dictionary = {}
var _inspection_depth: int = 0
var saving_prefab: bool = false
var _runtime_snapshots: Array = []
var _selected_runtime_actor: String = ""
var live_reload_sender: Callable
var live_session_checker: Callable
var _live_push_timer: Timer
var _pending_live_editors: Array[Control] = []
var _pending_live_blend: Dictionary = {}
var _live_seq: int = 0
var _live_known_actor_ids: Dictionary = {}
var _live_doc_owners: Dictionary = {}


func _exit_tree() -> void:
	# Release inspector and stateful panel hooks before dock windows and histories tear down.
	_park_property_panel(true)
	active_blackboard = null
	_active_blackboard_home = null
	if is_instance_valid(property_panel):
		if property_panel.has_method("dispose"):
			property_panel.dispose()
		elif is_instance_valid(property_panel.inspector):
			property_panel.inspector.edit(null)
	if is_instance_valid(entity_monitor_panel) and entity_monitor_panel.has_method("dispose"):
		entity_monitor_panel.dispose()
	if is_instance_valid(input_map_panel) and input_map_panel.has_method("dispose"):
		input_map_panel.dispose()
	if is_instance_valid(animation_blend_panel) and animation_blend_panel.has_method("dispose"):
		animation_blend_panel.dispose()

	if is_instance_valid(_live_push_timer):
		_live_push_timer.stop()
	_pending_live_editors.clear()
	_pending_live_blend.clear()
	_live_doc_owners.clear()
	_live_known_actor_ids.clear()
	# Park dialogs off floating windows and clean up DockManager (which detaches live contents).
	for dlg in [_close_dialog, _reload_dialog, _save_dialog, _switch_scene_dialog, _conflict_dialog]:
		if is_instance_valid(dlg) and dlg.get_parent() != self:
			dlg.reparent(self, false)

	var views_to_free: Array[Control] = []
	for record in records.values():
		if record.kind == "blueprint" and is_instance_valid(record.view):
			views_to_free.append(record.view)
	for editor in owners:
		if is_instance_valid(editor):
			if editor.has_method("_close_action_window"): editor._close_action_window()
			if editor.has_method("_close_blend_window"): editor._close_blend_window()
			if not views_to_free.has(editor):
				views_to_free.append(editor)

	if is_instance_valid(dock_manager):
		if dock_manager.get_parent() == self:
			remove_child(dock_manager)
		dock_manager.free()
		dock_manager = null
	document_window = null

	for panel in [property_panel, blackboard_host, entity_monitor_panel, input_map_panel, animation_blend_panel]:
		if is_instance_valid(panel) and panel.get_parent() == null:
			panel.queue_free()
	for view in views_to_free:
		if is_instance_valid(view) and view.get_parent() == null:
			view.queue_free()
	property_panel = null
	blackboard_host = null
	entity_monitor_panel = null
	input_map_panel = null
	animation_blend_panel = null

	# Undo actions retain resource snapshots. Release them before the editor
	# controls and their Inspector proxies leave the scene tree.
	for history in histories.values():
		history.clear_history()
		history.free()
	histories.clear()
	records.clear()
	owners.clear()
	store.resources.clear()
	store.paths.clear()
	store.baselines.clear()
	store.embedded_sources.clear()
	store.embedded_baselines.clear()
	_inspection_contexts.clear()
	_last_properties.clear()
	_scope_cache.clear()
	_open_resource_cache.clear()
	_inspector_ctx_cache.clear()
	_inspector_ctx_key.clear()
	_pending_switch_save.clear()
	_awaiting_scene_switch = false


func _ready() -> void:
	add_to_group("projectx_document_workspace")
	_tool_parking = Control.new()
	_tool_parking.name = "ToolPanelParking"
	_tool_parking.hide()
	add_child(_tool_parking)

	dock_manager = DockManager.new()
	dock_manager.layout_file_path = layout_file_path
	dock_manager.default_layout_callback = _apply_default_layout
	dock_manager.default_shortcut_handler = _handle_workspace_shortcut
	add_child(dock_manager)
	dock_manager.active_document_changed.connect(_on_active_document_changed)
	dock_manager.active_tab_changed.connect(_on_active_tab_changed)
	dock_manager.main_window_hidden.connect(_window_hidden)
	dock_manager.layout_changed.connect(_sync_titlebar_actions)
	if Engine.is_editor_hint():
		var fs := EditorInterface.get_resource_filesystem()
		if fs != null and fs.has_signal(&"filesystem_changed"):
			fs.filesystem_changed.connect(_queue_external_sync)
		if fs != null and fs.has_signal(&"resources_reload"):
			fs.resources_reload.connect(_queue_external_sync.unbind(1))

	document_window = _make_window()
	_setup_main_window_actions()
	_ensure_property_panel()
	_mount_initial_sidebar_panels()

	_close_dialog = ConfirmationDialog.new()
	_close_dialog.theme = WorkspaceTheme.workspace()
	_close_dialog.title = "关闭未保存的文档"
	_close_dialog.get_ok_button().text = "保存并关闭"
	_close_dialog.get_ok_button().theme_type_variation = &"TimelinePrimaryButton"
	_close_dialog.get_cancel_button().theme_type_variation = &"ToolbarButton"
	var discard_button := _close_dialog.add_button("不保存", false, "discard")
	discard_button.theme_type_variation = &"DangerButton"
	_close_dialog.confirmed.connect(func() -> void:
		var key := _pending_close
		_park_dialog(_close_dialog)
		if save_record(key):
			_close_record(key)
		elif _pending_save != key and _pending_switch_save.is_empty() and _pending_conflict.is_empty():
			_pending_close = ""
			_cancel_pending_window_close())
	_close_dialog.canceled.connect(func() -> void:
		_pending_close = ""
		_park_dialog(_close_dialog)
		_cancel_pending_window_close())
	_close_dialog.custom_action.connect(func(action: StringName) -> void:
		if action == &"discard":
			_close_dialog.hide()
			_park_dialog(_close_dialog)
			if _discard_record(_pending_close):
				_close_record(_pending_close)
			else:
				_pending_close = ""
				_cancel_pending_window_close())
	document_window.add_child(_close_dialog)

	_reload_dialog = ConfirmationDialog.new()
	_reload_dialog.theme = WorkspaceTheme.workspace()
	_reload_dialog.title = "从磁盘重新加载文档"
	_reload_dialog.get_ok_button().text = "放弃修改并重载"
	_reload_dialog.get_ok_button().theme_type_variation = &"DangerButton"
	_reload_dialog.get_cancel_button().theme_type_variation = &"ToolbarButton"
	_reload_dialog.confirmed.connect(func() -> void:
		var key := _pending_reload
		_pending_reload = ""
		_park_dialog(_reload_dialog)
		if not key.is_empty():
			reload_record_from_disk(key))
	_reload_dialog.canceled.connect(func() -> void:
		_pending_reload = ""
		_park_dialog(_reload_dialog))
	document_window.add_child(_reload_dialog)

	_conflict_dialog = ConfirmationDialog.new()
	_conflict_dialog.theme = WorkspaceTheme.workspace()
	_conflict_dialog.title = "外置资源已被修改"
	_conflict_dialog.ok_button_text = "从磁盘重载（放弃冲突文件的本地修改）"
	_conflict_dialog.cancel_button_text = "取消"
	_conflict_dialog.add_button("强制覆盖磁盘", false, "overwrite").theme_type_variation = &"DangerButton"
	_conflict_dialog.confirmed.connect(_resolve_conflict.bind("reload"))
	_conflict_dialog.custom_action.connect(_resolve_conflict)
	_conflict_dialog.canceled.connect(_resolve_conflict.bind("cancel"))
	document_window.add_child(_conflict_dialog)

	if Engine.is_editor_hint():
		_save_dialog = EditorFileDialog.new()
		_save_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_save_dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
		_save_dialog.filters = PackedStringArray(["*.tres ; ProjectX Resource"])
		_save_dialog.file_selected.connect(func(path: String) -> void:
			_park_dialog(_save_dialog)
			_save_as_selected(path))
		_save_dialog.canceled.connect(func() -> void:
			var canceled_key := _pending_save
			_pending_save = ""
			_park_dialog(_save_dialog)
			if not canceled_key.is_empty() and _pending_close == canceled_key:
				_pending_close = ""
				_cancel_pending_window_close())
		document_window.add_child(_save_dialog)

	_switch_scene_dialog = ConfirmationDialog.new()
	_switch_scene_dialog.theme = WorkspaceTheme.workspace()
	_switch_scene_dialog.title = "切回预制体场景并保存"
	_switch_scene_dialog.get_ok_button().text = "切换并保存"
	_switch_scene_dialog.get_ok_button().theme_type_variation = &"TimelinePrimaryButton"
	_switch_scene_dialog.get_cancel_button().theme_type_variation = &"ToolbarButton"
	_switch_scene_dialog.confirmed.connect(func() -> void:
		_park_dialog(_switch_scene_dialog)
		_confirm_switch_and_save())
	_switch_scene_dialog.canceled.connect(func() -> void:
		_park_dialog(_switch_scene_dialog)
		_cancel_switch_and_save())
	document_window.add_child(_switch_scene_dialog)

	_sync_titlebar_actions()
	call_deferred("_sync_titlebar_actions")
	set_process(false)


func _make_window() -> Window:
	var window: DockHostWindow = dock_manager.create_main_window("FSM / 蓝图编辑器", Vector2i(1400, 900), Vector2i(960, 560))
	window.set_empty_placeholder_text("双击文件系统中的 FSM 或蓝图资源打开文档。\n\n拖拽标签页可自由停靠、分屏或弹出为独立窗口。\n关闭主窗口会保留已打开的标签与未保存修改。")
	return window


func _setup_main_window_actions() -> void:
	var main := document_window as DockHostWindow
	if not is_instance_valid(main): return

	# Keep actions compact on the top-left of the single-row tab-titlebar so the
	# top-right sidebar strip (配置 / 黑板 + 重置布局 / 置顶 / 窗口按钮) stays uncrowded.
	_save_button = Button.new()
	_save_button.name = "SaveCurrentDocument"
	_save_button.text = "保存"
	_save_button.tooltip_text = "保存当前活动文档（Ctrl+S）。"
	_save_button.theme_type_variation = &"ToolbarButton"
	_save_button.focus_mode = Control.FOCUS_NONE
	_save_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_save_button.pressed.connect(func() -> void:
		var key := current_document_key()
		if not key.is_empty(): save_record(key))
	main.add_left_action(_save_button)

	_save_all_button = Button.new()
	_save_all_button.name = "SaveAllDocuments"
	_save_all_button.text = "全部保存"
	_save_all_button.tooltip_text = "保存所有已修改的 FSM 和蓝图（Ctrl+Shift+S）。"
	_save_all_button.theme_type_variation = &"ToolbarButton"
	_save_all_button.focus_mode = Control.FOCUS_NONE
	_save_all_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_save_all_button.pressed.connect(save_all)
	main.add_left_action(_save_all_button)

	_reload_button = Button.new()
	_reload_button.name = "ReloadCurrentDocument"
	_reload_button.icon = IconLibrary.texture(&"refresh", 14)
	_reload_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_reload_button.custom_minimum_size = Vector2(28, 0)
	_reload_button.tooltip_text = "从磁盘重新加载当前活动文档（同步外部对 FSM / 蓝图 / 预制体的修改）。"
	_reload_button.theme_type_variation = &"ToolbarButton"
	_reload_button.focus_mode = Control.FOCUS_NONE
	_reload_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_reload_button.pressed.connect(func() -> void:
		var key := current_document_key()
		if not key.is_empty(): request_reload_record(key))
	main.add_left_action(_reload_button)

	_panels_menu = MenuButton.new()
	_panels_menu.name = "PanelsMenuButton"
	_panels_menu.text = "窗口 ▾"
	_panels_menu.tooltip_text = "打开或聚焦工作区面板与工具（黑板、运行监控、按键映射、动画融合配置、Tag 管理）。"
	_panels_menu.theme_type_variation = &"ToolbarButton"
	_panels_menu.focus_mode = Control.FOCUS_NONE
	_panels_menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var popup := _panels_menu.get_popup()
	popup.about_to_popup.connect(_rebuild_panels_menu)
	popup.id_pressed.connect(_on_panels_menu_selected)
	main.add_left_action(_panels_menu)
	main.sync_chrome_reservations()


func _rebuild_panels_menu() -> void:
	if not is_instance_valid(_panels_menu): return
	var popup := _panels_menu.get_popup()
	popup.clear()
	popup.add_check_item("黑板（共享黑板）", 1)
	popup.set_item_checked(popup.get_item_index(1), is_instance_valid(dock_manager) and dock_manager.has_tab(TAB_BLACKBOARD))
	popup.add_separator()
	popup.add_check_item("实体运行监控", 2)
	popup.set_item_checked(popup.get_item_index(2), is_instance_valid(dock_manager) and dock_manager.has_tab(TAB_ENTITY_MONITOR))
	popup.add_check_item("按键映射表", 3)
	popup.set_item_checked(popup.get_item_index(3), is_instance_valid(dock_manager) and dock_manager.has_tab(TAB_INPUT_MAP))
	popup.add_check_item("动画融合配置", 5)
	popup.set_item_checked(popup.get_item_index(5), is_instance_valid(dock_manager) and dock_manager.has_tab(TAB_ANIMATION_BLEND))
	if TagBridge.is_available():
		popup.add_check_item("Tag 管理", 4)
		popup.set_item_checked(popup.get_item_index(4), is_instance_valid(dock_manager) and dock_manager.has_tab("tool:tag_manager"))
	popup.add_separator()
	popup.add_item("重置默认布局", 10)


func _on_panels_menu_selected(id: int) -> void:
	match id:
		1: open_blackboard_panel(true)
		2: open_entity_monitor(_selected_runtime_actor)
		3: open_input_map_editor()
		4: TagBridge.open_manager()
		5: open_animation_blend_editor()
		10:
			if is_instance_valid(dock_manager):
				dock_manager.reset_layout()


func _sync_titlebar_actions() -> void:
	if is_instance_valid(dock_manager):
		for win in dock_manager.get_windows():
			if not win.focus_entered.is_connected(_queue_external_sync):
				win.focus_entered.connect(_queue_external_sync)
	var has_docs := not records.is_empty()
	var active_doc := current_document_key()
	if is_instance_valid(_save_button):
		_save_button.disabled = active_doc.is_empty() or not records.has(active_doc)
	if is_instance_valid(_save_all_button):
		_save_all_button.disabled = not has_docs
	if is_instance_valid(_reload_button):
		_reload_button.disabled = active_doc.is_empty() or not can_reload_record(active_doc)
	for key in records:
		var record: Dictionary = records[key]
		var can_reload := can_reload_record(key)
		if record.kind == "fsm" and is_instance_valid(record.owner) and record.owner.has_method("set_reload_enabled"):
			record.owner.set_reload_enabled(can_reload)
		elif record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("set_reload_enabled"):
			record.view.set_reload_enabled(can_reload)


func _editor_icon(icon_name: String) -> Texture2D:
	if not Engine.is_editor_hint() or not Engine.has_singleton(&"EditorInterface"):
		return null
	var base := EditorInterface.get_base_control()
	if base != null and base.has_theme_icon(icon_name, "EditorIcons"):
		return base.get_theme_icon(icon_name, "EditorIcons")
	return null


func _park_dialog(dialog: Window) -> void:
	if is_instance_valid(dialog) and is_instance_valid(document_window) and dialog.get_parent() != document_window:
		dialog.reparent(document_window, false)


func _reparent_dialog_to_window(dialog: Window, target_window: Window = null) -> void:
	if not is_instance_valid(dialog): return
	var host: Window = target_window if is_instance_valid(target_window) else document_window
	if is_instance_valid(host) and dialog.get_parent() != host:
		dialog.reparent(host, false)


func _document_for_tab(tab_id: String) -> String:
	if records.has(tab_id): return tab_id
	var tab := dock_manager.get_tab(tab_id)
	return tab.metadata.get("owner_key", "") if tab != null else ""


func current_document_key() -> String:
	if not is_instance_valid(dock_manager):
		return ""
	var active := _document_for_tab(dock_manager.get_active_tab_id())
	if records.has(active): return active
	var key := dock_manager.get_active_document_tab_id()
	if not key.is_empty() and records.has(key):
		return key
	for candidate in records.keys():
		if dock_manager.has_tab(String(candidate)):
			return String(candidate)
	return ""


func show_workspace() -> void:
	_sync_titlebar_actions()
	if is_instance_valid(document_window):
		(document_window as DockHostWindow).show_window(true)


func show_fsm(editor: Control = null) -> void:
	if editor != null:
		var found := false
		for key in records:
			if records[key].kind == "fsm" and (records[key].owner == editor or _same_path(records[key].path, editor.document_file(), records[key].root, editor.document_root())):
				dock_manager.focus_tab(key, true)
				found = true
				break
		if not found and not editor.document_file().is_empty():
			var key := _key("fsm", editor.document_file(), editor.document_root())
			records[key] = {"kind": "fsm", "path": editor.document_file(), "root": editor.document_root(), "owner": editor, "view": editor,
				"baseline": store.file_signature(editor.document_root())}
			_add_document(key)
			return
	show_workspace()


func show_blueprints() -> void:
	show_workspace()


func open_prefab(node: Node, path: String = "") -> Control:
	if path.is_empty():
		var owner_location: Dictionary = PrefabBinding.resolve_owner_location(node)
		if not owner_location.is_empty() and not owner_location.get("live", true):
			var owner_scene: String = owner_location.get("scene_path", "")
			if not owner_scene.is_empty():
				return open_prefab_path(owner_scene, owner_location.get("node_path", NodePath(".")))
	var binding := PrefabBinding.new()
	if not binding.bind_live(node, path): return null
	return _open_prefab_binding(binding, node.get_entity_profile())


func open_prefab_path(path: String, node_path: NodePath = NodePath("")) -> Control:
	var binding := PrefabBinding.new()
	var profile: Resource = binding.bind_file(path, node_path)
	if profile == null: return null
	return _open_prefab_binding(binding, profile)


func _open_prefab_binding(binding: RefCounted, profile: Resource) -> Control:
	for key in records:
		var owner: Control = records[key].owner
		if records[key].kind == "fsm" and owner.prefab_binding != null and owner.prefab_binding.key() == binding.key():
			if not sync_clean_prefab_context(owner, profile):
				refresh_prefab_animation_context(owner, profile)
			dock_manager.focus_tab(key, true)
			return owner
	var editor := _new_owner()
	editor._set_entity_document(profile, "")
	editor.profile_path = ""
	editor.prefab_binding = binding
	return _register_fsm_editor(editor)


func _has_unsaved_embedded_changes(editor: Control) -> bool:
	if editor == null or editor.prefab_binding == null or editor.entity_profile == null:
		return false
	if store.file_signature(editor.entity_profile) != editor.prefab_binding.baseline:
		return true
	for record in records.values():
		if record.owner != editor or record.kind != "blueprint": continue
		if store.path_for(record.root).is_empty() and store.file_signature(record.root) != record.baseline:
			return true
		if is_instance_valid(record.view) and is_instance_valid(record.view.blackboard_panel):
			var schema: Resource = record.view.blackboard_panel.schema
			if schema != null and store.path_for(schema).is_empty() and store.is_dirty(schema):
				return true
	return false


func _clear_memory_history(resource: Resource) -> void:
	if resource == null: return
	var memory_key := "memory:%s" % resource.get_instance_id()
	if histories.has(memory_key):
		var history: UndoRedo = histories[memory_key]
		for record in records.values():
			if record.has("undo_actions"): record.undo_actions.erase(history)
		history.clear_history()
		history.free()
		histories.erase(memory_key)


func _invalidate_scope_cache() -> void:
	_scope_revision += 1
	_open_resource_cache.clear()
	_inspector_ctx_key.clear()
	_inspector_ctx_cache.clear()
	if is_instance_valid(property_panel) and property_panel.has_method("invalidate_owns_cache"):
		property_panel.invalidate_owns_cache()


func sync_clean_prefab_context(editor: Control, source: Resource = null, check_hash: bool = false) -> bool:
	if saving_prefab or editor == null or editor.prefab_binding == null or editor.entity_profile == null:
		return false
	var binding: RefCounted = editor.prefab_binding
	binding.refresh_source_location()
	var live_source: Resource = binding.live_source_profile()
	var disk_synced: bool = live_source == null
	if source == null and live_source == null:
		if binding._is_scene_open():
			return false
		if not check_hash and binding._file_mtime > 0 and binding.file_mtime() == binding._file_mtime:
			return false
	if _has_unsaved_embedded_changes(editor):
		return false
	var current_hash: String = binding.file_hash()
	if source == null:
		source = live_source
		if source == null:
			if current_hash == binding._file_baseline:
				binding._file_mtime = binding.file_mtime()
				return false
			source = binding.source_profile()
	else:
		disk_synced = (live_source == null)
	if not source is Profile:
		return false
	binding.refresh_source_identity(source)
	var source_sig: String = binding._source_signature(source)
	if source_sig == binding.baseline and current_hash == binding._file_baseline:
		if disk_synced:
			binding._file_mtime = binding.file_mtime()
		return false
	if source_sig == binding.baseline:
		# A live scene and its disk file can change independently.
		if not disk_synced: return false
		binding.accept_clean_source(source, true)
		return binding._file_baseline == current_hash
	# A pending Timeline input can be the only local change when the
	# scene inspector replaces the FSM reference.
	editor.commit_pending_edits()
	if _has_unsaved_embedded_changes(editor): return false
	var copy := Copy.clone(source)
	binding.restore_external_paths(source, copy.draft, copy.external)
	var adopted := store.adopt(copy.draft, "", copy.external, live_source)
	var next_profile: Resource = adopted.root
	for dep in store.dirty_dependencies(editor.entity_profile):
		if not Copy._references(next_profile, dep, {}):
			editor.report_save_status("场景已更换或移除引用，保留未保存的草稿：" + store.path_for(dep), true)
			return false
	editor._external_paths.merge(adopted.external)
	var existing_schema: Resource = editor.entity_profile.blackboard_schema
	var next_schema: Resource = next_profile.blackboard_schema
	if existing_schema != null and next_schema != null and store.path_for(existing_schema).is_empty() and store.path_for(next_schema).is_empty():
		for property in next_schema.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				existing_schema.set(property.name, next_schema.get(property.name))
		next_profile.blackboard_schema = existing_schema
		_clear_memory_history(existing_schema)
		if store.embedded_baselines.has(existing_schema):
			store.embedded_sources[existing_schema] = store._saved_copy(existing_schema)
			store.embedded_baselines[existing_schema] = store.file_signature(existing_schema)
	var previous_fsm: Resource = editor.entity_profile.fsm
	for property in next_profile.get_property_list():
		if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
			editor.entity_profile.set(property.name, next_profile.get(property.name))
	if previous_fsm != editor.entity_profile.fsm:
		if previous_fsm != null and store.path_for(previous_fsm).is_empty():
			_clear_memory_history(previous_fsm)
		_rebind_selection(editor)
	store.embedded_sources[editor.entity_profile] = store._saved_copy(editor.entity_profile)
	store.embedded_baselines[editor.entity_profile] = store.file_signature(editor.entity_profile)
	for record in records.values():
		if record.kind == "fsm" and record.owner == editor:
			record.baseline = store.file_signature(editor.entity_profile)
			record.saved_copy = Copy.clone(editor.entity_profile).draft
	binding.accept_clean_source(source, disk_synced)
	_invalidate_scope_cache()
	if is_instance_valid(editor.preview): editor.preview.invalidate_animation_context()
	if is_instance_valid(editor._blend_page):
		editor._blend_page.preview.invalidate_animation_context()
		editor._blend_page.refresh(true)
	editor.call_deferred("refresh")
	return true


# Nested resources are replaced on reload. Keep selections by stable ID only.
func _matching_item(items: Array, previous: Resource) -> Resource:
	if previous == null or previous.id.is_empty(): return null
	for item in items:
		if item != null and item.get_script() == previous.get_script() and item.id == previous.id: return item
	return null


func _rebind_selection(owner: Control) -> void:
	if owner.entity_profile != null:
		owner.definition = owner.entity_profile.fsm if owner.entity_profile.fsm != null else Definition.new()
		owner.document_path = store.path_for(owner.definition)
	var definition: Resource = owner.definition
	if definition == null: return
	var inspected: Resource
	if is_instance_valid(property_panel) and property_panel.owner_editor == owner and property_panel.inspection_context == owner.document_root():
		inspected = property_panel.get_edited_resource()
	var previous := [owner._selected_state, owner._selected_transition, owner._action_state, owner._clip, owner._selected_item, owner._selected_track]
	owner._selected_state = _matching_item(definition.states, owner._selected_state)
	owner._selected_transition = _matching_item(definition.transitions, owner._selected_transition)
	var action := _matching_item(definition.states, owner._action_state)
	if action == null and owner._action_state != null: owner._close_action_window()
	owner._action_state = action
	var blend := _matching_item(definition.states, owner._blend_state)
	if blend == null and owner._blend_state != null: owner._close_blend_window()
	owner._blend_state = blend
	var clip: Resource = action.action if action != null else null
	if owner._selected_item != null:
		owner._selected_item = _matching_item(clip.intervals + clip.events, owner._selected_item) if clip != null else null
	if owner._selected_track != null:
		# Tracks have no persistent ID. Keep the row only if its kind still matches.
		var row: int = owner._clip.tracks.find(owner._selected_track) if owner._clip != null else -1
		var track: Resource = clip.tracks[row] if clip != null and row >= 0 and row < clip.tracks.size() else null
		owner._selected_track = track if track != null and track.kind == owner._selected_track.kind else null
	if inspected != null and previous.has(inspected):
		var current := [owner._selected_state, owner._selected_transition, action, clip, owner._selected_item, owner._selected_track]
		var next: Resource = current[previous.find(inspected)]
		if next != null and next != inspected:
			inspect_resource(owner, next, owner.document_root(), false)
	if is_instance_valid(owner.preview): owner.preview.invalidate_animation_context()
	if is_instance_valid(owner._blend_page): owner._blend_page.preview.invalidate_animation_context()


func poll_live_prefab_contexts() -> Array[Control]:
	var updated: Array[Control] = []
	if saving_prefab: return updated
	var edited_root := EditorInterface.get_edited_scene_root()
	if edited_root == null or edited_root.scene_file_path.is_empty(): return updated
	for owner in owners:
		if not is_instance_valid(owner) or owner.prefab_binding == null: continue
		owner.prefab_binding.refresh_source_location()
		if owner.prefab_binding.scene_path != edited_root.scene_file_path: continue
		if sync_clean_prefab_context(owner) or refresh_prefab_animation_context(owner):
			updated.append(owner)
	return updated


func refresh_prefab_animation_context(editor: Control, source: Resource = null) -> bool:
	if saving_prefab or editor == null or editor.prefab_binding == null or editor.entity_profile == null: return false
	if sync_clean_prefab_context(editor, source): return true
	var binding: RefCounted = editor.prefab_binding
	var live_source: Resource = binding.live_source_profile()
	var disk_synced := false
	if source == null:
		source = live_source
		if source == null and binding._pending_disk_visual_refresh and not binding._is_scene_open():
			source = binding.source_profile()
			disk_synced = true
	else:
		disk_synced = live_source == null and not binding._is_scene_open()
	if source == null: return false
	binding.refresh_source_identity(source)
	if not binding.can_refresh_visual(source, store.file_signature(editor.entity_profile.visual_profile)): return false
	var visual: Resource
	if source.visual_profile != null:
		var copy := Copy.clone(source.visual_profile)
		# Cached source libraries may have lost their path when a separate file
		# draft was saved. Preserve their original external-file identity too.
		for name in source.visual_profile.animation_libraries:
			var original: Resource = source.visual_profile.animation_libraries[name]
			var path: String = binding.source_file_for(original)
			if path.begins_with("res://") and not path.contains("::"):
				copy.external[copy.draft.animation_libraries[name]] = path
		if source.visual_profile.animation_blend_config != null and copy.draft.animation_blend_config != null:
			var blend_original: Resource = source.visual_profile.animation_blend_config
			var blend_path: String = binding.source_file_for(blend_original)
			if blend_path.is_empty():
				blend_path = blend_original.resource_path
			if blend_path.begins_with("res://") and not blend_path.contains("::"):
				copy.external[copy.draft.animation_blend_config] = blend_path
		var adopted := store.adopt(copy.draft, "", copy.external)
		visual = adopted.root
		editor._external_paths.merge(adopted.external)
	editor.entity_profile.visual_profile = visual
	# Advance just the saved presentation snapshot. Behavior/blackboard drafts
	# and their undo histories remain intact, including unsaved FSM edits.
	var saved: Resource = store.embedded_sources.get(editor.entity_profile)
	if saved != null:
		saved.visual_profile = store._saved_copy(visual) if visual != null else null
		store.embedded_baselines[editor.entity_profile] = store.file_signature(saved)
		for record in records.values():
			if record.kind == "fsm" and record.owner == editor:
				record.baseline = store.file_signature(saved)
				record.saved_copy = store._saved_copy(saved)
	binding.accept_visual_context(source, disk_synced)
	_invalidate_scope_cache()
	if is_instance_valid(editor.preview): editor.preview.invalidate_animation_context()
	if is_instance_valid(editor._blend_page):
		editor._blend_page.preview.invalidate_animation_context()
		editor._blend_page.refresh(true)
	editor.call_deferred("refresh")
	return true


func note_native_scene_saved(path: String) -> void:
	if saving_prefab: return
	for owner in owners:
		if owner.prefab_binding == null: continue
		owner.prefab_binding.refresh_source_location()
		if owner.prefab_binding.scene_path == path: owner.prefab_binding.note_scene_saved()


func flush_native_scene_saved(path: String) -> void:
	if saving_prefab: return
	note_native_scene_saved(path)
	for key in records.keys():
		var record: Dictionary = records[key]
		if record.kind == "fsm" and record.owner.prefab_binding != null and record.owner.prefab_binding.scene_path == path:
			sync_clean_prefab_context(record.owner)
			refresh_prefab_animation_context(record.owner)
			record.owner.commit_pending_edits()
			if _record_dirty(record) and not _waiting_for_dialog(key):
				save_prefab_editor(record.owner, "", null, false)
	_refresh_all()


func _queue_external_sync() -> void:
	if _external_sync_queued or not is_inside_tree(): return
	_external_sync_queued = true
	call_deferred("_check_open_files")


func _check_open_files() -> void:
	_external_sync_queued = false
	if not is_inside_tree() or saving_prefab or _checking_files: return
	_checking_files = true
	for path in store.paths.values():
		if store.resource_for(path) != null: sync_external(path)
	_checking_files = false


func external_state(path: String) -> Dictionary:
	return store.external_state(path)


func documents_for_file(path: String) -> Array[String]:
	var result: Array[String] = []
	var resource := store.resource_for(path)
	if resource == null: return result
	for key in records:
		if _record_uses(records[key], resource): result.append(key)
	return result


func _verify_scene_references(path: String) -> bool:
	var key := Store.file_key(path)
	for owner in owners:
		var binding: RefCounted = owner.prefab_binding
		if binding == null: continue
		var source: Resource = binding.live_source_profile()
		if source == null: continue
		for reference in binding._source_external_paths:
			if Store.file_key(binding.source_file_for(reference)) == key and Copy._references(source, reference, {}):
				if not store.verify_live_reference(path, reference): return false
		if source.fsm != null and Store.file_key(binding.source_file_for(source.fsm)) == key:
			if not store.verify_live_reference(path, source.fsm): return false
	return true


func sync_external(path: String, discard_local: bool = false) -> Dictionary:
	var state := store.external_state(path)
	if state.is_empty(): return {"ok": false, "reloaded": false, "conflict": false, "error": "未打开：" + path}
	path = state.path
	var changed: bool = state.disk_hash != state.baseline_hash
	if not discard_local and not changed and not state.conflict:
		return {"ok": true, "reloaded": false, "conflict": false, "error": ""}
	var keys := documents_for_file(path)
	# A focused field may be the only local edit. Flush before classifying it.
	for key in keys:
		records[key].owner.commit_pending_edits()
	var resource := store.resource_for(path)
	var result := store.sync_external(path, discard_local)
	if result.reloaded:
		if not _verify_scene_references(path):
			result.ok = false
			result.error = "场景引用与磁盘不一致：" + path
		_invalidate_scope_cache()
		for key in keys:
			var record: Dictionary = records[key]
			_clear_resource_history(resource, record.owner)
			if record.root == resource: record.baseline = store.file_signature(resource)
			if record.kind == "fsm":
				record.owner._external_paths.merge(_external_files(record), true)
				record.owner._external_paths.erase(record.root)
				_rebind_selection(record.owner)
			elif record.root == resource:
				record.view.editor.selected_id = ""
		_refresh_all()
	if not result.ok or result.conflict:
		var message: String = "外部文件已更改，保存前需解决冲突：" + path if result.conflict and not discard_local else result.error
		for key in keys: _set_record_status(records[key], message, true)
	return result


func _external_files(record: Dictionary) -> Dictionary:
	var files := {}
	for resource in store.paths:
		if _record_uses(record, resource): files[resource] = store.paths[resource]
	return files


func _check_before_save(key: String, manual: bool, force_hashes: Dictionary) -> bool:
	if not records.has(key): return false
	var record: Dictionary = records[key]
	var conflicts: Array = []
	for path in _external_files(record).values():
		var result := sync_external(path)
		if result.get("conflict", false):
			if not force_hashes.has(path) or force_hashes[path] != store.external_state(path).disk_hash:
				conflicts.append(path)
		elif not result.ok:
			_set_record_status(record, result.error, true)
			return false
	if conflicts.is_empty(): return true
	_report_conflicts(key, conflicts, manual)
	return false


func _report_conflicts(key: String, paths: Array, manual: bool) -> void:
	var message := "外部文件已更改，已阻止保存：" + ", ".join(paths)
	_set_record_status(records[key], message, true)
	Log.warn("EDITOR", "Workspace", "SAVE_CONFLICT", message, {"document": key, "manual": manual})
	if not manual or not is_instance_valid(_conflict_dialog): return
	if not _pending_conflict.is_empty():
		_conflict_dialog.grab_focus()
		return
	var hashes := {}
	for path in paths: hashes[path] = Copy.disk_hash(path)
	_pending_conflict = {"key": key, "hashes": hashes}
	_conflict_dialog.dialog_text = "磁盘文件与本地草稿发生冲突。重载将丢弃下列文件的本地修改，强制覆盖将丢弃磁盘修改。\n\n" + "\n".join(paths)
	_reparent_dialog_to_window(_conflict_dialog, _host_window_for_editor(records[key].owner))
	_conflict_dialog.popup_centered()


func _resolve_conflict(action: StringName) -> void:
	if _pending_conflict.is_empty(): return
	var key: String = _pending_conflict.key
	var hashes: Dictionary = _pending_conflict.hashes
	_pending_conflict.clear()
	_conflict_dialog.hide()
	_park_dialog(_conflict_dialog)
	if not records.has(key): return
	if action == &"overwrite":
		# Authorization applies only to the versions named by this one dialog.
		if save_record(key, true, hashes):
			if _pending_close == key: _close_record(key)
			return
		if not _pending_conflict.is_empty(): return
	elif action == &"reload":
		var loaded := true
		for path in hashes:
			if not sync_external(path, true).ok:
				loaded = false
				break
		if loaded: _set_record_status(records[key], "已重载冲突文件：" + ", ".join(hashes.keys()), false)
	else:
		_set_record_status(records[key], "已取消保存，保留本地草稿和磁盘版本。", true)
	_pending_close = ""
	_cancel_pending_window_close()


func unsaved_status(for_scene: String = "") -> String:
	for record in records.values():
		if not for_scene.is_empty() and (record.owner.prefab_binding == null or record.owner.prefab_binding.scene_path != for_scene): continue
		if _record_dirty(record): return "FSM / 蓝图工作区有未保存的对象配置或行为修改。"
	return ""


func _collect_prefab_dependencies(editor: Control) -> Dictionary:
	var dependencies := {}
	for dependency in editor._external_paths:
		var path: String = editor._external_paths[dependency]
		if not dependency is PackedScene and not path.contains("::") and Copy.editable_file(path) and Copy._references(editor.entity_profile, dependency, {}):
			dependencies[dependency] = path
	for dependency in store.paths:
		var path: String = store.paths[dependency]
		if not dependencies.has(dependency) and not dependency is PackedScene and not path.contains("::") and Copy.editable_file(path) and Copy._references(editor.entity_profile, dependency, {}):
			dependencies[dependency] = path
	return dependencies


func _needs_prefab_scene_save(editor: Control, binding: RefCounted, target: String) -> bool:
	if target.is_empty() or target != binding.scene_path or not FileAccess.file_exists(target):
		return true
	var profile_sig := store.file_signature(editor.entity_profile)
	if profile_sig != binding.baseline:
		return true
	var edited_root := PrefabBinding._edited_scene_root()
	if edited_root != null and edited_root.scene_file_path == binding.scene_path \
		and binding.file_hash() == binding._file_baseline \
		and not binding._disk_profile_baseline.is_empty() \
		and profile_sig != binding._disk_profile_baseline:
		return true
	return false


func _is_automated_test() -> bool:
	var args := OS.get_cmdline_user_args()
	return args.has("--projectx-prefab-editor-test") or args.has("--projectx-timeline-window-test")


func _partial_error(saved: Array, message: String) -> String:
	return message if saved.is_empty() else "已保存 %s，其余保存失败：%s" % [", ".join(saved), message]


func _save_error(editor: Control, message: String) -> bool:
	Log.warn("EDITOR", "Workspace", "SAVE_FAILED", message, {"document": editor.document_file()})
	editor.report_save_status(message, true)
	return false


func _write_files(key: String, files: Dictionary, manual: bool, force_hashes: Dictionary) -> Dictionary:
	var targets := store.dirty_files(files)
	var result := store.save_external(files, targets, force_hashes)
	for path in result.saved:
		_refresh_disk_file_cache(path)
		var root := store.resource_for(path)
		_transfer_memory_history(root, path)
		for item in records.values():
			if item.root != root: continue
			item.baseline = store.file_signature(root)
			if item.kind == "blueprint":
				item.path = path
				item.view.document_path = path
		if not _verify_scene_references(path):
			result.ok = false
			result.error = "场景引用与磁盘不一致：" + path
	if not result.ok:
		_refresh_all()
		if not result.conflicts.is_empty(): _report_conflicts(key, result.conflicts, manual)
		var message := _partial_error(result.saved, result.error)
		_set_record_status(records[key], message, true)
		Log.warn("EDITOR", "Workspace", "SAVE_FILES_FAILED", message, {"saved": result.saved})
	return result


func _mark_prefab_records_saved(editor: Control, binding: RefCounted, status_text: String) -> void:
	store.mark_saved(editor.entity_profile)
	for record in records.values():
		if record.owner == editor and record.kind == "fsm":
			record.path = binding.scene_path
			record.baseline = store.file_signature(editor.entity_profile)
			record.saved_copy = Copy.clone(editor.entity_profile).draft
		elif record.owner == editor and record.kind == "blueprint" and store.path_for(record.root).is_empty():
			store.remember_embedded(record.root, record.root)
			store.mark_saved(record.root)
			record.baseline = store.file_signature(record.root)
			record.saved_copy = Copy.clone(record.root).draft
	_refresh_all()
	editor.report_save_status(status_text)


func _offer_switch_and_save(editor: Control, target: String, binding: RefCounted, status_view: Control = null) -> void:
	var host_win := _host_window_for_editor(editor)
	if not is_instance_valid(_switch_scene_dialog) or not is_instance_valid(host_win) or not host_win.visible or _is_automated_test():
		return
	var edited_root := EditorInterface.get_edited_scene_root()
	var previous_scene: String = edited_root.scene_file_path if edited_root != null else ""
	_pending_switch_save = {
		"editor": editor,
		"destination": target,
		"scene_path": binding.scene_path,
		"previous_scene": previous_scene,
		"status_view": status_view,
	}
	_switch_scene_dialog.dialog_text = "当前修改包含保存在预制体场景中的配置（如共享黑板或表现配置），\n而预制体所属场景「%s」（%s）正在后台标签页中打开。\n\n是否自动切换到该场景并保存（会保留该场景当前的未保存改动）？" % [
		binding.scene_path.get_file(),
		binding.scene_path,
	]
	_reparent_dialog_to_window(_switch_scene_dialog, host_win)
	if _switch_scene_dialog.visible:
		_switch_scene_dialog.grab_focus()
	else:
		_switch_scene_dialog.popup_centered()


func _confirm_switch_and_save() -> void:
	if _pending_switch_save.is_empty(): return
	var scene_path: String = _pending_switch_save.get("scene_path", "")
	if scene_path.is_empty():
		_pending_switch_save.clear()
		return
	EditorInterface.open_scene_from_path(scene_path)
	_awaiting_scene_switch = true
	_scene_switch_elapsed = 0.0
	set_process(true)
	_try_complete_switch_save()


func _cancel_pending_window_close() -> void:
	if is_instance_valid(dock_manager) and dock_manager.has_method("cancel_pending_window_close"):
		dock_manager.cancel_pending_window_close()


func _cancel_switch_and_save() -> void:
	_pending_switch_save.clear()
	_awaiting_scene_switch = false
	_pending_close = ""
	_cancel_pending_window_close()
	set_process(false)


func _process(delta: float) -> void:
	if not _awaiting_scene_switch:
		set_process(false)
		return
	_scene_switch_elapsed += delta
	if _try_complete_switch_save():
		return
	if _scene_switch_elapsed >= 3.0:
		var editor: Control = _pending_switch_save.get("editor")
		var scene_path: String = _pending_switch_save.get("scene_path", "")
		var status_view: Control = _pending_switch_save.get("status_view")
		var message := "未能切换到预制体场景「%s」，请手动切回该场景后重试。" % scene_path.get_file()
		if is_instance_valid(editor): editor.report_save_status(message, true)
		if is_instance_valid(status_view) and status_view.has_method("set_status"): status_view.set_status(message, true)
		_cancel_switch_and_save()


func _try_complete_switch_save() -> bool:
	if _pending_switch_save.is_empty():
		_awaiting_scene_switch = false
		set_process(false)
		return true
	var scene_path: String = _pending_switch_save.get("scene_path", "")
	var edited_root := EditorInterface.get_edited_scene_root()
	if edited_root == null or edited_root.scene_file_path != scene_path:
		return false
	var payload := _pending_switch_save.duplicate()
	_pending_switch_save.clear()
	_awaiting_scene_switch = false
	set_process(false)
	var editor: Control = payload.get("editor")
	var destination: String = payload.get("destination", "")
	var previous_scene: String = payload.get("previous_scene", "")
	var status_view: Control = payload.get("status_view")
	var saved := false
	if is_instance_valid(editor):
		saved = save_prefab_editor(editor, destination, status_view)
		if is_instance_valid(status_view) and status_view.has_method("set_status"):
			status_view.set_status("已保存蓝图及预制体共享黑板。" if saved else editor._status.text, not saved)
	if saved and not _pending_close.is_empty() and records.has(_pending_close) and not _record_dirty(records[_pending_close]):
		_close_record(_pending_close)
	elif not saved:
		_pending_close = ""
	if not previous_scene.is_empty() and previous_scene != scene_path and previous_scene in EditorInterface.get_open_scenes():
		EditorInterface.open_scene_from_path(previous_scene)
	var focus_win := _host_window_for_editor(editor)
	if is_instance_valid(focus_win) and focus_win.visible:
		focus_win.grab_focus()
	return true


func save_prefab_editor(editor: Control, destination: String = "", status_view: Control = null, manual: bool = true, force_hashes: Dictionary = {}) -> bool:
	if saving_prefab or editor.prefab_binding == null: return false
	editor.commit_pending_edits()
	var key := owner_tab_key(editor)
	var binding: RefCounted = editor.prefab_binding
	binding.refresh_source_location()
	var target: String = destination if not destination.is_empty() else binding.scene_path
	Log.info("EDITOR", "Workspace", "SAVE_PREFAB", "保存预制体文档", {"path": target, "manual": manual})
	if not _check_before_save(key, manual, force_hashes): return false
	sync_clean_prefab_context(editor, null, true)
	refresh_prefab_animation_context(editor)
	var errors: PackedStringArray = editor.validate_document()
	if not errors.is_empty(): return _save_error(editor, "FSM 校验失败，未保存：" + "\n".join(errors))
	if target.is_empty(): return _save_error(editor, "请先保存预制体场景。")
	var needs_scene := _needs_prefab_scene_save(editor, binding, target)
	if needs_scene and not binding.can_save(target):
		if manual and binding.requires_scene_switch:
			_offer_switch_and_save(editor, target, binding, status_view)
		return _save_error(editor, binding.last_error)
	var source: Resource = binding.live_source_profile()
	if source == null and binding.file_hash() != binding._file_baseline: source = binding.source_profile()
	binding.refresh_source_identity(source)
	var detached: bool = source != null and editor.entity_profile.fsm != null and store.is_dirty(editor.entity_profile.fsm) \
		and store.path_for(editor.entity_profile.fsm) != binding.source_file_for(source.fsm)
	if detached and not manual:
		return _save_error(editor, "场景已更换 FSM，暂停自动保存。请手动保存原文件或重载。")
	var dependencies := _collect_prefab_dependencies(editor)
	var result := _write_files(key, dependencies, manual, force_hashes)
	if not result.ok: return false
	if not needs_scene:
		var message: String = "已是最新状态：" + binding.scene_path.get_file()
		if not result.saved.is_empty(): message = "已保存：" + ", ".join(result.saved)
		if detached: message += "（场景引用已改变，保存的是原 FSM）"
		_mark_prefab_records_saved(editor, binding, message)
		return true
	saving_prefab = true
	var saved: bool = binding.save(editor.entity_profile, target, dependencies)
	saving_prefab = false
	if not saved:
		_refresh_all()
		return _save_error(editor, _partial_error(result.saved, binding.last_error))
	for owner in owners:
		if owner != editor and owner.prefab_binding != null and owner.prefab_binding.scene_path == binding.scene_path:
			owner.prefab_binding.note_scene_saved()
	_mark_prefab_records_saved(editor, binding, "已保存预制体：" + binding.scene_path)
	return true


func save_standalone_editor(editor: Control, path: String, manual: bool = true, force_hashes: Dictionary = {}) -> bool:
	editor.commit_pending_edits()
	var key := owner_tab_key(editor)
	Log.info("EDITOR", "Workspace", "SAVE_DOCUMENT", "保存独立文档", {"path": path, "manual": manual})
	if path.contains("::") or path.get_extension().to_lower() not in ["tres", "res"]:
		return _save_error(editor, "内嵌配置必须通过所属预制体场景保存。")
	if is_instance_valid(editor._blueprint_save) and editor._blueprint_save.visible:
		return _save_error(editor, "请先选择内嵌动作蓝图的保存位置。")
	if not _check_before_save(key, manual, force_hashes): return false
	var errors: PackedStringArray = editor.validate_document()
	if not errors.is_empty(): return _save_error(editor, "FSM 校验失败，未保存：" + "\n".join(errors))
	if not editor._require_action_blueprint_files(path, manual): return _save_error(editor, editor._status.text)
	var root: Resource = editor.document_root()
	var files := _external_files(records[key])
	for resource in editor._external_paths:
		if resource != root and Copy._references(root, resource, {}): files[resource] = editor._external_paths[resource]
	for resource in files:
		if resource != root and editor._same_file(path, files[resource]):
			return _save_error(editor, "FSM 文件路径与已引用资源冲突，请选择其他位置。")
	files[root] = path
	var result := _write_files(key, files, manual, force_hashes)
	if not result.ok: return false
	if editor.entity_profile != null: editor.profile_path = path
	else: editor.document_path = path
	editor._saved_signature = Signature.signature(root)
	editor.document_saved.emit(path)
	editor.report_save_status("已是最新状态：" + path if result.saved.is_empty() else "已保存：" + ", ".join(result.saved))
	return true


func open_entity(profile: Resource, path: String = "") -> Control:
	if path.is_empty(): path = profile.resource_path
	for key in records:
		if records[key].kind == "fsm" and _same_path(records[key].path, path, records[key].root, profile):
			dock_manager.focus_tab(key, true)
			records[key].owner._inspect(records[key].root, null, false)
			return records[key].owner
	var editor := _new_owner()
	editor._set_entity_document(profile, path)
	return _register_fsm_editor(editor)


func open_fsm(resource: Resource, path: String = "", profile: Resource = null) -> Control:
	if path.is_empty(): path = resource.resource_path
	if path.contains("::") and path.get_slice("::", 0).get_extension().to_lower() in ["tscn", "scn"]:
		return open_prefab_path(path.get_slice("::", 0))
	if profile != null: return open_entity(profile, profile.resource_path)
	if path.is_empty(): path = resource.resource_path
	var live := _live_fsm_context(resource, path)
	if live != null: return open_prefab(live)
	# A direct FSM view has no implicit ownership when several objects use it.
	for key in records:
		if records[key].kind == "fsm" and _same_path(records[key].path, path, records[key].root, resource):
			dock_manager.focus_tab(key, true)
			return records[key].owner
	var editor := _new_owner()
	editor._set_document(resource, path)
	return _register_fsm_editor(editor)


func _live_fsm_context(resource: Resource, path: String) -> Node:
	if not Engine.is_editor_hint(): return null
	var matches: Array[Node] = []
	_collect_live_fsm_contexts(EditorInterface.get_edited_scene_root(), resource, path, matches)
	for selected in EditorInterface.get_selection().get_selected_nodes():
		var candidate: Node = selected
		while candidate != null:
			if matches.has(candidate): return candidate
			candidate = candidate.get_parent()
	return matches[0] if matches.size() == 1 else null


func _collect_live_fsm_contexts(node: Node, resource: Resource, path: String, matches: Array[Node]) -> void:
	if node == null: return
	if node.has_method("get_entity_profile"):
		var profile: Resource = node.get_entity_profile()
		if profile != null and profile.fsm != null and (profile.fsm == resource \
			or (not path.is_empty() and _same_path(profile.fsm.resource_path, path, profile.fsm, resource))):
			matches.append(node)
	for child in node.get_children(): _collect_live_fsm_contexts(child, resource, path, matches)


func _register_fsm_editor(editor: Control) -> Control:
	_intern_owner(editor)
	var root: Resource = editor.document_root()
	var path: String = editor.document_file()
	var key := _key("fsm", path, root) + ("#" + String(editor.prefab_binding.node_path) if editor.prefab_binding != null else "")
	# Direct FSM opening may have resolved the same unique object context.
	if records.has(key):
		owners.erase(editor)
		editor.queue_free()
		var existing_owner: Control = records[key].owner
		if existing_owner.prefab_binding != null:
			if not sync_clean_prefab_context(existing_owner):
				refresh_prefab_animation_context(existing_owner)
		dock_manager.focus_tab(key, true)
		return existing_owner
	records[key] = {"kind": "fsm", "path": path, "root": root, "owner": editor, "view": editor,
		"baseline": store.file_signature(root), "saved_copy": Copy.clone(root).draft}
	_attach_owner(editor)
	_add_document(key)
	# Showing the previously hidden owner already refreshed its state graph.
	_refresh_all(editor)
	return editor


func _live_prefab_owner(node: Node, resource: Resource) -> Node:
	if not Engine.is_editor_hint() or node == null: return null
	if node.has_method("get_entity_profile"):
		var profile: Resource = node.get_entity_profile()
		if profile == resource or Copy._references(profile, resource, {}): return node
	for child in node.get_children():
		var found := _live_prefab_owner(child, resource)
		if found != null: return found
	return null


func open_graph(resource: Resource, path: String = "", preferred_owner: Control = null, context: String = "") -> Control:
	if preferred_owner == null and Engine.is_editor_hint():
		var live_owner := _live_prefab_owner(EditorInterface.get_edited_scene_root(), resource)
		if live_owner != null: preferred_owner = open_prefab(live_owner)
	if preferred_owner != null and preferred_owner.prefab_binding != null:
		for graph_resource in preferred_owner.entity_profile.blueprint_graphs():
			if graph_resource != null and graph_resource.graph_id == resource.graph_id:
				resource = graph_resource
				break
	var source_path: String = path if not path.is_empty() else resource.resource_path
	if source_path.contains("::") and source_path.get_slice("::", 0).get_extension().to_lower() in ["tscn", "scn"]:
		if preferred_owner == null: preferred_owner = open_prefab_path(source_path.get_slice("::", 0))
		if preferred_owner == null: return null
		for graph_resource in preferred_owner.entity_profile.blueprint_graphs():
			if graph_resource != null and graph_resource.graph_id == resource.graph_id:
				resource = graph_resource
				break
		path = ""
	if path.is_empty(): path = store.path_for(resource)
	if path.is_empty() and not resource.resource_path.contains("::"): path = resource.resource_path
	for key in records:
		if records[key].kind == "blueprint" and _same_path(records[key].path, path, records[key].root, resource):
			if preferred_owner != null and records[key].owner != preferred_owner:
				records[key].owner = preferred_owner
				records[key].view.configure(preferred_owner, records[key].root, records[key].path, false)
			dock_manager.focus_tab(key, true)
			records[key].owner._inspect(records[key].root, records[key].root, false)
			return records[key].view
	var editor := preferred_owner if preferred_owner != null else owner_for_resource(resource)
	var draft: Resource = resource
	var standalone := false
	if not path.is_empty() and store.resources.has(Store.file_key(path)):
		draft = store.resources[Store.file_key(path)]
		if editor == null: editor = owner_for_resource(draft)
	if editor == null:
		editor = _new_owner()
		editor._set_standalone_graph(resource, path)
		_intern_owner(editor)
		draft = editor._standalone_graph
		standalone = true
		_attach_owner(editor)
	else:
		standalone = editor._editing_standalone and not editor._standalone_owned
	var key := _key("blueprint", path, draft)
	var view := BlueprintView.new()
	view.configure(editor, draft, path, standalone)
	view.owner_fsm_requested.connect(show_fsm)
	view.reload_requested.connect(func() -> void: request_reload_view(view))
	view.runtime_actor_selected.connect(func(actor_key: String) -> void: runtime_actor_selected.emit(actor_key))
	view.entity_monitor_requested.connect(func(actor_key: String) -> void: entity_monitor_requested.emit(actor_key))
	records[key] = {"kind": "blueprint", "path": path, "root": draft, "owner": editor, "view": view,
		"baseline": store.file_signature(draft), "context": context,
		"saved_copy": Copy.clone(draft).draft if path.is_empty() else null}
	_add_document(key)
	if not _runtime_snapshots.is_empty():
		view.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
	# Mounting the tab already built this view in BlueprintView._ready().
	_refresh_all(view)
	editor._inspect(draft, draft, false)
	return view


func _add_document(key: String) -> void:
	_invalidate_scope_cache()
	var record: Dictionary = records[key]
	var icon_name := "AnimationTree" if record.kind == "fsm" else "VisualShader"
	var icon := _editor_icon(icon_name)
	var view: Control = record.view
	var config := {
		"tab_id": key,
		"layout_role": ROLE_DOCUMENT,
		"title": _clean_label(record),
		"dirty": _record_dirty(record),
		"tooltip": _tooltip(record),
		"icon": icon,
		"closable": true,
		"is_document": true,
		"content": view,
		"default_size": Vector2i(1100, 800),
		"min_size": Vector2i(480, 360),
		"target_window_id": DockManager.MAIN_WINDOW_ID,
		"target_role": ROLE_DOCUMENT,
		"activate": true,
		"show_window": true,
		"on_close_requested": _on_document_close_requested,
		"on_closed": _on_document_tab_closed,
		"on_activated": _on_document_tab_activated,
		"on_deactivated": _on_document_tab_deactivated,
		"on_before_reparent": func() -> void:
			if is_instance_valid(view) and view.has_method("prepare_for_reparent"):
				view.prepare_for_reparent(),
		"on_after_reparent": func() -> void:
			if is_instance_valid(view) and view.has_method("after_reparent"):
				view.after_reparent(),
		"on_shortcut": _on_document_shortcut.bind(key),
	}
	# On first document open (before any saved layout places "document"), split left of Blackboard.
	var main_win := dock_manager.get_main_window()
	var repaired := dock_manager.repair_document_placement(ROLE_DOCUMENT)
	if repaired and is_instance_valid(main_win) and main_win.dock_tree.find_group_by_role(ROLE_DOCUMENT) == null:
		if not dock_manager.has_tab(TAB_BLACKBOARD):
			open_blackboard_panel(false, false)
		if dock_manager.get_window_for_tab(TAB_BLACKBOARD) != main_win:
			dock_manager.dock_tab(TAB_BLACKBOARD, DockManager.MAIN_WINDOW_ID)
	if is_instance_valid(main_win) and main_win.dock_tree.find_group_by_role(ROLE_DOCUMENT) == null and not dock_manager.has_saved_docked_placement(ROLE_DOCUMENT):
		if main_win.dock_tree.find_group_by_role(ROLE_BLACKBOARD) != null:
			config["target_role"] = ROLE_BLACKBOARD
			config["split_zone"] = DockTree.Zone.LEFT
			config["split_ratio"] = 0.73
	dock_manager.register_or_open_tab(config)
	_sync_titlebar_actions()


func _new_owner() -> Control:
	var editor := FsmEditor.new()
	editor.undo_manager = undo_manager
	editor.document_host = self
	editor.hide()
	add_child(editor)
	owners.append(editor)
	return editor


func _attach_owner(editor: Control) -> void:
	editor.document_host = self
	editor.history_provider = history_for.bind(editor)
	editor.dirty_provider = editor_is_dirty.bind(editor)
	editor.document_changed.connect(_editor_changed.bind(editor))
	editor.document_saved.connect(_editor_saved.bind(editor))
	editor.document_edit_committed.connect(_history_committed.bind(editor))
	editor.graph_open_requested.connect(func(graph: Resource, context: String) -> void:
		open_graph(graph, store.path_for(graph), editor, context))
	editor.role_graph_open_requested.connect(_open_role.bind(editor))
	editor.runtime_actor_selected.connect(func(actor_key: String) -> void: runtime_actor_selected.emit(actor_key))
	editor.entity_monitor_requested.connect(func(actor_key: String) -> void: entity_monitor_requested.emit(actor_key))
	if not _runtime_snapshots.is_empty():
		editor.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)


func _open_role(editor: Control) -> void:
	if editor.object_blueprint() == null:
		editor._new_object_blueprint()
		return
	open_graph(editor.object_blueprint(), store.path_for(editor.object_blueprint()), editor, "对象蓝图")


func _intern_owner(editor: Control) -> void:
	if editor._editing_standalone and not editor._standalone_owned:
		var graph_adopted := store.adopt(editor._standalone_graph, editor._standalone_path, editor._standalone_external)
		editor._standalone_graph = graph_adopted.root
		editor._standalone_external = graph_adopted.external
	if editor.entity_profile != null:
		var adopted := store.adopt(editor.entity_profile, "" if editor.prefab_binding != null else editor.profile_path, editor._external_paths,
			editor.prefab_binding.live_source_profile() if editor.prefab_binding != null else null)
		editor.entity_profile = adopted.root
		editor._external_paths = adopted.external
		if editor.entity_profile.fsm != null:
			editor.definition = editor.entity_profile.fsm
		elif not store.path_for(editor.definition).is_empty():
			_rebind_selection(editor)
		if editor.prefab_binding != null and not store.embedded_baselines.has(editor.entity_profile):
			store.remember_embedded(editor.entity_profile, editor.prefab_binding.source_profile())
	elif not editor._editing_standalone:
		var adopted := store.adopt(editor.definition, editor.document_path, editor._external_paths)
		editor.definition = adopted.root
		editor._external_paths = adopted.external
	for resource in store.paths: _transfer_memory_history(resource, store.paths[resource])
	_invalidate_scope_cache()


func owner_for_resource(resource: Resource) -> Control:
	if resource == null: return null
	if is_instance_valid(inspection_owner) and inspection_owner._owns_resource(resource): return inspection_owner
	for editor in owners:
		if is_instance_valid(editor) and editor._owns_resource(resource): return editor
	return null


func is_open_resource(resource: Resource) -> bool:
	if resource == null: return false
	var id := resource.get_instance_id()
	if _open_resource_cache.has(id):
		return _open_resource_cache[id]
	var open := false
	for record in records.values():
		if _record_uses(record, resource):
			open = true
			break
	_open_resource_cache[id] = open
	return open


func _record_uses(record: Dictionary, resource: Resource) -> bool:
	if record.root == resource or Copy._references(record.root, resource, {}): return true
	if record.kind == "blueprint" and is_instance_valid(record.view.blackboard_panel):
		if record.owner.entity_profile != null and record.owner.entity_profile == resource: return true
		var schema: Resource = record.view.blackboard_panel.schema
		if schema == resource or Copy._references(schema, resource, {}): return true
	return false


func note_inspection(editor: Control, resource: Resource, context: Resource = null) -> void:
	inspection_owner = editor
	if context == null: context = editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()
	_inspection_contexts[resource] = context


func inspect_resource(editor: Control, resource: Resource, context: Resource = null, reveal: bool = true) -> void:
	# Initial document setup happens before registration. The selected tab
	# only opens its top-left config drawer when reveal is explicitly true.
	var key := _property_record_key(editor, resource, context)
	if key.is_empty(): return
	context = records[key].root
	if not reveal and current_document_key() != key: return
	if current_document_key() != key:
		_sidebar_switching = true
		dock_manager.focus_tab(key, false)
		_sidebar_switching = false
	_bind_blackboard(records[key])
	note_inspection(editor, resource, context)
	_last_properties[key] = {"resource": resource, "context": context}
	_ensure_property_panel()
	# Never leave another document's drawer displaying a newly rebound panel.
	if is_instance_valid(_property_drawer) and (property_panel.owner_editor != editor or property_panel.inspection_context != context):
		if is_instance_valid(property_panel.owner_editor): property_panel.owner_editor.commit_pending_edits()
		_park_property_panel(true)
	property_panel.set_drawer_mode(true)
	_inspection_depth += 1
	property_panel.inspect_resource(editor, resource, context, false)
	_inspection_depth -= 1
	if not reveal:
		return
	var target_drawer := _resolve_config_drawer(key, editor, resource)
	if not is_instance_valid(target_drawer):
		return
	if is_instance_valid(_property_drawer) and _property_drawer != target_drawer:
		_park_property_panel(true)
	if not target_drawer.content_detached.is_connected(_on_drawer_content_detached):
		target_drawer.content_detached.connect(_on_drawer_content_detached)
	_property_drawer = target_drawer
	if property_panel.has_method("prepare_for_reparent"):
		property_panel.prepare_for_reparent()
	target_drawer.open_content(
		property_panel.drawer_title(),
		property_panel.drawer_subtitle(),
		property_panel,
		property_panel.drawer_accent_color(),
		true
	)
	if property_panel.has_method("after_reparent"):
		property_panel.after_reparent()


func _resolve_config_drawer(key: String, editor: Control, resource: Resource) -> Control:
	var record: Dictionary = records.get(key, {})
	if record.get("kind", "") == "blueprint":
		var view: Control = record.get("view")
		if is_instance_valid(view) and view.has_method("get_config_drawer"):
			return view.get_config_drawer()
	if is_instance_valid(editor) and editor.has_method("get_config_drawer"):
		return editor.get_config_drawer(resource)
	return null


func _park_property_panel(close_host_drawer: bool = false) -> void:
	var host := _property_drawer
	_property_drawer = null
	if is_instance_valid(host) and is_instance_valid(property_panel) and host.get_content() == property_panel:
		if close_host_drawer:
			host.close_drawer(false)
		else:
			host.detach_content()
	if is_instance_valid(property_panel):
		if property_panel.has_method("prepare_for_reparent"):
			property_panel.prepare_for_reparent()
		_park_tool_control(property_panel)


func _on_drawer_content_detached(content: Control) -> void:
	if content != property_panel or not is_instance_valid(property_panel):
		return
	_property_drawer = null
	if property_panel.has_method("prepare_for_reparent"):
		property_panel.prepare_for_reparent()
	_park_tool_control(property_panel)


func _on_property_header_changed(title: String, subtitle: String, accent: Color) -> void:
	if is_instance_valid(_property_drawer) and is_instance_valid(property_panel) and _property_drawer.get_content() == property_panel:
		_property_drawer.set_header(title, subtitle, accent)


func _ensure_property_panel() -> void:
	if is_instance_valid(property_panel): return
	property_panel = PropertyPanel.new()
	property_panel.set_drawer_mode(true)
	property_panel.custom_minimum_size.x = 280
	property_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	property_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	property_panel.inspection_requested.connect(_property_inspection_requested)
	property_panel.save_requested.connect(_property_save_requested)
	property_panel.undo_requested.connect(_property_undo_requested)
	property_panel.header_changed.connect(_on_property_header_changed)
	property_panel.hide()
	if is_instance_valid(_tool_parking):
		_tool_parking.add_child(property_panel)

	blackboard_host = MarginContainer.new()
	blackboard_host.name = "BlackboardHost"
	blackboard_host.custom_minimum_size.x = 300
	blackboard_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	blackboard_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for side in ["left", "top", "right", "bottom"]:
		blackboard_host.add_theme_constant_override("margin_" + side, 10)
	_blackboard_placeholder = Label.new()
	_blackboard_placeholder.text = "打开对象或 FSM 后，在这里编辑共享黑板。"
	_blackboard_placeholder.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_blackboard_placeholder.theme_type_variation = "TimelineMutedLabel"
	blackboard_host.add_child(_blackboard_placeholder)
	if is_instance_valid(_tool_parking):
		_tool_parking.add_child(blackboard_host)


func _mount_initial_sidebar_panels() -> void:
	if not is_instance_valid(dock_manager): return
	open_blackboard_panel(false, false)


func open_blackboard_panel(show_win: bool = true, activate_tab: bool = true) -> void:
	_ensure_property_panel()
	if not is_instance_valid(dock_manager): return
	if dock_manager.has_tab(TAB_BLACKBOARD):
		if activate_tab:
			dock_manager.focus_tab(TAB_BLACKBOARD, show_win)
		elif show_win:
			var w := dock_manager.get_window_for_tab(TAB_BLACKBOARD)
			if is_instance_valid(w): w.show_window(true)
		_sync_sidebar_blackboard()
		return
	var config := {
		"tab_id": TAB_BLACKBOARD,
		"layout_role": ROLE_BLACKBOARD,
		"title": "黑板",
		"tooltip": "编辑当前对象配置的共享黑板字段并查看运行值。",
		"icon": _editor_icon("Object"),
		"closable": true,
		"is_document": false,
		"content": blackboard_host,
		"default_size": Vector2i(380, 680),
		"min_size": Vector2i(300, 300),
		"target_window_id": DockManager.MAIN_WINDOW_ID,
		"activate": activate_tab,
		"show_window": show_win,
		"on_before_reparent": func() -> void:
			if is_instance_valid(active_blackboard) and active_blackboard.has_method("prepare_for_reparent"):
				active_blackboard.prepare_for_reparent(),
		"on_after_reparent": func() -> void:
			if is_instance_valid(active_blackboard) and active_blackboard.has_method("after_reparent"):
				active_blackboard.after_reparent(),
		"on_closed": func() -> void:
			_park_tool_control(blackboard_host),
	}
	var main_win := dock_manager.get_main_window()
	if is_instance_valid(main_win) and not dock_manager.has_saved_docked_placement(ROLE_BLACKBOARD):
		if main_win.dock_tree.find_group_by_role(ROLE_DOCUMENT) != null:
			config["target_role"] = ROLE_DOCUMENT
			config["split_zone"] = DockTree.Zone.RIGHT
			config["split_ratio"] = 0.73
	dock_manager.register_or_open_tab(config)
	_sync_sidebar_blackboard()


func _park_tool_control(control: Control) -> void:
	if not is_instance_valid(control): return
	control.hide()
	if is_instance_valid(_tool_parking) and control.get_parent() != _tool_parking:
		if control.get_parent() != null:
			control.reparent(_tool_parking, false)
		else:
			_tool_parking.add_child(control)


func _apply_default_layout() -> void:
	if not is_instance_valid(dock_manager): return
	var main := dock_manager.get_main_window()
	if not is_instance_valid(main): return
	var main_id := main.window_id

	# Re-ensure Blackboard exists (in case the user closed it).
	if not dock_manager.has_tab(TAB_BLACKBOARD):
		open_blackboard_panel(false, false)

	var doc_tabs: Array[String] = []
	var floating_tabs: Array[String] = []
	for tid in dock_manager.get_all_tab_ids():
		if tid == TAB_BLACKBOARD:
			continue
		var tab := dock_manager.get_tab(tid)
		if tab == null: continue
		if tab.is_document:
			doc_tabs.append(tid)
		else:
			floating_tabs.append(tid)

	# 1. Undock all sub-editor & tool tabs to their own standalone windows.
	for tid in floating_tabs:
		dock_manager.undock_tab_to_window(tid)

	# 2. Collapse all documents + Blackboard into a single group in main window.
	var ordered_main: Array[String] = []
	ordered_main.append_array(doc_tabs)
	ordered_main.append(TAB_BLACKBOARD)

	var base_gid := ""
	for tid in ordered_main:
		if base_gid.is_empty():
			var groups := main.dock_tree.get_all_groups()
			if not groups.is_empty():
				base_gid = groups[0].node_id
		if base_gid.is_empty():
			dock_manager.dock_tab(tid, main_id, "", DockTree.Zone.CENTER)
			var groups := main.dock_tree.get_all_groups()
			if not groups.is_empty():
				base_gid = groups[0].node_id
		else:
			var existing_grp := main.dock_tree.find_tab_group(tid)
			if existing_grp == null or existing_grp.node_id != base_gid or dock_manager.get_window_for_tab(tid) != main:
				dock_manager.dock_tab(tid, main_id, base_gid, DockTree.Zone.CENTER)

	# 3. Split right for Blackboard (~73% docs / ~27% sidebar) when documents exist.
	if not doc_tabs.is_empty():
		var doc_grp := main.dock_tree.find_tab_group(doc_tabs[0])
		var doc_gid := doc_grp.node_id if doc_grp != null else ""
		dock_manager.dock_tab(TAB_BLACKBOARD, main_id, doc_gid, DockTree.Zone.RIGHT, -1, 0.73)
		var bb_grp := main.dock_tree.find_tab_group(TAB_BLACKBOARD)
		if bb_grp != null:
			bb_grp.roles.clear()
			bb_grp.add_role(ROLE_BLACKBOARD)
			main.activate_tab_visual(bb_grp.node_id, TAB_BLACKBOARD)
		doc_grp = main.dock_tree.find_tab_group(doc_tabs[0])
		if doc_grp != null:
			doc_grp.roles.clear()
			doc_grp.add_role(ROLE_DOCUMENT)
			var active_doc := current_document_key()
			var focus_doc := active_doc if doc_tabs.has(active_doc) else doc_tabs[0]
			dock_manager.focus_tab(focus_doc, true)
	else:
		var bb_grp := main.dock_tree.find_tab_group(TAB_BLACKBOARD)
		if bb_grp != null:
			bb_grp.roles.clear()
			bb_grp.add_role(ROLE_BLACKBOARD)
			main.activate_tab_visual(bb_grp.node_id, TAB_BLACKBOARD)

	if main.visible:
		main.show_window(true)
	_sync_sidebar_blackboard()
	_sync_titlebar_actions()


func _park_active_blackboard() -> void:
	if is_instance_valid(active_blackboard):
		if active_blackboard.has_method("prepare_for_reparent"):
			active_blackboard.prepare_for_reparent()
		active_blackboard.hide()
		var home: Control = _active_blackboard_home.get_ref() if _active_blackboard_home != null else null
		if is_instance_valid(home):
			if active_blackboard.get_parent() != home:
				active_blackboard.reparent(home, false)
			active_blackboard.owner = null
			if active_blackboard.has_method("after_reparent"):
				active_blackboard.after_reparent()
		else:
			active_blackboard.queue_free()
	active_blackboard = null
	_active_blackboard_home = null
	if is_instance_valid(_blackboard_placeholder): _blackboard_placeholder.show()


func _bind_blackboard(record: Dictionary) -> void:
	_ensure_property_panel()
	var view: Control = record.owner if record.kind == "fsm" else record.view
	var panel: Control = view.blackboard_panel
	if panel == active_blackboard and is_instance_valid(panel): return
	_park_active_blackboard()
	if not is_instance_valid(panel) or not is_instance_valid(view.blackboard_home) or not is_instance_valid(blackboard_host): return
	active_blackboard = panel
	_active_blackboard_home = weakref(view.blackboard_home)
	if panel.has_method("prepare_for_reparent"):
		panel.prepare_for_reparent()
	if panel.get_parent() != blackboard_host:
		if panel.get_parent() != null:
			panel.reparent(blackboard_host, false)
		else:
			blackboard_host.add_child(panel)
	panel.owner = null
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.show()
	if panel.has_method("after_reparent"):
		panel.after_reparent()
	if is_instance_valid(_blackboard_placeholder): _blackboard_placeholder.hide()


func _sync_sidebar_blackboard() -> void:
	var key: String = current_document_key()
	if records.has(key): _bind_blackboard(records[key])
	else: _park_active_blackboard()


func _host_window_for_editor(editor: Control) -> Window:
	if is_instance_valid(dock_manager):
		var active_key := current_document_key()
		var active_id := dock_manager.get_active_tab_id()
		if records.has(active_key) and records[active_key].owner == editor and _document_for_tab(active_id) == active_key:
			return dock_manager.get_window_for_tab(active_id)
		if not active_key.is_empty() and records.has(active_key) and records[active_key].owner == editor:
			var w := dock_manager.get_window_for_tab(active_key)
			if is_instance_valid(w): return w
		for key in records:
			if records[key].owner == editor:
				var w := dock_manager.get_window_for_tab(String(key))
				if is_instance_valid(w): return w
	return document_window


func _on_active_document_changed(key: String) -> void:
	_sync_titlebar_actions()
	if key.is_empty() or not records.has(key):
		_park_active_blackboard()
		_refresh_property_panel()
		return
	_selected(key)


func _on_active_tab_changed(tab_id: String) -> void:
	_sync_titlebar_actions()
	var key := _document_for_tab(tab_id)
	if records.has(key):
		inspection_owner = records[key].owner
		_bind_blackboard(records[key])
		if is_instance_valid(_property_drawer) and property_panel.inspection_context != records[key].root:
			if is_instance_valid(property_panel.owner_editor): property_panel.owner_editor.commit_pending_edits()
			_park_property_panel(true)


func _on_document_tab_activated(key: String) -> void:
	if records.has(key) and current_document_key() == key:
		_sync_titlebar_actions()


func _on_document_tab_deactivated(key: String) -> void:
	if not records.has(key): return
	var record: Dictionary = records[key]
	if is_instance_valid(record.owner): record.owner.commit_pending_edits()
	if record.kind == "fsm" and is_instance_valid(record.owner):
		if is_instance_valid(record.owner.preview):
			record.owner.preview.release_camera()
		if is_instance_valid(_property_drawer) and _property_drawer == record.owner.config_drawer:
			_park_property_panel(true)
		elif record.owner.has_method("close_config_drawer"):
			record.owner.close_config_drawer(false)
	elif record.kind == "blueprint" and is_instance_valid(record.view):
		var bp_drawer: Control = record.view.get_config_drawer() if record.view.has_method("get_config_drawer") else null
		if is_instance_valid(_property_drawer) and _property_drawer == bp_drawer:
			_park_property_panel(true)
		elif record.view.has_method("close_config_drawer"):
			record.view.close_config_drawer()


func _on_document_close_requested(key: String) -> bool:
	if not records.has(key): return true
	records[key].owner.commit_pending_edits()
	if not _record_dirty(records[key]):
		return true
	request_close(key)
	return false


func _on_document_tab_closed(key: String) -> void:
	_finalize_close_record(key)


func _on_document_shortcut(event: InputEventKey, key: String) -> bool:
	if not records.has(key): return false
	var code := event.keycode
	if code == KEY_S:
		if event.shift_pressed:
			save_all()
		else:
			# A titlebar click can focus the main window while the active
			# sub-editor still belongs to a floating window.
			var active_id := dock_manager.get_active_tab_id()
			var host := _document_for_tab(active_id)
			save_record(host if not records.has(active_id) and records.has(host) else key)
		return true
	if code in [KEY_Z, KEY_Y]:
		undo_record(key, code == KEY_Y or event.shift_pressed)
		return true
	if code == KEY_W and not event.shift_pressed:
		dock_manager.close_tab(key, false)
		return true
	if code == KEY_K and event.shift_pressed:
		var record: Dictionary = records[key]
		if record.kind == "fsm" and is_instance_valid(record.owner):
			record.owner.validate_document()
			return true
		if record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("handle_shortcut"):
			return record.view.handle_shortcut(event)
	return false


func _handle_workspace_shortcut(event: InputEventKey, active_tab_id: String = "") -> bool:
	var key := _document_for_tab(active_tab_id)
	if not records.has(key): key = current_document_key()
	var code := event.keycode
	if code == KEY_S:
		if event.shift_pressed:
			save_all()
			return true
		if not key.is_empty():
			save_record(key)
			return true
	if code in [KEY_Z, KEY_Y]:
		if not key.is_empty():
			undo_record(key, code == KEY_Y or event.shift_pressed)
			return true
	if code == KEY_K and event.shift_pressed and not key.is_empty() and records.has(key):
		var record: Dictionary = records[key]
		if record.kind == "fsm" and is_instance_valid(record.owner):
			record.owner.validate_document()
			return true
		if record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("handle_shortcut"):
			return record.view.handle_shortcut(event)
	return false


# --- Per-FSM Sub-Editor Dock Hosting API ---

func owner_tab_key(editor: Control) -> String:
	for key in records:
		if records[key].kind == "fsm" and records[key].owner == editor:
			return String(key)
	for key in records:
		if records[key].owner == editor:
			return String(key)
	return "mem:%d" % editor.get_instance_id()


func open_sub_editor_tab(editor: Control, kind: String, content: Control, tab_title: String, layout_role: String, default_size: Vector2i, p_min_size: Vector2i, callbacks: Dictionary = {}) -> String:
	if not is_instance_valid(dock_manager) or not is_instance_valid(content):
		return ""
	var owner_key := owner_tab_key(editor)
	var tab_id := "fsm_%s:%s" % [kind, owner_key]
	var icon_name := "Animation" if kind == "action" else "AnimationNodeBlendSpace2D" if kind == "blend" else "Script"
	var config := {
		"tab_id": tab_id,
		"layout_role": layout_role,
		"metadata": {"owner_key": owner_key},
		"title": tab_title,
		"dirty": editor_is_dirty(editor) if is_instance_valid(editor) else false,
		"tooltip": String(callbacks.get("tooltip", tab_title)),
		"icon": _editor_icon(icon_name),
		"closable": true,
		"is_document": false,
		"content": content,
		"default_size": default_size,
		"min_size": p_min_size,
		"activate": true,
		"show_window": true,
	}
	for cb_key in ["on_activated", "on_deactivated", "on_before_reparent", "on_after_reparent", "on_shortcut", "on_closed", "on_close_requested"]:
		if callbacks.has(cb_key) and callbacks[cb_key] is Callable:
			config[cb_key] = callbacks[cb_key]
	dock_manager.open_tab_in_role_or_standalone(config)
	return tab_id


func update_sub_editor_tab(tab_id: String, tab_title: String, p_dirty: bool, tooltip: String = "") -> void:
	if not is_instance_valid(dock_manager) or tab_id.is_empty() or not dock_manager.has_tab(tab_id):
		return
	dock_manager.set_tab_title(tab_id, tab_title)
	dock_manager.set_tab_dirty(tab_id, p_dirty)
	if not tooltip.is_empty():
		dock_manager.set_tab_tooltip(tab_id, tooltip)


func close_sub_editor_tab(tab_id: String, force: bool = true) -> void:
	if not is_instance_valid(dock_manager) or tab_id.is_empty() or not dock_manager.has_tab(tab_id):
		return
	if force:
		dock_manager.close_tab(tab_id, true)
	else:
		dock_manager.close_tab(tab_id, false)


func get_sub_editor_window(tab_id: String) -> Window:
	if not is_instance_valid(dock_manager) or tab_id.is_empty():
		return null
	return dock_manager.get_window_for_tab(tab_id)


func is_sub_editor_open(tab_id: String) -> bool:
	return is_instance_valid(dock_manager) and not tab_id.is_empty() and dock_manager.has_tab(tab_id)


# --- Global Dockable Tool Panels (Entity Monitor & Input Map) ---

func open_entity_monitor(preferred_actor_key: String = "") -> Control:
	if not is_instance_valid(dock_manager): return null
	if not is_instance_valid(entity_monitor_panel):
		entity_monitor_panel = EntityMonitor.create_panel(false)
		entity_monitor_panel.actor_selected.connect(func(actor_key: String) -> void:
			runtime_actor_selected.emit(actor_key))
		entity_monitor_panel.open_fsm_requested.connect(open_runtime_actor_fsm)
		entity_monitor_panel.open_blueprint_requested.connect(open_runtime_actor_blueprint)
		_park_tool_control(entity_monitor_panel)
	if not _runtime_snapshots.is_empty():
		var target_key := preferred_actor_key if not preferred_actor_key.is_empty() else _selected_runtime_actor
		entity_monitor_panel.set_runtime_snapshots(_runtime_snapshots, target_key)
	elif not preferred_actor_key.is_empty():
		entity_monitor_panel.select_actor(preferred_actor_key, false)
	dock_manager.open_tab_in_role_or_standalone({
		"tab_id": TAB_ENTITY_MONITOR,
		"layout_role": ROLE_ENTITY_MONITOR,
		"title": "实体运行监控",
		"tooltip": "查看选中运行实体的属性、共享黑板、蓝图变量、Tag、系统状态、Buff 与 FSM 历史。",
		"icon": _editor_icon("Debug"),
		"closable": true,
		"is_document": false,
		"content": entity_monitor_panel,
		"default_size": Vector2i(620, 760),
		"min_size": Vector2i(460, 500),
		"on_before_reparent": func() -> void:
			if is_instance_valid(entity_monitor_panel): entity_monitor_panel.prepare_for_reparent(),
		"on_after_reparent": func() -> void:
			if is_instance_valid(entity_monitor_panel): entity_monitor_panel.after_reparent(),
		"on_shortcut": func(event: InputEventKey) -> bool:
			return is_instance_valid(entity_monitor_panel) and entity_monitor_panel.handle_shortcut(event),
		"on_closed": func() -> void:
			_park_tool_control(entity_monitor_panel),
	})
	entity_monitor_panel.refresh_now()
	return entity_monitor_panel


func get_entity_monitor_window() -> Window:
	if not is_instance_valid(dock_manager): return null
	return dock_manager.get_window_for_tab(TAB_ENTITY_MONITOR)


func open_input_map_editor() -> Control:
	if not is_instance_valid(dock_manager): return null
	if not is_instance_valid(input_map_panel):
		input_map_panel = InputMapEditor.create_panel()
		input_map_panel.external_shortcut_routing = true
		input_map_panel.input_map_changed.connect(func() -> void: input_map_changed.emit())
		_park_tool_control(input_map_panel)
	input_map_panel.reload_from_disk(false)
	dock_manager.open_tab_in_role_or_standalone({
		"tab_id": TAB_INPUT_MAP,
		"layout_role": ROLE_INPUT_MAP,
		"title": "按键映射表",
		"tooltip": "配置项目默认逻辑按键映射（自动保存至 res://data/projectx_input_map.json）。",
		"icon": _editor_icon("InputEventKey"),
		"closable": true,
		"is_document": false,
		"content": input_map_panel,
		"default_size": Vector2i(660, 480),
		"min_size": Vector2i(580, 420),
		"on_before_reparent": func() -> void:
			if is_instance_valid(input_map_panel): input_map_panel.prepare_for_reparent(),
		"on_after_reparent": func() -> void:
			if is_instance_valid(input_map_panel): input_map_panel.after_reparent(),
		"on_shortcut": func(event: InputEventKey) -> bool:
			return is_instance_valid(input_map_panel) and input_map_panel.handle_shortcut(event),
		"on_closed": func() -> void:
			_park_tool_control(input_map_panel),
	})
	return input_map_panel


func get_input_map_window() -> Window:
	if not is_instance_valid(dock_manager): return null
	return dock_manager.get_window_for_tab(TAB_INPUT_MAP)


func open_animation_blend_editor(context: Dictionary = {}) -> Control:
	if not is_instance_valid(dock_manager): return null
	if not is_instance_valid(animation_blend_panel):
		animation_blend_panel = AnimationBlendEditor.create_panel()
		animation_blend_panel.external_shortcut_routing = true
		animation_blend_panel.dirty_changed.connect(func(dirty: bool) -> void:
			if is_instance_valid(dock_manager) and dock_manager.has_tab(TAB_ANIMATION_BLEND):
				dock_manager.set_tab_dirty(TAB_ANIMATION_BLEND, dirty))
		animation_blend_panel.config_modified.connect(_on_animation_blend_modified)
		animation_blend_panel.config_saved.connect(_on_animation_blend_saved)
		_park_tool_control(animation_blend_panel)
	dock_manager.open_tab_in_role_or_standalone({
		"tab_id": TAB_ANIMATION_BLEND,
		"layout_role": ROLE_ANIMATION_BLEND,
		"title": "动画融合配置",
		"tooltip": "集中配置项目全局与各角色动画对动画（From → To）的过渡融合时长与曲线，并支持 3D 实时预览。",
		"icon": _editor_icon("AnimationNodeBlend2"),
		"closable": true,
		"is_document": false,
		"content": animation_blend_panel,
		"default_size": Vector2i(1120, 680),
		"min_size": Vector2i(820, 520),
		"on_before_reparent": func() -> void:
			if is_instance_valid(animation_blend_panel): animation_blend_panel.prepare_for_reparent(),
		"on_after_reparent": func() -> void:
			if is_instance_valid(animation_blend_panel): animation_blend_panel.after_reparent(),
		"on_shortcut": func(event: InputEventKey) -> bool:
			return is_instance_valid(animation_blend_panel) and animation_blend_panel.handle_shortcut(event),
		"on_closed": func() -> void:
			if is_instance_valid(animation_blend_panel): animation_blend_panel.suspend_preview(false)
			_park_tool_control(animation_blend_panel),
	})
	var resolved_ctx := context.duplicate()
	if resolved_ctx.is_empty():
		var active := active_editor()
		if is_instance_valid(active):
			var profile: Resource = active.animation_profile() if active.has_method("animation_profile") else null
			var vp: Resource = profile.get("visual_profile") as Resource if profile != null else null
			if vp != null:
				resolved_ctx["visual_profile"] = vp
			if active.get("definition") is Definition:
				resolved_ctx["fsm"] = active.get("definition")
	if String(resolved_ctx.get("config_path", "")).is_empty():
		var ctx_vp: Resource = resolved_ctx.get("visual_profile", null) as Resource
		if ctx_vp != null:
			var ctx_cfg: Resource = ctx_vp.get("animation_blend_config") as Resource
			if ctx_cfg != null:
				var resolved_path := store.path_for(ctx_cfg)
				if resolved_path.is_empty():
					resolved_path = ctx_cfg.resource_path
				if not resolved_path.is_empty():
					resolved_ctx["config_path"] = resolved_path
	if not resolved_ctx.is_empty():
		animation_blend_panel.focus_context(
			resolved_ctx.get("visual_profile", null),
			resolved_ctx.get("fsm", null),
			StringName(resolved_ctx.get("from_key", &"")),
			StringName(resolved_ctx.get("to_key", &"")),
			String(resolved_ctx.get("config_path", ""))
		)
	else:
		animation_blend_panel.refresh_targets(false)
	return animation_blend_panel


func get_animation_blend_window() -> Window:
	if not is_instance_valid(dock_manager): return null
	return dock_manager.get_window_for_tab(TAB_ANIMATION_BLEND)


func _on_animation_blend_modified(config_path: String, is_global: bool, config: Resource) -> void:
	if not _has_live_session() or config == null:
		return
	_pending_live_blend = {
		"config_path": config_path,
		"is_global": is_global,
		"config": config,
		"is_draft": true,
	}
	_arm_live_push_timer()


func _on_animation_blend_saved(config_path: String, saved_config: Resource) -> void:
	if _has_live_session() and saved_config != null:
		var is_global := is_instance_valid(animation_blend_panel) and bool(animation_blend_panel.get("_is_global_mode"))
		_push_blend_live_draft(config_path, is_global, saved_config, false)
	if store.resource_for(config_path) != null:
		sync_external(config_path)
	for editor in owners:
		if is_instance_valid(editor) and editor.definition != null:
			editor.definition.emit_changed()


func _property_record_key(editor: Control, resource: Resource, context: Resource = null) -> String:
	if not is_instance_valid(editor) or resource == null: return ""
	if _scope_cache_revision != _scope_revision:
		_scope_cache_revision = _scope_revision
		_scope_cache.clear()
	var eid := editor.get_instance_id()
	var cid := context.get_instance_id() if context != null else 0
	var rid := resource.get_instance_id()
	var by_editor: Dictionary = _scope_cache.get(eid, {})
	var by_context: Dictionary = by_editor.get(cid, {})
	if by_context.has(rid):
		var cached_key: String = by_context[rid]
		if cached_key.is_empty() or records.has(cached_key):
			return cached_key
	var resolved := _resolve_property_record_key(editor, resource, context)
	if not _scope_cache.has(eid):
		_scope_cache[eid] = {}
	if not _scope_cache[eid].has(cid):
		_scope_cache[eid][cid] = {}
	_scope_cache[eid][cid][rid] = resolved
	return resolved


func _resolve_property_record_key(editor: Control, resource: Resource, context: Resource = null) -> String:
	for key in records:
		var record: Dictionary = records[key]
		if record.owner == editor and record.root == context and _record_uses(record, resource): return key
	if context != null: return ""
	for key in records:
		var record: Dictionary = records[key]
		if record.owner == editor and record.kind == "fsm" and _record_uses(record, resource): return key
	for key in records:
		var record: Dictionary = records[key]
		if record.owner == editor and _record_uses(record, resource): return key
	return ""


func _property_scope(resource: Resource, editor: Control) -> bool:
	return not _property_record_key(editor, resource).is_empty()


func _property_edit(resource: Resource, changes: Dictionary, title: String, editor: Control, context: Resource) -> void:
	if _property_record_key(editor, resource, context).is_empty(): return
	note_inspection(editor, resource, context)
	editor.edit_node_configuration(resource, prepare_changes(editor, changes), title, context)


func _property_inspection_requested(editor: Control, resource: Resource, context: Resource = null) -> void:
	if not _property_scope(resource, editor):
		resource = _prepare_value(editor, resource)
	if _property_scope(resource, editor): inspect_resource(editor, resource, context)


func _property_save_requested(editor: Control) -> void:
	if not is_instance_valid(property_panel): return
	var key := _property_record_key(editor, property_panel.get_edited_resource(), property_panel.inspection_context)
	if not key.is_empty():
		save_record(key)


func _property_undo_requested(editor: Control, redo: bool) -> void:
	if not is_instance_valid(property_panel): return
	var key := _property_record_key(editor, property_panel.get_edited_resource(), property_panel.inspection_context)
	if key.is_empty(): return
	undo_record(key, redo)
	_refresh_property_panel()
	var resource: Resource = property_panel.get_edited_resource()
	if resource != null: resource.notify_property_list_changed()


func inspector_context_for(object: Object) -> Dictionary:
	if not object is Resource or not is_instance_valid(property_panel) or not property_panel.owns_inspection(object): return {}
	var editor: Control = property_panel.owner_editor
	if not _property_scope(object, editor): return {}
	var context: Resource = property_panel.inspection_context
	var cache_key: Array = [_scope_revision, editor.get_instance_id(), context.get_instance_id() if context != null else 0]
	if cache_key == _inspector_ctx_key and not _inspector_ctx_cache.is_empty():
		return _inspector_ctx_cache
	var inspect_nested := func(resource: Resource) -> void:
		_property_inspection_requested(editor, resource, context)
	var focus_route := func(edge_ids: Array[StringName], target_state_id: StringName) -> void:
		if is_instance_valid(editor) and editor.has_method("highlight_transition_target"):
			editor.call("highlight_transition_target", edge_ids, target_state_id)
	_inspector_ctx_key = cache_key
	_inspector_ctx_cache = {"document_provider": func() -> Resource: return editor.definition,
		"document_edit": _property_edit.bind(editor, context),
		"entity_profile_provider": editor.animation_profile,
		"document_scope": _property_scope.bind(editor),
		"inspected_object_provider": property_panel.get_edited_resource,
		"resource_inspection": inspect_nested,
		"transition_route_focus": focus_route,
		"scoped_document_editing": true}
	return _inspector_ctx_cache


func _refresh_property_panel() -> void:
	if not is_instance_valid(property_panel): return
	var editor: Control = property_panel.owner_editor
	var resource: Resource = property_panel.get_edited_resource()
	var owner_is_open: bool = false
	for record in records.values():
		if record.owner == editor:
			owner_is_open = true
			break
	if not owner_is_open or (resource != null and _property_record_key(editor, resource, property_panel.inspection_context).is_empty()):
		_park_property_panel(true)
		property_panel.clear_owner(editor)
	elif resource != null:
		property_panel._sync_header()


func inspection_context_for(resource: Resource, editor: Control) -> Resource:
	var context: Resource = _inspection_contexts.get(resource)
	for record in records.values():
		if record.owner == editor and record.root == context and _record_uses(record, resource): return context
	return editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()


func prepare_changes(editor: Control, changes: Dictionary) -> Dictionary:
	var prepared := {}
	for key in changes: prepared[key] = _prepare_value(editor, changes[key])
	return prepared


func _prepare_value(editor: Control, value: Variant) -> Variant:
	if value is Resource and not value is Script:
		if editor._owns_resource(value) or store.paths.has(value): return value
		var path: String = value.resource_path if not value.resource_path.contains("::") else ""
		var copy := Copy.clone(value)
		var adopted := store.adopt(copy.draft, path, copy.external)
		var external: Dictionary = editor._standalone_external if editor._editing_standalone and not editor._standalone_owned else editor._external_paths
		external.merge(adopted.external)
		if not path.is_empty(): external[adopted.root] = path
		return adopted.root
	if value is Array:
		var result: Array = value.duplicate()
		for index in range(result.size()): result[index] = _prepare_value(editor, result[index])
		return result
	if value is Dictionary:
		var result := {}
		for key in value: result[key] = _prepare_value(editor, value[key])
		return result
	return value


func is_internal_inspection() -> bool:
	if _inspection_depth > 0: return true
	for editor in get_tree().get_nodes_in_group("projectx_fsm_editor"):
		if editor._inspecting_internal: return true
	return false


func active_editor() -> Control:
	return inspection_owner if is_instance_valid(inspection_owner) else owners[0] if not owners.is_empty() else null


func history_for(resource: Object, editor: Control) -> UndoRedo:
	var root: Resource = editor.document_root()
	if editor._editing_standalone and not editor._standalone_owned and editor._contains_resource(editor._standalone_graph, resource, {}):
		root = editor._standalone_graph
	# External blueprint/schema fields belong to their own file history, even
	# when edited through an FSM Inspector or a referenced Blueprint tab.
	if store.paths.has(resource): root = resource
	else:
		for record in records.values():
			if record.kind == "blueprint" and (record.root == resource or editor._contains_resource(record.root, resource, {})):
				root = record.root
				break
		for candidate in store.paths:
			if candidate != root and editor._contains_resource(root, candidate, {}) and (candidate == resource or editor._contains_resource(candidate, resource, {})):
				root = candidate
	var path := store.path_for(root)
	var key := Store.file_key(path) if not path.is_empty() else "memory:%s" % root.get_instance_id()
	if not histories.has(key): histories[key] = UndoRedo.new()
	return histories[key]


func _resolve_undo_history(record: Dictionary, redo: bool = false) -> UndoRedo:
	var history: UndoRedo
	var sequence: int = 9223372036854775807 if redo else -1
	var routes: Dictionary = record.get("undo_actions", {})
	for candidate: UndoRedo in routes:
		var index := candidate.get_current_action() + (1 if redo else 0)
		if not routes[candidate].has(index): continue
		if not (candidate.has_redo() if redo else candidate.has_undo()): continue
		var order: int = routes[candidate][index]
		if (order < sequence if redo else order > sequence):
			history = candidate
			sequence = order
	if history == null:
		if record.has("undo_actions"): return null
		history = history_for(record.root, record.owner)
	if redo and not history.has_redo(): return null
	if not redo and not history.has_undo(): return null
	return history


func undo_record(key: String, redo: bool = false) -> void:
	if not records.has(key): return
	var history := _resolve_undo_history(records[key], redo)
	if history == null: return
	if redo: history.redo()
	else: history.undo()


func undo_editor(editor: Control, redo: bool = false) -> void:
	for key in records:
		if records[key].kind == "fsm" and records[key].owner == editor:
			undo_record(key, redo)
			return


func can_undo_editor(editor: Control, redo: bool = false) -> bool:
	for key in records:
		if records[key].kind == "fsm" and records[key].owner == editor:
			return _resolve_undo_history(records[key], redo) != null
	return false


func _history_committed(resource: Resource, context: Resource, editor: Control) -> void:
	var history := history_for(resource, editor)
	var index := history.get_current_action()
	_edit_sequence += 1
	# Preserve the order of graph and blackboard actions within a tab, while
	# keeping each shared file's actual undo history canonical across windows.
	for record in records.values():
		var routes: Dictionary = record.get("undo_actions", {})
		var actions: Dictionary = routes.get(history, {})
		for old_index in actions.keys():
			if old_index >= index: actions.erase(old_index)
		# A timeline batch can target the same external FSM through several prefab tabs.
		var shared_fsm: bool = context is Definition and record.kind == "fsm" and record.owner.definition == context
		if record.root == context or shared_fsm or history_for(record.root, record.owner) == history:
			for candidate: UndoRedo in routes:
				for redo_index in routes[candidate].keys():
					if redo_index > candidate.get_current_action(): routes[candidate].erase(redo_index)
			actions[index] = _edit_sequence
		if not actions.is_empty(): routes[history] = actions
		if not routes.is_empty(): record.undo_actions = routes


func editor_is_dirty(editor: Control) -> bool:
	var root: Resource = editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()
	if editor._editing_standalone and editor.shared_schema() != null and store.is_dirty(editor.shared_schema()):
		return true
	if not store.dirty_dependencies(root).is_empty(): return true
	if not store.path_for(root).is_empty(): return store.is_dirty(root)
	for record in records.values():
		if record.root == root: return store.file_signature(root) != record.baseline or record.path.is_empty()
	return false


func _record_dirty(record: Dictionary) -> bool:
	if record.kind == "fsm" and record.path.is_empty() and record.owner.prefab_binding == null: return true
	var dirty: bool = store.is_dirty(record.root) if not record.path.is_empty() and not (record.kind == "fsm" and record.owner.prefab_binding != null) else store.file_signature(record.root) != record.baseline
	if not store.dirty_dependencies(record.root).is_empty(): dirty = true
	if record.kind == "blueprint" and is_instance_valid(record.view.blackboard_panel):
		var schema: Resource = record.view.blackboard_panel.schema
		if schema != null and store.is_dirty(schema): dirty = true
	return dirty


func _editor_changed(editor: Control) -> void:
	if _syncing: return
	_intern_owner(editor)
	_refresh_all()
	_schedule_live_push_editor(editor)


func _editor_saved(path: String, editor: Control) -> void:
	_intern_owner(editor)
	var root: Resource = editor._standalone_graph if editor._editing_standalone and not editor._standalone_owned else editor.document_root()
	store.mark_saved(root)
	_transfer_memory_history(root, path)
	for record in records.values():
		if record.root == root:
			record.path = path
			record.baseline = store.file_signature(root)
		elif record.kind == "blueprint" and Copy._references(root, record.root, {}):
			var graph_path := store.path_for(record.root)
			if not graph_path.is_empty():
				record.path = graph_path
				record.view.document_path = graph_path
			record.baseline = store.file_signature(record.root)
			record.saved_copy = Copy.clone(record.root).draft if graph_path.is_empty() else null
	_refresh_all()
	if _has_live_session():
		_pending_live_editors.erase(editor)
		_push_editor_live_draft(editor, false)


func _refresh_all(initialized_view: Control = null) -> void:
	if _syncing: return
	_syncing = true
	for editor in owners:
		if not is_instance_valid(editor): continue
		if editor._editing_standalone:
			editor._standalone_dirty = editor_is_dirty(editor)
		else:
			var dirty := editor_is_dirty(editor)
			var refresh_needed: bool = editor != initialized_view or editor.dirty != dirty
			editor.dirty = dirty
			if refresh_needed: editor.refresh()
	for key in records:
		var record: Dictionary = records[key]
		if record.kind == "blueprint":
			if record.view != initialized_view:
				record.view.refresh_view()
			_remember_schema(record)
		if is_instance_valid(dock_manager) and dock_manager.has_tab(key):
			dock_manager.set_tab_title(key, _clean_label(record))
			dock_manager.set_tab_dirty(key, _record_dirty(record))
			dock_manager.set_tab_tooltip(key, _tooltip(record))
	_syncing = false
	_refresh_property_panel()
	_sync_sidebar_blackboard()
	_sync_titlebar_actions()


func _remember_schema(record: Dictionary) -> void:
	var schema: Resource = record.view.blackboard_panel.schema
	if schema == null or not store.path_for(schema).is_empty() or store.embedded_baselines.has(schema): return
	var owner: Control = record.owner
	var source_path: String = owner.profile_path
	var source: Resource = owner.prefab_binding.source_profile() if owner.prefab_binding != null else ResourceLoader.load(source_path, "", ResourceLoader.CACHE_MODE_IGNORE) if not source_path.is_empty() and ResourceLoader.exists(source_path) else null
	store.remember_embedded(schema, source.blackboard_schema if source is Profile else null)


func _selected(key: String) -> void:
	if not records.has(key): return
	var record: Dictionary = records[key]
	if record.kind == "fsm" and record.owner.prefab_binding != null:
		if not sync_clean_prefab_context(record.owner):
			refresh_prefab_animation_context(record.owner)
	inspection_owner = record.owner
	_bind_blackboard(record)
	if _sidebar_switching: return
	var previous: Dictionary = _last_properties.get(key, {})
	var resource: Resource = previous.get("resource", record.root)
	if resource == null or not _record_uses(record, resource): resource = record.root
	inspect_resource(record.owner, resource, record.root, false)


func save_record(key: String, manual: bool = true, force_hashes: Dictionary = {}) -> bool:
	if not records.has(key) or saving_prefab: return false
	var record: Dictionary = records[key]
	record.owner.commit_pending_edits()
	Log.info("EDITOR", "Workspace", "SAVE_RECORD", "保存工作区文档", {"key": key, "manual": manual})
	if record.kind == "fsm" and record.owner.prefab_binding != null:
		record.owner.prefab_binding.refresh_source_location()
		record.path = record.owner.prefab_binding.scene_path
	if record.owner.prefab_binding != null and ((record.kind == "fsm" and not record.path.is_empty()) or (record.kind == "blueprint" and record.path.is_empty())):
		return save_prefab_editor(record.owner, "", null, manual, force_hashes)
	if record.path.is_empty():
		_set_record_status(record, "请选择文档保存位置。" if manual else "请先手动选择保存位置。", true)
		if not manual or not is_instance_valid(_save_dialog): return false
		_save_dialog.filters = PackedStringArray(["*.tscn ; Object Prefab"]) if record.owner.prefab_binding != null and record.kind == "fsm" else PackedStringArray(["*.tres ; ProjectX Resource"])
		_pending_save = key
		_save_dialog.current_file = "entity.tscn" if record.kind == "fsm" and record.owner.prefab_binding != null else "fsm.tres" if record.kind == "fsm" else "blueprint.tres"
		var host_win := dock_manager.get_window_for_tab(key) if is_instance_valid(dock_manager) else document_window
		_reparent_dialog_to_window(_save_dialog, host_win)
		_save_dialog.popup_centered_ratio(0.6)
		return false
	if record.kind == "fsm":
		return save_standalone_editor(record.owner, record.path, manual, force_hashes)
	return _save_graph(key, manual, force_hashes)


func _save_graph(key: String, manual: bool, force_hashes: Dictionary) -> bool:
	var record: Dictionary = records[key]
	var view: Control = record.view
	if not _check_before_save(key, manual, force_hashes): return false
	if store.resources.has(Store.file_key(record.path)) and store.resources[Store.file_key(record.path)] != record.root:
		view.set_status("此路径已由另一份打开过的文档使用，请选择其他文件名。", true)
		return false
	view.editor._rename(view.editor._name.text)
	if not view.editor.validate_graph().is_empty():
		view.set_status("蓝图校验未通过，未保存。", true)
		return false
	var dependencies := {}
	var schema: Resource = view.blackboard_panel.schema
	if schema != null and store.path_for(schema).is_empty() and store.is_dirty(schema):
		# A prefab owns this shared blackboard even when the graph itself is
		# an external file. Save both through the owner so Save Current also
		# commits blackboard edits made alongside the graph, preserving each
		# resource's file boundary and the prefab's conflict preflight.
		if record.owner.prefab_binding != null and Copy._references(record.owner.entity_profile, record.root, {}):
			var saved := save_prefab_editor(record.owner, "", view, manual, force_hashes)
			view.set_status("已保存蓝图及预制体共享黑板。" if saved else record.owner._status.text, not saved)
			return saved
		view.set_status("共享黑板保存在对象配置中，请先保存对象配置。", true)
		return false
	for resource in store.paths:
		if resource != record.root and (resource == schema or Copy._references(record.root, resource, {})):
			dependencies[resource] = store.paths[resource]
	dependencies[record.root] = record.path
	var result := _write_files(key, dependencies, manual, force_hashes)
	if not result.ok: return false
	for editor in owners:
		if editor._contains_resource(editor.document_root(), record.root, {}): editor._external_paths[record.root] = record.path
		if editor._standalone_graph == record.root: editor._standalone_path = record.path
	_transfer_memory_history(record.root, record.path)
	store.mark_saved(record.root)
	record.baseline = store.file_signature(record.root)
	view.document_path = record.path
	_refresh_all()
	view.set_status("已保存：" + record.path)
	return true


func _transfer_memory_history(resource: Resource, path: String) -> void:
	var memory_key := "memory:%s" % resource.get_instance_id()
	if histories.has(memory_key) and not path.is_empty():
		var file_key := Store.file_key(path)
		if histories.has(file_key): return
		histories[file_key] = histories[memory_key]
		histories.erase(memory_key)


func _save_as_selected(path: String) -> void:
	var key := _pending_save
	_pending_save = ""
	if not records.has(key): return
	var record: Dictionary = records[key]
	var saved := false
	if not path.begins_with("res://") or path.contains("::") or store.resource_for(path) != null:
		_set_record_status(record, "路径无效或文件已在工作区打开：" + path, true)
	elif record.kind == "fsm" and record.owner.prefab_binding != null:
		saved = save_prefab_editor(record.owner, path)
	elif path.get_extension().to_lower() == "tres":
		# EditorFileDialog already confirmed replacement of this destination.
		var confirmed := {path: Copy.disk_hash(path)}
		if record.kind == "fsm":
			saved = save_standalone_editor(record.owner, path, true, confirmed)
		else:
			record.path = path
			saved = _save_graph(key, true, confirmed)
			if not saved: record.path = ""
	else:
		_set_record_status(record, "请选择 .tres 文件。", true)
	if _pending_close == key:
		if saved and not _record_dirty(record):
			_close_record(key)
		elif _pending_conflict.is_empty() and _pending_switch_save.is_empty():
			_pending_close = ""
			_cancel_pending_window_close()


func _commit_inputs() -> void:
	for editor in owners:
		if is_instance_valid(editor): editor.commit_pending_edits()


func save_all() -> void:
	if saving_prefab: return
	_commit_inputs()
	for key in records.keys():
		if records.has(key) and _record_dirty(records[key]) and not save_record(key): return


func _waiting_for_dialog(key: String) -> bool:
	var owner: Control = records[key].owner
	return key in [_pending_save, _pending_close, _pending_reload, _pending_conflict.get("key", "")] \
		or _pending_switch_save.get("editor") == owner \
		or (is_instance_valid(owner._blueprint_save) and owner._blueprint_save.visible)


func _summary(key: String) -> Dictionary:
	var record: Dictionary = records[key]
	var dirty := _record_dirty(record)
	var conflicts: Array[String] = []
	for path in _external_files(record).values():
		if store.external_state(path).conflict: conflicts.append(path)
	var binding: RefCounted = record.owner.prefab_binding
	if binding != null and dirty and binding.file_hash() != binding._file_baseline:
		conflicts.append(binding.scene_path)
	var waiting := _waiting_for_dialog(key)
	var state := "pending_dialog" if waiting else "conflict" if not conflicts.is_empty() else "dirty" if dirty else "clean"
	return {"key": key, "kind": record.kind, "path": record.path, "title": _clean_label(record),
		"state": state, "dirty": dirty, "conflicts": conflicts, "pending_dialog": waiting}


func document_summaries() -> Array[Dictionary]:
	_commit_inputs()
	var result: Array[Dictionary] = []
	for key in records: result.append(_summary(key))
	return result


# Non-interactive entry point for native saves and Dev Reload. One blocked
# document must not prevent other independent documents from being saved.
func save_all_safe() -> Dictionary:
	var result := {"ok": true, "saved": [], "failed": [], "conflicts": []}
	if saving_prefab:
		result.failed.append({"error": "预制体正在保存。"})
		result.ok = false
		return result
	_commit_inputs()
	_check_open_files()
	for key in records.keys():
		if not records.has(key): continue
		var item := _summary(key)
		if item.state == "clean": continue
		if not item.conflicts.is_empty():
			result.conflicts.append(item)
			_set_record_status(records[key], "存在外部冲突，已跳过自动保存：" + ", ".join(item.conflicts), true)
		elif item.pending_dialog:
			result.failed.append(item)
		elif save_record(key, false):
			result.saved.append(_summary(key))
		else:
			item = _summary(key)
			if item.kind == "fsm": item.error = records[key].owner._status.text
			if item.conflicts.is_empty(): result.failed.append(item)
			else: result.conflicts.append(item)
	result.ok = result.failed.is_empty() and result.conflicts.is_empty()
	return result


func can_reload_record(key: String) -> bool:
	if not records.has(key):
		return false
	var record: Dictionary = records[key]
	if record.kind == "blueprint":
		if not record.path.is_empty() and FileAccess.file_exists(record.path):
			return true
		var owner: Control = record.owner
		if is_instance_valid(owner):
			if owner.prefab_binding != null and not owner.prefab_binding.scene_path.is_empty() and FileAccess.file_exists(owner.prefab_binding.scene_path):
				return true
			if not owner.profile_path.is_empty() and FileAccess.file_exists(owner.profile_path):
				return true
		return false
	if record.kind == "fsm":
		if not record.path.is_empty() and FileAccess.file_exists(record.path):
			return true
		var owner: Control = record.owner
		if is_instance_valid(owner):
			if owner.prefab_binding != null and not owner.prefab_binding.scene_path.is_empty() and FileAccess.file_exists(owner.prefab_binding.scene_path):
				return true
			if owner.definition != null:
				var fsm_path := store.path_for(owner.definition)
				if not fsm_path.is_empty() and FileAccess.file_exists(fsm_path):
					return true
		return false
	return false


func request_reload_editor(editor: Control, force: bool = false) -> bool:
	if not is_instance_valid(editor):
		return false
	for key in records:
		if records[key].kind == "fsm" and records[key].owner == editor:
			return request_reload_record(key, force)
	return false


func request_reload_view(view: Control, force: bool = false) -> bool:
	if not is_instance_valid(view):
		return false
	for key in records:
		if records[key].kind == "blueprint" and records[key].view == view:
			return request_reload_record(key, force)
	return false


func request_reload_record(key: String, force: bool = false) -> bool:
	if not records.has(key):
		return false
	var record: Dictionary = records[key]
	record.owner.commit_pending_edits()
	if not can_reload_record(key):
		_set_record_status(record, "当前文档尚未保存到磁盘，无法重新加载。", true)
		return false
	if not force and _record_dirty(record) and is_instance_valid(_reload_dialog) and not _is_automated_test():
		if _reload_dialog.visible:
			_reload_dialog.grab_focus()
			return false
		_pending_reload = key
		_reload_dialog.dialog_text = "「%s」存在未保存的修改。\n从磁盘重新加载将放弃当前未保存改动并清空撤销历史，是否继续？" % _clean_label(record)
		var host_win := dock_manager.get_window_for_tab(key) if is_instance_valid(dock_manager) else document_window
		_reparent_dialog_to_window(_reload_dialog, host_win)
		_reload_dialog.popup_centered()
		return false
	return reload_record_from_disk(key)


func _reload_failed(record: Dictionary, path: String) -> bool:
	var message := "无法重载，未清除该文件的撤销历史：" + path
	Log.warn("EDITOR", "Workspace", "RELOAD_FAILED", message)
	_set_record_status(record, message, true)
	return false


func reload_record_from_disk(key: String) -> bool:
	if not records.has(key): return false
	var record: Dictionary = records[key]
	var owner: Control = record.owner
	if not can_reload_record(key): return _reload_failed(record, record.path)
	var reloaded_names := PackedStringArray()
	if record.kind == "blueprint":
		var disk_graph: Resource
		var path: String = record.path
		if path.is_empty():
			disk_graph = _load_embedded_blueprint_from_disk(record)
			path = owner.prefab_binding.scene_path if owner.prefab_binding != null else owner.profile_path
			if disk_graph == null: return _reload_failed(record, path)
		elif store.path_for(record.root).is_empty():
			disk_graph = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			if disk_graph == null: return _reload_failed(record, path)
		if not store.revert(record.root, [], disk_graph): return _reload_failed(record, path)
		if not record.path.is_empty() and not _verify_scene_references(path): return _reload_failed(record, path)
		_clear_resource_history(record.root, owner)
		record.baseline = store.file_signature(record.root)
		if record.path.is_empty(): record.saved_copy = store._saved_copy(record.root)
		record.view.editor.selected_id = ""
		reloaded_names.append(path.get_file())
	else:
		var binding: RefCounted = owner.prefab_binding
		var disk_profile: Resource
		if binding != null:
			binding.refresh_source_location()
			disk_profile = binding._read_disk_profile(binding.scene_path, binding.file_hash())
			if not disk_profile is Profile: return _reload_failed(record, binding.scene_path)
		for dep in _collect_reloadable_external_dependencies(record):
			var dep_path := store.path_for(dep)
			if not sync_external(dep_path, true).ok: return _reload_failed(record, dep_path)
			reloaded_names.append(dep_path.get_file())
		if binding != null:
			_apply_disk_prefab_profile(owner, record, binding, disk_profile)
			reloaded_names.append(binding.scene_path.get_file())
		else:
			if not _revert_preserving_views(record.root, key): return _reload_failed(record, record.path)
			_clear_resource_history(record.root, owner)
			_rebind_selection(owner)
			record.baseline = store.file_signature(record.root)
			record.saved_copy = store._saved_copy(record.root)
			reloaded_names.append(record.path.get_file())
		_intern_owner(owner)
	if property_panel.owner_editor == owner: _park_property_panel(true)
	_last_properties.erase(key)
	_invalidate_scope_cache()
	_refresh_all()
	if records.has(key) and is_instance_valid(owner):
		inspect_resource(owner, record.root, record.root, false)
	var summary := ", ".join(reloaded_names) if not reloaded_names.is_empty() else _clean_label(record)
	_set_record_status(record, "已从磁盘重新加载：" + summary, false)
	if _has_live_session() and is_instance_valid(owner):
		_pending_live_editors.erase(owner)
		_push_editor_live_draft(owner, editor_is_dirty(owner))
	return true


func _refresh_disk_file_cache(path: String) -> void:
	if path.is_empty() or path.contains("::") or not FileAccess.file_exists(path):
		return
	if Engine.is_editor_hint():
		var fs := EditorInterface.get_resource_filesystem()
		if fs != null:
			fs.update_file(path)


func _clear_resource_history(resource: Resource, owner: Control) -> void:
	if resource == null or not is_instance_valid(owner):
		return
	var history := history_for(resource, owner)
	if history != null:
		history.clear_history()
		for record in records.values():
			if record.has("undo_actions"): record.undo_actions.erase(history)


func _set_record_status(record: Dictionary, message: String, is_error: bool) -> void:
	if record.kind == "blueprint":
		if is_instance_valid(record.view) and record.view.has_method("set_status"):
			record.view.set_status(message, is_error)
	elif is_instance_valid(record.owner):
		record.owner.report_save_status(message, is_error)


func _is_dirty_in_other_blueprint_tab(resource: Resource, excluded_key: String) -> bool:
	for other_key in records:
		if other_key == excluded_key:
			continue
		var other: Dictionary = records[other_key]
		if other.kind == "blueprint" and other.root == resource and _record_dirty(other):
			return true
	return false


func _collect_reloadable_external_dependencies(record: Dictionary) -> Array[Resource]:
	var result: Array[Resource] = []
	var root: Resource = record.root
	var excluded_key := ""
	for k in records:
		if records[k] == record:
			excluded_key = k
			break
	for resource in store.paths.keys():
		if resource == root:
			continue
		var dep_path: String = store.paths[resource]
		if dep_path.is_empty() or dep_path.contains("::") or not Copy.editable_file(dep_path):
			continue
		if not Copy._references(root, resource, {}):
			continue
		if _is_dirty_in_other_blueprint_tab(resource, excluded_key):
			continue
		result.append(resource)
	return result


func _apply_disk_prefab_profile(owner: Control, record: Dictionary, binding: RefCounted, disk_profile: Resource) -> void:
	var excluded_key := ""
	for k in records:
		if records[k] == record:
			excluded_key = k
			break
	var retained: Array[Resource] = []
	var retained_schema: Resource = null
	for other_key in records:
		if other_key == excluded_key:
			continue
		var other: Dictionary = records[other_key]
		if other.kind != "blueprint":
			continue
		if store.path_for(other.root).is_empty() and Copy._references(owner.entity_profile, other.root, {}) and _record_dirty(other):
			retained.append(other.root)
		var other_schema: Resource = other.view.blackboard_panel.schema if is_instance_valid(other.view) and is_instance_valid(other.view.blackboard_panel) else null
		if other_schema != null and store.path_for(other_schema).is_empty() and Copy._references(owner.entity_profile, other_schema, {}) and store.is_dirty(other_schema):
			if not retained.has(other_schema):
				retained.append(other_schema)
			if owner.entity_profile.blackboard_schema == other_schema:
				retained_schema = other_schema
	binding.refresh_source_identity(disk_profile)
	var copy := Copy.clone(disk_profile)
	binding.restore_external_paths(disk_profile, copy.draft, copy.external)
	var adopted := store.adopt(copy.draft, "", copy.external)
	var next_profile: Resource = adopted.root
	owner._external_paths.merge(adopted.external)
	var existing_schema: Resource = owner.entity_profile.blackboard_schema
	var next_schema: Resource = next_profile.blackboard_schema
	if retained_schema != null:
		next_profile.blackboard_schema = retained_schema
	elif existing_schema != null and next_schema != null and store.path_for(existing_schema).is_empty() and store.path_for(next_schema).is_empty():
		for property in next_schema.get_property_list():
			if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
				existing_schema.set(property.name, next_schema.get(property.name))
		next_profile.blackboard_schema = existing_schema
		_clear_memory_history(existing_schema)
		if store.embedded_baselines.has(existing_schema):
			store.embedded_sources[existing_schema] = store._saved_copy(existing_schema)
			store.embedded_baselines[existing_schema] = store.file_signature(existing_schema)
	if not retained.is_empty():
		var replacements := {}
		store._collect_retained(next_profile, retained, replacements, {})
		next_profile = store._rewrite(next_profile, replacements, {})
	var previous_fsm: Resource = owner.entity_profile.fsm
	for property in next_profile.get_property_list():
		if property.name != &"script" and (property.usage & PROPERTY_USAGE_STORAGE) != 0:
			owner.entity_profile.set(property.name, next_profile.get(property.name))
	if previous_fsm != null and previous_fsm != owner.entity_profile.fsm and store.path_for(previous_fsm).is_empty():
		_clear_memory_history(previous_fsm)
	_rebind_selection(owner)
	_clear_memory_history(owner.entity_profile)
	store.embedded_sources[owner.entity_profile] = store._saved_copy(owner.entity_profile)
	store.embedded_baselines[owner.entity_profile] = store.file_signature(owner.entity_profile)
	record.baseline = store.file_signature(owner.entity_profile)
	record.saved_copy = Copy.clone(owner.entity_profile).draft
	binding.accept_clean_source(disk_profile, true)


func _load_embedded_blueprint_from_disk(record: Dictionary) -> Resource:
	var owner: Control = record.owner
	if not is_instance_valid(owner) or not (record.root is Graph):
		return null
	var target_id: StringName = record.root.graph_id
	var disk_profile: Resource = null
	if owner.prefab_binding != null:
		var scene_path: String = owner.prefab_binding.scene_path
		if not scene_path.is_empty() and FileAccess.file_exists(scene_path):
			_refresh_disk_file_cache(scene_path)
			var disk_scene := ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
			disk_profile = PrefabBinding.packed_profile(disk_scene, owner.prefab_binding.node_path) if disk_scene != null else null
	elif not owner.profile_path.is_empty() and FileAccess.file_exists(owner.profile_path):
		_refresh_disk_file_cache(owner.profile_path)
		disk_profile = ResourceLoader.load(owner.profile_path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if disk_profile is Profile:
		for candidate in disk_profile.blueprint_graphs():
			if candidate is Graph and candidate.graph_id == target_id:
				return candidate
	return null


func request_close(key: String) -> void:
	if not records.has(key): return
	records[key].owner.commit_pending_edits()
	if not _record_dirty(records[key]):
		_close_record(key)
		return
	if _close_dialog.visible:
		_close_dialog.grab_focus()
		return
	_pending_close = key
	var record: Dictionary = records[key]
	_close_dialog.dialog_text = "「%s」有未保存修改。是否保存后关闭？" % _clean_label(record)
	var host_win := dock_manager.get_window_for_tab(key) if is_instance_valid(dock_manager) else document_window
	_reparent_dialog_to_window(_close_dialog, host_win)
	_close_dialog.popup_centered()


func _discard_record(key: String) -> bool:
	if not records.has(key): return false
	var record: Dictionary = records[key]
	var targets: Array[Resource] = [record.root]
	targets.append_array(store.dirty_dependencies(record.root))
	if record.kind == "blueprint":
		var schema: Resource = record.view.blackboard_panel.schema
		if schema != null and store.is_dirty(schema) and not targets.has(schema): targets.append(schema)
	for resource in targets:
		var shared_elsewhere := false
		for other_key in records:
			if other_key == key: continue
			var other: Dictionary = records[other_key]
			# A blueprint retains its graph/schema, not unrelated embedded FSM fields.
			# Revert the profile in place while _revert_preserving_views retains those dependencies.
			if resource is Profile and other.kind == "blueprint" and other.owner.entity_profile == resource: continue
			if _record_uses(other, resource): shared_elsewhere = true
		if not shared_elsewhere:
			var fallback: Resource = record.get("saved_copy") if resource == record.root and not store.embedded_sources.has(resource) else null
			if not _revert_preserving_views(resource, key, fallback):
				return _reload_failed(record, store.path_for(resource))
			_clear_resource_history(resource, record.owner)
	if record.kind == "blueprint" and record.owner.entity_profile != null:
		var parent_open := false
		for other_key in records:
			if other_key != key and records[other_key].kind == "fsm" and records[other_key].root == record.owner.document_root(): parent_open = true
		if not parent_open and not store.path_for(record.owner.document_root()).is_empty():
			var restored: Array[Resource] = []
			if store.path_for(record.root).is_empty(): restored.append(record.root)
			var schema: Resource = record.view.blackboard_panel.schema
			if schema != null and store.path_for(schema).is_empty(): restored.append(schema)
			if not _revert_preserving_views(record.owner.document_root(), key, null, restored):
				return _reload_failed(record, record.owner.document_file())
	_refresh_all()
	return true


func _revert_preserving_views(resource: Resource, excluded_key: String, fallback: Resource = null, extra_retained: Array[Resource] = []) -> bool:
	var retained: Array[Resource] = extra_retained.duplicate()
	var retained_schema: Resource
	for other_key in records:
		if other_key == excluded_key: continue
		var other: Dictionary = records[other_key]
		if other.kind != "blueprint": continue
		if store.path_for(other.root).is_empty() and Copy._references(resource, other.root, {}): retained.append(other.root)
		var schema: Resource = other.view.blackboard_panel.schema
		if schema != null and store.path_for(schema).is_empty() and Copy._references(resource, schema, {}):
			if not retained.has(schema): retained.append(schema)
			if resource is Profile and resource.blackboard_schema == schema: retained_schema = schema
	if not store.revert(resource, retained, fallback): return false
	var path := store.path_for(resource)
	if not path.is_empty() and not _verify_scene_references(path): return false
	if retained_schema != null: resource.blackboard_schema = retained_schema
	return true


func _close_record(key: String) -> void:
	if not records.has(key): return
	if is_instance_valid(dock_manager) and dock_manager.has_tab(key):
		dock_manager.remove_tab(key, false)
	_finalize_close_record(key)


func _finalize_close_record(key: String) -> void:
	if not records.has(key): return
	var record: Dictionary = records[key]
	var view: Control = record.owner if record.kind == "fsm" else record.view
	var content: Control = record.view
	if active_blackboard == view.blackboard_panel: _park_active_blackboard()
	records.erase(key)
	_last_properties.erase(key)
	if record.kind == "fsm":
		if is_instance_valid(record.owner):
			if is_instance_valid(_property_drawer) and (_property_drawer == record.owner.config_drawer \
					or (is_instance_valid(record.owner._action_page) and _property_drawer == record.owner._action_page.get_config_drawer())):
				_park_property_panel(true)
			record.owner.close_config_drawer(false)
			record.owner.close_config_drawer(true)
			record.owner._close_action_window()
			record.owner._close_blend_window()
		if is_instance_valid(content):
			if content.get_parent() != self:
				if content.get_parent() != null:
					content.reparent(self, false)
				else:
					add_child(content)
			content.hide()
	elif is_instance_valid(content):
		var bp_drawer: Control = content.get_config_drawer() if content.has_method("get_config_drawer") else null
		if is_instance_valid(_property_drawer) and _property_drawer == bp_drawer:
			_park_property_panel(true)
		if content.has_method("close_config_drawer"):
			content.close_config_drawer()
		content.queue_free()
	_refresh_property_panel()
	_sync_sidebar_blackboard()
	_prune_closed_owners_and_store()
	_invalidate_scope_cache()
	_sync_titlebar_actions()
	_pending_close = ""


func _prune_closed_owners_and_store() -> void:
	var active_owners: Array[Control] = []
	for open_record in records.values():
		if is_instance_valid(open_record.owner) and not active_owners.has(open_record.owner):
			active_owners.append(open_record.owner)
	for editor in owners.duplicate():
		if not active_owners.has(editor):
			owners.erase(editor)
			if is_instance_valid(editor):
				editor.prefab_binding = null
	for resource in store.paths.keys():
		var in_use := false
		for open_record in records.values():
			if _record_uses(open_record, resource) or (is_instance_valid(open_record.owner) and open_record.owner._owns_resource(resource)):
				in_use = true
				break
		if not in_use:
			var res_path: String = store.paths[resource]
			var fkey := Store.file_key(res_path)
			store.forget_external(resource)
			if histories.has(fkey):
				for record in records.values():
					if record.has("undo_actions"): record.undo_actions.erase(histories[fkey])
				histories[fkey].clear_history()
				histories[fkey].free()
				histories.erase(fkey)
	for embedded in store.embedded_baselines.keys():
		var in_use := false
		for open_record in records.values():
			if _record_uses(open_record, embedded) or (is_instance_valid(open_record.owner) and open_record.owner.entity_profile == embedded):
				in_use = true
				break
		if not in_use:
			store.embedded_sources.erase(embedded)
			store.embedded_baselines.erase(embedded)
			_clear_memory_history(embedded)


func _window_hidden() -> void:
	_park_property_panel(true)
	var main := dock_manager.get_main_window() if is_instance_valid(dock_manager) else null
	for record in records.values():
		if record.kind == "fsm" and is_instance_valid(record.owner):
			if record.owner.has_method("close_config_drawer"):
				record.owner.close_config_drawer(false)
			if is_instance_valid(record.owner.preview):
				record.owner.preview.playing = false
				record.owner.preview.release_camera()
		elif record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("close_config_drawer"):
			record.view.close_config_drawer()
	if is_instance_valid(main) and is_instance_valid(dock_manager):
		for tid in main.dock_tree.get_all_tab_ids():
			var tab := dock_manager.get_tab(tid)
			if tab != null and is_instance_valid(tab.content) and tab.content.has_method("suspend_preview"):
				tab.content.suspend_preview(true)


func _key(kind: String, path: String, resource: Resource) -> String:
	return kind + ":" + (Store.file_key(path) if not path.is_empty() else "memory:%s" % resource.get_instance_id())


func _same_path(first: String, second: String, first_resource: Resource, second_resource: Resource) -> bool:
	return Store.file_key(first) == Store.file_key(second) if not first.is_empty() and not second.is_empty() else first_resource == second_resource


func _clean_label(record: Dictionary) -> String:
	var name: String = record.path.get_file() if not record.path.is_empty() else record.root.display_name if record.root is Profile or record.root is Graph else "FSM"
	if name.is_empty(): name = "未保存 FSM" if record.kind == "fsm" else "未保存蓝图"
	return name


func _label(record: Dictionary) -> String:
	return ("* " if _record_dirty(record) else "") + _clean_label(record)


func _tooltip(record: Dictionary) -> String:
	return ("对象配置 / FSM" if record.kind == "fsm" else "蓝图") + (" · " + record.path if not record.path.is_empty() else " · 未保存文档")


func set_runtime_snapshots(actors: Array, selected_actor_key: String = "") -> void:
	_runtime_snapshots = actors.duplicate(true)
	_selected_runtime_actor = selected_actor_key
	if is_instance_valid(entity_monitor_panel):
		entity_monitor_panel.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
	for editor in owners:
		if is_instance_valid(editor) and editor.has_method("set_runtime_snapshots"):
			editor.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
	for record in records.values():
		if record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("set_runtime_snapshots"):
			record.view.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
	_sync_live_drafts_for_new_actors(actors)


func on_live_session_state_changed(active: bool) -> void:
	if not active:
		_live_known_actor_ids.clear()
		_pending_live_editors.clear()
		_pending_live_blend.clear()
		if is_instance_valid(_live_push_timer):
			_live_push_timer.stop()
		for editor in owners:
			_set_owner_live_status(editor, "", false, "")


func on_live_reload_acknowledged(result: Dictionary) -> void:
	var doc_key := String(result.get("doc_key", ""))
	if doc_key.is_empty():
		return
	var ok := bool(result.get("ok", false))
	var applied := int(result.get("applied_count", 0))
	var reentered := int(result.get("reentered_count", 0))
	var is_draft := bool(result.get("is_draft", true))
	var errs: Array = result.get("errors", []) if result.get("errors") is Array else []
	var owner_ref: Variant = _live_doc_owners.get(doc_key)
	var editor: Control = owner_ref.get_ref() as Control if owner_ref is WeakRef else null
	if not is_instance_valid(editor):
		return
	if not ok:
		var reason := "; ".join(PackedStringArray(errs)) if not errs.is_empty() else "草稿校验未通过"
		_set_owner_live_status(editor, "⚠ 草稿未同步", true, "草稿未通过校验（运行中保持上一有效版本）：\n%s" % reason)
		return
	if applied <= 0:
		return
	if is_draft:
		var detail := "草稿已自动热更至 %d 个运行实例" % applied
		if reentered > 0:
			detail += "（%d 个已重载当前动作）" % reentered
		detail += "\n满意后请按 Ctrl+S 校验并保存落盘。"
		_set_owner_live_status(editor, "● 草稿已热更", false, detail)
	else:
		_set_owner_live_status(editor, "", false, "")


func _has_live_session() -> bool:
	if not live_reload_sender.is_valid():
		return false
	if live_session_checker.is_valid():
		return bool(live_session_checker.call())
	return not _runtime_snapshots.is_empty()


func _ensure_live_push_timer() -> void:
	if is_instance_valid(_live_push_timer):
		return
	_live_push_timer = Timer.new()
	_live_push_timer.name = "LiveDraftPushTimer"
	_live_push_timer.one_shot = true
	_live_push_timer.wait_time = 0.2
	_live_push_timer.timeout.connect(_flush_pending_live_pushes)
	add_child(_live_push_timer)


func _arm_live_push_timer() -> void:
	_ensure_live_push_timer()
	_live_push_timer.start(0.2)


func _schedule_live_push_editor(editor: Control) -> void:
	if not is_instance_valid(editor) or not _has_live_session():
		return
	if not _pending_live_editors.has(editor):
		_pending_live_editors.append(editor)
	_arm_live_push_timer()


func _flush_pending_live_pushes() -> void:
	if not _has_live_session():
		_pending_live_editors.clear()
		_pending_live_blend.clear()
		return
	var editors_to_push := _pending_live_editors.duplicate()
	_pending_live_editors.clear()
	for editor in editors_to_push:
		if is_instance_valid(editor):
			_push_editor_live_draft(editor, editor_is_dirty(editor))
	if not _pending_live_blend.is_empty():
		var b := _pending_live_blend.duplicate()
		_pending_live_blend.clear()
		var cfg := b.get("config") as Resource
		if cfg != null:
			_push_blend_live_draft(String(b.get("config_path", "")), bool(b.get("is_global", false)), cfg, bool(b.get("is_draft", true)))


func _sync_live_drafts_for_new_actors(actors: Array) -> void:
	if actors.is_empty():
		if not _live_known_actor_ids.is_empty():
			_live_known_actor_ids.clear()
			for editor in owners:
				_set_owner_live_status(editor, "", false, "")
		return
	var current_ids := {}
	var has_new_actor := false
	for actor in actors:
		if not actor is Dictionary: continue
		var key := String(actor.get("key", ""))
		if key.is_empty(): continue
		current_ids[key] = true
		if not _live_known_actor_ids.has(key):
			has_new_actor = true
	_live_known_actor_ids = current_ids
	if not has_new_actor or not _has_live_session():
		return
	for editor in owners:
		if not is_instance_valid(editor): continue
		if editor_is_dirty(editor):
			_schedule_live_push_editor(editor)
	if is_instance_valid(animation_blend_panel) and bool(animation_blend_panel.get("_dirty")):
		var cfg := animation_blend_panel.get("_config") as Resource
		if cfg != null:
			_pending_live_blend = {
				"config_path": String(animation_blend_panel.get("_config_path")),
				"is_global": bool(animation_blend_panel.get("_is_global_mode")),
				"config": cfg,
				"is_draft": true,
			}
			_arm_live_push_timer()


func _set_owner_live_status(editor: Control, text: String, is_error: bool, tooltip: String) -> void:
	if not is_instance_valid(editor):
		return
	if editor.has_method("set_live_reload_status"):
		editor.set_live_reload_status(text, is_error, tooltip)
	for record in records.values():
		if record.kind == "blueprint" and record.owner == editor and is_instance_valid(record.view) and record.view.has_method("set_live_reload_status"):
			record.view.set_live_reload_status(text, is_error, tooltip)


func _owner_live_doc_key(editor: Control) -> String:
	return "owner:%d" % editor.get_instance_id()


func _push_editor_live_draft(editor: Control, is_draft: bool) -> void:
	if not is_instance_valid(editor) or not _has_live_session():
		return
	var doc_key := _owner_live_doc_key(editor)
	_live_doc_owners[doc_key] = weakref(editor)
	_live_seq += 1

	# Standalone blueprint document (not attached to an open FSM owner)
	if editor._editing_standalone and not editor._standalone_owned:
		var graph: Resource = editor._standalone_graph
		if graph == null or String(graph.graph_id).is_empty():
			return
		var match_info := {
			"profile": editor.profile_path,
			"graph_ids": [String(graph.graph_id)],
			"graph_paths": [editor._standalone_path] if not editor._standalone_path.is_empty() else [],
		}
		var packet := {
			"version": 1,
			"seq": _live_seq,
			"doc_key": doc_key,
			"is_draft": is_draft,
			"match": match_info,
			"partial_graphs": true,
			"graphs_data": [LiveCodec.serialize_graph(graph)],
		}
		var schema: Resource = editor._graph_schema() if editor.has_method("_graph_schema") else null
		if schema != null:
			var s_errs: PackedStringArray = schema.validate()
			if not s_errs.is_empty():
				_set_owner_live_status(editor, "⚠ 草稿未同步", true, "黑板草稿校验未通过：\n%s" % "; ".join(s_errs))
				return
			packet["schema_data"] = LiveCodec.serialize_schema(schema)
		live_reload_sender.call(packet)
		return

	var fsm: Resource = editor.definition
	if fsm == null:
		return
	var schema: Resource = editor.shared_schema() if editor.has_method("shared_schema") else null
	var local_errors := PackedStringArray()
	local_errors.append_array(fsm.validate())
	if schema != null:
		local_errors.append_array(schema.validate())
		if not schema.fields.is_empty():
			local_errors.append_array(fsm.validate_against_schema(schema.fields))
			for st in fsm.states:
				if st != null and st.blend_space != null:
					local_errors.append_array(st.blend_space.validate_parameters(schema.fields))
	if not local_errors.is_empty():
		_set_owner_live_status(editor, "⚠ 草稿未同步", true, "草稿未通过校验（运行中保持上一有效版本）：\n%s" % "; ".join(local_errors))
		return

	var fsm_stage_path := LiveCodec.stage_resource(fsm, "fsm_%d" % _live_seq)
	if fsm_stage_path.is_empty():
		_set_owner_live_status(editor, "⚠ 草稿未同步", true, "无法写出 FSM 草稿临时文件")
		return

	var graphs_data: Array[Dictionary] = []
	var seen_graph_ids := {}
	var graph_ids: Array[String] = []
	var graph_paths: Array[String] = []
	var obj_bp: Resource = editor.object_blueprint() if editor.has_method("object_blueprint") else null
	var has_obj_bp_id := false
	var obj_bp_id := ""
	if editor.entity_profile != null:
		has_obj_bp_id = true
		if obj_bp != null and not String(obj_bp.graph_id).is_empty():
			obj_bp_id = String(obj_bp.graph_id)
	var collect_graph := func(g: Resource) -> void:
		if g == null or String(g.graph_id).is_empty():
			return
		var gid := String(g.graph_id)
		if seen_graph_ids.has(gid):
			return
		seen_graph_ids[gid] = true
		graphs_data.append(LiveCodec.serialize_graph(g))
		graph_ids.append(gid)
		var gp := store.path_for(g)
		if gp.is_empty():
			gp = g.resource_path
		if not gp.is_empty():
			graph_paths.append(gp)
	if obj_bp != null:
		collect_graph.call(obj_bp)
	for st in fsm.states:
		if st == null or st.action == null: continue
		for iv in st.action.intervals:
			if iv != null and iv.behavior is BlueprintInterval and iv.behavior.graph != null:
				collect_graph.call(iv.behavior.graph)

	var prefab_scene := ""
	var scene_node := ""
	if editor.prefab_binding != null:
		prefab_scene = String(editor.prefab_binding.scene_path)
		scene_node = String(editor.prefab_binding.node_path)
	var match_info := {
		"prefab_scene": prefab_scene,
		"scene_node": scene_node,
		"profile": editor.profile_path,
		"fsm": editor.document_path,
		"graph_ids": graph_ids,
		"graph_paths": graph_paths,
	}
	var packet := {
		"version": 1,
		"seq": _live_seq,
		"doc_key": doc_key,
		"is_draft": is_draft,
		"match": match_info,
		"fsm_stage_path": fsm_stage_path,
		"partial_graphs": false,
		"graphs_data": graphs_data,
		"has_object_blueprint_id": has_obj_bp_id,
		"object_blueprint_id": obj_bp_id,
	}
	if schema != null:
		packet["schema_data"] = LiveCodec.serialize_schema(schema)
	live_reload_sender.call(packet)


func _push_blend_live_draft(config_path: String, is_global: bool, config: Resource, is_draft: bool) -> void:
	if config == null or not _has_live_session():
		return
	_live_seq += 1
	var blend_stage := LiveCodec.stage_resource(config, "blend_%d" % _live_seq)
	if blend_stage.is_empty():
		return
	var packet := {
		"version": 1,
		"seq": _live_seq,
		"doc_key": "blend:%s" % ("global" if is_global else config_path),
		"is_draft": is_draft,
		"is_global_blend": is_global,
		"blend_stage_path": blend_stage,
		"match": {"blend_config": config_path} if not is_global else {},
	}
	live_reload_sender.call(packet)


func select_runtime_actor(actor_key: String) -> void:
	_selected_runtime_actor = actor_key
	if is_instance_valid(entity_monitor_panel):
		entity_monitor_panel.select_actor(actor_key, false)
	for editor in owners:
		if is_instance_valid(editor) and editor.has_method("select_runtime_actor"):
			editor.select_runtime_actor(actor_key)
	for record in records.values():
		if record.kind == "blueprint" and is_instance_valid(record.view) and record.view.has_method("select_runtime_actor"):
			record.view.select_runtime_actor(actor_key)


func open_runtime_actor_fsm(actor: Dictionary) -> void:
	if actor.is_empty(): return
	var actor_key := String(actor.get("key", ""))
	if not actor_key.is_empty():
		_selected_runtime_actor = actor_key
	var prefab_scene := String(actor.get("prefab_scene", ""))
	var actor_scene := String(actor.get("actor_scene", ""))
	var actor_entity_node := String(actor.get("actor_entity_node", ""))
	var opened: Control = null
	if not prefab_scene.is_empty() and ResourceLoader.exists(prefab_scene):
		opened = open_prefab_path(prefab_scene)
	elif not actor_scene.is_empty() and ResourceLoader.exists(actor_scene):
		opened = open_prefab_path(actor_scene, NodePath(actor_entity_node))
	if is_instance_valid(opened):
		if not _runtime_snapshots.is_empty():
			opened.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
		return
	var profile_res_path := String(actor.get("profile", ""))
	if not profile_res_path.is_empty() and not profile_res_path.contains("::") and ResourceLoader.exists(profile_res_path):
		var profile_res := load(profile_res_path) as Profile
		if profile_res != null:
			opened = open_entity(profile_res, profile_res_path)
			if is_instance_valid(opened) and not _runtime_snapshots.is_empty():
				opened.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
			return
	var fsm_path := String(actor.get("fsm", ""))
	if not fsm_path.is_empty() and ResourceLoader.exists(fsm_path):
		var fsm_res := load(fsm_path) as Definition
		if fsm_res != null:
			opened = open_fsm(fsm_res, fsm_path)
			if is_instance_valid(opened) and not _runtime_snapshots.is_empty():
				opened.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)


func open_runtime_actor_blueprint(actor: Dictionary) -> void:
	if actor.is_empty(): return
	var actor_key := String(actor.get("key", ""))
	if not actor_key.is_empty():
		_selected_runtime_actor = actor_key
	var bp_path := String(actor.get("object_blueprint", ""))
	if bp_path.is_empty() or not ResourceLoader.exists(bp_path): return
	var bp_res := load(bp_path) as Graph
	if bp_res == null: return
	var preferred_owner: Control = null
	var prefab_scene := String(actor.get("prefab_scene", ""))
	var actor_scene := String(actor.get("actor_scene", ""))
	for record in records.values():
		if record.kind == "fsm" and is_instance_valid(record.owner):
			if record.owner.prefab_binding != null:
				var bound_scene := String(record.owner.prefab_binding.scene_path)
				if not bound_scene.is_empty() and (bound_scene == prefab_scene or bound_scene == actor_scene):
					preferred_owner = record.owner
					break
			if not String(actor.get("fsm", "")).is_empty() and record.owner.document_path == String(actor.get("fsm", "")):
				preferred_owner = record.owner
				break
	var view := open_graph(bp_res, bp_path, preferred_owner, "对象蓝图")
	if is_instance_valid(view) and not _runtime_snapshots.is_empty():
		view.set_runtime_snapshots(_runtime_snapshots, _selected_runtime_actor)
