@tool
extends Node3D
const Mapping = preload("res://addons/ability_editor/animation/humanoid_bone_mapping.gd")
const Adapter = preload("res://addons/ability_editor/runtime/skeleton_animation_adapter.gd")
const VisualProfile = preload("res://addons/ability_editor/resources/visual_profile.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
var profile: VisualProfile
## Prefabs may show a static model while running logic-only state machines.
var allow_static_model: bool = false
var skeleton: Skeleton3D
var player: AnimationPlayer
var adapter: Node
var model: Node3D
var last_error: String = ""

func build() -> bool:
	last_error = ""
	if profile == null or profile.visual_scene == null:
		last_error = "表现配置缺少模型场景"
		Log.warn("FSM", "ProfileRig", "RIG_NO_SCENE", last_error, {"profile_path": profile.resource_path if profile != null else ""})
		return false
	var scene_path := profile.visual_scene.resource_path
	model = profile.visual_scene.instantiate() as Node3D
	if model == null:
		last_error = "角色模型必须为 Node3D 场景"
		Log.error("FSM", "ProfileRig", "RIG_INVALID_ROOT", last_error, {"scene_path": scene_path})
		return false
	model.name = "Model"
	model.position = profile.visual_offset
	model.scale *= profile.visual_scale
	_stop_imported_mixers(model)
	add_child(model)
	skeleton = Mapping.find_type(model, "Skeleton3D") as Skeleton3D
	if skeleton == null and not allow_static_model:
		last_error = "角色模型缺少 Skeleton3D"
		Log.error("FSM", "ProfileRig", "RIG_NO_SKELETON", last_error, {"scene_path": scene_path})
		return false
	player = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	add_child(player)
	player.root_node = NodePath("..")
	var libraries: Dictionary = profile.libraries()
	if not profile.last_error.is_empty():
		last_error = profile.last_error
		Log.error("FSM", "ProfileRig", "RIG_LIBRARY_ERROR", last_error, {"scene_path": scene_path})
		return false
	for key in libraries:
		if libraries[key] != null: player.add_animation_library(key, libraries[key])
	if skeleton == null: return true
	adapter = Adapter.new()
	add_child(adapter)
	if not adapter.setup(player, skeleton):
		last_error = adapter.last_error
		Log.error("FSM", "ProfileRig", "RIG_ADAPTER_SETUP_FAILED", last_error, {"scene_path": scene_path, "inside_tree": is_inside_tree()})
		return false
	adapter.set_blend_config(profile.animation_blend_config)
	Log.trace("FSM", "rig_built", {"scene_path": scene_path, "libraries": libraries.size()})
	return true

func update_visuals() -> void:
	if skeleton != null: skeleton.force_update_all_bone_transforms()


func _stop_imported_mixers(node: Node) -> void:
	if node is AnimationMixer: node.active = false
	if node is AnimationPlayer:
		node.autoplay = &""
		node.stop()
	for child in node.get_children(): _stop_imported_mixers(child)
