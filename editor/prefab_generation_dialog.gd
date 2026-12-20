@tool
extends ConfirmationDialog
## Collects the small set of project choices before creating a standalone scene.
## The generator owns validation and saving; this dialog never edits the source.

const Generator = preload("res://addons/ability_editor/editor/entity_prefab_generator.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")

signal generated(result: Dictionary)

var source_field: LineEdit
var directory_field: LineEdit
var fsm_directory_field: LineEdit
var blueprint_directory_field: LineEdit
var name_field: LineEdit
var template_picker: OptionButton
var radius_field: SpinBox
var height_field: SpinBox
var speed_field: SpinBox
var fsm_picker: EditorResourcePicker
var object_blueprint_picker: EditorResourcePicker
var last_result: Dictionary = {}

var _generator: RefCounted = Generator.new()
var _directory_dialog: EditorFileDialog
var _directory_target: LineEdit
var _directory_browse_buttons: Dictionary = {}
var _target_label: Label
var _fsm_target_label: Label
var _fsm_role_label: Label
var _blueprint_target_label: Label
var _blueprint_role_label: Label
var _preview_badge_panel: PanelContainer
var _preview_badge: Label
var _status_label: Label
var _advanced_panel: PanelContainer
var _advanced_box: VBoxContainer
var _advanced_toggle: CheckButton
var _advanced_hint: Label
var _character_box: VBoxContainer
var _template_note: Label
var _built: bool = false


func _ready() -> void:
	_build_ui()


func _build_ui() -> void:
	if _built: return
	_built = true
	title = "一键生成实体配置"
	min_size = Vector2i(660, 0)
	dialog_hide_on_ok = false
	theme = WorkspaceTheme.workspace()
	add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, 0, Vector2(18, 16)))

	var ok_btn := get_ok_button()
	ok_btn.text = "生成预制体"
	ok_btn.theme_type_variation = &"TimelinePrimaryButton"
	ok_btn.custom_minimum_size = Vector2(96, 30)

	var cancel_btn := get_cancel_button()
	cancel_btn.text = "取消"
	cancel_btn.custom_minimum_size = Vector2(72, 30)

	confirmed.connect(_on_confirmed)

	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 12)
	add_child(content)

	# Streamlined 2-column form
	var fields := GridContainer.new()
	fields.columns = 2
	fields.add_theme_constant_override("h_separation", 14)
	fields.add_theme_constant_override("v_separation", 9)
	content.add_child(fields)

	_add_caption(fields, "源模型")
	var source_row := HBoxContainer.new()
	source_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	source_row.add_theme_constant_override("separation", 6)
	fields.add_child(source_row)

	source_field = LineEdit.new()
	source_field.editable = false
	source_field.custom_minimum_size.y = 30
	source_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	source_field.add_theme_font_override("font", WorkspaceTheme.mono_font())
	source_field.add_theme_font_size_override("font_size", 12)
	source_row.add_child(source_field)

	var ro_pill := PanelContainer.new()
	ro_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ro_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_SUBTLE, Vector2(7, 3)))
	source_row.add_child(ro_pill)
	var ro_lbl := Label.new()
	ro_lbl.text = "只读"
	ro_lbl.add_theme_font_size_override("font_size", 11)
	ro_lbl.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	ro_pill.add_child(ro_lbl)

	_add_caption(fields, "生成模板")
	template_picker = OptionButton.new()
	template_picker.custom_minimum_size.y = 30
	template_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	template_picker.add_item("普通实体（逻辑 / 表现）")
	template_picker.add_item("物理角色（碰撞 / 移动）")
	template_picker.item_selected.connect(_template_changed)
	fields.add_child(template_picker)

	_add_caption(fields, "预制体目录")
	directory_field = _add_directory_field(fields, "res://Assets/Prefabs", "选择预制体目录")

	_add_caption(fields, "FSM 目录")
	fsm_directory_field = _add_directory_field(fields, "res://Assets/FSM", "选择 FSM 目录")

	_add_caption(fields, "蓝图目录")
	blueprint_directory_field = _add_directory_field(fields, "res://Assets/Blueprints", "选择对象蓝图目录")

	_add_caption(fields, "实体名称")
	name_field = LineEdit.new()
	name_field.placeholder_text = "例如 Player_C1"
	name_field.tooltip_text = "生成同名 .tscn 场景；无需填写扩展名。"
	name_field.custom_minimum_size.y = 30
	name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_field.text_changed.connect(_fields_changed)
	fields.add_child(name_field)

	# Compact inline physics parameter row (shown for physical character template)
	_character_box = VBoxContainer.new()
	_character_box.add_theme_constant_override("separation", 6)
	content.add_child(_character_box)

	var physics_row := HBoxContainer.new()
	physics_row.add_theme_constant_override("separation", 14)
	_character_box.add_child(physics_row)

	_add_caption(physics_row, "物理参数")

	var param_cells := HBoxContainer.new()
	param_cells.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	param_cells.add_theme_constant_override("separation", 8)
	physics_row.add_child(param_cells)

	radius_field = _add_inline_number(param_cells, "胶囊半径", 0.35, 0.01, 100.0, " m")
	height_field = _add_inline_number(param_cells, "胶囊高度", 1.70, 0.02, 200.0, " m")
	speed_field = _add_inline_number(param_cells, "移动速度", 4.5, 0.0, 100.0, " m/s")

	_template_note = _add_note(content, "")
	_template_note.theme_type_variation = &"TimelineMutedLabel"

	content.add_child(HSeparator.new())

	# Collapsible optional behavior resources section
	var adv_header := HBoxContainer.new()
	adv_header.add_theme_constant_override("separation", 8)
	content.add_child(adv_header)

	_advanced_toggle = CheckButton.new()
	_advanced_toggle.text = "可选行为资源（留空自动创建）"
	_advanced_toggle.focus_mode = Control.FOCUS_NONE
	_advanced_toggle.toggled.connect(_toggle_advanced)
	adv_header.add_child(_advanced_toggle)

	var adv_spacer := Control.new()
	adv_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	adv_header.add_child(adv_spacer)

	_advanced_hint = Label.new()
	_advanced_hint.text = "未展开 · 使用默认空白模板"
	_advanced_hint.theme_type_variation = &"TimelineMutedLabel"
	_advanced_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	adv_header.add_child(_advanced_hint)

	_advanced_panel = PanelContainer.new()
	_advanced_panel.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2(12, 10)))
	_advanced_panel.visible = false
	content.add_child(_advanced_panel)

	_advanced_box = VBoxContainer.new()
	_advanced_box.add_theme_constant_override("separation", 8)
	_advanced_panel.add_child(_advanced_box)

	fsm_picker = _add_resource_picker(_advanced_box, "FSM", "PXFsmDefinition")
	object_blueprint_picker = _add_resource_picker(_advanced_box, "对象蓝图", "PXBlueprintGraph")
	fsm_picker.resource_changed.connect(_behavior_resource_changed)
	object_blueprint_picker.resource_changed.connect(_behavior_resource_changed)

	var adv_note := _add_note(_advanced_box, "已有独立资源保留文件引用；新建或内嵌资源保存到指定目录。行为所需的能力组件可在预制体中配置。")
	adv_note.theme_type_variation = &"TimelineMutedLabel"

	# Integrated tonal output preview block
	var preview_panel := PanelContainer.new()
	preview_panel.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_LG, Vector2(14, 11)))
	content.add_child(preview_panel)

	var preview_box := VBoxContainer.new()
	preview_box.add_theme_constant_override("separation", 7)
	preview_panel.add_child(preview_box)

	var preview_hdr := HBoxContainer.new()
	preview_hdr.add_theme_constant_override("separation", 8)
	preview_box.add_child(preview_hdr)

	var preview_title := Label.new()
	preview_title.text = "将生成以下 3 个资源文件"
	preview_title.theme_type_variation = &"SectionTitle"
	preview_title.add_theme_font_size_override("font_size", 12)
	preview_hdr.add_child(preview_title)

	var preview_spacer := Control.new()
	preview_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_hdr.add_child(preview_spacer)

	_preview_badge_panel = PanelContainer.new()
	_preview_badge_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_preview_badge_panel.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SUCCESS_SOFT, Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.35), Vector2(8, 2)))
	preview_hdr.add_child(_preview_badge_panel)

	_preview_badge = Label.new()
	_preview_badge.text = "路径可用"
	_preview_badge.add_theme_font_size_override("font_size", 11)
	_preview_badge.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_preview_badge_panel.add_child(_preview_badge)

	preview_box.add_child(HSeparator.new())

	var prefab_row := _add_preview_row(preview_box, "实体预制体")
	_target_label = prefab_row.path

	var fsm_row := _add_preview_row(preview_box, "战斗状态机")
	_fsm_target_label = fsm_row.path
	_fsm_role_label = fsm_row.role

	var bp_row := _add_preview_row(preview_box, "对象蓝图")
	_blueprint_target_label = bp_row.path
	_blueprint_role_label = bp_row.role

	var footer_note := _add_note(content, "预制体统一管理对象配置，共享黑板内嵌随预制体保存；新建 FSM 与对象蓝图分别保存为独立 .tres 文件。")
	footer_note.theme_type_variation = &"TimelineMutedLabel"

	_status_label = _add_note(content, "")
	_status_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_status_label.visible = false

	_directory_dialog = EditorFileDialog.new()
	_directory_dialog.title = "选择预制体输出目录"
	_directory_dialog.access = EditorFileDialog.ACCESS_RESOURCES
	_directory_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
	_directory_dialog.dir_selected.connect(_directory_selected)
	add_child(_directory_dialog)

	_template_changed(0)
	_fields_changed("")


func _add_inline_number(parent: Control, caption: String, initial: float, minimum: float, maximum: float, unit_suffix: String) -> SpinBox:
	var cell := PanelContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_SM, Vector2(8, 2)))
	parent.add_child(cell)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 6)
	cell.add_child(hbox)

	var lbl := Label.new()
	lbl.text = caption
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hbox.add_child(lbl)

	var field := SpinBox.new()
	field.min_value = minimum
	field.max_value = maximum
	field.step = 0.01
	field.value = initial
	field.suffix = unit_suffix
	field.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	field.custom_minimum_size = Vector2(76, 26)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var line_edit := field.get_line_edit()
	if line_edit != null:
		line_edit.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		line_edit.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		line_edit.add_theme_stylebox_override("read_only", StyleBoxEmpty.new())
		line_edit.add_theme_font_override("font", WorkspaceTheme.mono_font())
		line_edit.add_theme_font_size_override("font_size", 12)
	hbox.add_child(field)
	return field


func _add_preview_row(parent: Control, role_text: String) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)

	var path_lbl := Label.new()
	path_lbl.add_theme_font_override("font", WorkspaceTheme.mono_font())
	path_lbl.add_theme_font_size_override("font_size", 12)
	path_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	path_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	path_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(path_lbl)

	var role_lbl := Label.new()
	role_lbl.text = role_text
	role_lbl.add_theme_font_size_override("font_size", 11)
	role_lbl.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	row.add_child(role_lbl)

	return {"path": path_lbl, "role": role_lbl}


func _template_changed(index: int) -> void:
	_character_box.visible = index == 1
	_update_speed_field()
	reset_size()


func _update_speed_field() -> void:
	if speed_field == null: return
	var uses_default_fsm := fsm_picker == null or fsm_picker.edited_resource == null
	speed_field.editable = uses_default_fsm
	speed_field.tooltip_text = "仅用于自动创建的移动动作。已有 FSM 保持不变，请在动作中配置移动策略区间。" if not uses_default_fsm else "自动创建的移动动作使用此速度；可在动作时间轴的移动策略中调整。"
	_template_note.text = "仅生成模型与行为配置，不包含碰撞、移动或输入控制。需要作为可移动角色使用时请选择物理角色模板。"
	if template_picker.selected == 1:
		_template_note.text = "包含碰撞体、移动组件和只读移动反馈；控制权由场景分配，不自动接管键盘。"
		_template_note.text += " 默认 FSM 支持输入移动，动画需自行绑定。" if uses_default_fsm else " 已选 FSM 保持不变，请在动作中配置移动策略区间。"


func _add_directory_field(parent: Control, default_directory: String, dialog_title: String) -> LineEdit:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)

	var field := LineEdit.new()
	field.text = default_directory
	field.tooltip_text = "项目内的 res:// 目录；不存在时会自动创建。"
	field.custom_minimum_size.y = 30
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_override("font", WorkspaceTheme.mono_font())
	field.add_theme_font_size_override("font_size", 12)
	field.text_changed.connect(_fields_changed)
	row.add_child(field)

	var browse := Button.new()
	browse.text = "浏览…"
	browse.focus_mode = Control.FOCUS_NONE
	browse.custom_minimum_size = Vector2(62, 30)
	browse.pressed.connect(_browse_directory.bind(field, dialog_title))
	row.add_child(browse)
	_directory_browse_buttons[field] = browse
	return field


func _add_caption(parent: Control, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.custom_minimum_size.x = 84
	label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	parent.add_child(label)


func _add_note(parent: Control, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 580
	parent.add_child(label)
	return label


func _add_resource_picker(parent: Control, caption: String, resource_type: String) -> EditorResourcePicker:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	parent.add_child(row)
	_add_caption(row, caption)
	var picker := EditorResourcePicker.new()
	picker.base_type = resource_type
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(picker)
	return picker


func open_for_source(path: String) -> void:
	_build_ui()
	last_result = {}
	source_field.text = path
	source_field.tooltip_text = path
	name_field.text = path.get_file().get_basename()
	fsm_picker.edited_resource = null
	object_blueprint_picker.edited_resource = null
	template_picker.select(0)
	radius_field.value = 0.35
	height_field.value = 1.7
	speed_field.value = 4.5
	_template_changed(0)
	_advanced_toggle.button_pressed = false
	_toggle_advanced(false)
	_status_label.text = ""
	_status_label.visible = false
	_fields_changed("")
	popup_centered(Vector2i(680, 0))
	name_field.grab_focus()
	name_field.select_all()


func _toggle_advanced(expanded: bool) -> void:
	if is_instance_valid(_advanced_panel):
		_advanced_panel.visible = expanded
	if is_instance_valid(_advanced_hint):
		_advanced_hint.text = "已展开 · 可绑定现有独立资源" if expanded else "未展开 · 使用默认空白模板"
	reset_size()


func _fields_changed(_value: String) -> void:
	if not is_instance_valid(_target_label): return
	var directory := directory_field.text.strip_edges()
	var entity_name := name_field.text.strip_edges()
	var fsm_path := _independent_resource_path(fsm_picker.edited_resource)
	var blueprint_path := _independent_resource_path(object_blueprint_picker.edited_resource)
	_set_directory_reused(fsm_directory_field, not fsm_path.is_empty())
	_set_directory_reused(blueprint_directory_field, not blueprint_path.is_empty())

	var name_display := entity_name if not entity_name.is_empty() else "<未命名>"
	_target_label.text = directory.path_join(name_display + ".tscn")
	_target_label.tooltip_text = _target_label.text

	if not fsm_path.is_empty():
		_fsm_target_label.text = fsm_path
		_fsm_role_label.text = "保留引用"
	else:
		_fsm_target_label.text = fsm_directory_field.text.strip_edges().path_join(name_display + "_fsm.tres")
		_fsm_role_label.text = "战斗状态机"
	_fsm_target_label.tooltip_text = _fsm_target_label.text

	if not blueprint_path.is_empty():
		_blueprint_target_label.text = blueprint_path
		_blueprint_role_label.text = "保留引用"
	else:
		_blueprint_target_label.text = blueprint_directory_field.text.strip_edges().path_join(name_display + "_blueprint.tres")
		_blueprint_role_label.text = "对象蓝图"
	_blueprint_target_label.tooltip_text = _blueprint_target_label.text

	var invalid := directory.is_empty() or entity_name.is_empty() \
		or (fsm_path.is_empty() and fsm_directory_field.text.strip_edges().is_empty()) \
		or (blueprint_path.is_empty() and blueprint_directory_field.text.strip_edges().is_empty())
	get_ok_button().disabled = invalid

	if is_instance_valid(_preview_badge) and is_instance_valid(_preview_badge_panel):
		if invalid:
			_preview_badge.text = "请补全必填项"
			_preview_badge.add_theme_color_override("font_color", WorkspaceTheme.WARNING)
			_preview_badge_panel.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.WARNING_SOFT, Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.35), Vector2(8, 2)))
		else:
			_preview_badge.text = "路径可用"
			_preview_badge.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
			_preview_badge_panel.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SUCCESS_SOFT, Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.35), Vector2(8, 2)))

	if is_instance_valid(_status_label): _status_label.visible = false


func _independent_resource_path(resource: Resource) -> String:
	return resource.resource_path if _generator.is_external_behavior(resource) else ""


func _set_directory_reused(field: LineEdit, reused: bool) -> void:
	field.editable = not reused
	field.tooltip_text = "已绑定独立文件，保留原文件引用。" if reused else "项目内的 res:// 目录；不存在时会自动创建。"
	var browse: Button = _directory_browse_buttons[field]
	browse.disabled = reused


func _behavior_resource_changed(_resource: Resource) -> void:
	_update_speed_field()
	_fields_changed("")


func _browse_directory(field: LineEdit, dialog_title: String) -> void:
	if not field.editable: return
	_directory_target = field
	_directory_dialog.title = dialog_title
	var directory := field.text.strip_edges()
	_directory_dialog.current_dir = directory if DirAccess.dir_exists_absolute(directory) else "res://"
	_directory_dialog.popup_centered_ratio(0.7)


func _directory_selected(directory: String) -> void:
	if not is_instance_valid(_directory_target): return
	_directory_target.text = directory
	_fields_changed(directory)


func _on_confirmed() -> void:
	get_ok_button().disabled = true
	last_result = _generator.generate(source_field.text, directory_field.text.strip_edges(), name_field.text.strip_edges(), {
		"fsm_definition": fsm_picker.edited_resource,
		"object_blueprint": object_blueprint_picker.edited_resource,
	}, {
		"fsm_directory": fsm_directory_field.text.strip_edges(),
		"blueprint_directory": blueprint_directory_field.text.strip_edges(),
	}, {"enabled": true, "radius": radius_field.value, "height": height_field.value,
		"move_speed": speed_field.value} if template_picker.selected == 1 else {})
	get_ok_button().disabled = false
	if not last_result.get("ok", false):
		_status_label.text = last_result.get("error", "生成失败，请检查源模型和输出目录。")
		_status_label.visible = true
		reset_size()
		return
	hide()
	generated.emit(last_result)
