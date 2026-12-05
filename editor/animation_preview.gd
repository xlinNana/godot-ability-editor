@tool
extends VBoxContainer
## A temporary, isolated 3D scene. Only skeletal sampling is executed.

const StageScene = preload("res://addons/ability_editor/editor/preview_stage.tscn")
const CameraView = preload("res://addons/ability_editor/editor/preview_camera_view.gd")
const ProfileRig = preload("res://addons/ability_editor/animation/profile_character_rig.gd")
const Signature = preload("res://addons/ability_editor/editor/document_signature.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
const EMPTY_STATUS := "选择动作进行无副作用预览"
const CAMERA_HELP := "左键旋转 · 中键平移 · 滚轮缩放 · 右键 + WASD / QE 自由移动\nShift 加速 · Ctrl 慢速 · 右键时滚轮调速 · F 聚焦 · Esc 释放相机"
var entity_profile: Resource

signal frame_changed(frame: float)
var minimum_view_size := Vector2(300, 260)
var compact_mode: bool = false
var stage_scene: PackedScene = StageScene
var show_root_motion_toggle: bool = false
var root_motion_enabled: bool = true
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
var _tools: Control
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
	_apply_compact_mode()
	_apply_root_motion_transform()
	_update_root_motion_button()
	if is_instance_valid(rig):
		rig.update_visuals()


func _ready() -> void:
	_ensure_scene()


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
		return false
	var target_frame := clampf(frame, 0.0, clip.total_frames)
	frame = target_frame
	_time = frame / clip.frames_per_second
	if not rig.adapter.sample(frame, _time, preview_parameters):
		_set_status(rig.adapter.last_error, true)
		playing = false
		return false
	_apply_root_motion_transform()
	rig.update_visuals()
	_update_root_motion_button()
	return true


func _ensure_scene() -> bool:
	var target_stage: PackedScene = _resolved_stage_scene()
	if is_instance_valid(_stage) and _active_stage_scene == target_stage:
		_ensure_root_motion_button()
		_ensure_compact_tools()
		return false
	# Hot reload replaces only disposable children, preserving the FSM draft.
	for child in get_children():
		remove_child(child)
		child.queue_free()
	rig = null
	_help = null
	_root_motion_button = null
	_rig_kind = ""
	_binding.clear()
	_view = CameraView.new()
	_view.name = "CameraViewport"
	_view.custom_minimum_size = minimum_view_size
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_view)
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
	var tools_margin := MarginContainer.new()
	tools_margin.name = "PreviewToolsMargin"
	tools_margin.add_theme_constant_override("margin_left", 8)
	tools_margin.add_theme_constant_override("margin_right", 8)
	tools_margin.add_theme_constant_override("margin_top", 2)
	tools_margin.add_theme_constant_override("margin_bottom", 2)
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
	_ensure_compact_tools()
	_apply_compact_mode()
	_update_root_motion_button()
	return true


func _toggle_playback() -> void:
	if clip == null or not is_instance_valid(rig):
		playing = false
		return
	if not _ensure_adapter_bound():
		playing = false
		return
	if not playing and not clip.looping and frame >= float(clip.total_frames) - 0.0001:
		seek(0.0)
	playing = not playing


func set_compact_mode(enabled: bool) -> void:
	compact_mode = enabled
	_apply_compact_mode()


func _apply_compact_mode() -> void:
	add_theme_constant_override("separation", 3 if compact_mode else 4)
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
	if is_instance_valid(_root_motion_button):
		_root_motion_button.visible = _is_root_motion_toggle_shown()
		_root_motion_button.theme_type_variation = "ToolbarButton"
		_root_motion_button.custom_minimum_size.y = 22 if compact_mode else 0
		if compact_mode:
			_root_motion_button.add_theme_font_size_override("font_size", 11)
		else:
			_root_motion_button.remove_theme_font_size_override("font_size")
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
		_root_motion_button = tools.get_node_or_null("RootMotionPreviewToggle") as Button
		if _root_motion_button == null:
			_root_motion_button = Button.new()
			_root_motion_button.name = "RootMotionPreviewToggle"
			_root_motion_button.text = "根位移"
			_root_motion_button.toggle_mode = true
			_root_motion_button.focus_mode = Control.FOCUS_NONE
			_root_motion_button.theme_type_variation = "ToolbarButton"
			_root_motion_button.toggled.connect(_on_root_motion_toggled)
			tools.add_child(_root_motion_button)
			if is_instance_valid(_help) and _help.get_parent() == tools:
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
	if not shown:
		return
	if clip == null:
		_root_motion_button.tooltip_text = "切换动作根位移（Root Motion）预览。选择动作后生效。"
	elif not _has_active_root_motion():
		_root_motion_button.tooltip_text = "当前动画未包含根位移轨道，角色保持在平地中心原地预览。"
	elif enabled:
		_root_motion_button.tooltip_text = "已开启根位移预览：角色按动作 Root Motion 在平地上实时位移，相机保持固定（按 F 聚焦当前角色）。"
	else:
		_root_motion_button.tooltip_text = "已关闭根位移预览：角色固定在平地中心原地预览姿态。点击开启。"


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
	_label.text = message
	_label.visible = is_error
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
		return
	_apply_root_motion_transform()
	rig.update_visuals()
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
	var rebuilt := _ensure_scene()
	if rebuilt and clip != null: set_clip(clip, blend_space, preview_parameters)
	if not is_visible_in_tree():
		release_camera()
		return
	if not playing or clip == null or not is_instance_valid(rig): return
	if _adapter_needs_rebind() and not _ensure_adapter_bound(): return
	if not is_finite(clip.speed) or clip.speed < 0.0:
		playing = false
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
	else:
		seek(_time * clip.frames_per_second)
