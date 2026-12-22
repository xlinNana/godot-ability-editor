@tool
extends VBoxContainer
## A blueprint tab projects the owner's draft; it never takes ownership of
## the FSM's controls or creates a second editable copy of the graph/schema.

const GraphEditor = preload("res://addons/ability_editor/blueprint/editor/graph_editor.gd")
const BlackboardPanel = preload("res://addons/ability_editor/blueprint/editor/blackboard_panel.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/ability_editor/editor/icon_library.gd")

signal owner_fsm_requested(owner: Control)
signal inspect_requested(resource: Resource)
signal reload_requested
signal runtime_actor_selected(actor_key: String)
signal entity_monitor_requested(actor_key: String)

var owner_editor: Control
var document: Resource
var document_path: String = ""
var editor: Control
var blackboard_panel: Control
## The workspace reparents only the active blackboard into its shared sidebar.
var blackboard_home: Control
var _standalone: bool = false
var _reload_button: Button
var _entity_pill: PanelContainer
var _entity_pill_label: Label
var _status_bar: PanelContainer
var _status: Label
var _status_message: String = ""
var _status_is_error: bool = false
var _surface: StyleBoxFlat
var _debug_bar: PanelContainer
var _debug_badge_pill: PanelContainer
var _debug_badge: Label
var _debug_instances: OptionButton
var _debug_info_label: Label
var _debug_live_label: Label
var _debug_snapshots: Array = []
var _debug_candidates: Array = []
var _debug_selected_actor: String = ""
var _last_handled_event_id: int = -1
var _reparenting: bool = false


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 0)
	_surface = WorkspaceTheme.flat_surface(WorkspaceTheme.BG)

	# Top context ToolbarStrip (sleek Neutral Charcoal Refined single-row bar)
	var context_strip := PanelContainer.new()
	context_strip.theme_type_variation = &"ToolbarStrip"
	add_child(context_strip)

	var context_tools := HBoxContainer.new()
	context_tools.add_theme_constant_override("separation", 6)
	context_strip.add_child(context_tools)

	var validate_btn := Button.new()
	validate_btn.name = "ValidateBlueprintDocButton"
	validate_btn.text = "校验"
	validate_btn.theme_type_variation = &"ToolbarButton"
	validate_btn.focus_mode = Control.FOCUS_NONE
	validate_btn.tooltip_text = "校验当前蓝图 (Ctrl+Shift+K)"
	validate_btn.pressed.connect(func() -> void:
		if is_instance_valid(editor): editor.validate_graph())
	context_tools.add_child(validate_btn)

	_reload_button = Button.new()
	_reload_button.name = "ReloadBlueprintDocument"
	_reload_button.icon = IconLibrary.texture(&"refresh", 14)
	_reload_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_reload_button.custom_minimum_size = Vector2(28, 0)
	_reload_button.theme_type_variation = &"ToolbarButton"
	_reload_button.focus_mode = Control.FOCUS_NONE
	_reload_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_reload_button.tooltip_text = "从磁盘重新加载当前蓝图文件（同步外部修改）。"
	_reload_button.pressed.connect(func() -> void: reload_requested.emit())
	context_tools.add_child(_reload_button)

	context_tools.add_child(VSeparator.new())

	var choose_context := Button.new()
	choose_context.text = "对象配置…"
	choose_context.theme_type_variation = &"ToolbarButton"
	choose_context.focus_mode = Control.FOCUS_NONE
	choose_context.pressed.connect(func() -> void:
		if is_instance_valid(owner_editor): owner_editor._choose_entity_profile(document))
	context_tools.add_child(choose_context)

	var inspect_context := Button.new()
	inspect_context.text = "配置属性"
	inspect_context.theme_type_variation = &"ToolbarButton"
	inspect_context.focus_mode = Control.FOCUS_NONE
	inspect_context.pressed.connect(func() -> void:
		if is_instance_valid(owner_editor) and owner_editor.entity_profile != null: _inspect(owner_editor.entity_profile))
	context_tools.add_child(inspect_context)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	context_tools.add_child(spacer)

	_entity_pill = PanelContainer.new()
	_entity_pill.name = "EntityContextPill"
	_entity_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_entity_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_SUBTLE, Vector2(9, 3)))
	context_tools.add_child(_entity_pill)

	var pill_row := HBoxContainer.new()
	pill_row.add_theme_constant_override("separation", 6)
	_entity_pill.add_child(pill_row)

	var pill_dot := Label.new()
	pill_dot.text = "●"
	pill_dot.add_theme_font_size_override("font_size", 9)
	pill_dot.add_theme_color_override("font_color", WorkspaceTheme.ACCENT)
	pill_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pill_row.add_child(pill_dot)

	_entity_pill_label = Label.new()
	_entity_pill_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_entity_pill_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	pill_row.add_child(_entity_pill_label)

	var context_label := Label.new()
	context_label.name = "EntityContext"
	context_label.theme_type_variation = &"TimelineMutedLabel"
	context_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	context_label.clip_text = true
	context_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	context_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	context_tools.add_child(context_label)

	var split := VBoxContainer.new()
	split.name = "BlueprintDocumentWorkspace"
	split.add_theme_constant_override("separation", 0)
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)

	_build_runtime_debug_bar(split)

	editor = GraphEditor.new()
	editor.name = "BlueprintDocumentEditor"
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(editor)
	editor.canvas.custom_minimum_size.x = 360
	editor._heading.clip_text = true
	editor._heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	editor._heading.custom_minimum_size.x = 80
	editor._heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor.back_requested.connect(_show_owner_fsm)
	editor.inspect_requested.connect(_inspect)
	editor.edit_requested.connect(_edit)

	blackboard_panel = BlackboardPanel.new()
	blackboard_panel.name = "BlueprintDocumentBlackboard"
	blackboard_home = VBoxContainer.new()
	blackboard_home.name = "BlueprintBlackboardParking"
	blackboard_home.hide()
	add_child(blackboard_home)
	blackboard_home.add_child(blackboard_panel)
	blackboard_panel.custom_minimum_size.x = 280
	blackboard_panel.create_requested.connect(_create_blackboard)
	blackboard_panel.edit_requested.connect(_edit)

	_status_bar = PanelContainer.new()
	_status_bar.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG_DEEP, Vector2(10, 4)))
	_status_bar.hide()
	add_child(_status_bar)

	_status = Label.new()
	_status.name = "BlueprintDocumentStatus"
	_status.theme_type_variation = &"TimelineMutedLabel"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_bar.add_child(_status)

	item_rect_changed.connect(queue_redraw)
	visibility_changed.connect(_on_visibility_changed)
	refresh_view()
	set_status(_status_message, _status_is_error)


func get_config_drawer() -> Control:
	return editor.config_drawer if is_instance_valid(editor) else null


func close_config_drawer() -> void:
	if is_instance_valid(editor) and editor.has_method("close_config_drawer"):
		editor.close_config_drawer()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree() and not _reparenting:
		close_config_drawer()


func configure(owning_editor: Control, graph_resource: Resource, path: String, standalone: bool = false) -> void:
	owner_editor = owning_editor
	document = graph_resource
	document_path = path
	_standalone = standalone
	refresh_view()


func _enter_tree() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	queue_redraw()


func _exit_tree() -> void:
	_hide_popups()
	if is_queued_for_deletion():
		close_config_drawer()


func prepare_for_reparent() -> void:
	_reparenting = true
	_hide_popups()
	if is_instance_valid(editor) and editor.has_method("prepare_for_reparent"):
		editor.prepare_for_reparent()


func after_reparent() -> void:
	_reparenting = false
	owner = null
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	theme = WorkspaceTheme.workspace()
	if is_instance_valid(editor) and editor.has_method("after_reparent"):
		editor.after_reparent()
	queue_redraw()


func _hide_popups() -> void:
	if is_instance_valid(_debug_instances):
		var popup := _debug_instances.get_popup()
		if is_instance_valid(popup):
			popup.hide()


func park_blackboard() -> void:
	if not is_instance_valid(blackboard_home) or not is_instance_valid(blackboard_panel): return
	if blackboard_panel.get_parent() != blackboard_home:
		if blackboard_panel.has_method("prepare_for_reparent"):
			blackboard_panel.prepare_for_reparent()
		blackboard_panel.owner = null
		blackboard_panel.reparent(blackboard_home, false)
	blackboard_home.hide()


func refresh_view() -> void:
	if not is_instance_valid(editor) or not is_instance_valid(blackboard_panel): return
	if not is_instance_valid(owner_editor) or document == null:
		editor.hide()
		blackboard_panel.hide()
		set_status("请选择蓝图资源。")
		return
	editor.show()
	blackboard_panel.show()
	var context_label := find_child("EntityContext", true, false) as Label
	var has_profile: bool = owner_editor.entity_profile != null
	var prefab_file := ""
	if owner_editor.prefab_binding != null and not owner_editor.prefab_binding.scene_path.is_empty():
		prefab_file = owner_editor.prefab_binding.scene_path.get_file()
	if is_instance_valid(_entity_pill) and is_instance_valid(_entity_pill_label):
		_entity_pill.visible = has_profile or not prefab_file.is_empty()
		if not prefab_file.is_empty():
			_entity_pill_label.text = "实体: %s" % prefab_file
		elif has_profile:
			_entity_pill_label.text = "实体: %s" % owner_editor.entity_profile.display_name
	if context_label != null:
		if has_profile:
			context_label.text = "%s · %s" % [owner_editor.entity_profile.display_name, "独立蓝图" if _standalone else "对象蓝图"]
		else:
			context_label.text = "未选择对象配置"
	theme = WorkspaceTheme.workspace()
	_surface.bg_color = WorkspaceTheme.BG
	var same_graph: bool = editor.document == document
	var scroll_offset: Vector2 = editor.canvas.scroll_offset
	var pending: Array[Dictionary] = []
	if same_graph: pending = _focused_line_edits()
	var schema: Resource = owner_editor._graph_schema() if _standalone else owner_editor.shared_schema()
	var context: String = document_path.get_file() if not document_path.is_empty() else document.display_name
	editor.set_graph(document, schema, context)
	editor._heading.tooltip_text = document_path if not document_path.is_empty() else document.display_name
	editor.set_back_label("返回 FSM")
	editor._back_button.visible = not _standalone and not owner_editor.document_path.is_empty()
	blackboard_panel.set_schema(schema)
	var profile_path: String = owner_editor.profile_path
	if not _standalone and owner_editor.entity_profile != null:
		profile_path = owner_editor.profile_path
	blackboard_panel.set_runtime_context("" if _standalone else owner_editor.document_path, profile_path, String(document.graph_id))
	blackboard_panel.set_prefab_context(owner_editor.prefab_binding.scene_path if owner_editor.prefab_binding != null else "", String(owner_editor.prefab_binding.node_path) if owner_editor.prefab_binding != null else ".")
	if same_graph:
		editor.canvas.scroll_offset = scroll_offset
		_restore_line_edits(pending)
	_refresh_runtime_debug_overlay()
	queue_redraw()


func refresh_external_catalogs() -> void:
	if is_instance_valid(editor) and editor.has_method("refresh_external_catalogs"):
		editor.refresh_external_catalogs()


func set_reload_enabled(enabled: bool) -> void:
	if is_instance_valid(_reload_button):
		_reload_button.disabled = not enabled


func set_status(message: String, is_error: bool = false) -> void:
	_status_message = message
	_status_is_error = is_error
	if not is_instance_valid(_status): return
	_status.text = message
	var has_msg := not message.is_empty()
	_status.visible = has_msg
	if is_instance_valid(_status_bar):
		_status_bar.visible = has_msg
	_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER if is_error else WorkspaceTheme.MUTED)


func _focused_line_edits() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var fields := [editor._name, editor._key, editor._value, editor._custom_event_key, editor._log_tag]
	if is_instance_valid(editor._sequence_count):
		fields.append(editor._sequence_count.get_line_edit())
	fields.append_array(editor._switch_case_edits)
	fields.append_array(editor._manual_line_edits.values())
	for field in fields:
		if not is_instance_valid(field) or not field.has_focus(): continue
		var has_selection: bool = field.has_selection()
		result.append({"control": field, "input": editor._manual_line_edits.find_key(field),
			"text": field.text, "caret": field.caret_column,
			"from": field.get_selection_from_column() if has_selection else 0,
			"to": field.get_selection_to_column() if has_selection else 0})
	return result


func _restore_line_edits(fields: Array) -> void:
	for entry in fields:
		# Input rows are recreated by set_graph. Resolve the replacement by port.
		var field: LineEdit = editor._manual_line_edits.get(entry.input) if entry.input != null else entry.control
		if not is_instance_valid(field) or not field.editable: continue
		if entry.input != null and field.is_visible_in_tree(): field.grab_focus()
		field.text = entry.text
		field.caret_column = entry.caret
		if entry.from != entry.to: field.select(entry.from, entry.to)


func _edit(resource: Resource, changes: Dictionary, title: String) -> void:
	if not is_instance_valid(owner_editor): return
	owner_editor.edit_node_configuration(resource, changes, title, document)


func _inspect(resource: Resource) -> void:
	if is_instance_valid(editor) and editor.has_method("clear_node_selection"):
		editor.clear_node_selection()
	if is_instance_valid(owner_editor): owner_editor._inspect(resource, document)
	inspect_requested.emit(resource)


func _create_blackboard() -> void:
	if is_instance_valid(editor) and editor.has_method("clear_node_selection"):
		editor.clear_node_selection()
	if is_instance_valid(owner_editor): owner_editor._create_blackboard(document)
	refresh_view()


func _show_owner_fsm() -> void:
	if is_instance_valid(owner_editor): owner_fsm_requested.emit(owner_editor)


func handle_shortcut(event: InputEventKey) -> bool:
	if event == null or not event.pressed or event.echo or not is_instance_valid(editor):
		return false
	if event.keycode == KEY_ESCAPE and not event.ctrl_pressed and not event.meta_pressed and not event.alt_pressed:
		if editor.has_method("handle_escape") and editor.handle_escape():
			_last_handled_event_id = event.get_instance_id()
			return true
	if event.shift_pressed and (event.ctrl_pressed or event.meta_pressed) and event.keycode == KEY_K:
		_last_handled_event_id = event.get_instance_id()
		editor.validate_graph()
		return true
	return false


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree(): return
	if not event is InputEventKey: return
	if event.get_instance_id() == _last_handled_event_id: return
	if handle_shortcut(event):
		var vp := get_viewport()
		if vp != null: vp.set_input_as_handled()


func _draw() -> void:
	if _surface != null: draw_style_box(_surface, Rect2(Vector2.ZERO, size))


func _build_runtime_debug_bar(parent: VBoxContainer) -> void:
	_debug_bar = PanelContainer.new()
	_debug_bar.name = "BlueprintRuntimeDebugBar"
	_debug_bar.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE_ELEVATED, Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.35), Vector2(10, 5)))
	_debug_bar.hide()
	parent.add_child(_debug_bar)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_debug_bar.add_child(row)

	_debug_badge_pill = PanelContainer.new()
	_debug_badge_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_debug_badge_pill)

	_debug_badge = Label.new()
	_debug_badge.text = "● 蓝图运行调试"
	_debug_badge.add_theme_font_size_override("font_size", 11)
	_debug_badge_pill.add_child(_debug_badge)
	_set_debug_pill_style(WorkspaceTheme.WARNING)

	_debug_instances = OptionButton.new()
	_debug_instances.custom_minimum_size.x = 180
	_debug_instances.fit_to_longest_item = false
	_debug_instances.clip_text = true
	_debug_instances.tooltip_text = "选择正在运行此蓝图的实体实例"
	_debug_instances.item_selected.connect(func(index: int) -> void:
		if index >= 0 and index < _debug_candidates.size():
			_debug_selected_actor = String(_debug_candidates[index].get("key", ""))
			runtime_actor_selected.emit(_debug_selected_actor)
			if is_instance_valid(blackboard_panel):
				blackboard_panel.select_runtime_instance(_debug_selected_actor)
			_refresh_runtime_debug_overlay())
	row.add_child(_debug_instances)

	row.add_child(VSeparator.new())

	_debug_info_label = Label.new()
	_debug_info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_debug_info_label.clip_text = true
	_debug_info_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_debug_info_label.add_theme_font_size_override("font_size", 12)
	_debug_info_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	row.add_child(_debug_info_label)

	_debug_live_label = Label.new()
	_debug_live_label.add_theme_font_size_override("font_size", 11)
	_debug_live_label.hide()
	row.add_child(_debug_live_label)

	var monitor_btn := Button.new()
	monitor_btn.text = "实体监控"
	monitor_btn.theme_type_variation = &"ToolbarButton"
	monitor_btn.tooltip_text = "打开独立实体监控窗口（属性、Tag、Buff、蓝图变量）"
	monitor_btn.pressed.connect(func() -> void: entity_monitor_requested.emit(_debug_selected_actor))
	row.add_child(monitor_btn)


func _set_debug_pill_style(accent: Color) -> void:
	if is_instance_valid(_debug_badge):
		_debug_badge.add_theme_color_override("font_color", accent)
	if is_instance_valid(_debug_badge_pill):
		var bg := Color(accent.r, accent.g, accent.b, 0.14)
		var border := Color(accent.r, accent.g, accent.b, 0.38)
		_debug_badge_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(bg, border, Vector2(9, 2)))


func set_runtime_snapshots(actors: Array, preferred_actor_key: String = "") -> void:
	_debug_snapshots = actors.duplicate(true)
	if not _debug_candidates is Array: _debug_candidates = []
	if not _debug_selected_actor is String: _debug_selected_actor = ""
	if is_instance_valid(blackboard_panel):
		blackboard_panel.set_runtime_snapshots(actors)
	_debug_candidates.clear()
	for actor in _debug_snapshots:
		if not actor is Dictionary: continue
		if _matches_runtime_actor(actor):
			_debug_candidates.append(actor)
	if not preferred_actor_key.is_empty():
		for candidate in _debug_candidates:
			if String(candidate.get("key", "")) == preferred_actor_key:
				_debug_selected_actor = preferred_actor_key
				break
	var found := false
	for candidate in _debug_candidates:
		if String(candidate.get("key", "")) == _debug_selected_actor:
			found = true
			break
	if not found:
		_debug_selected_actor = String(_debug_candidates[0].get("key", "")) if not _debug_candidates.is_empty() else ""
	if is_instance_valid(_debug_instances):
		_debug_instances.clear()
		for i in range(_debug_candidates.size()):
			var actor: Dictionary = _debug_candidates[i]
			var caption := "%s%s" % [String(actor.get("name", actor.get("path", "实体"))), "（暂停）" if bool(actor.get("paused", false)) else ""]
			_debug_instances.add_item(caption)
			_debug_instances.set_item_tooltip(i, String(actor.get("path", "")))
			if String(actor.get("key", "")) == _debug_selected_actor:
				_debug_instances.select(i)
	if is_instance_valid(blackboard_panel) and not _debug_selected_actor.is_empty():
		blackboard_panel.select_runtime_instance(_debug_selected_actor)
	_refresh_runtime_debug_overlay()


func select_runtime_actor(actor_key: String) -> void:
	if actor_key.is_empty(): return
	for i in range(_debug_candidates.size()):
		if String(_debug_candidates[i].get("key", "")) == actor_key:
			_debug_selected_actor = actor_key
			if is_instance_valid(_debug_instances) and i < _debug_instances.item_count:
				_debug_instances.select(i)
			if is_instance_valid(blackboard_panel):
				blackboard_panel.select_runtime_instance(actor_key)
			_refresh_runtime_debug_overlay()
			return


func set_live_reload_status(text: String, is_error: bool = false, tooltip: String = "") -> void:
	if not is_instance_valid(_debug_live_label):
		return
	if text.is_empty():
		_debug_live_label.hide()
		_debug_live_label.text = ""
		_debug_live_label.tooltip_text = ""
		return
	_debug_live_label.text = text
	_debug_live_label.tooltip_text = tooltip if not tooltip.is_empty() else text
	_debug_live_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER if is_error else WorkspaceTheme.WARNING.lightened(0.2))
	_debug_live_label.show()


func _matches_runtime_actor(actor: Dictionary) -> bool:
	if document == null: return false
	var gid := String(document.graph_id)
	if not gid.is_empty():
		var graphs: Array = actor.get("graphs", [])
		for item in graphs:
			if String(item) == gid: return true
	if not document_path.is_empty():
		if String(actor.get("object_blueprint", "")) == document_path:
			return true
		var paths: Dictionary = actor.get("graph_paths", {})
		for path_val in paths.values():
			if String(path_val) == document_path: return true
	if is_instance_valid(owner_editor):
		if owner_editor.prefab_binding != null and not owner_editor.prefab_binding.scene_path.is_empty():
			if String(actor.get("prefab_scene", "")) == owner_editor.prefab_binding.scene_path or String(actor.get("actor_scene", "")) == owner_editor.prefab_binding.scene_path:
				return true
	return false


func _selected_runtime_actor() -> Dictionary:
	if not _debug_candidates is Array: return {}
	for candidate in _debug_candidates:
		if String(candidate.get("key", "")) == _debug_selected_actor:
			return candidate
	return {}


func _refresh_runtime_debug_overlay() -> void:
	if not is_instance_valid(editor): return
	var actor := _selected_runtime_actor()
	if actor.is_empty() or document == null:
		if is_instance_valid(_debug_bar): _debug_bar.hide()
		editor.clear_runtime_trace()
		return
	if is_instance_valid(_debug_bar): _debug_bar.show()
	var gid := String(document.graph_id)
	var bp_state: Dictionary = actor.get("blueprint", {})
	var traces: Dictionary = bp_state.get("traces", {})
	var trace: Dictionary = traces.get(gid, {}) if traces is Dictionary else {}
	if trace.is_empty() and not document_path.is_empty():
		var paths: Dictionary = actor.get("graph_paths", {})
		for key_gid in paths:
			if String(paths[key_gid]) == document_path and traces.has(key_gid):
				trace = traces[key_gid]
				break
	if trace.is_empty():
		editor.clear_runtime_trace()
		_debug_badge.text = "● 等待触发"
		_set_debug_pill_style(WorkspaceTheme.MUTED)
		_debug_info_label.text = "等待触发（尚无执行轨迹）"
		return
	var paused := bool(actor.get("paused", false))
	var is_active := bool(trace.get("active", false))
	editor.set_runtime_trace(trace, int(actor.get("time_msec", 0)), paused)
	if paused:
		_debug_badge.text = "⏸ 已暂停"
		_set_debug_pill_style(WorkspaceTheme.WARNING)
	elif is_active:
		_debug_badge.text = "● 蓝图活跃中"
		_set_debug_pill_style(WorkspaceTheme.SUCCESS)
	else:
		_debug_badge.text = "● 近期已退出"
		_set_debug_pill_style(WorkspaceTheme.WARNING)
	var last_event := String(trace.get("last_event", ""))
	var last_node := String(trace.get("last_node_id", ""))
	var active_text := "活跃中" if is_active else "近期已退出"
	var data_count: int = (trace.get("data_edges", {}) as Dictionary).size()
	var flow_count: int = (trace.get("flow_edges", {}) as Dictionary).size()
	_debug_info_label.text = "%s · 入口: %s · 节点: %s · 执行线 %d / 传值线 %d" % [
		active_text,
		last_event if not last_event.is_empty() else "—",
		last_node if not last_node.is_empty() else "—",
		flow_count,
		data_count,
	]
