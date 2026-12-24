@tool
extends VBoxContainer
## A temporary, isolated 3D scene. Only skeletal sampling is executed.

const StageScene = preload("res://addons/ability_editor/editor/preview_stage.tscn")
const CameraView = preload("res://addons/ability_editor/editor/preview_camera_view.gd")
const ProfileRig = preload("res://addons/ability_editor/animation/profile_character_rig.gd")
const Signature = preload("res://addons/ability_editor/editor/document_signature.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const EMPTY_STATUS := "选择动作进行无副作用预览"
const CAMERA_HELP := "左键旋转 · 中键平移 · 滚轮缩放 · 右键 + WASD / QE 自由移动\nShift 加速 · Ctrl 慢速 · 右键时滚轮调速 · F 聚焦 · Esc 释放相机"
var entity_profile: Resource

signal frame_changed(frame: float)
signal playback_changed(is_playing: bool)
var minimum_view_size := Vector2(300, 260)
var compact_mode: bool = false
var clean_stage_mode: bool = false
var stage_scene: PackedScene = StageScene
var show_root_motion_toggle: bool = false
var root_motion_enabled: bool = true
var behavior_preview_enabled: bool = true
var selected_behavior_item: Resource
var rig: Node3D
var clip: Resource
var blend_space: Resource
var preview_parameters: Dictionary = {}
var playing: bool = false
var frame: float = 0.0
var _time: float = 0.0
var _label: Label
var _play_button: Button
var _focus_button: Button
var _reset_button: Button
var _root_motion_button: Button
var _behavior_preview_button: Button
var _tools: Control
var _tools_margin: MarginContainer
var _stage_host: Control
var _stage_overlay_corner: MarginContainer
var _error_banner: PanelContainer
var _binding: Array = []
var _world: Node3D
var _rig_kind: String = ""
var _stage: Node3D
var _active_stage_scene: PackedScene
var _view: CameraView
var _viewport: SubViewport
var _camera: Camera3D
var _focus_pending: bool = false
var _needs_adapter_rebind: bool = false
var _help: Label
var _configuration_errors: PackedStringArray = []
var _overlay_wire_mesh: ImmediateMesh
var _overlay_wire_instance: MeshInstance3D
var _overlay_fill_root: Node3D
var _overlay_fill_pool: Array[Dictionary] = []
var _last_root_motion_yaw: float = 0.0
var _last_emitted_playing: bool = false
static var _dot_tex_active: Texture2D
static var _dot_tex_inactive: Texture2D


func _is_root_motion_toggle_shown() -> bool:
	return get("show_root_motion_toggle") == true


func _is_root_motion_enabled() -> bool:
	return get("root_motion_enabled") != false


func _resolved_stage_scene() -> PackedScene:
	var raw_stage: Variant = get("stage_scene")
	return raw_stage as PackedScene if raw_stage is PackedScene else StageScene


func configure_stage(scene: PackedScene, enable_root_motion_toggle: bool = false, default_root_motion: bool = true) -> void:
	var next_scene: PackedScene = scene if scene != null else StageScene
	var current_scene: PackedScene = _resolved_stage_scene()
	var stage_changed: bool = current_scene != next_scene or (is_instance_valid(_stage) and _active_stage_scene != next_scene)
	var toggle_changed: bool = _is_root_motion_toggle_shown() != enable_root_motion_toggle
	stage_scene = next_scene
	show_root_motion_toggle = enable_root_motion_toggle
	if toggle_changed or get("root_motion_enabled") == null:
		root_motion_enabled = default_root_motion
	if stage_changed and is_instance_valid(_stage):
		var saved_clip := clip
		var saved_space := blend_space
		var saved_params := preview_parameters.duplicate()
		var saved_frame := frame
		var saved_playing := playing
		_stage.queue_free()
		_stage = null
		_active_stage_scene = null
		_ensure_scene()
		if saved_clip != null:
			_binding.clear()
			set_clip(saved_clip, saved_space, saved_params)
			seek(saved_frame)
			playing = saved_playing
		return
	_ensure_root_motion_button()
	_ensure_behavior_preview_button()
	_apply_compact_mode()
	_apply_stage_mode()
	_apply_root_motion_transform()
	_update_root_motion_button()
	_update_behavior_preview_button()
	if is_instance_valid(rig):
		rig.update_visuals()


func _ready() -> void:
	if not visibility_changed.is_connected(_on_visibility_changed):
		visibility_changed.connect(_on_visibility_changed)
	_on_visibility_changed()


func _on_visibility_changed() -> void:
	# The action page also exists on blueprint-only hosts. Keep its 3D world
	# unallocated until first shown or explicitly used by set_clip/ensure_rig_for_clip.
	if is_visible_in_tree():
		_sync_scene()
	else:
		release_camera()


func _sync_scene() -> void:
	if _ensure_scene() and clip != null:
		set_clip(clip, blend_space, preview_parameters)


func _notification(what: int) -> void:
	if what == NOTIFICATION_EXIT_TREE:
		if clip != null and is_instance_valid(rig):
			_needs_adapter_rebind = true
	elif what == NOTIFICATION_ENTER_TREE:
		if get("_needs_adapter_rebind") == true or (clip != null and is_instance_valid(rig)):
			_needs_adapter_rebind = true
			call_deferred("_ensure_adapter_bound")


func _adapter_needs_rebind() -> bool:
	if clip == null or not is_instance_valid(rig) or not is_instance_valid(rig.adapter):
		return false
	if get("_needs_adapter_rebind") == true:
		return true
	var expects_animation: bool = blend_space != null or not String(clip.animation_name).is_empty()
	if not expects_animation:
		return false
	if rig.adapter.get("_target") != clip:
		return true
	var mixer: Variant = rig.adapter.get("tree")
	if mixer is AnimationTree and is_instance_valid(mixer) and not (mixer as AnimationTree).active:
		return true
	return false


func _ensure_adapter_bound() -> bool:
	if clip == null or not is_instance_valid(rig) or not is_instance_valid(rig.adapter):
		_needs_adapter_rebind = false
		return false
	if not is_inside_tree() or not rig.is_inside_tree() or not rig.adapter.is_inside_tree():
		return false
	if not _adapter_needs_rebind():
		return true
	_needs_adapter_rebind = false
	if not rig.adapter.begin_action(clip, blend_space, preview_parameters, {}, false):
		_set_status(rig.adapter.last_error, true)
		playing = false
		_emit_playback_state_if_changed()
		return false
	var target_frame := clampf(frame, 0.0, clip.total_frames)
	frame = target_frame
	_time = frame / clip.frames_per_second
	if not rig.adapter.sample(frame, _time, preview_parameters):
		_set_status(rig.adapter.last_error, true)
		playing = false
		_emit_playback_state_if_changed()
		return false
	_apply_root_motion_transform()
	rig.update_visuals()
	_update_root_motion_button()
	return true


func _ensure_scene() -> bool:
	var target_stage: PackedScene = _resolved_stage_scene()
	if is_instance_valid(_stage) and _active_stage_scene == target_stage:
		_ensure_root_motion_button()
		_ensure_behavior_preview_button()
		_ensure_compact_tools()
		_apply_stage_mode()
		return false
	# Hot reload replaces only disposable children, preserving the FSM draft.
	for child in get_children():
		remove_child(child)
		child.queue_free()
	rig = null
	_help = null
	_root_motion_button = null
	_behavior_preview_button = null
	_tools = null
	_tools_margin = null
	_stage_host = null
	_stage_overlay_corner = null
	_error_banner = null
	_overlay_wire_mesh = null
	_overlay_wire_instance = null
	_overlay_fill_root = null
	_overlay_fill_pool.clear()
	_rig_kind = ""
	_binding.clear()
	_stage_host = Control.new()
	_stage_host.name = "PreviewStageHost"
	_stage_host.custom_minimum_size = minimum_view_size
	_stage_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage_host.clip_contents = true
	add_child(_stage_host)
	_view = CameraView.new()
	_view.name = "CameraViewport"
	_view.custom_minimum_size = minimum_view_size
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage_host.add_child(_view)
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_viewport = SubViewport.new()
	_viewport.name = "TemporaryWorld"
	_viewport.size = Vector2i(400, 320)
	_viewport.own_world_3d = true
	_viewport.handle_input_locally = true
	_view.add_child(_viewport)
	_active_stage_scene = target_stage
	_stage = target_stage.instantiate()
	_viewport.add_child(_stage)
	_world = _stage
	_camera = _stage.camera
	_view.camera = _camera
	if _stage.get("default_camera_direction") is Vector3:
		_view.default_direction = _stage.default_camera_direction
	if _stage.get("default_camera_distance_scale") is float:
		_view.default_distance_scale = _stage.default_camera_distance_scale
	_view.focus_requested.connect(focus_character)
	_viewport.size_changed.connect(_view.viewport_resized)
	_stage_overlay_corner = MarginContainer.new()
	_stage_overlay_corner.name = "PreviewCornerOverlay"
	_stage_overlay_corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_overlay_corner.add_theme_constant_override("margin_right", 12)
	_stage_overlay_corner.add_theme_constant_override("margin_bottom", 10)
	_stage_overlay_corner.visible = false
	_stage_host.add_child(_stage_overlay_corner)
	_stage_overlay_corner.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_stage_overlay_corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_stage_overlay_corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_error_banner = PanelContainer.new()
	_error_banner.name = "PreviewErrorBanner"
	_error_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_error_banner.add_theme_stylebox_override("panel", WorkspaceTheme.surface(
		Color(WorkspaceTheme.DANGER_SOFT.r, WorkspaceTheme.DANGER_SOFT.g, WorkspaceTheme.DANGER_SOFT.b, 0.92),
		Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.55),
		WorkspaceTheme.RADIUS_MD,
		Vector2(10, 5),
		1
	))
	_error_banner.visible = false
	_stage_host.add_child(_error_banner)
	_error_banner.anchor_left = 0.0
	_error_banner.anchor_top = 0.0
	_error_banner.anchor_right = 0.0
	_error_banner.anchor_bottom = 0.0
	_error_banner.offset_left = 10.0
	_error_banner.offset_top = 8.0
	_error_banner.grow_horizontal = Control.GROW_DIRECTION_END
	_error_banner.grow_vertical = Control.GROW_DIRECTION_END
	var tools_margin := MarginContainer.new()
	tools_margin.name = "PreviewToolsMargin"
	tools_margin.add_theme_constant_override("margin_left", 8)
	tools_margin.add_theme_constant_override("margin_right", 8)
	tools_margin.add_theme_constant_override("margin_top", 2)
	tools_margin.add_theme_constant_override("margin_bottom", 2)
	_tools_margin = tools_margin
	add_child(tools_margin)
	var tools := HFlowContainer.new()
	tools.name = "PreviewTools"
	_tools = tools
	tools_margin.add_child(tools)
	_play_button = Button.new()
	_play_button.text = "播放 / 暂停"
	_play_button.focus_mode = Control.FOCUS_NONE
	_play_button.theme_type_variation = "ToolbarButton"
	_play_button.pressed.connect(_toggle_playback)
	tools.add_child(_play_button)
	_focus_button = Button.new()
	_focus_button.text = "聚焦 F"
	_focus_button.focus_mode = Control.FOCUS_NONE
	_focus_button.tooltip_text = "聚焦预览角色（快捷键 F）"
	_focus_button.pressed.connect(focus_character.bind(false))
	tools.add_child(_focus_button)
	_reset_button = Button.new()
	_reset_button.text = "重置视角"
	_reset_button.focus_mode = Control.FOCUS_NONE
	_reset_button.tooltip_text = "重置相机视角与方向"
	_reset_button.pressed.connect(focus_character.bind(true))
	tools.add_child(_reset_button)
	_label = Label.new()
	_label.text = EMPTY_STATUS
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_label)
	_ensure_root_motion_button()
	_ensure_behavior_preview_button()
	_ensure_compact_tools()
	_apply_compact_mode()
	_apply_stage_mode()
	_update_root_motion_button()
	_update_behavior_preview_button()
	return true


func _emit_playback_state_if_changed() -> void:
	if _last_emitted_playing != playing:
		_last_emitted_playing = playing
		playback_changed.emit(playing)


func toggle_playback() -> void:
	_toggle_playback()


func set_playing(enabled: bool) -> void:
	if not enabled:
		playing = false
		_emit_playback_state_if_changed()
		return
	if clip == null or not is_instance_valid(rig):
		playing = false
		_emit_playback_state_if_changed()
		return
	if not _ensure_adapter_bound():
		playing = false
		_emit_playback_state_if_changed()
		return
	if not clip.looping and frame >= float(clip.total_frames) - 0.0001:
		seek(0.0)
	playing = true
	_emit_playback_state_if_changed()


func step_frame(delta_frames: int) -> void:
	playing = false
	_emit_playback_state_if_changed()
	if clip == null:
		return
	var target := clampf(roundf(frame) + float(delta_frames), 0.0, float(clip.total_frames))
	if is_instance_valid(rig):
		seek(target)
	else:
		frame = target
		_time = frame / maxf(clip.frames_per_second, 0.001)
		frame_changed.emit(frame)


func _toggle_playback() -> void:
	set_playing(not playing)


func set_clean_stage_mode(enabled: bool) -> void:
	clean_stage_mode = enabled
	_apply_stage_mode()


func set_compact_mode(enabled: bool) -> void:
	compact_mode = enabled
	_apply_compact_mode()


static func _pill_dot_texture(active: bool) -> Texture2D:
	if active and _dot_tex_active != null:
		return _dot_tex_active
	if not active and _dot_tex_inactive != null:
		return _dot_tex_inactive
	var sz := 8
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var col := WorkspaceTheme.ACCENT if active else WorkspaceTheme.DISABLED
	var center := Vector2(3.5, 3.5)
	var radius := 2.8
	for y in range(sz):
		for x in range(sz):
			var d := Vector2(float(x), float(y)).distance_to(center)
			if d <= radius + 0.6:
				var a := clampf((radius + 0.6 - d) * 1.4, 0.0, 1.0)
				img.set_pixel(x, y, Color(col.r, col.g, col.b, col.a * a))
	var tex := ImageTexture.create_from_image(img)
	if active:
		_dot_tex_active = tex
	else:
		_dot_tex_inactive = tex
	return tex


func _apply_stage_mode() -> void:
	add_theme_constant_override("separation", 0 if clean_stage_mode else (3 if compact_mode else 4))
	if is_instance_valid(_stage_host):
		_stage_host.custom_minimum_size = minimum_view_size
	if is_instance_valid(_view):
		_view.custom_minimum_size = minimum_view_size
	if is_instance_valid(_tools_margin):
		_tools_margin.visible = not clean_stage_mode
	if is_instance_valid(_stage_overlay_corner):
		_stage_overlay_corner.visible = clean_stage_mode and _is_root_motion_toggle_shown()
	if is_instance_valid(_root_motion_button):
		var target_parent: Node = _stage_overlay_corner if clean_stage_mode else _tools
		if is_instance_valid(target_parent) and _root_motion_button.get_parent() != target_parent:
			if _root_motion_button.get_parent() != null:
				_root_motion_button.reparent(target_parent, false)
			else:
				target_parent.add_child(_root_motion_button)
		if not clean_stage_mode and is_instance_valid(_help) and _help.get_parent() == _tools:
			_tools.move_child(_root_motion_button, _help.get_index())
	if is_instance_valid(_label):
		var label_parent: Node = _error_banner if clean_stage_mode else self
		if is_instance_valid(label_parent) and _label.get_parent() != label_parent:
			if _label.get_parent() != null:
				_label.reparent(label_parent, false)
			else:
				label_parent.add_child(_label)
		if clean_stage_mode:
			_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
			_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
			_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		else:
			_label.remove_theme_font_size_override("font_size")
			_label.remove_theme_color_override("font_color")
			_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if is_instance_valid(_error_banner):
		_error_banner.visible = clean_stage_mode and is_instance_valid(_label) and _label.visible
	_update_root_motion_button()


func _apply_compact_mode() -> void:
	add_theme_constant_override("separation", 0 if clean_stage_mode else (3 if compact_mode else 4))
	if is_instance_valid(_stage_host):
		_stage_host.custom_minimum_size = minimum_view_size
	if is_instance_valid(_view):
		_view.custom_minimum_size = minimum_view_size
	if is_instance_valid(_tools) and _tools is HFlowContainer:
		_tools.add_theme_constant_override("h_separation", 4 if compact_mode else 6)
		_tools.add_theme_constant_override("v_separation", 2 if compact_mode else 4)
	if is_instance_valid(_play_button):
		_play_button.theme_type_variation = "ToolbarButton"
	if is_instance_valid(_focus_button):
		_focus_button.theme_type_variation = "ToolbarButton"
		_focus_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_focus_button.add_theme_font_size_override("font_size", 11)
		else:
			_focus_button.remove_theme_font_size_override("font_size")
	if is_instance_valid(_reset_button):
		_reset_button.text = "重置" if compact_mode else "重置视角"
		_reset_button.theme_type_variation = "ToolbarButton"
		_reset_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_reset_button.add_theme_font_size_override("font_size", 11)
		else:
			_reset_button.remove_theme_font_size_override("font_size")
	if is_instance_valid(_root_motion_button) and not clean_stage_mode:
		_root_motion_button.visible = _is_root_motion_toggle_shown()
		_root_motion_button.theme_type_variation = "ToolbarButton"
		_root_motion_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_root_motion_button.add_theme_font_size_override("font_size", 11)
		else:
			_root_motion_button.remove_theme_font_size_override("font_size")
	if is_instance_valid(_behavior_preview_button):
		_behavior_preview_button.visible = _is_root_motion_toggle_shown()
		_behavior_preview_button.theme_type_variation = "ToolbarButton"
		_behavior_preview_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_behavior_preview_button.add_theme_font_size_override("font_size", 11)
		else:
			_behavior_preview_button.remove_theme_font_size_override("font_size")
	if is_instance_valid(_help):
		_help.custom_minimum_size = Vector2(20, 22) if compact_mode else Vector2(24, 0)
		if compact_mode:
			_help.theme_type_variation = "TimelineMutedLabel"
			_help.add_theme_font_size_override("font_size", 11)
		else:
			_help.theme_type_variation = ""
			_help.remove_theme_font_size_override("font_size")


func _ensure_root_motion_button() -> void:
	var tools := _tools if is_instance_valid(_tools) else find_child("PreviewTools", true, false)
	if tools == null:
		return
	if not is_instance_valid(_root_motion_button):
		_root_motion_button = find_child("RootMotionPreviewToggle", true, false) as Button
		if _root_motion_button == null:
			_root_motion_button = Button.new()
			_root_motion_button.name = "RootMotionPreviewToggle"
			_root_motion_button.text = "根位移"
			_root_motion_button.toggle_mode = true
			_root_motion_button.focus_mode = Control.FOCUS_NONE
			_root_motion_button.theme_type_variation = "ToolbarButton"
			_root_motion_button.toggled.connect(_on_root_motion_toggled)
			var target_parent: Node = _stage_overlay_corner if (clean_stage_mode and is_instance_valid(_stage_overlay_corner)) else tools
			target_parent.add_child(_root_motion_button)
			if not clean_stage_mode and is_instance_valid(_help) and _help.get_parent() == tools:
				tools.move_child(_root_motion_button, _help.get_index())
	_root_motion_button.visible = _is_root_motion_toggle_shown()
	_root_motion_button.set_pressed_no_signal(_is_root_motion_enabled())
	_update_root_motion_button()


func _on_root_motion_toggled(enabled: bool) -> void:
	root_motion_enabled = enabled
	_apply_root_motion_transform()
	_update_root_motion_button()
	if is_instance_valid(rig):
		rig.update_visuals()
	_update_behavior_overlays()


func _ensure_behavior_preview_button() -> void:
	var tools := _tools if is_instance_valid(_tools) else find_child("PreviewTools", true, false)
	if tools == null:
		return
	if not is_instance_valid(_behavior_preview_button):
		_behavior_preview_button = tools.get_node_or_null("BehaviorPreviewToggle") as Button
		if _behavior_preview_button == null:
			_behavior_preview_button = Button.new()
			_behavior_preview_button.name = "BehaviorPreviewToggle"
			_behavior_preview_button.text = "行为预览"
			_behavior_preview_button.toggle_mode = true
			_behavior_preview_button.focus_mode = Control.FOCUS_NONE
			_behavior_preview_button.theme_type_variation = "ToolbarButton"
			_behavior_preview_button.toggled.connect(_on_behavior_preview_toggled)
			tools.add_child(_behavior_preview_button)
			if is_instance_valid(_help) and _help.get_parent() == tools:
				tools.move_child(_behavior_preview_button, _help.get_index())
	_update_behavior_preview_button()


func _update_behavior_preview_button() -> void:
	if not is_instance_valid(_behavior_preview_button):
		return
	var shown := _is_root_motion_toggle_shown()
	_behavior_preview_button.visible = shown
	_behavior_preview_button.set_pressed_no_signal(behavior_preview_enabled)
	_behavior_preview_button.tooltip_text = (
		"已开启行为 3D 范围预览：实时显示当前帧生效的区间/事件形状，选中的轨道项在区间外也会以淡色显示。"
		if behavior_preview_enabled
		else "已关闭行为 3D 范围预览。点击开启。"
	)


func _on_behavior_preview_toggled(enabled: bool) -> void:
	behavior_preview_enabled = enabled
	_update_behavior_preview_button()
	_update_behavior_overlays()


func set_selected_behavior_item(item: Resource) -> void:
	if selected_behavior_item == item:
		return
	selected_behavior_item = item
	_update_behavior_overlays()


func _has_active_root_motion() -> bool:
	return (
		clip != null
		and blend_space == null
		and is_instance_valid(rig)
		and is_instance_valid(rig.adapter)
		and rig.adapter.has_method("has_root_motion")
		and bool(rig.adapter.has_root_motion())
	)


func _update_root_motion_button() -> void:
	if not is_instance_valid(_root_motion_button):
		return
	var shown := _is_root_motion_toggle_shown()
	var enabled := _is_root_motion_enabled()
	_root_motion_button.visible = shown
	_root_motion_button.set_pressed_no_signal(enabled)
	if is_instance_valid(_stage_overlay_corner):
		_stage_overlay_corner.visible = clean_stage_mode and shown
	if clean_stage_mode:
		_root_motion_button.text = "根位移"
		_root_motion_button.icon = _pill_dot_texture(enabled)
		_root_motion_button.custom_minimum_size = Vector2(0, 26)
		_root_motion_button.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_root_motion_button.add_theme_constant_override("h_separation", 6)
		var bg_on := Color(WorkspaceTheme.ACCENT_BG.r, WorkspaceTheme.ACCENT_BG.g, WorkspaceTheme.ACCENT_BG.b, 0.92)
		var bg_off := Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.88)
		var bg_hover := Color(WorkspaceTheme.SURFACE_HOVER.r, WorkspaceTheme.SURFACE_HOVER.g, WorkspaceTheme.SURFACE_HOVER.b, 0.94)
		var border_on := Color(WorkspaceTheme.ACCENT_FILL.r, WorkspaceTheme.ACCENT_FILL.g, WorkspaceTheme.ACCENT_FILL.b, 0.85)
		var border_off := Color(WorkspaceTheme.BORDER_SUBTLE.r, WorkspaceTheme.BORDER_SUBTLE.g, WorkspaceTheme.BORDER_SUBTLE.b, 0.9)
		_root_motion_button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(bg_off, border_off, WorkspaceTheme.RADIUS_LG, Vector2(10, 4), 1))
		_root_motion_button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(bg_hover, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_LG, Vector2(10, 4), 1))
		_root_motion_button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(bg_on, border_on, WorkspaceTheme.RADIUS_LG, Vector2(10, 4), 1))
		_root_motion_button.add_theme_stylebox_override("hover_pressed", WorkspaceTheme.surface(bg_on.lightened(0.06), WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_LG, Vector2(10, 4), 1))
		_root_motion_button.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_root_motion_button.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
		_root_motion_button.add_theme_color_override("font_pressed_color", WorkspaceTheme.ACCENT_GLOW)
		_root_motion_button.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	else:
		_root_motion_button.icon = null
		for style_name in ["normal", "hover", "pressed", "hover_pressed"]:
			_root_motion_button.remove_theme_stylebox_override(style_name)
		for col_name in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
			_root_motion_button.remove_theme_color_override(col_name)
		_root_motion_button.remove_theme_constant_override("h_separation")
	if not shown:
		return
	var tip: String
	if clip == null:
		tip = "切换动作根位移（Root Motion）预览。选择动作后生效。"
	elif not _has_active_root_motion():
		tip = "当前动画未包含根位移轨道，角色保持在平地中心原地预览。"
	elif enabled:
		tip = "已开启根位移预览：角色按动作 Root Motion 在平地上实时位移，相机保持固定（按 F 聚焦当前角色）。"
	else:
		tip = "已关闭根位移预览：角色固定在平地中心原地预览姿态。点击开启。"
	_root_motion_button.tooltip_text = (tip + "\n\n" + CAMERA_HELP) if clean_stage_mode else tip


func _apply_root_motion_transform() -> void:
	if not is_instance_valid(rig):
		return
	var base_rotation_y: float = (
		entity_profile.visual_profile.visual_rotation_y
		if entity_profile != null and entity_profile.visual_profile != null
		else 0.0
	)
	rig.position = Vector3.ZERO
	rig.rotation = Vector3(0.0, base_rotation_y, 0.0)
	_last_root_motion_yaw = 0.0
	if not (_is_root_motion_toggle_shown() and _is_root_motion_enabled()):
		return
	if not _has_active_root_motion():
		return
	var motion_delta: Transform3D = rig.adapter.root_motion_delta(0.0, _time)
	var skel: Skeleton3D = rig.skeleton if is_instance_valid(rig.skeleton) else null
	var local_translation := motion_delta.origin
	if skel != null:
		local_translation *= skel.motion_scale
	var world_translation: Vector3
	if skel != null and skel.is_inside_tree():
		world_translation = skel.global_basis * local_translation
	else:
		world_translation = rig.global_basis * local_translation
	var yaw := _extract_root_motion_yaw(motion_delta.basis, skel)
	_last_root_motion_yaw = yaw
	rig.position = world_translation
	rig.rotation.y = base_rotation_y + yaw


func _extract_root_motion_yaw(delta_basis: Basis, skel: Skeleton3D) -> float:
	var local_basis := delta_basis.orthonormalized()
	if skel != null and skel.is_inside_tree():
		var skel_to_world := skel.global_basis.orthonormalized()
		local_basis = skel_to_world * local_basis * skel_to_world.inverse()
	var forward := local_basis * Vector3.FORWARD
	forward.y = 0.0
	if forward.length_squared() < 0.000001:
		return 0.0
	return atan2(-forward.x, -forward.z)


func _ensure_compact_tools() -> void:
	if is_instance_valid(_help) or not is_instance_valid(_label): return
	var tools := _tools if is_instance_valid(_tools) else find_child("PreviewTools", true, false)
	if tools == null: return
	_help = Label.new()
	_help.text = "?"
	_help.custom_minimum_size.x = 24
	_help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_help.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_help.mouse_filter = Control.MOUSE_FILTER_STOP
	tools.add_child(_help)
	# Upgrade existing previews after hot reload without rebuilding the camera.
	for child in get_children():
		if child is Label and child != _label and child.text == CAMERA_HELP: child.hide()
	var normal_status := "%s    帧 %.1f / %s" % [clip.display_name, frame, clip.total_frames] if clip != null else EMPTY_STATUS
	_set_status(_label.text, _label.text != EMPTY_STATUS and _label.text != normal_status and not _label.text.is_empty())


func _set_status(message: String, is_error: bool = false) -> void:
	if is_instance_valid(_label):
		_label.text = message
		_label.visible = is_error
	if is_instance_valid(_error_banner):
		_error_banner.visible = clean_stage_mode and is_error
	if is_instance_valid(_help): _help.tooltip_text = message + "\n\n" + CAMERA_HELP


func ensure_rig_for_clip(_value: Resource) -> bool:
	_ensure_scene()
	if entity_profile == null or entity_profile.visual_profile == null:
		_view.release_controls()
		if is_instance_valid(rig):
			_world.remove_child(rig)
			rig.queue_free()
		rig = null
		_rig_kind = ""
		return false
	var kind := "profile_%s" % entity_profile.get_instance_id()
	if _rig_kind == kind and is_instance_valid(rig): return true
	_view.release_controls()
	if is_instance_valid(rig):
		_world.remove_child(rig)
		rig.queue_free()
	rig = null
	_rig_kind = ""
	rig = ProfileRig.new()
	rig.profile = entity_profile.visual_profile
	rig.rotation.y = entity_profile.visual_profile.visual_rotation_y
	_world.add_child(rig)
	var built: bool = rig.build()
	if built:
		_rig_kind = kind
		_focus_pending = true
		call_deferred("_initial_focus")
	return built


func set_entity_profile(profile: Resource) -> void:
	if entity_profile == profile: return
	entity_profile = profile
	_binding.clear()
	_rig_kind = ""


func invalidate_animation_context() -> void:
	_binding.clear()
	_rig_kind = ""


func _initial_focus() -> void:
	if not _focus_pending: return
	_focus_pending = false
	focus_character(true)


func focus_character(reset_direction: bool = false) -> void:
	if not is_instance_valid(rig) or not is_instance_valid(_stage): return
	rig.update_visuals()
	if _stage.measure(rig): _view.frame_bounds(_stage.content_bounds, reset_direction)


func set_clip(value: Resource, space: Resource = null, parameters: Dictionary = {}) -> void:
	_ensure_scene()
	blend_space = space
	preview_parameters = parameters.duplicate()
	# Pose sampling never executes interval/event behaviors. Keep their errors
	# visible while allowing the author to inspect animation during a repair.
	_configuration_errors = value.validate() if value != null else PackedStringArray()
	var binding: Array = [value, Signature.signature(space) if space != null else ""]
	if value != null: binding.append_array([value.animation_name, value.root_motion_track, value.total_frames, value.frames_per_second])
	if clip == value and binding == _binding:
		if clip != null:
			var timing_errors: PackedStringArray = clip.validate_timing()
			if not timing_errors.is_empty():
				playing = false
				_emit_playback_state_if_changed()
				_set_status("; ".join(timing_errors), true)
			else:
				seek(minf(frame, clip.total_frames))
		return
	var same_clip := clip == value
	var previous_frame := frame if same_clip else 0.0
	_binding = binding
	clip = value
	_time = 0.0
	frame = 0.0
	playing = false
	_emit_playback_state_if_changed()
	if is_instance_valid(rig) and is_instance_valid(rig.adapter): rig.adapter.hold()
	if clip == null:
		_view.release_controls()
		_apply_root_motion_transform()
		_update_root_motion_button()
		_set_status(EMPTY_STATUS)
		return
	if not ensure_rig_for_clip(clip):
		var missing_profile := entity_profile == null or entity_profile.visual_profile == null
		var rig_error: String = rig.last_error if is_instance_valid(rig) else ""
		if missing_profile:
			_set_status("请配置对象的动画表现；可继续编辑逻辑时间轴。", true)
		else:
			var detail := ("动画预览骨架初始化失败：" + rig_error) if not rig_error.is_empty() else "动画预览骨架初始化失败"
			_set_status(detail, true)
			Log.error("FSM", "AnimationPreview", "RIG_INIT_FAILED", detail, {
				"profile_path": entity_profile.resource_path if entity_profile != null else "",
				"visual_scene_path": entity_profile.visual_profile.visual_scene.resource_path if entity_profile != null and entity_profile.visual_profile != null and entity_profile.visual_profile.visual_scene != null else "",
				"clip_id": String(clip.id) if clip != null else "",
				"inside_tree": is_inside_tree(),
			})
		clip = null
		_update_root_motion_button()
		return
	var errors: PackedStringArray = clip.validate_timing()
	errors.append_array(rig.adapter.validate_clip(clip, blend_space))
	if not errors.is_empty():
		var err_msg := "; ".join(errors)
		_set_status(err_msg, true)
		Log.warn("FSM", "AnimationPreview", "CLIP_VALIDATION_FAILED", err_msg, {
			"clip_id": String(clip.id),
			"animation": String(clip.animation_name),
		})
		clip = null
		_update_root_motion_button()
		return
	if not rig.adapter.begin_action(clip, blend_space, preview_parameters, {}, false):
		_set_status(rig.adapter.last_error, true)
		Log.warn("FSM", "AnimationPreview", "ADAPTER_BEGIN_FAILED", rig.adapter.last_error, {
			"clip_id": String(clip.id),
			"animation": String(clip.animation_name),
		})
		clip = null
		_update_root_motion_button()
		return
	_needs_adapter_rebind = false
	seek(previous_frame)
	_update_root_motion_button()
	if _focus_pending: _initial_focus()


func seek(value: float) -> void:
	if clip == null or not is_instance_valid(rig): return
	if _adapter_needs_rebind() and not _ensure_adapter_bound(): return
	frame = clampf(value, 0.0, clip.total_frames)
	_time = frame / clip.frames_per_second
	if not rig.adapter.sample(frame, _time, preview_parameters):
		_set_status(rig.adapter.last_error, true)
		playing = false
		_emit_playback_state_if_changed()
		return
	_apply_root_motion_transform()
	rig.update_visuals()
	_update_behavior_overlays()
	var status := "%s    帧 %.1f / %s" % [clip.display_name, frame, clip.total_frames]
	if not _configuration_errors.is_empty():
		status += "\n动作配置需要修复（仅预览动画）：" + "; ".join(_configuration_errors)
	_set_status(status, not _configuration_errors.is_empty())
	frame_changed.emit(frame)


func set_preview_parameters(parameters: Dictionary) -> void:
	preview_parameters = parameters.duplicate()
	seek(frame)


func release_camera() -> void:
	if is_instance_valid(_view): _view.release_controls()


func bound_animation_seconds() -> float:
	if clip == null or not is_instance_valid(rig) or not is_instance_valid(rig.player): return 0.0
	var animation_name: StringName = clip.animation_name
	if blend_space != null and not blend_space.points.is_empty() and blend_space.points[0] != null:
		animation_name = blend_space.points[0].animation_name
	if not rig.player.has_animation(animation_name): return 0.0
	return rig.player.get_animation(animation_name).length


func _process(delta: float) -> void:
	if not is_visible_in_tree(): return
	_sync_scene()
	if clip != null and is_instance_valid(rig):
		_update_behavior_overlays()
	if not playing or clip == null or not is_instance_valid(rig): return
	if _adapter_needs_rebind() and not _ensure_adapter_bound(): return
	if not is_finite(clip.speed) or clip.speed < 0.0:
		playing = false
		_emit_playback_state_if_changed()
		return
	if clip.speed == 0.0:
		return
	_time += delta * clip.speed
	var duration: float = clip.duration_seconds()
	if clip.looping:
		var time := fposmod(_time, duration)
		seek(time * clip.frames_per_second)
	elif _time >= duration:
		seek(clip.total_frames)
		playing = false
		_emit_playback_state_if_changed()
	else:
		seek(_time * clip.frames_per_second)


func _ensure_behavior_overlay_nodes() -> void:
	if not is_instance_valid(_world):
		return
	if not is_instance_valid(_overlay_wire_instance):
		_overlay_wire_mesh = ImmediateMesh.new()
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_overlay_wire_instance = MeshInstance3D.new()
		_overlay_wire_instance.name = "__PXBehaviorWireOverlay"
		_overlay_wire_instance.mesh = _overlay_wire_mesh
		_overlay_wire_instance.material_override = mat
		_overlay_wire_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_world.add_child(_overlay_wire_instance)
	if not is_instance_valid(_overlay_fill_root):
		_overlay_fill_root = Node3D.new()
		_overlay_fill_root.name = "__PXBehaviorFillOverlay"
		_world.add_child(_overlay_fill_root)


func _hide_behavior_overlays() -> void:
	if _overlay_wire_mesh != null:
		_overlay_wire_mesh.clear_surfaces()
	for slot in _overlay_fill_pool:
		var inst: MeshInstance3D = slot.get("mesh_instance") as MeshInstance3D
		if is_instance_valid(inst):
			inst.visible = false


func _update_behavior_overlays() -> void:
	if not behavior_preview_enabled or clip == null or not is_instance_valid(rig) or not is_instance_valid(_world):
		_hide_behavior_overlays()
		return
	_ensure_behavior_overlay_nodes()
	if _overlay_wire_mesh == null:
		return
	_overlay_wire_mesh.clear_surfaces()

	var entries := _collect_behavior_preview_entries()
	if entries.is_empty():
		_hide_behavior_overlays()
		return

	var lines: Array = [] # [Vector3, Vector3, Color]
	var fill_slot_index := 0

	for entry in entries:
		var desc: Dictionary = entry.desc
		var shape: Shape3D = desc.get("shape") as Shape3D
		if shape == null:
			continue
		var is_active: bool = bool(entry.active)
		var is_selected: bool = bool(entry.selected)
		var base_color: Color = desc.get("color", Color(1.0, 0.35, 0.25))
		var wire_alpha: float = float(desc.get("wire_opacity", 0.85))
		var fill_alpha: float = float(desc.get("fill_opacity", 0.14))
		if not is_active:
			wire_alpha *= 0.45
			fill_alpha *= 0.4
		elif is_selected:
			wire_alpha = minf(1.0, wire_alpha + 0.12)
			fill_alpha = minf(0.28, fill_alpha + 0.04)

		var xform := _resolve_behavior_preview_transform(desc)
		var wire_col := Color(base_color.r, base_color.g, base_color.b, clampf(wire_alpha, 0.0, 1.0))
		_append_preview_shape_lines(lines, shape, xform, wire_col)

		var fill_mesh := _build_preview_fill_mesh(shape)
		if fill_mesh != null and fill_alpha > 0.005:
			var slot := _acquire_fill_slot(fill_slot_index)
			fill_slot_index += 1
			var inst: MeshInstance3D = slot.mesh_instance
			var mat: StandardMaterial3D = slot.material
			inst.mesh = fill_mesh
			inst.global_transform = xform
			mat.albedo_color = Color(base_color.r, base_color.g, base_color.b, clampf(fill_alpha, 0.0, 0.45))
			inst.visible = true

	for i in range(fill_slot_index, _overlay_fill_pool.size()):
		var unused_inst: MeshInstance3D = _overlay_fill_pool[i].mesh_instance
		if is_instance_valid(unused_inst):
			unused_inst.visible = false

	if lines.is_empty():
		return
	_overlay_wire_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for seg in lines:
		_overlay_wire_mesh.surface_set_color(seg[2])
		_overlay_wire_mesh.surface_add_vertex(seg[0])
		_overlay_wire_mesh.surface_set_color(seg[2])
		_overlay_wire_mesh.surface_add_vertex(seg[1])
	_overlay_wire_mesh.surface_end()


func _collect_behavior_preview_entries() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if clip == null:
		return result
	var intervals: Variant = clip.get("intervals")
	if intervals is Array:
		for item in intervals:
			if item == null or item.behavior == null:
				continue
			if not item.behavior.has_method("editor_preview_shapes"):
				continue
			var track_enabled: bool = clip.is_track_enabled(item.track) if clip.has_method("is_track_enabled") else true
			var is_selected: bool = item == selected_behavior_item
			var is_active: bool = track_enabled and frame >= float(item.start_frame) - 0.0001 and frame < float(item.end_frame) + 0.0001
			if not is_active and not is_selected:
				continue
			var shapes: Variant = item.behavior.call("editor_preview_shapes")
			if shapes is Array:
				for desc in shapes:
					if desc is Dictionary:
						result.append({"desc": desc, "active": is_active, "selected": is_selected})
	var events: Variant = clip.get("events")
	if events is Array:
		for ev in events:
			if ev == null or ev.behavior == null:
				continue
			if not ev.behavior.has_method("editor_preview_shapes"):
				continue
			var track_enabled: bool = clip.is_track_enabled(ev.track) if clip.has_method("is_track_enabled") else true
			var is_selected: bool = ev == selected_behavior_item
			var is_active: bool = track_enabled and absf(frame - float(ev.frame)) <= 0.5
			if not is_active and not is_selected:
				continue
			var shapes: Variant = ev.behavior.call("editor_preview_shapes")
			if shapes is Array:
				for desc in shapes:
					if desc is Dictionary:
						result.append({"desc": desc, "active": is_active, "selected": is_selected})
	return result


func _resolve_behavior_preview_transform(desc: Dictionary) -> Transform3D:
	var anchor := StringName(desc.get("anchor", &"actor"))
	var bone_name := StringName(desc.get("bone_name", &""))
	var local_offset: Vector3 = desc.get("local_offset", Vector3.ZERO)
	var rot_deg: Vector3 = desc.get("local_rotation_degrees", Vector3.ZERO)
	var local_xform := Transform3D(
		Basis.from_euler(Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))),
		local_offset
	)
	var base_world := Transform3D(Basis(Vector3.UP, _last_root_motion_yaw), rig.global_position)
	if anchor == &"bone" and not bone_name.is_empty():
		var skel: Skeleton3D = rig.skeleton if is_instance_valid(rig) and is_instance_valid(rig.skeleton) else null
		if skel != null and skel.is_inside_tree():
			var idx := skel.find_bone(String(bone_name))
			if idx >= 0:
				var bone_xform := skel.global_transform * skel.get_bone_global_pose(idx)
				base_world = Transform3D(bone_xform.basis.orthonormalized(), bone_xform.origin)
	return base_world * local_xform


func _acquire_fill_slot(index: int) -> Dictionary:
	while _overlay_fill_pool.size() <= index:
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_BACK
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		var inst := MeshInstance3D.new()
		inst.name = "Fill_%d" % _overlay_fill_pool.size()
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visible = false
		_overlay_fill_root.add_child(inst)
		_overlay_fill_pool.append({"mesh_instance": inst, "material": mat})
	return _overlay_fill_pool[index]


static func _build_preview_fill_mesh(shape: Shape3D) -> Mesh:
	if shape != null and shape.has_method("editor_preview_fill_mesh"):
		var custom_mesh: Variant = shape.call("editor_preview_fill_mesh")
		if custom_mesh is Mesh:
			return custom_mesh as Mesh
	if shape is BoxShape3D:
		var m := BoxMesh.new()
		m.size = (shape as BoxShape3D).size
		return m
	if shape is SphereShape3D:
		var m := SphereMesh.new()
		var r := (shape as SphereShape3D).radius
		m.radius = r
		m.height = r * 2.0
		m.radial_segments = 20
		m.rings = 10
		return m
	if shape is CapsuleShape3D:
		var m := CapsuleMesh.new()
		var cap := shape as CapsuleShape3D
		m.radius = cap.radius
		m.height = cap.height
		m.radial_segments = 20
		m.rings = 6
		return m
	if shape is CylinderShape3D:
		var m := CylinderMesh.new()
		var cyl := shape as CylinderShape3D
		m.top_radius = cyl.radius
		m.bottom_radius = cyl.radius
		m.height = cyl.height
		m.radial_segments = 20
		return m
	return null


static func _append_preview_shape_lines(out: Array, shape: Shape3D, xform: Transform3D, color: Color) -> void:
	var ortho := Transform3D(xform.basis.orthonormalized(), xform.origin)
	if shape != null and shape.has_method("editor_preview_wireframe"):
		var custom_verts: Variant = shape.call("editor_preview_wireframe")
		if custom_verts is PackedVector3Array:
			var arr := custom_verts as PackedVector3Array
			for i in range(0, arr.size() - 1, 2):
				out.append([ortho * arr[i], ortho * arr[i + 1], color])
			return
	if shape is BoxShape3D:
		var h := (shape as BoxShape3D).size * 0.5
		var c: Array[Vector3] = [
			ortho * Vector3(-h.x, -h.y, -h.z), ortho * Vector3(h.x, -h.y, -h.z),
			ortho * Vector3(h.x, -h.y, h.z), ortho * Vector3(-h.x, -h.y, h.z),
			ortho * Vector3(-h.x, h.y, -h.z), ortho * Vector3(h.x, h.y, -h.z),
			ortho * Vector3(h.x, h.y, h.z), ortho * Vector3(-h.x, h.y, h.z),
		]
		for edge in [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]]:
			out.append([c[edge[0]], c[edge[1]], color])
	elif shape is SphereShape3D:
		var r := (shape as SphereShape3D).radius
		_append_preview_circle(out, ortho, Vector3.ZERO, r, 0, color)
		_append_preview_circle(out, ortho, Vector3.ZERO, r, 1, color)
		_append_preview_circle(out, ortho, Vector3.ZERO, r, 2, color)
	elif shape is CapsuleShape3D:
		var cap := shape as CapsuleShape3D
		var r := cap.radius
		var hs := maxf(cap.height * 0.5 - r, 0.0)
		_append_preview_circle(out, ortho, Vector3(0.0, hs, 0.0), r, 1, color)
		_append_preview_circle(out, ortho, Vector3(0.0, -hs, 0.0), r, 1, color)
		_append_preview_semicircle(out, ortho, Vector3(0.0, hs, 0.0), r, 0, true, color)
		_append_preview_semicircle(out, ortho, Vector3(0.0, hs, 0.0), r, 2, true, color)
		_append_preview_semicircle(out, ortho, Vector3(0.0, -hs, 0.0), r, 0, false, color)
		_append_preview_semicircle(out, ortho, Vector3(0.0, -hs, 0.0), r, 2, false, color)
		for dir in [Vector3(r, 0, 0), Vector3(-r, 0, 0), Vector3(0, 0, r), Vector3(0, 0, -r)]:
			out.append([ortho * (dir + Vector3(0.0, -hs, 0.0)), ortho * (dir + Vector3(0.0, hs, 0.0)), color])
	elif shape is CylinderShape3D:
		var cyl := shape as CylinderShape3D
		var r := cyl.radius
		var hh := cyl.height * 0.5
		_append_preview_circle(out, ortho, Vector3(0.0, hh, 0.0), r, 1, color)
		_append_preview_circle(out, ortho, Vector3(0.0, -hh, 0.0), r, 1, color)
		for dir in [Vector3(r, 0, 0), Vector3(-r, 0, 0), Vector3(0, 0, r), Vector3(0, 0, -r)]:
			out.append([ortho * (dir + Vector3(0.0, -hh, 0.0)), ortho * (dir + Vector3(0.0, hh, 0.0)), color])


static func _append_preview_circle(out: Array, ortho: Transform3D, center: Vector3, radius: float, axis: int, color: Color) -> void:
	const SEGMENTS := 24
	for i in range(SEGMENTS):
		var a0 := TAU * float(i) / float(SEGMENTS)
		var a1 := TAU * float(i + 1) / float(SEGMENTS)
		out.append([ortho * (center + _preview_circle_pt(a0, radius, axis)), ortho * (center + _preview_circle_pt(a1, radius, axis)), color])


static func _append_preview_semicircle(out: Array, ortho: Transform3D, center: Vector3, radius: float, axis: int, upper: bool, color: Color) -> void:
	const SEGMENTS := 12
	var start_a := 0.0 if upper else PI
	for i in range(SEGMENTS):
		var a0 := start_a + PI * float(i) / float(SEGMENTS)
		var a1 := start_a + PI * float(i + 1) / float(SEGMENTS)
		var p0 := Vector3(0.0, sin(a0) * radius, cos(a0) * radius) if axis == 0 else Vector3(cos(a0) * radius, sin(a0) * radius, 0.0)
		var p1 := Vector3(0.0, sin(a1) * radius, cos(a1) * radius) if axis == 0 else Vector3(cos(a1) * radius, sin(a1) * radius, 0.0)
		out.append([ortho * (center + p0), ortho * (center + p1), color])


static func _preview_circle_pt(angle: float, radius: float, axis: int) -> Vector3:
	var c := cos(angle) * radius
	var s := sin(angle) * radius
	match axis:
		0: return Vector3(0.0, c, s)
		1: return Vector3(c, 0.0, s)
		_: return Vector3(c, s, 0.0)
