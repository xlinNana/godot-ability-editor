@tool
extends VBoxContainer
## A separate workspace; the owning FSM document still owns every edit.

const Timeline = preload("res://addons/ability_editor/editor/action_timeline.gd")
const Preview = preload("res://addons/ability_editor/editor/animation_preview.gd")
const GroundStageScene = preload("res://addons/ability_editor/editor/preview_ground_stage.tscn")
const AnimationPicker = preload("res://addons/ability_editor/editor/animation_picker.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const ConfigDrawer = preload("res://addons/ability_editor/editor/config_drawer.gd")
const ActionTiming = preload("res://addons/ability_editor/editor/action_timing.gd")
const ActionClip = preload("res://addons/ability_editor/resources/action_clip.gd")
const ActionInterval = preload("res://addons/ability_editor/resources/action_interval.gd")
const FrameEvent = preload("res://addons/ability_editor/resources/frame_event.gd")
const Track = preload("res://addons/ability_editor/resources/action_track.gd")
const TagBridge = preload("res://addons/ability_editor/editor/tag_bridge.gd")

const LEGACY_TOOL_LABELS := ["新增帧事件", "新增区间", "删除所选项", "删除所选轨道项", "新增轨道", "新增蓝图轨道", "新增蓝图区间"]
const _TRANSPORT_SVGS := {
	&"save": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M3 2.5h8.2l2.3 2.3V13a1 1 0 0 1-1 1H3.5a1 1 0 0 1-1-1V3.5a1 1 0 0 1 1-1z" fill="none" stroke="#ffffff" stroke-width="1.5" stroke-linejoin="round"/><path d="M5 2.5v3.5h5.5V2.5M5 13.5V9.2h6v4.3" fill="none" stroke="#ffffff" stroke-width="1.4" stroke-linejoin="round"/></svg>',
	&"prev_frame": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect x="3" y="3.5" width="1.8" height="9" rx="0.6" fill="#ffffff"/><polygon points="12.5,3.5 6.2,8 12.5,12.5" fill="#ffffff"/></svg>',
	&"play": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><polygon points="4.5,3 13,8 4.5,13" fill="#ffffff"/></svg>',
	&"pause": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><rect x="4" y="3.2" width="2.8" height="9.6" rx="0.8" fill="#ffffff"/><rect x="9.2" y="3.2" width="2.8" height="9.6" rx="0.8" fill="#ffffff"/></svg>',
	&"next_frame": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><polygon points="3.5,3.5 9.8,8 3.5,12.5" fill="#ffffff"/><rect x="11.2" y="3.5" width="1.8" height="9" rx="0.6" fill="#ffffff"/></svg>',
	&"maximize": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M2.5 6V2.5H6M10 2.5h3.5V6M13.5 10v3.5H10M6 13.5H2.5V10" fill="none" stroke="#ffffff" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>',
	&"restore": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M6 2.5V6H2.5M13.5 6H10V2.5M10 13.5V10h3.5M2.5 10H6v3.5" fill="none" stroke="#ffffff" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>',
}
static var _icon_cache: Dictionary = {}
static var _slider_grabber_tex: Texture2D
static var _slider_grabber_hi_tex: Texture2D

enum AddItem { BEHAVIOR_TRACK, FRAME_EVENT, BLUEPRINT_TRACK, TAG_TRACK, STATE_TRACK }

signal animation_selected(animation_name: StringName)
signal back_requested
signal save_requested
signal always_on_top_requested(enabled: bool)
signal add_event_requested
signal track_create_requested(kind: int)
signal inspect_state_requested
signal inspect_action_requested
signal sync_timing_requested(fps: float)
signal speed_change_requested(speed: float)

var animation_picker: Control
var timeline: Control
var preview: Control
var tools: HBoxContainer
var config_drawer: Control

var _entity_profile: Resource
var _overlay_host: Control
var _top_toolbar_panel: PanelContainer
var _top_toolbar: HBoxContainer
var _save_button: Button
var _action_config_button: Button
var _state_config_button: Button
var _context_label: Label
var _timing_panel: PanelContainer
var _timing_toggle: Button
var _timing_expanded: bool = false
var _timing_manual_expanded: bool = false
var _timing_auto_expanded: bool = false
var _timing_mismatched: bool = false
var _timing_dismissed_key: Array = []
var _timing_fps_clip: Resource
var _timing_fps_clip_value: float = 0.0
var _timing_tools: HFlowContainer
var _timing_fps: SpinBox
var _sync_timing: Button
var _timing_summary: Label
var _speed_divider: VSeparator
var _speed_label: Label
var _speed_spin: SpinBox
var _syncing_speed: bool = false
var _body_split: HSplitContainer
var _split: VSplitContainer
var _track_area: Control
var _timeline_scroll: ScrollContainer
var _prev_frame_button: Button
var _play_button: Button
var _next_frame_button: Button
var _frame_readout: Label
var _zoom_label: Label
var _zoom_slider: HSlider
var _syncing_zoom: bool = false
var _maximize_button: Button
var _timeline_maximized: bool = false
var _blend_mode := false
var _normal_split_offset: int = 0
var _normal_scroll: Vector2i = Vector2i.ZERO
var _layout_revision: int = 0
var _workspace_surface: StyleBoxFlat
var _toolbar_surface: StyleBoxFlat
var _preview_surface: StyleBoxFlat
var _timeline_surface: StyleBoxFlat
var _header_strip_surface: StyleBoxFlat
var _toolbar_style_pending: bool = false
var _add_menu_button: MenuButton
var _timeline_palette_revision: int = 0
var _was_playing_before_suspend: bool = false
var _saved_reparent_split: int = 0
var _saved_reparent_scroll: Vector2i = Vector2i.ZERO
var _has_reparent_state: bool = false

# Bottom slim tonal footer
var _footer_panel: PanelContainer
var _footer_dot: ColorRect
var _footer_status: Label
var _footer_fps: Label
var _footer_timer: float = 0.0
var _showing_save_status: bool = false
var _document_dirty: bool = false
var _last_frame_text: String = ""

# Streamlined right interval inspector controls
var _interval_range_wrap: MarginContainer
var _range_duration_label: Label
var _range_start_spin: SpinBox
var _range_end_spin: SpinBox
var _syncing_range: bool = false
var _range_error: String = ""
var _anim_binding_section: MarginContainer
var _anim_meta_label: Label
var _using_anim_empty_override: bool = false
var _last_inspected_key: Array = []
var _inspector_polish_pending: bool = false


static func _slider_knob(highlight: bool) -> Texture2D:
	if highlight and _slider_grabber_hi_tex != null:
		return _slider_grabber_hi_tex
	if not highlight and _slider_grabber_tex != null:
		return _slider_grabber_tex
	var sz := 12
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var fill := Color("ffffff") if highlight else Color("ecedf0")
	var rim := WorkspaceTheme.ACCENT if highlight else WorkspaceTheme.BORDER_STRONG
	var c := Vector2(5.5, 5.5)
	for y in range(sz):
		for x in range(sz):
			var d := Vector2(float(x), float(y)).distance_to(c)
			if d <= 5.0:
				var col := fill if d <= 3.8 else rim
				col.a = clampf((5.0 - d) * 1.8, 0.0, 1.0)
				img.set_pixel(x, y, col)
	var tex := ImageTexture.create_from_image(img)
	if highlight:
		_slider_grabber_hi_tex = tex
	else:
		_slider_grabber_tex = tex
	return tex


static func _toolbar_icon(icon_name: StringName, size_px: int = 13) -> Texture2D:
	var key := "%s:%d" % [String(icon_name), size_px]
	if _icon_cache.has(key):
		return _icon_cache[key]
	var svg: String = _TRANSPORT_SVGS.get(icon_name, "")
	if svg.is_empty():
		return null
	var img := Image.new()
	if img.load_svg_from_string(svg, float(size_px) * 2.0 / 16.0) != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	tex.set_size_override(Vector2i(size_px, size_px))
	_icon_cache[key] = tex
	return tex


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

	# 1. Full-width decluttered Top Toolbar Strip
	_ensure_top_toolbar()

	# 2. Main Split Body (Left: Preview + Timeline; Right: Docked Inspector)
	_overlay_host = Control.new()
	_overlay_host.name = "TimelineOverlayHost"
	_overlay_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_overlay_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_overlay_host.clip_contents = true
	add_child(_overlay_host)

	var split := VSplitContainer.new()
	_split = split
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_overlay_host.add_child(split)
	split.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	preview = Preview.new()
	preview.stage_scene = GroundStageScene
	preview.show_root_motion_toggle = true
	preview.root_motion_enabled = true
	preview.set_clean_stage_mode(true)
	preview.minimum_view_size = Vector2(240, 140)
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(preview)

	var bottom := VBoxContainer.new()
	bottom.add_theme_constant_override("separation", 0)
	_track_area = bottom
	split.add_child(bottom)

	tools = HBoxContainer.new()
	tools.name = "TimelineControlBar"
	bottom.add_child(tools)

	var scroll := ScrollContainer.new()
	_timeline_scroll = scroll
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bottom.add_child(scroll)

	timeline = Timeline.new()
	timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(timeline)

	timeline.scrubbed.connect(func(frame: float) -> void:
		preview.set_playing(false)
		if preview.clip != null and is_instance_valid(preview.rig):
			preview.seek(frame)
		else:
			timeline.playhead = frame
			timeline.queue_redraw()
		_sync_frame_readout())
	timeline.item_selected.connect(func(item: Resource) -> void:
		if is_instance_valid(preview) and preview.has_method("set_selected_behavior_item"):
			preview.set_selected_behavior_item(item)
		_queue_sync_right_inspector()
		_update_footer_status(true))
	timeline.track_selected.connect(func(_index: int) -> void:
		if is_instance_valid(preview) and preview.has_method("set_selected_behavior_item"):
			preview.set_selected_behavior_item(null)
		_queue_sync_right_inspector()
		_update_footer_status(true))
	timeline.empty_clicked.connect(func() -> void:
		if is_instance_valid(preview) and preview.has_method("set_selected_behavior_item"):
			preview.set_selected_behavior_item(null)
		_queue_sync_right_inspector()
		_update_footer_status(true))
	if timeline.has_signal("animation_bar_selected_changed"):
		timeline.animation_bar_selected_changed.connect(_on_animation_bar_selected_changed)
	if timeline.has_signal("animation_bar_open_requested"):
		timeline.animation_bar_open_requested.connect(_on_animation_bar_open_requested)
	if timeline.has_signal("zoom_changed"):
		timeline.zoom_changed.connect(_on_timeline_zoom_changed)
	preview.frame_changed.connect(func(frame: float) -> void:
		timeline.playhead = frame
		timeline.queue_redraw()
		_sync_frame_readout())
	if preview.has_signal("playback_changed"):
		preview.playback_changed.connect(func(_is_playing: bool) -> void: _sync_play_button())

	# 3. Slim Tonal Bottom Footer
	_ensure_footer()

	_ensure_config_drawer()
	_ensure_timing_tools()
	ensure_timeline_layout()
	set_process_unhandled_key_input(true)


func _ensure_top_toolbar() -> void:
	if is_instance_valid(_top_toolbar_panel) and is_instance_valid(_top_toolbar):
		_top_toolbar_panel.visible = false
		return
	_top_toolbar_panel = PanelContainer.new()
	_top_toolbar_panel.name = "TimelineTopToolbarStrip"
	_top_toolbar_panel.visible = false
	_top_toolbar_panel.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 6)))
	add_child(_top_toolbar_panel)
	move_child(_top_toolbar_panel, 0)

	_top_toolbar = HBoxContainer.new()
	_top_toolbar.name = "TimelineTopToolbar"
	_top_toolbar.custom_minimum_size.y = 26
	_top_toolbar.add_theme_constant_override("separation", 8)
	_top_toolbar_panel.add_child(_top_toolbar)

	_save_button = Button.new()
	_save_button.name = "TimelineSaveButton"
	_save_button.text = "保存"
	_save_button.icon = _toolbar_icon(&"save", 13)
	_save_button.focus_mode = Control.FOCUS_NONE
	_save_button.theme_type_variation = "TimelinePrimaryButton"
	_save_button.custom_minimum_size = Vector2(0, 26)
	_save_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_save_button.tooltip_text = "保存当前文档 (Ctrl+S)"
	_save_button.pressed.connect(func() -> void: save_requested.emit())
	_top_toolbar.add_child(_save_button)

	if not is_instance_valid(animation_picker):
		animation_picker = AnimationPicker.new()
		animation_picker.name = "TimelineAnimationPicker"
		animation_picker.selected.connect(func(value: StringName) -> void: animation_selected.emit(value))
	_ensure_animation_binding_widget()

	if not is_instance_valid(_speed_spin):
		_speed_spin = SpinBox.new()
		_speed_spin.name = "ActionSpeedSpin"
		_speed_spin.min_value = 0.0
		_speed_spin.max_value = 10.0
		_speed_spin.step = 0.05
		_speed_spin.allow_greater = true
		_speed_spin.suffix = "x"
		_speed_spin.tooltip_text = "动作默认播放倍率（同时缩放动画、区间与帧事件；0 为暂停）。修改支持撤销重做。"
		_speed_spin.value_changed.connect(_on_speed_spin_changed)
	if _speed_spin.get_parent() != _top_toolbar:
		if _speed_spin.get_parent() != null:
			_speed_spin.reparent(_top_toolbar, false)
		else:
			_top_toolbar.add_child(_speed_spin)
	_style_speed_spin()

	_speed_divider = VSeparator.new()
	_speed_divider.name = "ActionSpeedDivider"
	_speed_divider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_speed_divider.custom_minimum_size.y = 16
	_top_toolbar.add_child(_speed_divider)

	_action_config_button = Button.new()
	_action_config_button.name = "ActionClipConfigButton"
	_action_config_button.text = "动作配置"
	_action_config_button.focus_mode = Control.FOCUS_NONE
	_action_config_button.theme_type_variation = "TimelineQuietButton"
	_action_config_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_action_config_button.tooltip_text = "查看或编辑动作时间轴属性（帧率、总帧数、循环、播放倍率、Root Motion）。"
	_action_config_button.pressed.connect(func() -> void: inspect_action_requested.emit())
	_top_toolbar.add_child(_action_config_button)

	_state_config_button = Button.new()
	_state_config_button.name = "ActionOwnerStateButton"
	_state_config_button.text = "状态配置"
	_state_config_button.focus_mode = Control.FOCUS_NONE
	_state_config_button.theme_type_variation = "TimelineQuietButton"
	_state_config_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_state_config_button.tooltip_text = "查看或编辑所属 FSM 状态属性。"
	_state_config_button.pressed.connect(func() -> void: inspect_state_requested.emit())
	_top_toolbar.add_child(_state_config_button)

	var spacer := Control.new()
	spacer.name = "TopToolbarSpacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_toolbar.add_child(spacer)

	_context_label = Label.new()
	_context_label.name = "TimelineContextLabel"
	_context_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_context_label.theme_type_variation = "TimelineMutedLabel"
	_context_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_context_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_context_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_top_toolbar.add_child(_context_label)


func _style_speed_spin() -> void:
	if not is_instance_valid(_speed_spin):
		return
	_speed_spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_speed_spin.custom_minimum_size = Vector2(68, 26)
	var speed_edit := _speed_spin.get_line_edit()
	if is_instance_valid(speed_edit):
		speed_edit.custom_minimum_size = Vector2(0, 26)
		speed_edit.add_theme_font_override("font", WorkspaceTheme.mono_font())
		speed_edit.add_theme_font_size_override("font_size", 12)
		speed_edit.add_theme_stylebox_override("normal", WorkspaceTheme.input_surface(false, Vector2(6, 2)))
		speed_edit.add_theme_stylebox_override("focus", WorkspaceTheme.input_surface(true, Vector2(6, 2)))
		speed_edit.add_theme_stylebox_override("read_only", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))


func _ensure_footer() -> void:
	if is_instance_valid(_footer_panel):
		return
	_footer_panel = PanelContainer.new()
	_footer_panel.name = "TimelineFooterBar"
	var footer_style := StyleBoxFlat.new()
	footer_style.bg_color = WorkspaceTheme.BG_DEEP
	footer_style.border_color = WorkspaceTheme.BORDER_SUBTLE
	footer_style.border_width_top = 1
	footer_style.content_margin_left = 12
	footer_style.content_margin_right = 12
	footer_style.content_margin_top = 4
	footer_style.content_margin_bottom = 4
	_footer_panel.add_theme_stylebox_override("panel", footer_style)
	add_child(_footer_panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_footer_panel.add_child(row)

	var dot_wrap := CenterContainer.new()
	dot_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(dot_wrap)
	_footer_dot = ColorRect.new()
	_footer_dot.custom_minimum_size = Vector2(6, 6)
	_footer_dot.color = WorkspaceTheme.SUCCESS
	dot_wrap.add_child(_footer_dot)

	_footer_status = Label.new()
	_footer_status.name = "TimelineFooterStatus"
	_footer_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_footer_status.theme_type_variation = "TimelineMutedLabel"
	_footer_status.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_footer_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_status.clip_text = true
	_footer_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_footer_status)

	_footer_fps = Label.new()
	_footer_fps.name = "TimelineFooterFps"
	_footer_fps.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_footer_fps.theme_type_variation = "TimelineMutedLabel"
	_footer_fps.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_footer_fps.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	row.add_child(_footer_fps)


func _ensure_config_drawer() -> void:
	if not is_instance_valid(_overlay_host) and is_instance_valid(_split):
		var idx := _split.get_index()
		_overlay_host = Control.new()
		_overlay_host.name = "TimelineOverlayHost"
		_overlay_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_overlay_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_overlay_host.clip_contents = true
		add_child(_overlay_host)
		move_child(_overlay_host, idx)
		_split.reparent(_overlay_host, false)
	if is_instance_valid(_overlay_host) and not is_instance_valid(_body_split):
		_body_split = _overlay_host.get_node_or_null("TimelineBodySplit") as HSplitContainer
		if _body_split == null:
			_body_split = HSplitContainer.new()
			_body_split.name = "TimelineBodySplit"
			_body_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_body_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
			_overlay_host.add_child(_body_split)
			_body_split.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_body_split.add_theme_constant_override("separation", 1)
		_body_split.add_theme_constant_override("minimum_grab_thickness", 8)
		_body_split.add_theme_constant_override("autohide", 0)
		_body_split.get_drag_area_control().tooltip_text = "左右拖动，调整时间轴与属性检查器的宽度。"
		if is_instance_valid(_split):
			if _split.get_parent() != _body_split:
				_split.reparent(_body_split, false)
			_body_split.move_child(_split, 0)
			_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
			_split.size_flags_stretch_ratio = 3.0
	if not is_instance_valid(config_drawer):
		config_drawer = ConfigDrawer.new()
		config_drawer.name = "TimelineConfigDrawer"
	if is_instance_valid(_body_split):
		var needs_sort := false
		if config_drawer.get_parent() != _body_split:
			if config_drawer.get_parent() != null:
				config_drawer.reparent(_body_split, false)
			else:
				_body_split.add_child(config_drawer)
			needs_sort = true
		if config_drawer.get_index() != 1:
			_body_split.move_child(config_drawer, 1)
			needs_sort = true
		if not config_drawer.is_docked():
			config_drawer.set_docked(true)
			needs_sort = true
		config_drawer.custom_minimum_size = Vector2(286.0, 0.0)
		config_drawer.size_flags_stretch_ratio = 1.0
		_style_docked_inspector_chrome()
		if needs_sort:
			_body_split.queue_sort()
	_ensure_interval_range_widget()
	_ensure_animation_binding_widget()


func _style_docked_inspector_chrome() -> void:
	if not is_instance_valid(config_drawer):
		return
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = WorkspaceTheme.SURFACE
	panel_style.border_color = WorkspaceTheme.BORDER_SUBTLE
	panel_style.border_width_left = 1
	config_drawer.add_theme_stylebox_override("panel", panel_style)
	var header_panel := config_drawer.find_child("DrawerHeader", true, false) as PanelContainer
	if is_instance_valid(header_panel):
		var hdr := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(14, 10))
		header_panel.add_theme_stylebox_override("panel", hdr)
	var accent_bar := config_drawer.find_child("DrawerAccentBar", true, false) as Control
	if is_instance_valid(accent_bar):
		accent_bar.visible = false
	var title_lbl := config_drawer.find_child("DrawerTitle", true, false) as Label
	if is_instance_valid(title_lbl):
		title_lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_TITLE)
	var direct_body := config_drawer.find_child("DrawerDirectBody", true, false) as Control
	if is_instance_valid(direct_body):
		if not direct_body.child_entered_tree.is_connected(_on_drawer_content_changed):
			direct_body.child_entered_tree.connect(_on_drawer_content_changed)
		if not direct_body.child_exiting_tree.is_connected(_on_drawer_content_changed):
			direct_body.child_exiting_tree.connect(_on_drawer_content_changed)


func _ensure_animation_binding_widget() -> void:
	if not is_instance_valid(animation_picker):
		animation_picker = AnimationPicker.new()
		animation_picker.name = "TimelineAnimationPicker"
		animation_picker.selected.connect(func(value: StringName) -> void: animation_selected.emit(value))
	if not is_instance_valid(_anim_binding_section):
		_anim_binding_section = MarginContainer.new()
		_anim_binding_section.name = "TimelineAnimationBindingSection"
		_anim_binding_section.add_theme_constant_override("margin_left", 10)
		_anim_binding_section.add_theme_constant_override("margin_right", 10)
		_anim_binding_section.add_theme_constant_override("margin_top", 10)
		_anim_binding_section.add_theme_constant_override("margin_bottom", 4)
		_anim_binding_section.visible = false
		# Keep the input controls owned even before the first drawer selection.
		add_child(_anim_binding_section)

		var section := VBoxContainer.new()
		section.add_theme_constant_override("separation", 6)
		_anim_binding_section.add_child(section)

		var hdr_row := HBoxContainer.new()
		hdr_row.add_theme_constant_override("separation", 6)
		section.add_child(hdr_row)
		var title_lbl := Label.new()
		title_lbl.text = "绑定动画"
		title_lbl.theme_type_variation = "TimelineMutedLabel"
		title_lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hdr_row.add_child(title_lbl)

		_anim_meta_label = Label.new()
		_anim_meta_label.name = "TimelineAnimationMeta"
		_anim_meta_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_anim_meta_label.theme_type_variation = "TimelineMutedLabel"
		_anim_meta_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_anim_meta_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		hdr_row.add_child(_anim_meta_label)

		var card := PanelContainer.new()
		card.name = "TimelineAnimationBindingCard"
		card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2(8, 6)))
		section.add_child(card)
	var card := _anim_binding_section.find_child("TimelineAnimationBindingCard", true, false) as Control
	if is_instance_valid(card) and animation_picker.get_parent() != card:
		if animation_picker.get_parent() != null:
			animation_picker.get_parent().remove_child(animation_picker)
		card.add_child(animation_picker)
	if animation_picker.has_method("set_inspector_mode"):
		animation_picker.set_inspector_mode(true)
	elif animation_picker.has_method("set_compact_toolbar_mode"):
		animation_picker.set_compact_toolbar_mode(true)
	animation_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	animation_picker.size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _is_animation_bar_selected() -> bool:
	return is_instance_valid(timeline) and timeline.get("animation_bar_selected") == true


func _on_animation_bar_selected_changed(selected: bool) -> void:
	if selected:
		if is_instance_valid(preview) and preview.has_method("set_selected_behavior_item"):
			preview.set_selected_behavior_item(null)
		if not _blend_mode:
			inspect_action_requested.emit()
	_queue_sync_right_inspector()
	_update_footer_status(true)


func _on_animation_bar_open_requested() -> void:
	if _blend_mode:
		return
	_sync_right_inspector()
	call_deferred("_open_animation_picker_popup")


func _open_animation_picker_popup() -> void:
	if not is_instance_valid(animation_picker) or _blend_mode:
		return
	if animation_picker.has_method("open_popup"):
		animation_picker.open_popup()


func _sync_animation_meta_label() -> void:
	if not is_instance_valid(_anim_meta_label):
		return
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else (preview.clip if is_instance_valid(preview) else null)
	if clip == null or float(clip.frames_per_second) <= 0.0:
		_anim_meta_label.text = ""
		return
	_anim_meta_label.text = "%d 帧 · %.2fs" % [int(clip.total_frames), float(clip.duration_seconds())]


func _on_drawer_content_changed(_node: Node) -> void:
	_queue_sync_right_inspector()


func _ensure_interval_range_widget() -> void:
	if is_instance_valid(_interval_range_wrap):
		return
	_interval_range_wrap = MarginContainer.new()
	_interval_range_wrap.name = "TimelineIntervalRangeSection"
	_interval_range_wrap.add_theme_constant_override("margin_left", 10)
	_interval_range_wrap.add_theme_constant_override("margin_right", 10)
	_interval_range_wrap.add_theme_constant_override("margin_top", 10)
	_interval_range_wrap.add_theme_constant_override("margin_bottom", 2)
	_interval_range_wrap.visible = false
	add_child(_interval_range_wrap)

	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 6)
	_interval_range_wrap.add_child(section)

	var hdr_row := HBoxContainer.new()
	hdr_row.add_theme_constant_override("separation", 6)
	section.add_child(hdr_row)
	var title_lbl := Label.new()
	title_lbl.text = "时间范围"
	title_lbl.theme_type_variation = "TimelineMutedLabel"
	title_lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_row.add_child(title_lbl)

	_range_duration_label = Label.new()
	_range_duration_label.name = "IntervalRangeDuration"
	_range_duration_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_range_duration_label.theme_type_variation = "TimelineMutedLabel"
	_range_duration_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_range_duration_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	hdr_row.add_child(_range_duration_label)

	var pair := HBoxContainer.new()
	pair.add_theme_constant_override("separation", 8)
	section.add_child(pair)

	_range_start_spin = _make_range_pill(pair, "起始帧", "IntervalStartFrameSpin", _on_range_start_changed)
	_range_end_spin = _make_range_pill(pair, "结束帧", "IntervalEndFrameSpin", _on_range_end_changed)


func _make_range_pill(parent: HBoxContainer, label_text: String, spin_name: String, callback: Callable) -> SpinBox:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2(9, 4)))
	parent.add_child(card)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	card.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(lbl)
	var spin := SpinBox.new()
	spin.name = spin_name
	spin.step = 1.0
	spin.rounded = true
	spin.min_value = 0
	spin.max_value = 10000
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	spin.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var le := spin.get_line_edit()
	if is_instance_valid(le):
		le.alignment = HORIZONTAL_ALIGNMENT_RIGHT
		le.add_theme_font_override("font", WorkspaceTheme.mono_font())
		le.add_theme_font_size_override("font_size", 12)
		le.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		le.add_theme_stylebox_override("focus", WorkspaceTheme.surface(Color.TRANSPARENT, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(4, 1), 1))
		le.add_theme_stylebox_override("read_only", StyleBoxEmpty.new())
	spin.value_changed.connect(callback)
	row.add_child(spin)
	return spin


func _active_inspected_interval() -> Resource:
	if not is_instance_valid(config_drawer):
		return null
	var content: Control = config_drawer.get_content()
	if is_instance_valid(content) and content.has_method("get_edited_resource"):
		var edited: Resource = content.get_edited_resource()
		if edited is ActionInterval:
			return edited
	return null


func commit_pending_edits() -> void:
	# Toolbar buttons use FOCUS_NONE. Apply the active spin synchronously
	# before a refresh can replace its text with the previous resource value.
	for spin: SpinBox in [_range_start_spin, _range_end_spin, _speed_spin]:
		if is_instance_valid(spin) and spin.is_inside_tree() and spin.get_line_edit().has_focus():
			spin.apply()
			spin.get_line_edit().release_focus()
	if is_instance_valid(timeline):
		timeline._finish_rename(true)


func _on_range_start_changed(value: float) -> void:
	if _syncing_range or not is_instance_valid(timeline) or timeline.clip == null:
		return
	var iv := _active_inspected_interval()
	if iv == null:
		return
	var target := clampi(roundi(value), 0, maxi(0, int(iv.end_frame) - 1))
	if target == int(iv.start_frame):
		return
	if timeline.clip.interval_conflict(iv.track, target, iv.end_frame, iv) != null:
		_reject_range_edit(iv)
		return
	timeline.edit_requested.emit(iv, {"start_frame": target})


func _on_range_end_changed(value: float) -> void:
	if _syncing_range or not is_instance_valid(timeline) or timeline.clip == null:
		return
	var iv := _active_inspected_interval()
	if iv == null:
		return
	var target := clampi(roundi(value), int(iv.start_frame) + 1, int(timeline.clip.total_frames))
	if target == int(iv.end_frame):
		return
	if timeline.clip.interval_conflict(iv.track, iv.start_frame, target, iv) != null:
		_reject_range_edit(iv)
		return
	timeline.edit_requested.emit(iv, {"end_frame": target})


func _reject_range_edit(iv: Resource) -> void:
	_range_start_spin.set_value_no_signal(float(iv.start_frame))
	_range_end_spin.set_value_no_signal(float(iv.end_frame))
	_range_error = "区间与同轨区间重叠，已恢复原帧值，请确认后再保存。"
	report_save_status(_range_error, true)


func consume_range_error() -> String:
	var message := _range_error
	_range_error = ""
	return message


func _sync_interval_range_values(iv: Resource) -> void:
	if iv == null or not is_instance_valid(_range_start_spin) or not is_instance_valid(_range_end_spin):
		return
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else null
	var total := int(clip.total_frames) if clip != null else 30
	var fps := float(clip.frames_per_second) if clip != null and clip.frames_per_second > 0.0 else 30.0
	var start_f := int(iv.start_frame)
	var end_f := int(iv.end_frame)
	var span := maxi(0, end_f - start_f)
	_syncing_range = true
	_range_start_spin.max_value = maxi(0, end_f - 1)
	_range_end_spin.min_value = start_f + 1
	_range_end_spin.max_value = maxi(start_f + 1, total)
	var start_le := _range_start_spin.get_line_edit()
	if not (is_instance_valid(start_le) and start_le.has_focus()):
		_range_start_spin.set_value_no_signal(float(start_f))
	var end_le := _range_end_spin.get_line_edit()
	if not (is_instance_valid(end_le) and end_le.has_focus()):
		_range_end_spin.set_value_no_signal(float(end_f))
	_syncing_range = false
	if is_instance_valid(_range_duration_label):
		_range_duration_label.text = "共 %d 帧 · %.2fs" % [span, float(span) / fps]


func set_document_dirty(value: bool) -> void:
	if _document_dirty == value: return
	_document_dirty = value
	_queue_sync_right_inspector()


func _queue_sync_right_inspector() -> void:
	if _inspector_polish_pending:
		return
	_inspector_polish_pending = true
	call_deferred("_sync_right_inspector")


func _sync_right_inspector() -> void:
	_inspector_polish_pending = false
	if not is_instance_valid(config_drawer):
		return
	_ensure_interval_range_widget()
	_ensure_animation_binding_widget()
	var content: Control = config_drawer.get_content()
	var edited: Resource = content.get_edited_resource() if (is_instance_valid(content) and content.has_method("get_edited_resource")) else null
	var anim_selected: bool = _is_animation_bar_selected() and timeline.clip != null and not _blend_mode
	var is_short_form := edited is ActionInterval or edited is FrameEvent or edited is Track

	# Hide redundant search bar when inspecting short interval/event/track forms
	if is_instance_valid(content):
		var search_ctrl: Variant = content.get("search_field")
		if search_ctrl is Control and is_instance_valid(search_ctrl):
			if is_short_form:
				(search_ctrl as Control).visible = false
			elif edited != null and edited.get_class() != "Resource":
				# Restore for larger resources (ActionClip / State) while respecting Transition
				var is_transition := edited.get_script() != null and String(edited.get_script().resource_path).ends_with("transition.gd")
				(search_ctrl as Control).visible = not is_transition

	# Mount / show side-by-side Time Range section ONLY for ActionInterval
	var direct_body := config_drawer.find_child("DrawerDirectBody", true, false) as Control
	var scroll_body := config_drawer.find_child("DrawerScrollBody", true, false) as Control
	var empty_wrap := config_drawer.find_child("DrawerEmptyHintWrap", true, false) as Control
	var empty_hint := config_drawer.find_child("DrawerEmptyHint", true, false) as Control
	var is_interval := edited is ActionInterval and is_instance_valid(timeline) and timeline.clip != null
	if is_instance_valid(_anim_binding_section):
		if anim_selected and is_instance_valid(direct_body):
			if _anim_binding_section.get_parent() != direct_body:
				if _anim_binding_section.get_parent() != null:
					_anim_binding_section.reparent(direct_body, false)
				else:
					direct_body.add_child(_anim_binding_section)
			if _anim_binding_section.get_index() != 0:
				direct_body.move_child(_anim_binding_section, 0)
			_anim_binding_section.visible = true
			if is_instance_valid(animation_picker):
				animation_picker.visible = not _blend_mode
			_sync_animation_meta_label()
			if not is_instance_valid(content):
				_using_anim_empty_override = true
				direct_body.visible = true
				if is_instance_valid(scroll_body):
					scroll_body.visible = false
				if is_instance_valid(empty_wrap):
					empty_wrap.visible = false
				if is_instance_valid(empty_hint):
					empty_hint.visible = false
			else:
				_using_anim_empty_override = false
		else:
			_anim_binding_section.visible = false
			if _using_anim_empty_override and not is_instance_valid(content):
				_using_anim_empty_override = false
				if is_instance_valid(direct_body):
					direct_body.visible = false
				if is_instance_valid(empty_wrap):
					empty_wrap.visible = true
				if is_instance_valid(empty_hint):
					empty_hint.visible = true
				config_drawer.set_header("配置", "", WorkspaceTheme.ACCENT)
	if is_instance_valid(_interval_range_wrap):
		if is_interval and not anim_selected and is_instance_valid(direct_body):
			if _interval_range_wrap.get_parent() != direct_body:
				if _interval_range_wrap.get_parent() != null:
					_interval_range_wrap.reparent(direct_body, false)
				else:
					direct_body.add_child(_interval_range_wrap)
			var target_idx := 0
			if _interval_range_wrap.get_index() != target_idx:
				direct_body.move_child(_interval_range_wrap, target_idx)
			_interval_range_wrap.visible = true
			_sync_interval_range_values(edited)
		else:
			_interval_range_wrap.visible = false

	# This compact header replaces the shared PropertyPanel title.
	var prefix := "* " if _document_dirty else ""
	if anim_selected:
		config_drawer.set_header(prefix + "动画", "主动画轨道", WorkspaceTheme.ACCENT)
	elif is_instance_valid(timeline) and timeline.clip != null and edited != null:
		if edited is ActionInterval:
			var title_str: String = timeline._interval_name(edited)
			var track_row := int(edited.track)
			var subtitle_str := "%s · %s" % [timeline._track_name(track_row), timeline._track_short_type_name(track_row)]
			config_drawer.set_header(prefix + title_str, subtitle_str, timeline._track_accent(track_row))
		elif edited is FrameEvent:
			var ev_title: String = timeline._event_label(edited)
			var ev_row := int(edited.track)
			config_drawer.set_header(prefix + ev_title, "%s · 帧事件" % timeline._track_name(ev_row), WorkspaceTheme.AMBER)
		elif edited is Track:
			var row_idx: int = timeline.clip.tracks.find(edited)
			if row_idx >= 0:
				config_drawer.set_header(prefix + timeline._track_name(row_idx), timeline._track_type_name(row_idx), timeline._track_accent(row_idx))

	# Hide duplicated stacked start_frame/end_frame, noisy "区间属性" heading, or duplicate ActionAnimationPicker
	if is_instance_valid(content):
		var insp: Variant = content.get("inspector")
		if insp is EditorInspector and is_instance_valid(insp):
			_hide_redundant_interval_fields(insp as EditorInspector, is_interval, anim_selected)


func _hide_redundant_interval_fields(insp: EditorInspector, hide_interval_range: bool, hide_anim_picker: bool = false) -> void:
	for child in insp.get_children():
		if not (child is VBoxContainer):
			continue
		_walk_interval_inspector_nodes(child, hide_interval_range, hide_anim_picker)


func _walk_interval_inspector_nodes(node: Node, hide_interval_range: bool, hide_anim_picker: bool = false) -> void:
	for child in node.get_children():
		if child is EditorProperty:
			var ep := child as EditorProperty
			var prop := String(ep.get_edited_property())
			if prop in ["start_frame", "end_frame"]:
				ep.visible = not hide_interval_range
		elif child is Label and (child as Label).text == "区间属性":
			(child as Label).visible = not hide_interval_range
		elif child.name == "ActionAnimationPicker" and child is Control:
			(child as Control).visible = not hide_anim_picker
		elif not (child is EditorInspector):
			_walk_interval_inspector_nodes(child, hide_interval_range, hide_anim_picker)


func get_config_drawer() -> Control:
	_ensure_config_drawer()
	return config_drawer


func set_entity_profile(profile: Resource, clip: Resource) -> void:
	_entity_profile = profile
	if is_instance_valid(preview): preview.set_entity_profile(profile)
	if is_instance_valid(animation_picker): animation_picker.configure(profile, clip)
	_update_context_labels()


func refresh_animations(force: bool = false) -> void:
	if is_instance_valid(animation_picker): animation_picker.refresh(force)


func set_heading(state: Resource, clip: Resource) -> void:
	_blend_mode = state.kind == 3
	_ensure_top_toolbar()
	_ensure_timing_tools()
	ensure_timeline_layout()
	if is_instance_valid(animation_picker):
		animation_picker.visible = not _blend_mode
		var state_label: String = state.display_name if not state.display_name.is_empty() else "未命名状态"
		var clip_label: String = clip.display_name if not clip.display_name.is_empty() else String(clip.id)
		animation_picker.tooltip_text = "所属 State：%s\n关联动作：%s" % [state_label, clip_label]
	_sync_frame_readout()
	_update_context_labels()
	_update_footer_status(true)
	_process(0)


func _update_context_labels() -> void:
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else (preview.clip if is_instance_valid(preview) else null)
	var fps_val := float(clip.frames_per_second) if clip != null and is_finite(clip.frames_per_second) and clip.frames_per_second > 0.0 else ActionClip.default_frames_per_second()
	var fps_str := "%d FPS" % roundi(fps_val)
	var entity_name := ""
	if _entity_profile != null:
		var dn: Variant = _entity_profile.get("display_name")
		if dn != null and not String(dn).strip_edges().is_empty():
			entity_name = String(dn).strip_edges()
	if is_instance_valid(_context_label):
		_context_label.text = ("%s  ·  %s" % [entity_name, fps_str]) if not entity_name.is_empty() else fps_str
	if is_instance_valid(_footer_fps):
		_footer_fps.text = fps_str


func report_save_status(message: String, is_error: bool) -> void:
	if not is_instance_valid(_footer_status): return
	# The periodic clip validation cannot judge the rest of the FSM.
	# Keep the actual save result visible until the next edit.
	_showing_save_status = true
	_footer_dot.color = WorkspaceTheme.DANGER if is_error else WorkspaceTheme.SUCCESS
	_footer_status.add_theme_color_override("font_color", _footer_dot.color)
	_footer_status.text = message.get_slice("\n", 0)
	_footer_status.tooltip_text = message


func clear_save_status() -> void:
	_range_error = ""
	if not _showing_save_status: return
	_showing_save_status = false
	_footer_status.remove_theme_color_override("font_color")
	_update_footer_status(true)


func _update_footer_status(force: bool = false) -> void:
	if _showing_save_status or not is_instance_valid(_footer_status):
		return
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else null
	if clip == null:
		if is_instance_valid(_footer_dot):
			_footer_dot.color = WorkspaceTheme.MUTED
		_footer_status.text = "未选择动作"
		_footer_status.tooltip_text = ""
		return
	var track_total: int = clip.track_count() + 1 # Includes Row 0 Master Animation track
	var errors: PackedStringArray = clip.validate()
	if clip.has_method("validate_interval_overlaps"):
		errors.append_array(clip.validate_interval_overlaps())
	var sel_suffix := ""
	if _is_animation_bar_selected():
		sel_suffix = "  ·  选中 主动画轨道"
	elif is_instance_valid(timeline) and timeline.selected_item != null and timeline.selected_item is ActionInterval:
		var iv: Resource = timeline.selected_item
		var span := maxi(0, int(iv.end_frame) - int(iv.start_frame))
		sel_suffix = "  ·  选中 %d–%d 帧 (%d 帧)" % [int(iv.start_frame), int(iv.end_frame), span]
	if errors.is_empty():
		if is_instance_valid(_footer_dot):
			_footer_dot.color = WorkspaceTheme.SUCCESS
		_footer_status.text = "校验通过 · %d 条轨道%s" % [track_total, sel_suffix]
		_footer_status.tooltip_text = "所有轨道、区间与帧事件校验通过 · 按 Ctrl+S 保存。"
	else:
		if is_instance_valid(_footer_dot):
			_footer_dot.color = WorkspaceTheme.WARNING
		_footer_status.text = "%d 项校验提示 · %d 条轨道%s" % [errors.size(), track_total, sel_suffix]
		_footer_status.tooltip_text = "\n".join(errors) + "\n\n按 Ctrl+S 保存。"


func _sync_frame_readout() -> void:
	if not is_instance_valid(_frame_readout):
		return
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else (preview.clip if is_instance_valid(preview) else null)
	if clip == null:
		_frame_readout.text = "0 / 0"
		return
	var cur: float = float(timeline.playhead) if is_instance_valid(timeline) else (float(preview.frame) if is_instance_valid(preview) else 0.0)
	var text := "%d / %d" % [roundi(cur), int(clip.total_frames)]
	if text != _last_frame_text:
		_last_frame_text = text
		_frame_readout.text = text


func _sync_play_button() -> void:
	if not is_instance_valid(_play_button):
		return
	var is_playing := is_instance_valid(preview) and bool(preview.playing)
	_play_button.icon = _toolbar_icon(&"pause" if is_playing else &"play", 12)
	_play_button.theme_type_variation = "TimelinePrimaryButton" if is_playing else "Button"
	_play_button.tooltip_text = "暂停预览 (Space)" if is_playing else "播放预览 (Space)"


func _toggle_playback() -> void:
	if not is_instance_valid(preview):
		return
	if preview.has_method("toggle_playback"):
		preview.toggle_playback()
	else:
		preview.playing = not preview.playing
	_sync_play_button()


func _step_frame(delta_frames: int) -> void:
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else null
	if is_instance_valid(preview) and preview.clip != null and is_instance_valid(preview.rig):
		if preview.has_method("step_frame"):
			preview.step_frame(delta_frames)
		else:
			preview.playing = false
			preview.seek(clampf(roundf(preview.frame) + float(delta_frames), 0.0, float(preview.clip.total_frames)))
	elif clip != null and is_instance_valid(timeline):
		if is_instance_valid(preview):
			preview.set_playing(false)
		timeline.playhead = clampf(roundf(timeline.playhead) + float(delta_frames), 0.0, float(clip.total_frames))
		timeline.queue_redraw()
	_sync_play_button()
	_sync_frame_readout()


func _on_zoom_slider_changed(value: float) -> void:
	if _syncing_zoom or not is_instance_valid(timeline):
		return
	if timeline.has_method("set_zoom"):
		timeline.set_zoom(value, false)


func _on_timeline_zoom_changed(value: float) -> void:
	if not is_instance_valid(_zoom_slider):
		return
	_syncing_zoom = true
	_zoom_slider.set_value_no_signal(value)
	_syncing_zoom = false


func _ensure_navigation() -> void:
	# Build the integrated Timeline Control Bar (transport + add + zoom + maximize)
	if not is_instance_valid(tools): return
	var legacy_navigation := get_node_or_null("TimelineNavigationMargin")
	if legacy_navigation != null:
		if is_instance_valid(_maximize_button) and legacy_navigation.is_ancestor_of(_maximize_button):
			_maximize_button.reparent(tools)
		remove_child(legacy_navigation)
		legacy_navigation.queue_free()

	# Clean out legacy titles/buttons that moved to top toolbar
	for old_name in ["TimelineToolbarTitle", "TimelineToolbarDivider", "ActionSpeedLabel", "ActionSpeedDivider", "ActionClipConfigButton", "ActionOwnerStateButton", "ActionSpeedSpin"]:
		var old_node := tools.get_node_or_null(old_name)
		if old_node != null and old_node != _action_config_button and old_node != _state_config_button and old_node != _speed_spin:
			tools.remove_child(old_node)
			old_node.queue_free()

	if not is_instance_valid(_prev_frame_button):
		_prev_frame_button = Button.new()
		_prev_frame_button.name = "TimelinePrevFrame"
		_prev_frame_button.icon = _toolbar_icon(&"prev_frame", 12)
		_prev_frame_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_prev_frame_button.focus_mode = Control.FOCUS_NONE
		_prev_frame_button.theme_type_variation = "ToolbarButton"
		_prev_frame_button.custom_minimum_size = Vector2(26, 24)
		_prev_frame_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_prev_frame_button.tooltip_text = "上一帧 (←)"
		_prev_frame_button.pressed.connect(func() -> void: _step_frame(-1))
		tools.add_child(_prev_frame_button)

	if not is_instance_valid(_play_button):
		_play_button = Button.new()
		_play_button.name = "TimelinePlayToggle"
		_play_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_play_button.focus_mode = Control.FOCUS_NONE
		_play_button.custom_minimum_size = Vector2(28, 24)
		_play_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_play_button.pressed.connect(_toggle_playback)
		tools.add_child(_play_button)
	_sync_play_button()

	if not is_instance_valid(_next_frame_button):
		_next_frame_button = Button.new()
		_next_frame_button.name = "TimelineNextFrame"
		_next_frame_button.icon = _toolbar_icon(&"next_frame", 12)
		_next_frame_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_next_frame_button.focus_mode = Control.FOCUS_NONE
		_next_frame_button.theme_type_variation = "ToolbarButton"
		_next_frame_button.custom_minimum_size = Vector2(26, 24)
		_next_frame_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_next_frame_button.tooltip_text = "下一帧 (→)"
		_next_frame_button.pressed.connect(func() -> void: _step_frame(1))
		tools.add_child(_next_frame_button)

	if not is_instance_valid(_frame_readout):
		_frame_readout = Label.new()
		_frame_readout.name = "TimelineFrameReadout"
		_frame_readout.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_frame_readout.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_frame_readout.add_theme_font_size_override("font_size", 12)
		_frame_readout.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
		_frame_readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_frame_readout.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_frame_readout.custom_minimum_size = Vector2(56, 24)
		_frame_readout.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tools.add_child(_frame_readout)
	_sync_frame_readout()

	_ensure_add_menu()

	var spacer := tools.get_node_or_null("TimelineBarSpacer") as Control
	if spacer == null:
		spacer = Control.new()
		spacer.name = "TimelineBarSpacer"
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tools.add_child(spacer)

	if not is_instance_valid(_zoom_label):
		_zoom_label = Label.new()
		_zoom_label.name = "TimelineZoomLabel"
		_zoom_label.text = "缩放"
		_zoom_label.theme_type_variation = "TimelineMutedLabel"
		_zoom_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_zoom_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tools.add_child(_zoom_label)

	if not is_instance_valid(_zoom_slider):
		_zoom_slider = HSlider.new()
		_zoom_slider.name = "TimelineZoomSlider"
		_zoom_slider.min_value = 0.5
		_zoom_slider.max_value = 4.0
		_zoom_slider.step = 0.05
		_zoom_slider.value = 1.0
		_zoom_slider.focus_mode = Control.FOCUS_NONE
		_zoom_slider.custom_minimum_size = Vector2(92, 18)
		_zoom_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_zoom_slider.tooltip_text = "缩放时间轴横向帧间距（也可按住 Ctrl + 滚轮缩放）"
		_zoom_slider.value_changed.connect(_on_zoom_slider_changed)
		tools.add_child(_zoom_slider)
	var track_bg := StyleBoxFlat.new()
	track_bg.bg_color = WorkspaceTheme.BORDER_SUBTLE
	track_bg.set_corner_radius_all(2)
	track_bg.content_margin_top = 2
	track_bg.content_margin_bottom = 2
	var track_fill := StyleBoxFlat.new()
	track_fill.bg_color = WorkspaceTheme.ACCENT_FILL
	track_fill.set_corner_radius_all(2)
	track_fill.content_margin_top = 2
	track_fill.content_margin_bottom = 2
	var track_fill_hi := StyleBoxFlat.new()
	track_fill_hi.bg_color = WorkspaceTheme.ACCENT
	track_fill_hi.set_corner_radius_all(2)
	track_fill_hi.content_margin_top = 2
	track_fill_hi.content_margin_bottom = 2
	_zoom_slider.add_theme_stylebox_override("slider", track_bg)
	_zoom_slider.add_theme_stylebox_override("grabber_area", track_fill)
	_zoom_slider.add_theme_stylebox_override("grabber_area_highlight", track_fill_hi)
	_zoom_slider.add_theme_icon_override("grabber", _slider_knob(false))
	_zoom_slider.add_theme_icon_override("grabber_highlight", _slider_knob(true))

	if not is_instance_valid(_maximize_button):
		_maximize_button = Button.new()
		_maximize_button.name = "MaximizeTimeline"
		_maximize_button.toggle_mode = true
		_maximize_button.toggled.connect(set_timeline_maximized)
		tools.add_child(_maximize_button)
	_maximize_button.text = ""
	_maximize_button.icon = _toolbar_icon(&"restore" if _timeline_maximized else &"maximize", 13)
	_maximize_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_maximize_button.custom_minimum_size = Vector2(26, 24)
	_maximize_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_maximize_button.focus_mode = Control.FOCUS_NONE
	_maximize_button.theme_type_variation = "ToolbarButton"
	_maximize_button.tooltip_text = "恢复动画预览" if _timeline_maximized else "最大化轨道编辑区"
	_maximize_button.set_pressed_no_signal(_timeline_maximized)


func _on_speed_spin_changed(value: float) -> void:
	if _syncing_speed: return
	var clip: Resource = timeline.clip if is_instance_valid(timeline) else null
	if clip == null or not is_finite(value) or value < 0.0: return
	if is_equal_approx(float(clip.speed), value): return
	speed_change_requested.emit(value)


func ensure_timeline_layout() -> void:
	# Also upgrade an existing page after editor script reload, without rebuilding
	# the timeline or replacing its selection, scroll container or document.
	if not is_instance_valid(preview) or not is_instance_valid(timeline): return
	if not is_instance_valid(_split): _split = preview.get_parent() as VSplitContainer
	if not is_instance_valid(_timeline_scroll): _timeline_scroll = timeline.get_parent() as ScrollContainer
	if not is_instance_valid(_split) or not is_instance_valid(_timeline_scroll): return
	_track_area = _timeline_scroll.get_parent() as Control
	if preview.has_method("configure_stage"):
		preview.configure_stage(GroundStageScene, true, true)
	if preview.has_method("set_clean_stage_mode"):
		preview.set_clean_stage_mode(true)
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.size_flags_stretch_ratio = 0.46
	preview.minimum_view_size = Vector2(240, 140)
	if is_instance_valid(preview._view): preview._view.custom_minimum_size = preview.minimum_view_size
	_track_area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_track_area.size_flags_stretch_ratio = 0.54
	_track_area.custom_minimum_size.y = 200
	_timeline_scroll.custom_minimum_size.y = 160
	timeline.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var hide_hint := Callable(self, "_on_timeline_scrolled")
	for bar in [_timeline_scroll.get_h_scroll_bar(), _timeline_scroll.get_v_scroll_bar()]:
		if is_instance_valid(bar) and not bar.value_changed.is_connected(hide_hint):
			bar.value_changed.connect(hide_hint)
	_split.add_theme_constant_override("autohide", 0)
	_split.add_theme_constant_override("separation", 2)
	_split.add_theme_constant_override("minimum_grab_thickness", 8)
	_split.get_drag_area_control().tooltip_text = "上下拖动，调整动画预览与轨道编辑区的高度。"
	_ensure_top_toolbar()
	_ensure_config_drawer()
	_ensure_navigation()
	_ensure_footer()
	_apply_timeline_layout()
	_ensure_workspace_style()


func _ensure_workspace_style() -> void:
	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 0)
	if _workspace_surface == null:
		_workspace_surface = WorkspaceTheme.flat_surface(WorkspaceTheme.BG_DEEP)
		_header_strip_surface = WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2.ZERO)
		_toolbar_surface = WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 4))
		_toolbar_surface.border_width_top = 1
		_preview_surface = WorkspaceTheme.flat_surface(WorkspaceTheme.PREVIEW_BG)
		_timeline_surface = WorkspaceTheme.flat_surface(WorkspaceTheme.BG_DEEP)
	_workspace_surface.bg_color = WorkspaceTheme.BG_DEEP
	_header_strip_surface.bg_color = WorkspaceTheme.SURFACE
	_header_strip_surface.border_color = WorkspaceTheme.BORDER_SUBTLE
	_toolbar_surface.bg_color = WorkspaceTheme.SURFACE
	_toolbar_surface.border_color = WorkspaceTheme.BORDER_SUBTLE
	_preview_surface.bg_color = WorkspaceTheme.PREVIEW_BG
	_timeline_surface.bg_color = WorkspaceTheme.BG_DEEP
	if is_instance_valid(_top_toolbar_panel):
		_top_toolbar_panel.visible = false
		_top_toolbar_panel.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 6)))
	if is_instance_valid(animation_picker):
		if animation_picker.has_method("set_inspector_mode"):
			animation_picker.set_inspector_mode(true)
		elif animation_picker.has_method("set_compact_toolbar_mode"):
			animation_picker.set_compact_toolbar_mode(true)
	_style_speed_spin()
	if is_instance_valid(preview) and is_instance_valid(preview._stage) and preview._stage.has_method("apply_palette"):
		preview._stage.apply_palette()
	if is_instance_valid(_timing_tools):
		_timing_tools.add_theme_constant_override("h_separation", 8)
		_timing_tools.add_theme_constant_override("v_separation", 4)
	if is_instance_valid(_timing_summary): _timing_summary.theme_type_variation = "TimelineMutedLabel"
	if is_instance_valid(tools):
		tools.custom_minimum_size.y = 34
		tools.add_theme_constant_override("separation", 5)
		if not tools.child_entered_tree.is_connected(_queue_toolbar_style): tools.child_entered_tree.connect(_queue_toolbar_style)
		if not tools.child_order_changed.is_connected(_queue_toolbar_style): tools.child_order_changed.connect(_queue_toolbar_style)
		_apply_toolbar_style()
	for control in [self, _track_area, tools, preview, _timeline_scroll]:
		if is_instance_valid(control) and not control.item_rect_changed.is_connected(queue_redraw): control.item_rect_changed.connect(queue_redraw)
	if is_instance_valid(timeline):
		if _timeline_palette_revision != WorkspaceTheme.PALETTE_REVISION:
			timeline._styles.clear()
			_timeline_palette_revision = WorkspaceTheme.PALETTE_REVISION
		timeline.queue_redraw()
	queue_redraw()


func _queue_toolbar_style(_child: Node = null) -> void:
	if _toolbar_style_pending: return
	_toolbar_style_pending = true
	call_deferred("_apply_toolbar_style")


func _apply_toolbar_style() -> void:
	if not is_instance_valid(tools):
		_toolbar_style_pending = false
		return
	_toolbar_style_pending = true
	# Open action pages can still contain the buttons from the previous toolbar.
	for child in tools.get_children():
		if child is Button and not child is MenuButton and child.text in LEGACY_TOOL_LABELS:
			tools.remove_child(child)
			child.queue_free()
	var left_pad := tools.get_node_or_null("TimelineBarLeftPad") as Control
	if left_pad == null:
		left_pad = Control.new()
		left_pad.name = "TimelineBarLeftPad"
		left_pad.custom_minimum_size = Vector2(6, 0)
		left_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tools.add_child(left_pad)
	var right_pad := tools.get_node_or_null("TimelineBarRightPad") as Control
	if right_pad == null:
		right_pad = Control.new()
		right_pad.name = "TimelineBarRightPad"
		right_pad.custom_minimum_size = Vector2(6, 0)
		right_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tools.add_child(right_pad)

	_ensure_add_menu()

	var ordered: Array[Node] = [
		left_pad,
		_prev_frame_button,
		_play_button,
		_next_frame_button,
		_frame_readout,
		_add_menu_button,
		tools.get_node_or_null("TimelineBarSpacer"),
		_zoom_label,
		_zoom_slider,
		_maximize_button,
		right_pad,
	]
	var slot := 0
	for node in ordered:
		if is_instance_valid(node) and node.get_parent() == tools:
			if node.get_index() != slot:
				tools.move_child(node, slot)
			slot += 1
	_toolbar_style_pending = false
	queue_redraw()


func _ensure_add_menu() -> void:
	if not is_instance_valid(_add_menu_button):
		_add_menu_button = tools.get_node_or_null("TimelineAddMenu") as MenuButton
		if _add_menu_button == null:
			_add_menu_button = MenuButton.new()
			_add_menu_button.name = "TimelineAddMenu"
			tools.add_child(_add_menu_button)
	_add_menu_button.text = "+ 新增 ▾"
	_add_menu_button.flat = false
	_add_menu_button.focus_mode = Control.FOCUS_NONE
	_add_menu_button.custom_minimum_size = Vector2(0, 24)
	_add_menu_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_add_menu_button.add_theme_color_override("font_color", Color.WHITE)
	_add_menu_button.add_theme_color_override("font_hover_color", Color.WHITE)
	_add_menu_button.add_theme_color_override("font_pressed_color", Color.WHITE)
	_add_menu_button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL, Color("2e628f"), WorkspaceTheme.RADIUS_SM, Vector2(10, 3)))
	_add_menu_button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL_HOVER, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 3)))
	_add_menu_button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL.darkened(0.1), WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 3)))
	var menu := _add_menu_button.get_popup()
	if not menu.about_to_popup.is_connected(_refresh_add_menu):
		menu.about_to_popup.connect(_refresh_add_menu)
	if not menu.id_pressed.is_connected(_on_add_item_selected):
		menu.id_pressed.connect(_on_add_item_selected)
	_refresh_add_menu()


func _refresh_add_menu() -> void:
	if not is_instance_valid(_add_menu_button): return
	var menu := _add_menu_button.get_popup()
	menu.clear()
	_add_menu_item(menu, "状态轨道", AddItem.STATE_TRACK, Track.kind_description(Track.Kind.STATE))
	_add_menu_item(menu, "行为轨道", AddItem.BEHAVIOR_TRACK, Track.kind_description(Track.Kind.BEHAVIOR))
	_add_menu_item(menu, "帧事件", AddItem.FRAME_EVENT, "在活动行为轨道的播放头位置插入一次性触发的帧事件。")
	_add_menu_item(menu, "蓝图轨道", AddItem.BLUEPRINT_TRACK, Track.kind_description(Track.Kind.BLUEPRINT))
	if TagBridge.is_available():
		_add_menu_item(menu, "Tag轨道", AddItem.TAG_TRACK, Track.kind_description(Track.Kind.TAG))


func _add_menu_item(menu: PopupMenu, label: String, id: int, tip: String) -> void:
	var idx := menu.item_count
	menu.add_item(label, id)
	if not tip.is_empty():
		menu.set_item_tooltip(idx, tip)


func _on_timeline_scrolled(_value: float) -> void:
	if is_instance_valid(timeline) and timeline.has_method("_hide_hover_hint"):
		timeline._hide_hover_hint()


func _on_add_item_selected(id: int) -> void:
	match id:
		AddItem.STATE_TRACK: track_create_requested.emit(Track.Kind.STATE)
		AddItem.BEHAVIOR_TRACK: track_create_requested.emit(Track.Kind.BEHAVIOR)
		AddItem.FRAME_EVENT: add_event_requested.emit()
		AddItem.BLUEPRINT_TRACK: track_create_requested.emit(Track.Kind.BLUEPRINT)
		AddItem.TAG_TRACK:
			if TagBridge.is_available(): track_create_requested.emit(Track.Kind.TAG)


func _draw() -> void:
	if _workspace_surface == null: return
	draw_style_box(_workspace_surface, Rect2(Vector2.ZERO, size))
	var inv_xform := get_global_transform().affine_inverse()
	if is_instance_valid(preview) and preview.is_visible_in_tree() and _preview_surface != null:
		var preview_rect: Rect2 = (inv_xform * preview.get_global_transform()) * Rect2(Vector2.ZERO, preview.size)
		draw_style_box(_preview_surface, preview_rect)
	if is_instance_valid(tools) and tools.is_visible_in_tree():
		var toolbar_rect: Rect2 = (inv_xform * tools.get_global_transform()) * Rect2(Vector2.ZERO, tools.size)
		draw_style_box(_toolbar_surface, toolbar_rect)
	if is_instance_valid(_timeline_scroll) and _timeline_scroll.is_visible_in_tree() and _timeline_surface != null:
		var scroll_rect: Rect2 = (inv_xform * _timeline_scroll.get_global_transform()) * Rect2(Vector2.ZERO, _timeline_scroll.size)
		draw_style_box(_timeline_surface, scroll_rect)


func set_timeline_maximized(enabled: bool) -> void:
	ensure_timeline_layout()
	if enabled == _timeline_maximized or not is_instance_valid(_split): return
	if enabled:
		_normal_split_offset = _split.split_offset
		_normal_scroll = Vector2i(_timeline_scroll.scroll_horizontal, _timeline_scroll.scroll_vertical)
		preview.set_playing(false)
		preview.release_camera()
	_timeline_maximized = enabled
	_layout_revision += 1
	_apply_timeline_layout()
	_restore_timeline_view(_layout_revision, not enabled)


func _apply_timeline_layout() -> void:
	if is_instance_valid(preview):
		preview.visible = not _timeline_maximized
	if is_instance_valid(animation_picker):
		animation_picker.visible = not _blend_mode
	_apply_timing_visibility()
	if is_instance_valid(_maximize_button):
		_maximize_button.set_pressed_no_signal(_timeline_maximized)
		_maximize_button.icon = _toolbar_icon(&"restore" if _timeline_maximized else &"maximize", 13)
		_maximize_button.tooltip_text = "恢复动画预览" if _timeline_maximized else "最大化轨道编辑区"


func _restore_timeline_view(revision: int, restore_split: bool) -> void:
	if not is_inside_tree(): return
	var tree := get_tree()
	if tree == null: return
	await tree.process_frame
	if not is_instance_valid(self) or not is_inside_tree() or revision != _layout_revision: return
	if restore_split and is_instance_valid(_split): _split.split_offset = _normal_split_offset
	tree = get_tree()
	if tree == null: return
	await tree.process_frame
	if not is_instance_valid(self) or not is_inside_tree() or revision != _layout_revision: return
	if is_instance_valid(_timeline_scroll):
		_timeline_scroll.scroll_horizontal = _normal_scroll.x
		_timeline_scroll.scroll_vertical = _normal_scroll.y


func _ensure_timing_tools() -> void:
	if not is_instance_valid(preview) or not is_instance_valid(_top_toolbar): return
	set_process(true)
	if not is_instance_valid(_timing_toggle):
		_timing_toggle = _top_toolbar.get_node_or_null("AnimationTimingToggle") as Button
		if _timing_toggle == null:
			_timing_toggle = Button.new()
			_timing_toggle.name = "AnimationTimingToggle"
			_top_toolbar.add_child(_timing_toggle)
			var spacer := _top_toolbar.get_node_or_null("TopToolbarSpacer")
			if spacer != null:
				_top_toolbar.move_child(_timing_toggle, spacer.get_index())
		_timing_toggle.toggle_mode = true
		_timing_toggle.focus_mode = Control.FOCUS_NONE
		_timing_toggle.theme_type_variation = "TimelineQuietButton"
		_timing_toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_timing_toggle.tooltip_text = "展开动画时长同步设置与实际速度说明。"
	if _timing_toggle.toggled.is_connected(set_timing_expanded):
		_timing_toggle.toggled.disconnect(set_timing_expanded)
	if not _timing_toggle.toggled.is_connected(_on_timing_toggled):
		_timing_toggle.toggled.connect(_on_timing_toggled)
	if not is_instance_valid(_timing_panel):
		_timing_panel = PanelContainer.new()
		_timing_panel.name = "AnimationTimingPanel"
		_timing_panel.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 6)))
		add_child(_timing_panel)
		if is_instance_valid(_top_toolbar_panel):
			move_child(_timing_panel, _top_toolbar_panel.get_index() + 1)
		var stack := VBoxContainer.new()
		stack.add_theme_constant_override("separation", 4)
		_timing_panel.add_child(stack)
		_timing_tools = HFlowContainer.new()
		_timing_tools.name = "AnimationTimingTools"
		stack.add_child(_timing_tools)
		var label := Label.new()
		label.text = "目标 FPS"
		label.theme_type_variation = "TimelineMutedLabel"
		label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_timing_tools.add_child(label)
		_timing_fps = SpinBox.new()
		_timing_fps.min_value = 1
		_timing_fps.max_value = 240
		_timing_fps.allow_greater = true
		_timing_fps.value = ActionClip.default_frames_per_second()
		_timing_fps.tooltip_text = "点击同步时使用的逻辑编辑帧率（默认跟随当前动作或项目设置中的统一逻辑帧率）。修改此数值本身不会改动动作。"
		_timing_tools.add_child(_timing_fps)
		_sync_timing = Button.new()
		_sync_timing.text = "按动画时长同步"
		_sync_timing.focus_mode = Control.FOCUS_NONE
		_sync_timing.theme_type_variation = "TimelinePrimaryButton"
		_sync_timing.tooltip_text = "以绑定动画的真实秒数和目标 FPS 计算总帧数；事件和区间按比例调整，保留对应动画位置。支持一次撤销，不修改播放倍率或源动画。"
		_sync_timing.pressed.connect(func() -> void: sync_timing_requested.emit(_timing_fps.value))
		_timing_tools.add_child(_sync_timing)
		_timing_summary = Label.new()
		_timing_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_timing_summary.theme_type_variation = "TimelineMutedLabel"
		_timing_summary.tooltip_text = "整段动画映射到动作时间轴。实际速度 = 动画秒数 ÷ 动作秒数 × 默认播放倍率。FBX 导入的烘焙 FPS 仅影响采样精度，不决定逻辑帧率。"
		stack.add_child(_timing_summary)
	_apply_timing_visibility()
	_process(0)


func _on_timing_toggled(expanded: bool) -> void:
	if expanded:
		_timing_manual_expanded = true
		_timing_auto_expanded = false
		_timing_dismissed_key.clear()
	else:
		_timing_manual_expanded = false
		_timing_auto_expanded = false
		if _timing_mismatched:
			_timing_dismissed_key = _current_mismatch_key()
	set_timing_expanded(expanded)


func _current_mismatch_key() -> Array:
	var clip: Resource = preview.clip if is_instance_valid(preview) else null
	var seconds: float = preview.bound_animation_seconds() if is_instance_valid(preview) else 0.0
	if clip == null:
		return []
	return [clip, clip.animation_name, snappedf(seconds, 0.001), clip.total_frames, snappedf(clip.frames_per_second, 0.01)]


func set_timing_expanded(expanded: bool) -> void:
	_timing_expanded = expanded
	_apply_timing_visibility()
	if expanded: _process(0)


func _apply_timing_visibility() -> void:
	# Top toolbar strip and timing drawer stay hidden in the streamlined Timeline layout;
	# internal controls and state remain updated for tests and external integrations.
	if is_instance_valid(_timing_panel):
		_timing_panel.visible = false
	for control in [_timing_tools, _timing_summary]:
		if is_instance_valid(control): control.visible = false
	if is_instance_valid(_timing_toggle):
		_timing_toggle.set_pressed_no_signal(_timing_expanded)
		if _timing_mismatched:
			_timing_toggle.text = "⚠ 同步"
			_timing_toggle.add_theme_color_override("font_color", WorkspaceTheme.AMBER)
			_timing_toggle.add_theme_color_override("font_hover_color", WorkspaceTheme.AMBER.lightened(0.15))
			_timing_toggle.add_theme_color_override("font_pressed_color", WorkspaceTheme.AMBER)
		else:
			_timing_toggle.text = "同步"
			_timing_toggle.remove_theme_color_override("font_color")
			_timing_toggle.remove_theme_color_override("font_hover_color")
			_timing_toggle.remove_theme_color_override("font_pressed_color")


func _sync_speed_control(clip: Resource) -> void:
	if not is_instance_valid(_speed_spin):
		return
	var valid := clip != null
	_speed_spin.editable = valid
	if not valid:
		return
	var line_edit := _speed_spin.get_line_edit()
	if is_instance_valid(line_edit) and line_edit.has_focus():
		return
	var target := float(clip.speed) if is_finite(clip.speed) and clip.speed >= 0.0 else 1.0
	if not is_equal_approx(_speed_spin.value, target):
		_syncing_speed = true
		_speed_spin.set_value_no_signal(target)
		_syncing_speed = false


func _process(delta: float) -> void:
	if not is_instance_valid(_timing_toggle): _ensure_timing_tools()
	var active_clip: Resource = timeline.clip if is_instance_valid(timeline) else (preview.clip if is_instance_valid(preview) else null)
	_sync_speed_control(active_clip)
	_sync_frame_readout()
	_sync_play_button()

	# Keep right inspector header / range / animation binding synced with undo/redo or drag edits
	if is_instance_valid(config_drawer):
		var content: Control = config_drawer.get_content()
		var edited: Resource = content.get_edited_resource() if (is_instance_valid(content) and content.has_method("get_edited_resource")) else null
		var anim_sel: bool = _is_animation_bar_selected()
		var key: Array = [content, edited, anim_sel]
		if anim_sel and is_instance_valid(timeline) and timeline.clip != null:
			key.append_array([timeline.clip.animation_name, timeline.clip.total_frames, timeline.clip.frames_per_second])
		if edited is ActionInterval:
			key.append_array([edited.start_frame, edited.end_frame, edited.track, edited.display_name, edited.behavior])
		elif edited is FrameEvent:
			key.append_array([edited.frame, edited.track, edited.id, edited.behavior])
		elif edited is Track:
			key.append_array([edited.display_name, edited.kind])
		if key != _last_inspected_key:
			_last_inspected_key = key
			_queue_sync_right_inspector()

	# Periodically refresh footer validation and FPS context
	_footer_timer += delta
	if _footer_timer >= 0.35 or delta == 0.0:
		_footer_timer = 0.0
		_update_context_labels()
		_update_footer_status(false)

	if not is_instance_valid(_timing_summary) or not is_instance_valid(preview): return
	var seconds: float = preview.bound_animation_seconds()
	var clip: Resource = preview.clip
	if clip != null and is_instance_valid(_timing_fps):
		var clip_fps := float(clip.frames_per_second) if is_finite(clip.frames_per_second) and clip.frames_per_second > 0.0 else ActionClip.default_frames_per_second()
		if _timing_fps_clip != clip or not is_equal_approx(_timing_fps_clip_value, clip_fps):
			_timing_fps_clip = clip
			_timing_fps_clip_value = clip_fps
			var fps_edit := _timing_fps.get_line_edit()
			if not (is_instance_valid(fps_edit) and fps_edit.has_focus()):
				_timing_fps.set_value_no_signal(clip_fps)
	_sync_timing.disabled = seconds <= 0.0
	if seconds <= 0.0 or clip == null:
		_set_timing_mismatch(false)
		_timing_summary.remove_theme_color_override("font_color")
		_timing_summary.text = "先绑定有效动画，再按动画时长同步时间轴。"
		return
	if clip.total_frames <= 0 or not is_finite(clip.frames_per_second) or clip.frames_per_second <= 0:
		_set_timing_mismatch(false)
		_timing_summary.remove_theme_color_override("font_color")
		_timing_summary.text = "请配置有效的动作总帧数与编辑帧率。"
		return
	var duration: float = clip.duration_seconds()
	var mismatched := ActionTiming.is_duration_mismatched(clip, seconds)
	_set_timing_mismatch(mismatched)
	if mismatched:
		_timing_summary.add_theme_color_override("font_color", WorkspaceTheme.AMBER)
		_timing_summary.text = "⚠ 动作时长 %.3f 秒与源动画 %.3f 秒不一致（%s 帧 / %s FPS · 实际速度 %.3f×）" % [duration, seconds, clip.total_frames, clip.frames_per_second, seconds / duration * clip.speed]
	else:
		_timing_summary.remove_theme_color_override("font_color")
		_timing_summary.text = "源动画 %.3f 秒 · 动作 %.3f 秒（%s 帧 / %s FPS）· 实际速度 %.3f×" % [seconds, duration, clip.total_frames, clip.frames_per_second, seconds / duration * clip.speed]


func _set_timing_mismatch(mismatched: bool) -> void:
	var changed := _timing_mismatched != mismatched
	_timing_mismatched = mismatched
	if mismatched:
		var key := _current_mismatch_key()
		if not _timing_expanded and not _timeline_maximized and key != _timing_dismissed_key:
			_timing_auto_expanded = true
			_timing_expanded = true
			changed = true
	else:
		_timing_dismissed_key.clear()
		if _timing_auto_expanded and not _timing_manual_expanded:
			_timing_auto_expanded = false
			_timing_expanded = false
			changed = true
	if changed:
		_apply_timing_visibility()


func get_host_window() -> Window:
	return get_window()


func _is_text_focus_active() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var focus := vp.gui_get_focus_owner()
	if not is_instance_valid(focus):
		return false
	if focus is LineEdit or focus is TextEdit or focus is CodeEdit:
		return true
	if focus.get_parent() is SpinBox:
		return true
	return false


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if not (event is InputEventKey and event.pressed):
		return
	var key_event := event as InputEventKey
	if (key_event.ctrl_pressed or key_event.meta_pressed) and not key_event.alt_pressed and not key_event.echo and key_event.keycode == KEY_S:
		save_requested.emit()
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		return
	if not key_event.echo and key_event.keycode == KEY_ESCAPE:
		if is_instance_valid(timeline) and timeline.get("_rename_item") != null:
			return
		if is_instance_valid(config_drawer) and config_drawer.handle_escape():
			var vp := get_viewport()
			if vp != null:
				vp.set_input_as_handled()
		return
	if key_event.ctrl_pressed or key_event.alt_pressed or key_event.meta_pressed:
		return
	if is_instance_valid(timeline) and timeline.get("_rename_item") != null:
		return
	if _is_text_focus_active():
		return
	if key_event.keycode == KEY_SPACE and not key_event.echo:
		_toggle_playback()
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
	elif key_event.keycode == KEY_LEFT:
		_step_frame(-1)
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
	elif key_event.keycode == KEY_RIGHT:
		_step_frame(1)
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		if is_instance_valid(config_drawer) and config_drawer.is_open():
			config_drawer.close_drawer(false)
		if is_instance_valid(timeline) and timeline.has_method("_hide_hover_hint"):
			timeline._hide_hover_hint()
		if is_instance_valid(preview):
			preview.set_playing(false)
			preview.release_camera()


func suspend_preview(remember_playback: bool = true) -> void:
	if is_instance_valid(preview):
		_was_playing_before_suspend = preview.playing if remember_playback else false
		preview.set_playing(false)
		preview.release_camera()
	else:
		_was_playing_before_suspend = false


func resume_preview() -> void:
	if _was_playing_before_suspend and is_instance_valid(preview) and is_visible_in_tree() and not _timeline_maximized:
		preview.set_playing(true)
	_was_playing_before_suspend = false


func prepare_for_reparent() -> void:
	if is_instance_valid(timeline):
		if timeline.has_method("_finish_rename"):
			timeline._finish_rename(true)
		if timeline.has_method("_hide_hover_hint"):
			timeline._hide_hover_hint()
		var timeline_menu: Variant = timeline.get("_menu")
		if timeline_menu is PopupMenu and is_instance_valid(timeline_menu):
			(timeline_menu as PopupMenu).hide()
	if is_instance_valid(_add_menu_button):
		_add_menu_button.get_popup().hide()
	if is_instance_valid(_split):
		_saved_reparent_split = _split.split_offset
	if is_instance_valid(_timeline_scroll):
		_saved_reparent_scroll = Vector2i(_timeline_scroll.scroll_horizontal, _timeline_scroll.scroll_vertical)
	_has_reparent_state = true
	suspend_preview(true)


func after_reparent() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if _has_reparent_state:
		_has_reparent_state = false
		_normal_split_offset = _saved_reparent_split
		_normal_scroll = _saved_reparent_scroll
		_layout_revision += 1
		_restore_timeline_view(_layout_revision, not _timeline_maximized)
	if is_instance_valid(timeline):
		timeline.queue_redraw()
	queue_redraw()
	resume_preview()


func suspend() -> void:
	_timing_manual_expanded = false
	_timing_auto_expanded = false
	set_timing_expanded(false)
	if is_instance_valid(config_drawer) and config_drawer.is_open():
		config_drawer.close_drawer(false)
	if is_instance_valid(timeline):
		if timeline.has_method("_finish_rename"):
			timeline._finish_rename(true)
		if timeline.has_method("_hide_hover_hint"):
			timeline._hide_hover_hint()
		var timeline_menu: Variant = timeline.get("_menu")
		if timeline_menu is PopupMenu and is_instance_valid(timeline_menu):
			(timeline_menu as PopupMenu).hide()
	if is_instance_valid(_add_menu_button):
		_add_menu_button.get_popup().hide()
	suspend_preview(false)
