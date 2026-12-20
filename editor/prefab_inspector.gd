@tool
extends EditorInspectorPlugin
const PrefabBinding = preload("res://addons/ability_editor/editor/prefab_binding.gd")
var workspace_provider: Callable

static func _resolve_prefab_node(object: Object) -> Node:
	if object is Node and is_instance_valid(object):
		var node := object as Node
		if node.has_method("get_entity_profile") and node.has_method("apply_entity_profile"):
			return node
		var entity_child: Variant = node.get("entity")
		if entity_child is Node and is_instance_valid(entity_child) and entity_child.has_method("get_entity_profile") and entity_child.has_method("apply_entity_profile"):
			return entity_child as Node
		if node is CharacterBody3D:
			var named := node.get_node_or_null("Entity")
			if is_instance_valid(named) and named.has_method("get_entity_profile") and named.has_method("apply_entity_profile"):
				return named
	return null

func _can_handle(object: Object) -> bool:
	return _resolve_prefab_node(object) != null

func _parse_begin(object: Object) -> void:
	var prefab_node := _resolve_prefab_node(object)
	if prefab_node == null:
		return
	var panel := VBoxContainer.new()
	var heading := Label.new()
	heading.text = "对象预制体"
	panel.add_child(heading)
	var open_fsm := Button.new()
	open_fsm.text = "打开 FSM / 蓝图编辑器"
	open_fsm.pressed.connect(func() -> void:
		var workspace: Node = workspace_provider.call() if workspace_provider.is_valid() else null
		if workspace != null and is_instance_valid(prefab_node): workspace.open_prefab(prefab_node))
	panel.add_child(open_fsm)
	var open_graph := Button.new()
	open_graph.text = "编辑对象蓝图"
	open_graph.pressed.connect(func() -> void:
		var workspace: Node = workspace_provider.call() if workspace_provider.is_valid() else null
		if workspace == null or not is_instance_valid(prefab_node): return
		var owner: Control = workspace.open_prefab(prefab_node)
		if owner != null: workspace._open_role(owner))
	panel.add_child(open_graph)
	var open_blend := Button.new()
	open_blend.text = "编辑动画融合表"
	open_blend.pressed.connect(func() -> void:
		if not Engine.has_meta(&"projectx_animation_blend_open_editor"): return
		var opener: Variant = Engine.get_meta(&"projectx_animation_blend_open_editor")
		if not (opener is Callable and (opener as Callable).is_valid()): return
		var profile: Resource = prefab_node.get_entity_profile() if is_instance_valid(prefab_node) and prefab_node.has_method("get_entity_profile") else null
		var vp: Resource = profile.get("visual_profile") as Resource if profile != null else null
		var fsm_res: Resource = profile.get("fsm") as Resource if profile != null else null
		var ctx := {
			"visual_profile": vp,
			"fsm": fsm_res,
		}
		if vp != null:
			var cfg: Resource = vp.get("animation_blend_config") as Resource
			if cfg != null and not cfg.resource_path.is_empty():
				ctx["config_path"] = cfg.resource_path
		(opener as Callable).call(ctx))
	panel.add_child(open_blend)
	var hint := Label.new()
	var owner_location: Dictionary = PrefabBinding.resolve_owner_location(prefab_node)
	var owner_scene: String = owner_location.get("scene_path", "")
	if not owner_location.is_empty() and not owner_location.get("live", true) and not owner_scene.is_empty():
		hint.text = "行为配置归属源预制体「%s」；点击按钮将直接编辑该预制体。" % owner_scene.get_file()
	else:
		hint.text = "模型、动画与行为由此场景统一保存；运行状态属于各实例。"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(hint)
	add_custom_control(panel)
