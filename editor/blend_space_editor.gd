@tool
extends VBoxContainer
## Authored blend data uses the document history. Preview values stay local.

const Canvas = preload("res://addons/ability_editor/editor/blend_space_canvas.gd")
const Preview = preload("res://addons/ability_editor/editor/animation_preview.gd")
const Catalog = preload("res://addons/ability_editor/editor/animation_catalog.gd")
const Signature = preload("res://addons/ability_editor/editor/document_signature.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const Point = preload("res://addons/ability_editor/resources/blend_point_2d.gd")

const _TRASH_SVG := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M3 4.5h10M6 4.5V3h4v1.5M5 4.5l.6 8.5h4.8L11 4.5" fill="none" stroke="#ffffff" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>'
static var _trash_icon: Texture2D

signal timeline_requested
signal save_requested
signal undo_requested(redo: bool)
var state: Resource
var entity_profile: Resource
var apply_edit: Callable
var canvas: Control
var preview: Control
var preview_position := Vector2.ZERO
var _key := ""
var _selected := -1
var _context_label: Label
var _points_title: Label
var _x_parameter: OptionButton
var _y_parameter: OptionButton
var _blend_key_edit: LineEdit
var _point_choice: OptionButton
var _animation_choice: OptionButton
var _point_x: SpinBox
var _point_y: SpinBox
var _preview_x: SpinBox
var _preview_y: SpinBox
var _bounds: Array[SpinBox] = []
var _status: Label
var _footer_dot: Label
var _footer_status: Label
var _preview_coord_label: Label
var _play_btn: Button
var _loop_btn: Button
var _phase_label: Label
var _frame_slider: HSlider
var _weights_list: VBoxContainer
var _parameter_keys: Array[StringName] = []
var _animation_names := PackedStringArray()
var _delete: Button
var _refresh_elapsed := 0.0
var _split: HSplitContainer
var _right_split: HSplitContainer
var _settings_scroll: ScrollContainer
var _was_playing_before_suspend: bool = false
var _saved_split_offset: int = 0
var _saved_right_split_offset: int = 0
var _saved_scroll: Vector2i = Vector2i.ZERO
var _has_reparent_state: bool = false
var _reparent_revision: int = 0


class _WeightRow extends Control:
	var label_text: String = ""
	var weight: float = 0.0
	var is_primary: bool = false

	func _init() -> void:
		custom_minimum_size = Vector2(0, 26)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		var w_clamped := clampf(weight, 0.0, 1.0)
		if w_clamped > 0.001:
			var fill_col := Color(WorkspaceTheme.ACCENT_FILL.r, WorkspaceTheme.ACCENT_FILL.g, WorkspaceTheme.ACCENT_FILL.b, 0.24 if is_primary else 0.14)
			draw_rect(Rect2(rect.position, Vector2(rect.size.x * w_clamped, rect.size.y)), fill_col)
		var font := get_theme_font("font", "Label")
		if font == null:
			font = ThemeDB.fallback_font
		var mono := WorkspaceTheme.mono_font()
		var y_base := (size.y - font.get_height(12)) * 0.5 + font.get_ascent(12)
		var val_text := "%.2f" % w_clamped
		var val_w := mono.get_string_size(val_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		var name_col := WorkspaceTheme.TEXT if is_primary else WorkspaceTheme.TEXT_SECONDARY
		var val_col := WorkspaceTheme.FSM_BLEND if w_clamped >= 0.25 else WorkspaceTheme.MUTED
		draw_string(font, Vector2(10.0, y_base), label_text, HORIZONTAL_ALIGNMENT_LEFT, maxf(24.0, size.x - val_w - 28.0), 12, name_col)
		draw_string(mono, Vector2(size.x - val_w - 10.0, y_base), val_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, val_col)


static func _get_trash_icon() -> Texture2D:
	if _trash_icon == null:
		var img := Image.new()
		if img.load_svg_from_string(_TRASH_SVG, 1.75) == OK:
			var tex := ImageTexture.create_from_image(img)
			tex.set_size_override(Vector2i(14, 14))
			_trash_icon = tex
	return _trash_icon


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 0)
	if not visibility_changed.is_connected(_on_visibility_changed):
		visibility_changed.connect(_on_visibility_changed)

	# --- Decluttered Top Toolbar ---
	var toolbar_strip := PanelContainer.new()
	toolbar_strip.name = "BlendToolbarStrip"
	toolbar_strip.theme_type_variation = "ToolbarStrip"
	add_child(toolbar_strip)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 6)
	toolbar_strip.add_child(toolbar)

	_button(toolbar, "保存 FSM", "SaveBlendSpace", func() -> void: save_requested.emit(), "TimelinePrimaryButton")
	toolbar.add_child(_make_vsep())
	_button(toolbar, "撤销", "UndoBlendSpace", func() -> void: undo_requested.emit(false), "ToolbarButton")
	_button(toolbar, "重做", "RedoBlendSpace", func() -> void: undo_requested.emit(true), "ToolbarButton")
	toolbar.add_child(_make_vsep())
	_button(toolbar, "编辑动作时间轴", "EditBlendTimeline", func() -> void: timeline_requested.emit(), "ToolbarButton")

	var tb_spacer := Control.new()
	tb_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(tb_spacer)

	_context_label = Label.new()
	_context_label.name = "BlendContextStatus"
	_context_label.theme_type_variation = "TimelineMutedLabel"
	_context_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	_context_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	toolbar.add_child(_context_label)

	# --- Main 3-Column Body ---
	var body_stack := VBoxContainer.new()
	body_stack.add_theme_constant_override("separation", 0)
	body_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(body_stack)

	_split = HSplitContainer.new()
	_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.add_theme_constant_override("separation", 1)
	body_stack.add_child(_split)

	# --- Left Settings Column ---
	var left_panel := PanelContainer.new()
	left_panel.name = "BlendSettingsColumn"
	left_panel.custom_minimum_size.x = 276
	left_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left_style := WorkspaceTheme.flat_surface(WorkspaceTheme.SURFACE)
	left_style.border_color = WorkspaceTheme.BORDER_SUBTLE
	left_style.border_width_right = 1
	left_panel.add_theme_stylebox_override("panel", left_style)
	_split.add_child(left_panel)

	var left_vbox := VBoxContainer.new()
	left_vbox.add_theme_constant_override("separation", 0)
	left_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_panel.add_child(left_vbox)

	_settings_scroll = ScrollContainer.new()
	_settings_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_settings_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_settings_scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	left_vbox.add_child(_settings_scroll)

	var settings_margin := MarginContainer.new()
	settings_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_margin.add_theme_constant_override("margin_left", 12)
	settings_margin.add_theme_constant_override("margin_right", 12)
	settings_margin.add_theme_constant_override("margin_top", 12)
	settings_margin.add_theme_constant_override("margin_bottom", 12)
	_settings_scroll.add_child(settings_margin)

	var settings := VBoxContainer.new()
	settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings.add_theme_constant_override("separation", 12)
	settings_margin.add_child(settings)

	# Section 1: 坐标轴
	var axes_sec := VBoxContainer.new()
	axes_sec.name = "BlendAxesCard"
	axes_sec.add_theme_constant_override("separation", 6)
	settings.add_child(axes_sec)
	_section_title(axes_sec, "坐标轴")

	var axes_card := PanelContainer.new()
	axes_card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2.ZERO))
	axes_sec.add_child(axes_card)
	var axes_rows := VBoxContainer.new()
	axes_rows.add_theme_constant_override("separation", 0)
	axes_card.add_child(axes_rows)

	var key_row := HBoxContainer.new()
	key_row.add_theme_constant_override("separation", 8)
	key_row.add_child(_row_label("融合标识键"))
	_blend_key_edit = LineEdit.new()
	_blend_key_edit.name = "BlendSpaceKeyEdit"
	_blend_key_edit.placeholder_text = "如 RUN"
	_blend_key_edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_blend_key_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_blend_key_edit.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_blend_key_edit.add_theme_color_override("font_color", WorkspaceTheme.ACCENT)
	_blend_key_edit.tooltip_text = "混合空间在动画融合配置表中的确定性匹配键（不可含空白字符或 *）。"
	_blend_key_edit.text_submitted.connect(func(_text: String) -> void: _commit_blend_key())
	_blend_key_edit.focus_exited.connect(_commit_blend_key)
	key_row.add_child(_blend_key_edit)
	axes_rows.add_child(_wrap_row(key_row))
	axes_rows.add_child(_make_hairline())

	_x_parameter = _parameter_row(axes_rows, "X 参数", "BlendXParameter", true)
	axes_rows.add_child(_make_hairline())
	_y_parameter = _parameter_row(axes_rows, "Y 参数", "BlendYParameter", false)

	# Compact side-by-side X/Y bounds row
	var bounds_row := HBoxContainer.new()
	bounds_row.add_theme_constant_override("separation", 6)
	axes_sec.add_child(bounds_row)
	var x_min := _make_compact_spin("X 最小值")
	var y_min := _make_compact_spin("Y 最小值")
	var x_max := _make_compact_spin("X 最大值")
	var y_max := _make_compact_spin("Y 最大值")
	_bounds = [x_min, y_min, x_max, y_max]
	for spin in _bounds:
		spin.value_changed.connect(func(_value: float) -> void: _commit_bounds())
	bounds_row.add_child(_make_range_pill("X 范围", x_min, x_max))
	bounds_row.add_child(_make_range_pill("Y 范围", y_min, y_max))

	# Section 2: 采样点
	var points_sec := VBoxContainer.new()
	points_sec.name = "BlendPointsCard"
	points_sec.add_theme_constant_override("separation", 6)
	settings.add_child(points_sec)

	_points_title = Label.new()
	_points_title.text = "采样点 (0)"
	_points_title.theme_type_variation = "SectionTitle"
	_points_title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	points_sec.add_child(_points_title)

	_point_choice = OptionButton.new()
	_point_choice.name = "BlendPointChoice"
	_point_choice.clip_text = true
	_point_choice.fit_to_longest_item = false
	_point_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_point_choice.item_selected.connect(func(index: int) -> void: _select_point(index))
	points_sec.add_child(_point_choice)

	var pt_card := PanelContainer.new()
	pt_card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2.ZERO))
	points_sec.add_child(pt_card)
	var pt_rows := VBoxContainer.new()
	pt_rows.add_theme_constant_override("separation", 0)
	pt_card.add_child(pt_rows)

	var anim_row := HBoxContainer.new()
	anim_row.add_theme_constant_override("separation", 8)
	anim_row.add_child(_row_label("绑定动画"))
	_animation_choice = OptionButton.new()
	_animation_choice.name = "BlendPointAnimation"
	_animation_choice.clip_text = true
	_animation_choice.fit_to_longest_item = false
	_animation_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_animation_choice.item_selected.connect(_bind_animation)
	anim_row.add_child(_animation_choice)
	pt_rows.add_child(_wrap_row(anim_row))
	pt_rows.add_child(_make_hairline())

	var xy_row := HBoxContainer.new()
	xy_row.add_theme_constant_override("separation", 6)
	var px_lbl := Label.new()
	px_lbl.text = "X"
	px_lbl.theme_type_variation = "TimelineMutedLabel"
	px_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	xy_row.add_child(px_lbl)
	_point_x = _make_compact_spin("BlendPointX")
	_point_x.value_changed.connect(func(_value: float) -> void: _move_point(_selected, Vector2(_point_x.value, _point_y.value)))
	xy_row.add_child(_point_x)
	xy_row.add_child(_make_vsep())
	var py_lbl := Label.new()
	py_lbl.text = "Y"
	py_lbl.theme_type_variation = "TimelineMutedLabel"
	py_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	xy_row.add_child(py_lbl)
	_point_y = _make_compact_spin("BlendPointY")
	_point_y.value_changed.connect(func(_value: float) -> void: _move_point(_selected, Vector2(_point_x.value, _point_y.value)))
	xy_row.add_child(_point_y)
	pt_rows.add_child(_wrap_row(xy_row))
	pt_rows.add_child(_make_hairline())

	var edit_mode_row := HBoxContainer.new()
	edit_mode_row.add_theme_constant_override("separation", 8)
	var edit_lbl := Label.new()
	edit_lbl.text = "编辑采样点位置"
	edit_lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	edit_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	edit_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	edit_mode_row.add_child(edit_lbl)
	var mode := CheckButton.new()
	mode.text = ""
	mode.name = "EditBlendPoints"
	mode.focus_mode = Control.FOCUS_NONE
	mode.tooltip_text = "开启后可在中间画布直接拖动采样点修改坐标"
	mode.toggled.connect(func(enabled: bool) -> void: canvas.edit_points = enabled)
	edit_mode_row.add_child(mode)
	pt_rows.add_child(_wrap_row(edit_mode_row))

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	points_sec.add_child(actions)
	var add_btn := Button.new()
	add_btn.name = "AddBlendPoint"
	add_btn.text = "+ 添加采样点"
	add_btn.focus_mode = Control.FOCUS_NONE
	add_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_btn.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
	add_btn.add_theme_color_override("font_hover_color", Color.WHITE)
	add_btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45), WorkspaceTheme.RADIUS_SM, Vector2(10, 5)))
	add_btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 5)))
	add_btn.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL.darkened(0.1), WorkspaceTheme.ACCENT_GLOW, WorkspaceTheme.RADIUS_SM, Vector2(10, 5)))
	add_btn.pressed.connect(_add_point)
	actions.add_child(add_btn)

	_delete = Button.new()
	_delete.name = "DeleteBlendPoint"
	_delete.icon = _get_trash_icon()
	_delete.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_delete.custom_minimum_size = Vector2(30, 28)
	_delete.focus_mode = Control.FOCUS_NONE
	_delete.tooltip_text = "删除当前选中的采样点"
	_delete.add_theme_color_override("icon_normal_color", WorkspaceTheme.TEXT_SECONDARY)
	_delete.add_theme_color_override("icon_hover_color", WorkspaceTheme.DANGER)
	_delete.add_theme_color_override("icon_disabled_color", WorkspaceTheme.DISABLED)
	_delete.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(4, 4)))
	_delete.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.55), WorkspaceTheme.RADIUS_SM, Vector2(4, 4)))
	_delete.add_theme_stylebox_override("disabled", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(4, 4)))
	_delete.pressed.connect(_delete_point)
	actions.add_child(_delete)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_status.hide()
	settings.add_child(_status)

	# Pinned Integrated Tonal Footer: 预览坐标
	var coord_footer := PanelContainer.new()
	coord_footer.name = "BlendPreviewCoordFooter"
	var footer_style := WorkspaceTheme.tonal_footer_surface(Vector2(12, 10))
	footer_style.set_corner_radius_all(0)
	coord_footer.add_theme_stylebox_override("panel", footer_style)
	left_vbox.add_child(coord_footer)

	var coord_box := VBoxContainer.new()
	coord_box.add_theme_constant_override("separation", 6)
	coord_footer.add_child(coord_box)

	var coord_title := Label.new()
	coord_title.text = "预览坐标"
	coord_title.theme_type_variation = "TimelineMutedLabel"
	coord_title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	coord_box.add_child(coord_title)

	var prev_xy := HBoxContainer.new()
	prev_xy.add_theme_constant_override("separation", 6)
	coord_box.add_child(prev_xy)
	var prx_lbl := Label.new()
	prx_lbl.text = "X:"
	prx_lbl.theme_type_variation = "TimelineMutedLabel"
	prx_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	prev_xy.add_child(prx_lbl)
	_preview_x = _make_compact_spin("PreviewBlendX")
	_preview_x.get_line_edit().add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_preview_x.value_changed.connect(func(_value: float) -> void: set_preview_position(Vector2(_preview_x.value, _preview_y.value)))
	prev_xy.add_child(_preview_x)
	var pry_lbl := Label.new()
	pry_lbl.text = "Y:"
	pry_lbl.theme_type_variation = "TimelineMutedLabel"
	pry_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	prev_xy.add_child(pry_lbl)
	_preview_y = _make_compact_spin("PreviewBlendY")
	_preview_y.get_line_edit().add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_preview_y.value_changed.connect(func(_value: float) -> void: set_preview_position(Vector2(_preview_x.value, _preview_y.value)))
	prev_xy.add_child(_preview_y)

	# --- Center 2D Canvas + Right 3D Preview Split ---
	_right_split = HSplitContainer.new()
	_right_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_split.add_theme_constant_override("separation", 1)
	_split.add_child(_right_split)

	var canvas_card := PanelContainer.new()
	canvas_card.name = "BlendCanvasCard"
	canvas_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas_card.size_flags_stretch_ratio = 1.3
	canvas_card.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG_DEEP))
	_right_split.add_child(canvas_card)

	canvas = Canvas.new()
	canvas.name = "BlendCoordinates"
	canvas.preview_changed.connect(set_preview_position)
	canvas.point_selected.connect(_select_point)
	canvas.point_moved.connect(_move_point)
	canvas_card.add_child(canvas)

	# --- Right 3D Preview + Transport + Live Weight Rows ---
	var preview_panel := PanelContainer.new()
	preview_panel.name = "BlendPreviewCard"
	preview_panel.custom_minimum_size.x = 290
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.size_flags_stretch_ratio = 1.0
	var pv_panel_style := WorkspaceTheme.flat_surface(WorkspaceTheme.SURFACE)
	pv_panel_style.border_color = WorkspaceTheme.BORDER_SUBTLE
	pv_panel_style.border_width_left = 1
	preview_panel.add_theme_stylebox_override("panel", pv_panel_style)
	_right_split.add_child(preview_panel)

	var preview_vbox := VBoxContainer.new()
	preview_vbox.add_theme_constant_override("separation", 0)
	preview_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.add_child(preview_vbox)

	var pv_header := PanelContainer.new()
	pv_header.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 7)))
	preview_vbox.add_child(pv_header)
	var pv_hdr_row := HBoxContainer.new()
	pv_header.add_child(pv_hdr_row)
	var pv_title := Label.new()
	pv_title.text = "3D 混合实时预览"
	pv_title.theme_type_variation = "SectionTitle"
	pv_title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	pv_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pv_hdr_row.add_child(pv_title)
	_preview_coord_label = Label.new()
	_preview_coord_label.text = "(0.00, 0.00)"
	_preview_coord_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_preview_coord_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_preview_coord_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	pv_hdr_row.add_child(_preview_coord_label)

	var stage_host := PanelContainer.new()
	stage_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_host.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.PREVIEW_BG))
	preview_vbox.add_child(stage_host)

	preview = Preview.new()
	preview.minimum_view_size = Vector2(240, 200)
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_host.add_child(preview)
	if preview.has_method("set_compact_mode"):
		preview.set_compact_mode(true)
	if is_instance_valid(preview._play_button):
		preview._play_button.hide()
	if is_instance_valid(preview._label):
		preview._label.hide()

	# Compact Transport Row (Play/Pause, Loop, Phase, Scrubber)
	var transport_strip := PanelContainer.new()
	transport_strip.name = "BlendProgressStrip"
	var transport_style := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 7))
	transport_style.border_width_top = 1
	transport_style.border_width_bottom = 1
	transport_strip.add_theme_stylebox_override("panel", transport_style)
	preview_vbox.add_child(transport_strip)

	var transport_row := HBoxContainer.new()
	transport_row.add_theme_constant_override("separation", 6)
	transport_strip.add_child(transport_row)

	_play_btn = Button.new()
	_play_btn.name = "BlendPreviewPlayToggle"
	_play_btn.text = "▶"
	_play_btn.focus_mode = Control.FOCUS_NONE
	_play_btn.custom_minimum_size = Vector2(28, 24)
	_play_btn.theme_type_variation = "TimelinePrimaryButton"
	_play_btn.tooltip_text = "播放 / 暂停 3D 混合预览"
	_play_btn.pressed.connect(_toggle_preview_play)
	transport_row.add_child(_play_btn)

	_loop_btn = Button.new()
	_loop_btn.name = "BlendPreviewLoopToggle"
	_loop_btn.text = "循环"
	_loop_btn.toggle_mode = true
	_loop_btn.button_pressed = true
	_loop_btn.focus_mode = Control.FOCUS_NONE
	_loop_btn.custom_minimum_size = Vector2(42, 24)
	_loop_btn.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_loop_btn.toggled.connect(_on_loop_toggled)
	_style_loop_button(true)
	transport_row.add_child(_loop_btn)

	_phase_label = Label.new()
	_phase_label.text = "相位 0.00"
	_phase_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_phase_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_phase_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	_phase_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	transport_row.add_child(_phase_label)

	_frame_slider = HSlider.new()
	_frame_slider.name = "BlendPreviewFrame"
	_frame_slider.step = 0.1
	_frame_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_frame_slider.value_changed.connect(func(value: float) -> void:
		preview.playing = false
		_sync_play_button()
		preview.seek(value))
	transport_row.add_child(_frame_slider)

	preview.frame_changed.connect(func(value: float) -> void:
		var total: float = float(state.action.total_frames) if state != null and state.action != null else 1.0
		_frame_slider.max_value = maxf(1.0, total)
		_frame_slider.set_value_no_signal(value)
		var phase := clampf(value / maxf(1.0, total), 0.0, 1.0)
		_phase_label.text = "相位 %.2f" % phase
		_sync_play_button())

	# Hairline-divided Live Weight Rows
	var weights_panel := PanelContainer.new()
	weights_panel.name = "BlendLiveWeightsPanel"
	weights_panel.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG, Vector2.ZERO))
	preview_vbox.add_child(weights_panel)

	_weights_list = VBoxContainer.new()
	_weights_list.add_theme_constant_override("separation", 0)
	_weights_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	weights_panel.add_child(_weights_list)

	# --- Bottom Status Strip ---
	var footer_strip := PanelContainer.new()
	footer_strip.name = "BlendStatusFooter"
	var footer_bar_style := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 4))
	footer_bar_style.border_width_top = 1
	footer_bar_style.border_width_bottom = 0
	footer_strip.add_theme_stylebox_override("panel", footer_bar_style)
	body_stack.add_child(footer_strip)

	var footer_row := HBoxContainer.new()
	footer_row.add_theme_constant_override("separation", 6)
	footer_strip.add_child(footer_row)

	_footer_dot = Label.new()
	_footer_dot.text = "●"
	_footer_dot.add_theme_font_size_override("font_size", 10)
	_footer_dot.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_footer_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer_row.add_child(_footer_dot)

	_footer_status = Label.new()
	_footer_status.theme_type_variation = "TimelineMutedLabel"
	_footer_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_status.clip_text = true
	_footer_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	footer_row.add_child(_footer_status)

	var hint := Label.new()
	hint.theme_type_variation = "TimelineMutedLabel"
	hint.add_theme_color_override("font_color", WorkspaceTheme.DISABLED)
	hint.text = "拖动绿色预览点实时查看融合权重"
	footer_row.add_child(hint)

	refresh(true)


func _make_vsep() -> VSeparator:
	var sep := VSeparator.new()
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sep.custom_minimum_size.y = 18
	return sep


func _make_hairline() -> HSeparator:
	var sep := HSeparator.new()
	sep.add_theme_constant_override("separation", 1)
	var line := StyleBoxLine.new()
	line.color = WorkspaceTheme.BORDER_SUBTLE
	line.thickness = 1
	sep.add_theme_stylebox_override("separator", line)
	return sep


func _wrap_row(content: Control) -> MarginContainer:
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.add_theme_constant_override("margin_left", 10)
	m.add_theme_constant_override("margin_right", 10)
	m.add_theme_constant_override("margin_top", 6)
	m.add_theme_constant_override("margin_bottom", 6)
	m.add_child(content)
	return m


func _row_label(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.custom_minimum_size.x = 66
	return lbl


func _make_compact_spin(control_name: String) -> SpinBox:
	var spin := SpinBox.new()
	spin.name = control_name
	spin.min_value = -10000.0
	spin.max_value = 10000.0
	spin.step = 0.01
	spin.allow_greater = true
	spin.allow_lesser = true
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.custom_minimum_size = Vector2(54, 24)
	spin.get_line_edit().add_theme_font_override("font", WorkspaceTheme.mono_font())
	spin.get_line_edit().add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	spin.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return spin


func _make_range_pill(caption: String, min_spin: SpinBox, max_spin: SpinBox) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_SM, Vector2(6, 5)))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 3)
	panel.add_child(col)
	var lbl := Label.new()
	lbl.text = caption
	lbl.theme_type_variation = "TimelineMutedLabel"
	lbl.add_theme_font_size_override("font_size", 10)
	col.add_child(lbl)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	col.add_child(row)
	min_spin.custom_minimum_size = Vector2(42, 22)
	max_spin.custom_minimum_size = Vector2(42, 22)
	row.add_child(min_spin)
	var tilde := Label.new()
	tilde.text = "~"
	tilde.theme_type_variation = "TimelineMutedLabel"
	tilde.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(tilde)
	row.add_child(max_spin)
	return panel


func _parameter_row(parent: Node, label: String, control_name: String, x_axis: bool) -> OptionButton:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(_row_label(label))
	var choices := OptionButton.new()
	choices.name = control_name
	choices.clip_text = true
	choices.fit_to_longest_item = false
	choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices.item_selected.connect(func(index: int) -> void:
		if state == null or state.blend_space == null or index >= _parameter_keys.size(): return
		_commit(state.blend_space, {"x_parameter" if x_axis else "y_parameter": _parameter_keys[index]}, "绑定混合坐标参数"))
	row.add_child(choices)
	parent.add_child(_wrap_row(row))
	return choices


func _button(parent: Node, text: String, control_name: String, callback: Callable, variation: String = "") -> Button:
	var button := Button.new()
	button.text = text
	button.name = control_name
	button.focus_mode = Control.FOCUS_NONE
	if not variation.is_empty():
		button.theme_type_variation = variation
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _section_title(parent: Node, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = "SectionTitle"
	label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	parent.add_child(label)


func _style_loop_button(active: bool) -> void:
	if not is_instance_valid(_loop_btn):
		return
	if active:
		_loop_btn.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
		_loop_btn.add_theme_color_override("font_pressed_color", WorkspaceTheme.ACCENT_GLOW)
		_loop_btn.add_theme_stylebox_override("normal", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45), Vector2(8, 3)))
		_loop_btn.add_theme_stylebox_override("pressed", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, Vector2(8, 3)))
		_loop_btn.add_theme_stylebox_override("hover", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT_GLOW, Vector2(8, 3)))
		_loop_btn.add_theme_stylebox_override("hover_pressed", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT_GLOW, Vector2(8, 3)))
	else:
		_loop_btn.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_loop_btn.add_theme_color_override("font_pressed_color", WorkspaceTheme.TEXT)
		_loop_btn.add_theme_stylebox_override("normal", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(8, 3)))
		_loop_btn.add_theme_stylebox_override("hover", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.BORDER_STRONG, Vector2(8, 3)))


func _toggle_preview_play() -> void:
	if not is_instance_valid(preview):
		return
	if preview.has_method("_toggle_playback"):
		preview._toggle_playback()
	else:
		preview.playing = not preview.playing
	_sync_play_button()


func _sync_play_button() -> void:
	if is_instance_valid(_play_btn) and is_instance_valid(preview):
		_play_btn.text = "||" if preview.playing else "▶"


func _on_loop_toggled(enabled: bool) -> void:
	_style_loop_button(enabled)
	if state != null and state.action != null:
		state.action.looping = enabled


func _rebuild_weight_rows() -> void:
	if not is_instance_valid(_weights_list) or not is_instance_valid(canvas):
		return
	for child in _weights_list.get_children():
		_weights_list.remove_child(child)
		child.queue_free()
	var weights: Array[Dictionary] = canvas.compute_weights()
	if weights.is_empty():
		var empty := Label.new()
		empty.text = "添加至少 3 个采样点以查看实时融合权重"
		empty.theme_type_variation = "TimelineMutedLabel"
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var m := MarginContainer.new()
		m.add_theme_constant_override("margin_top", 10)
		m.add_theme_constant_override("margin_bottom", 10)
		m.add_child(empty)
		_weights_list.add_child(m)
		return
	var count := mini(4, weights.size())
	for i in range(count):
		if i > 0:
			_weights_list.add_child(_make_hairline())
		var row := _WeightRow.new()
		row.label_text = String(weights[i].name)
		row.weight = float(weights[i].weight)
		row.is_primary = (i == 0)
		_weights_list.add_child(row)


func configure(value: Resource, profile: Resource, edit: Callable) -> void:
	state = value
	entity_profile = profile
	apply_edit = edit
	refresh(true)


func refresh(force: bool = false) -> void:
	if not is_instance_valid(canvas) or state == null or state.blend_space == null: return
	var space: Resource = state.blend_space
	var fields: Dictionary = entity_profile.blackboard_schema.fields if entity_profile != null and entity_profile.blackboard_schema != null else {}
	var catalog: Dictionary = Catalog.snapshot(entity_profile) if entity_profile != null else {"names": [], "error": "请先选择对象上下文"}
	var key := Signature.signature(state) + var_to_str(fields) + var_to_str(catalog)
	if not force and key == _key: return
	_key = key

	if is_instance_valid(_context_label):
		var st_name: String = state.display_name if not String(state.display_name).is_empty() else String(state.id)
		var ent_name: String = entity_profile.display_name if entity_profile != null and not String(entity_profile.display_name).is_empty() else ""
		_context_label.text = ("%s · %s" % [st_name, ent_name]) if not ent_name.is_empty() else st_name

	if is_instance_valid(_points_title):
		_points_title.text = "采样点 (%d)" % space.points.size()

	_parameter_keys.clear()
	for field in fields:
		if fields[field] is Dictionary and fields[field].get("type") in [TYPE_INT, TYPE_FLOAT]: _parameter_keys.append(StringName(field))
	_parameter_keys.sort()
	for choices in [_x_parameter, _y_parameter]:
		choices.clear()
		for field in _parameter_keys: choices.add_item(field)
	for entry in [[_x_parameter, space.x_parameter], [_y_parameter, space.y_parameter]]:
		var index := _parameter_keys.find(entry[1])
		if index < 0:
			entry[0].add_item("未配置数值字段 · " + String(entry[1]))
			index = _parameter_keys.size()
		entry[0].select(index)
	var values: Array = [space.min_position.x, space.min_position.y, space.max_position.x, space.max_position.y]
	for index in _bounds.size(): _bounds[index].set_value_no_signal(values[index] if is_finite(values[index]) else 0.0)
	if is_instance_valid(_blend_key_edit) and (force or not _blend_key_edit.has_focus()):
		_blend_key_edit.text = String(space.blend_key)
	_point_choice.clear()
	for index in space.points.size():
		var point: Resource = space.points[index]
		if point != null:
			var disp := Canvas.short_animation_name(point.animation_name)
			if disp.is_empty():
				disp = "采样点 %d" % index
			_point_choice.add_item("%s (%.2f, %.2f)" % [disp, point.position.x, point.position.y])
		else:
			_point_choice.add_item("无效采样点")
	_animation_names = PackedStringArray(catalog.get("names", []))
	_animation_choice.clear()
	for anim_name in _animation_names: _animation_choice.add_item(Canvas.short_animation_name(StringName(anim_name)))
	canvas.blend_space = space
	_selected = clampi(_selected, 0, space.points.size() - 1) if not space.points.is_empty() else -1
	_select_point(_selected)
	var errors: PackedStringArray = space.validate()
	errors.append_array(space.validate_parameters(fields))
	if not String(catalog.get("error", "")).is_empty(): errors.append(catalog.error)
	_status.text = "\n".join(errors)
	_status.visible = not errors.is_empty()
	if is_instance_valid(_footer_dot) and is_instance_valid(_footer_status):
		if errors.is_empty():
			_footer_dot.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
			_footer_status.text = "混合空间有效 · %d 个采样点 · 已启用三角划分" % space.points.size()
			_footer_status.remove_theme_color_override("font_color")
		else:
			_footer_dot.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
			_footer_status.text = errors[0]
			_footer_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	if is_instance_valid(_loop_btn) and state.action != null:
		_loop_btn.set_pressed_no_signal(state.action.looping)
		_style_loop_button(state.action.looping)
	set_preview_position(preview_position, false)
	preview.set_entity_profile(entity_profile)
	preview.set_clip(state.action, space, preview_parameters())
	if is_instance_valid(preview._play_button):
		preview._play_button.hide()
	if is_instance_valid(preview._label):
		preview._label.hide()
	_sync_play_button()
	canvas.queue_redraw()


func preview_parameters() -> Dictionary:
	if state == null or state.blend_space == null: return {}
	return {state.blend_space.x_parameter: preview_position.x, state.blend_space.y_parameter: preview_position.y}


func set_preview_position(value: Vector2, resample: bool = true) -> void:
	if state == null or state.blend_space == null: return
	var space: Resource = state.blend_space
	if not space.min_position.is_finite() or not space.max_position.is_finite() or space.min_position.x >= space.max_position.x or space.min_position.y >= space.max_position.y: return
	var parameters := {space.x_parameter: value.x, space.y_parameter: value.y}
	var actual: Variant = space.read_position(parameters)
	if not actual is Vector2: return
	preview_position = actual
	canvas.preview_position = preview_position
	canvas.queue_redraw()
	_preview_x.set_value_no_signal(preview_position.x)
	_preview_y.set_value_no_signal(preview_position.y)
	if is_instance_valid(_preview_coord_label):
		_preview_coord_label.text = "(%.2f, %.2f)" % [preview_position.x, preview_position.y]
	_rebuild_weight_rows()
	if resample and is_instance_valid(preview): preview.set_preview_parameters(preview_parameters())


func _select_point(index: int) -> void:
	_selected = index
	canvas.selected_point = index
	canvas.queue_redraw()
	var valid: bool = state != null and index >= 0 and index < state.blend_space.points.size() and state.blend_space.points[index] != null
	_delete.disabled = state == null or index < 0 or index >= state.blend_space.points.size()
	_point_x.editable = valid
	_point_y.editable = valid
	_animation_choice.disabled = not valid
	if not valid: return
	var point: Resource = state.blend_space.points[index]
	while _animation_choice.item_count > _animation_names.size(): _animation_choice.remove_item(_animation_choice.item_count - 1)
	_point_choice.select(index)
	_point_x.set_value_no_signal(point.position.x if is_finite(point.position.x) else 0.0)
	_point_y.set_value_no_signal(point.position.y if is_finite(point.position.y) else 0.0)
	var animation_index := _animation_names.find(point.animation_name)
	if animation_index < 0:
		_animation_choice.add_item("动画失效 · " + String(point.animation_name))
		animation_index = _animation_names.size()
	_animation_choice.select(animation_index)


func _commit(resource: Resource, values: Dictionary, title: String) -> void:
	if apply_edit.is_valid():
		apply_edit.call(resource, values, title)
		refresh(true)


func _commit_bounds() -> void:
	if state == null or state.blend_space == null: return
	_commit(state.blend_space, {"min_position": Vector2(_bounds[0].value, _bounds[1].value), "max_position": Vector2(_bounds[2].value, _bounds[3].value)}, "修改混合空间坐标范围")


func _commit_blend_key() -> void:
	if state == null or state.blend_space == null or not is_instance_valid(_blend_key_edit): return
	var next_key := StringName(_blend_key_edit.text.strip_edges())
	if next_key == state.blend_space.blend_key: return
	_commit(state.blend_space, {"blend_key": next_key}, "修改混合空间融合键")


func _add_point() -> void:
	if state == null or state.blend_space == null: return
	var points: Array = state.blend_space.points.duplicate()
	var point := Point.new()
	point.position = preview_position
	if not _animation_names.is_empty(): point.animation_name = _animation_names[0]
	points.append(point)
	_selected = points.size() - 1
	_commit(state.blend_space, {"points": points}, "添加混合动画采样点")


func _delete_point() -> void:
	if state == null or state.blend_space == null or _selected < 0: return
	var points: Array = state.blend_space.points.duplicate()
	points.remove_at(_selected)
	_commit(state.blend_space, {"points": points}, "删除混合动画采样点")


func _move_point(index: int, value: Vector2) -> void:
	if state == null or state.blend_space == null or index < 0 or index >= state.blend_space.points.size(): return
	var points: Array = state.blend_space.points.duplicate()
	var previous: Resource = points[index]
	if previous == null or previous.position.is_equal_approx(value): return
	var point: Resource = previous.duplicate()
	point.position = value
	points[index] = point
	_commit(state.blend_space, {"points": points}, "移动混合动画采样点")


func _bind_animation(index: int) -> void:
	if state == null or state.blend_space == null or _selected < 0 or index >= _animation_names.size(): return
	var points: Array = state.blend_space.points.duplicate()
	var point: Resource = points[_selected].duplicate()
	point.animation_name = _animation_names[index]
	points[_selected] = point
	_commit(state.blend_space, {"points": points}, "绑定混合采样点动画")


func _process(delta: float) -> void:
	_refresh_elapsed += delta
	if is_visible_in_tree() and _refresh_elapsed >= 0.2:
		_refresh_elapsed = 0.0
		refresh()
		_sync_play_button()


func get_host_window() -> Window:
	return get_window()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree() and is_instance_valid(preview):
		preview.playing = false
		_sync_play_button()
		preview.release_camera()


func commit_pending_edits() -> void:
	if is_instance_valid(_blend_key_edit) and _blend_key_edit.has_focus():
		_commit_blend_key()
	var spins: Array[SpinBox] = []
	spins.append_array(_bounds)
	for spin in [_point_x, _point_y, _preview_x, _preview_y]:
		if is_instance_valid(spin):
			spins.append(spin)
	for spin in spins:
		if is_instance_valid(spin) and spin.get_line_edit().has_focus():
			spin.apply()


func suspend_preview(remember_playback: bool = true) -> void:
	if is_instance_valid(preview):
		_was_playing_before_suspend = preview.playing if remember_playback else false
		preview.playing = false
		_sync_play_button()
		preview.release_camera()
	else:
		_was_playing_before_suspend = false


func resume_preview() -> void:
	if _was_playing_before_suspend and is_instance_valid(preview) and is_visible_in_tree():
		preview.playing = true
		_sync_play_button()
	_was_playing_before_suspend = false


func prepare_for_reparent() -> void:
	commit_pending_edits()
	for choice in [_x_parameter, _y_parameter, _point_choice, _animation_choice]:
		if is_instance_valid(choice):
			choice.get_popup().hide()
	if is_instance_valid(_split):
		_saved_split_offset = _split.split_offset
	if is_instance_valid(_right_split):
		_saved_right_split_offset = _right_split.split_offset
	if is_instance_valid(_settings_scroll):
		_saved_scroll = Vector2i(_settings_scroll.scroll_horizontal, _settings_scroll.scroll_vertical)
	_has_reparent_state = true
	suspend_preview(true)


func after_reparent() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if _has_reparent_state:
		_has_reparent_state = false
		_reparent_revision += 1
		_restore_reparent_view(_reparent_revision)
	if is_instance_valid(canvas):
		canvas.queue_redraw()
	resume_preview()


func _restore_reparent_view(revision: int) -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null:
		return
	await tree.process_frame
	if not is_instance_valid(self) or not is_inside_tree() or revision != _reparent_revision:
		return
	if is_instance_valid(_split):
		_split.split_offset = _saved_split_offset
	if is_instance_valid(_right_split):
		_right_split.split_offset = _saved_right_split_offset
	tree = get_tree()
	if tree == null:
		return
	await tree.process_frame
	if not is_instance_valid(self) or not is_inside_tree() or revision != _reparent_revision:
		return
	if is_instance_valid(_settings_scroll):
		_settings_scroll.scroll_horizontal = _saved_scroll.x
		_settings_scroll.scroll_vertical = _saved_scroll.y


func suspend() -> void:
	commit_pending_edits()
	for choice in [_x_parameter, _y_parameter, _point_choice, _animation_choice]:
		if is_instance_valid(choice):
			choice.get_popup().hide()
	suspend_preview(false)
