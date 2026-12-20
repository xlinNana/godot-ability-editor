extends Node
## Debug builds only. Bounded runtime snapshots & debug-only live draft hot reload.

const LiveCodec = preload("res://addons/ability_editor/blueprint/debug/live_reload_codec.gd")
const BlendResolver = preload("res://addons/ability_editor/resources/animation_blend_resolver.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")

const SNAPSHOT_INTERVAL := 0.05
const MAX_ACTORS := 64
const MAX_FIELDS := 256
const MAX_ITEMS := 128

static var _instance: Node
var _elapsed: float = 0.0
var _sequence: int = 0


static func attach(controller: Node) -> void:
	controller.add_to_group("projectx_blackboard_entities")
	if not OS.is_debug_build() or not EngineDebugger.is_active(): return
	if is_instance_valid(_instance): return
	_instance = load("res://addons/ability_editor/blueprint/debug/runtime_monitor.gd").new()
	_instance.name = "PXBlackboardMonitor"
	controller.get_tree().root.call_deferred("add_child", _instance)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if OS.is_debug_build() and EngineDebugger.is_active():
		if not EngineDebugger.has_capture("projectx_live"):
			EngineDebugger.register_message_capture("projectx_live", _on_live_message)


func _exit_tree() -> void:
	if EngineDebugger.has_capture("projectx_live"):
		EngineDebugger.unregister_message_capture("projectx_live")


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < SNAPSHOT_INTERVAL or not EngineDebugger.is_active(): return
	_elapsed = 0.0
	_send_snapshot_now()


func _send_snapshot_now() -> void:
	if not EngineDebugger.is_active() or get_tree() == null:
		return
	_sequence += 1
	EngineDebugger.send_message("projectx_blackboard:snapshot", [snapshot(get_tree(), _sequence)])


func _on_live_message(message: String, data: Array) -> bool:
	if message != "reload" and message != "projectx_live:reload":
		return false
	if data.size() != 1 or not data[0] is Dictionary or get_tree() == null:
		return true
	var packet: Dictionary = data[0]
	apply_live_reload_packet(get_tree(), packet, _on_live_reload_finished)
	return true


func _on_live_reload_finished(ack: Dictionary) -> void:
	if not EngineDebugger.is_active():
		return
	EngineDebugger.send_message("projectx_live:reload_ack", [ack])
	if bool(ack.get("ok", false)):
		_elapsed = 0.0
		_send_snapshot_now()


static func apply_live_reload_packet(tree: SceneTree, packet: Dictionary, on_ack: Callable = Callable()) -> Dictionary:
	var seq := int(packet.get("seq", 0))
	var doc_key := String(packet.get("doc_key", ""))
	var is_draft := bool(packet.get("is_draft", true))
	var match_info: Dictionary = packet.get("match", {}) if packet.get("match") is Dictionary else {}
	var fsm_stage_path := String(packet.get("fsm_stage_path", ""))
	var blend_stage_path := String(packet.get("blend_stage_path", ""))
	var is_global_blend := bool(packet.get("is_global_blend", false))
	var partial_graphs := bool(packet.get("partial_graphs", false))
	var has_object_bp_override := bool(packet.get("has_object_blueprint_id", false))
	var object_bp_id := StringName(String(packet.get("object_blueprint_id", "")))

	var fsm_res: Resource = null
	if not fsm_stage_path.is_empty():
		fsm_res = LiveCodec.load_staged_resource(fsm_stage_path)
		if fsm_res == null:
			var err_ack := _build_ack(seq, doc_key, is_draft, false, 0, 0, 0, ["无法加载 FSM 草稿临时文件"])
			if on_ack.is_valid(): on_ack.call(err_ack)
			return err_ack

	var blend_res: Resource = null
	if not blend_stage_path.is_empty():
		blend_res = LiveCodec.load_staged_resource(blend_stage_path)
		if blend_res == null:
			var err_ack := _build_ack(seq, doc_key, is_draft, false, 0, 0, 0, ["无法加载动画融合草稿临时文件"])
			if on_ack.is_valid(): on_ack.call(err_ack)
			return err_ack

	var schema_res: Resource = null
	var raw_schema: Variant = packet.get("schema_data")
	if raw_schema is Dictionary and not (raw_schema as Dictionary).is_empty():
		schema_res = LiveCodec.deserialize_schema(raw_schema)

	var graphs_map := {}
	var raw_graphs: Variant = packet.get("graphs_data")
	if raw_graphs is Array:
		for entry in raw_graphs:
			if not entry is Dictionary: continue
			var g := LiveCodec.deserialize_graph(entry)
			if g != null and not g.graph_id.is_empty():
				graphs_map[g.graph_id] = g

	var applied_global := false
	if is_global_blend and blend_res != null:
		BlendResolver.set_global_config_override(blend_res)
		applied_global = true

	var matched: Array[Node] = []
	for controller in tree.get_nodes_in_group("projectx_blackboard_entities"):
		if not is_instance_valid(controller): continue
		if controller.fsm == null or not controller.fsm.running: continue
		if is_global_blend and blend_res != null and fsm_res == null and schema_res == null and graphs_map.is_empty():
			continue
		if _matches_live_target(tree, controller, match_info):
			matched.append(controller)

	if matched.is_empty():
		var ack := _build_ack(seq, doc_key, is_draft, applied_global, 1 if applied_global else 0, 0, 0, [])
		ack["global_blend_applied"] = applied_global
		if on_ack.is_valid(): on_ack.call(ack)
		return ack

	var state := {
		"remaining": matched.size(),
		"applied": 1 if applied_global else 0,
		"reentered": 0,
		"reloaded_graphs": 0,
		"errors": [],
		"done": false,
		"ack": {},
	}

	for controller in matched:
		var req := {
			"fsm": fsm_res,
			"blackboard_schema": schema_res,
			"graphs": graphs_map,
			"partial_graphs": partial_graphs,
			"blend_config": blend_res if not is_global_blend else null,
			"reload_global_blend": false,
		}
		if has_object_bp_override:
			req["object_blueprint_id"] = object_bp_id
		req["on_complete"] = func(res: Dictionary) -> void:
			if bool(res.get("ok", false)):
				state.applied = int(state.applied) + 1
				if bool(res.get("reentered", false)):
					state.reentered = int(state.reentered) + 1
				state.reloaded_graphs = maxi(int(state.reloaded_graphs), int(res.get("reloaded_graphs", 0)))
			else:
				var err_msg := String(res.get("error", "热更新失败"))
				if not (state.errors as Array).has(err_msg):
					(state.errors as Array).append(err_msg)
			state.remaining = int(state.remaining) - 1
			if int(state.remaining) <= 0 and not bool(state.done):
				state.done = true
				var errs: Array = state.errors
				var ack := _build_ack(seq, doc_key, is_draft, errs.is_empty(), int(state.applied), int(state.reentered), int(state.reloaded_graphs), errs)
				ack["global_blend_applied"] = applied_global
				state.ack = ack
				if errs.is_empty():
					Log.info("CORE", "RuntimeMonitor", "LIVE_HOT_RELOAD_APPLIED", "Live draft hot-reloaded", {
						"doc_key": doc_key,
						"applied": int(state.applied),
						"reentered": int(state.reentered),
						"graphs": int(state.reloaded_graphs),
					})
				else:
					Log.warn("CORE", "RuntimeMonitor", "LIVE_HOT_RELOAD_REJECTED", "; ".join(errs), {"doc_key": doc_key})
				if on_ack.is_valid():
					on_ack.call(ack)
		controller.queue_hot_reload(req)

	return state.ack


static func _build_ack(seq: int, doc_key: String, is_draft: bool, ok: bool, applied: int, reentered: int, reloaded_graphs: int, errors: Array) -> Dictionary:
	var err_strings: Array[String] = []
	for e in errors:
		err_strings.append(String(e))
	return {
		"seq": seq,
		"doc_key": doc_key,
		"is_draft": is_draft,
		"ok": ok,
		"applied_count": applied,
		"reentered_count": reentered,
		"reloaded_graphs": reloaded_graphs,
		"errors": err_strings,
		"time_msec": Time.get_ticks_msec(),
	}


static func _norm_path(path: String) -> String:
	return path.simplify_path().to_lower() if not path.is_empty() else ""


static func _matches_live_target(tree: SceneTree, controller: Node, match_info: Dictionary) -> bool:
	if match_info.is_empty():
		return false
	var profile: Resource = controller.entity_profile
	var entity: Node = controller.get_parent() if controller.get_parent() != null else controller
	if entity == tree.root: entity = controller
	var actor_root := _resolve_actor_root(entity, tree.root)

	var target_prefab := _norm_path(String(match_info.get("prefab_scene", "")))
	if not target_prefab.is_empty():
		if _norm_path(entity.scene_file_path) == target_prefab or _norm_path(actor_root.scene_file_path) == target_prefab:
			return true
		var scene := tree.current_scene
		var target_node := String(match_info.get("scene_node", ""))
		if is_instance_valid(scene) and not target_node.is_empty() and _norm_path(scene.scene_file_path) == target_prefab:
			var scene_node := String(scene.get_path_to(entity)) if (scene == entity or scene.is_ancestor_of(entity)) else ""
			if scene_node == target_node:
				return true

	var target_profile := _norm_path(String(match_info.get("profile", "")))
	if not target_profile.is_empty() and profile != null and _norm_path(profile.resource_path) == target_profile:
		return true

	var target_fsm := _norm_path(String(match_info.get("fsm", "")))
	if not target_fsm.is_empty() and profile != null and profile.fsm != null and _norm_path(profile.fsm.resource_path) == target_fsm:
		return true

	var target_blend := _norm_path(String(match_info.get("blend_config", "")))
	if not target_blend.is_empty() and profile != null and profile.visual_profile != null and profile.visual_profile.animation_blend_config != null:
		if _norm_path(profile.visual_profile.animation_blend_config.resource_path) == target_blend:
			return true

	var target_graph_ids: Array = match_info.get("graph_ids", []) if match_info.get("graph_ids") is Array else []
	var target_graph_paths: Array = match_info.get("graph_paths", []) if match_info.get("graph_paths") is Array else []
	if not target_graph_ids.is_empty() or not target_graph_paths.is_empty():
		var norm_target_paths := {}
		for p in target_graph_paths:
			var np := _norm_path(String(p))
			if not np.is_empty(): norm_target_paths[np] = true
		var target_id_set := {}
		for gid in target_graph_ids:
			var s := String(gid)
			if not s.is_empty(): target_id_set[s] = true
		if controller.blueprint_host != null:
			for gid in controller.blueprint_host.program_ids():
				if target_id_set.has(String(gid)):
					return true
		if profile != null and profile.has_method("blueprint_graphs"):
			for g in profile.blueprint_graphs():
				if g == null: continue
				if target_id_set.has(String(g.graph_id)):
					return true
				if norm_target_paths.has(_norm_path(g.resource_path)):
					return true
	return false


static func snapshot(tree: SceneTree, sequence: int = 0) -> Dictionary:
	var actors: Array[Dictionary] = []
	var now_msec := Time.get_ticks_msec()
	for controller in tree.get_nodes_in_group("projectx_blackboard_entities"):
		if actors.size() >= MAX_ACTORS: break
		if not is_instance_valid(controller): continue
		if controller.context == null or controller.fsm == null or controller.entity_profile == null: continue
		var profile: Resource = controller.entity_profile
		var entity: Node = controller.get_parent() if controller.get_parent() != null else controller
		if entity == tree.root: entity = controller
		var actor_root := _resolve_actor_root(entity, tree.root)
		var scene := tree.current_scene
		var scene_path := scene.scene_file_path if is_instance_valid(scene) else ""
		var scene_node := String(scene.get_path_to(entity)) if is_instance_valid(scene) and (scene == entity or scene.is_ancestor_of(entity)) else ""
		var values := {}
		var blackboard_meta: Array[Dictionary] = []
		var schema: Resource = profile.blackboard_schema
		if controller.get("_profile") != null and controller.get("_profile").blackboard_schema != null:
			schema = controller.get("_profile").blackboard_schema
		var keys: Array = schema.ordered_keys() if schema != null and schema.has_method("ordered_keys") else (schema.fields.keys() if schema != null else controller.context.parameters.keys())
		for key in keys.slice(0, MAX_FIELDS):
			var value: Variant = controller.context.parameters.get(StringName(key))
			var safe_val: Variant = _sanitize_value(value)
			if safe_val != null:
				values[String(key)] = safe_val
			var field_info: Dictionary = schema.fields.get(key, {}) if schema != null and schema.fields is Dictionary else {}
			blackboard_meta.append({
				"key": String(key),
				"type": int(field_info.get("type", typeof(value))),
				"writable": bool(field_info.get("writable", true)),
				"default": _sanitize_value(field_info.get("default")),
				"value": safe_val,
			})
		var graphs: Array[String] = []
		if controller.blueprint_host != null:
			for gid in controller.blueprint_host.program_ids():
				graphs.append(String(gid))
		var graph_paths := {}
		if profile.has_method("blueprint_graphs"):
			for g in profile.blueprint_graphs():
				if g != null and not String(g.graph_id).is_empty():
					graph_paths[String(g.graph_id)] = g.resource_path
		var fsm_state: Dictionary = controller.fsm.debug_snapshot() if controller.fsm.has_method("debug_snapshot") else {}
		var blueprint_state: Dictionary = controller.blueprint_host.debug_snapshot() if controller.blueprint_host != null and controller.blueprint_host.has_method("debug_snapshot") else {}
		var capabilities: Array[String] = []
		for cap_key in controller.context.capabilities:
			capabilities.append(String(cap_key))
		capabilities.sort()
		var providers := _collect_providers(entity, actor_root, controller.context.capabilities)
		var attributes := _collect_attributes(entity, actor_root, controller, fsm_state, providers)
		var tags := _collect_tags(fsm_state, providers)
		var buffs := _collect_buffs(providers)
		var display_name := _actor_display_name(entity, actor_root, profile)
		var object_bp_path: String = profile.object_blueprint.resource_path if profile.object_blueprint != null else ""
		var blend_cfg_path: String = profile.visual_profile.animation_blend_config.resource_path if (profile.visual_profile != null and profile.visual_profile.animation_blend_config != null) else ""
		actors.append({
			"id": str(controller.get_instance_id()),
			"name": display_name,
			"path": str(actor_root.get_path()),
			"entity_path": str(entity.get_path()),
			"fsm": profile.fsm.resource_path if profile.fsm != null else "",
			"profile": profile.resource_path,
			"object_blueprint": object_bp_path,
			"blend_config": blend_cfg_path,
			"prefab_scene": entity.scene_file_path,
			"actor_scene": actor_root.scene_file_path,
			"actor_entity_node": String(actor_root.get_path_to(entity)),
			"scene": scene_path,
			"scene_node": scene_node,
			"running": controller.fsm.running,
			"time_msec": now_msec,
			"values": values,
			"blackboard_meta": blackboard_meta,
			"graphs": graphs,
			"graph_paths": graph_paths,
			"fsm_state": fsm_state,
			"blueprint": blueprint_state,
			"attributes": attributes,
			"tags": tags,
			"system_states": fsm_state.get("system_states", []),
			"buffs": buffs,
			"capabilities": capabilities,
		})
	return {"version": 1, "sequence": sequence, "paused": tree.paused, "time_msec": now_msec, "actors": actors}


static func _resolve_actor_root(entity: Node, tree_root: Node) -> Node:
	var parent := entity.get_parent()
	if parent != null and parent != tree_root and (parent is CharacterBody3D or parent.get("entity") == entity):
		return parent
	return entity


static func _actor_display_name(entity: Node, actor_root: Node, profile: Resource) -> String:
	var profile_name := String(profile.display_name).strip_edges() if profile != null else ""
	var node_name := String(actor_root.name)
	if not profile_name.is_empty() and profile_name != node_name and profile_name != "对象预制体":
		return "%s (%s)" % [node_name, profile_name]
	return node_name


static func _collect_providers(entity: Node, actor_root: Node, capabilities: Dictionary) -> Array[Object]:
	var seen := {}
	var providers: Array[Object] = []
	for candidate in [actor_root, entity]:
		if candidate != null and is_instance_valid(candidate) and not seen.has(candidate.get_instance_id()):
			seen[candidate.get_instance_id()] = true
			providers.append(candidate)
	for cap_key in capabilities:
		var cap: Variant = capabilities[cap_key]
		if cap is Object and is_instance_valid(cap) and not seen.has(cap.get_instance_id()):
			seen[cap.get_instance_id()] = true
			providers.append(cap)
	return providers


static func _collect_attributes(entity: Node, actor_root: Node, controller: Node, fsm_state: Dictionary, providers: Array[Object]) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var spatial: Node3D = actor_root as Node3D if actor_root is Node3D else (entity as Node3D if entity is Node3D else null)
	if spatial != null:
		items.append({"category": "运动与空间", "name": "位置", "value": _format_vec3(spatial.global_position), "type": "Vector3"})
		items.append({"category": "运动与空间", "name": "朝向 Y", "value": "%.1f°" % spatial.global_rotation_degrees.y, "type": "float"})
	if actor_root is CharacterBody3D:
		var body := actor_root as CharacterBody3D
		items.append({"category": "运动与空间", "name": "速度向量", "value": _format_vec3(body.velocity), "type": "Vector3"})
		items.append({"category": "运动与空间", "name": "水平速率", "value": "%.2f m/s" % Vector2(body.velocity.x, body.velocity.z).length(), "type": "float"})
		items.append({"category": "运动与空间", "name": "垂直速率", "value": "%.2f m/s" % body.velocity.y, "type": "float"})
	items.append({"category": "运行状态", "name": "处于地面", "value": "是" if bool(fsm_state.get("on_ground", false)) else "否", "type": "bool"})
	var buffered := String(fsm_state.get("buffered_input", ""))
	items.append({"category": "运行状态", "name": "预输入缓冲", "value": buffered if not buffered.is_empty() else "无", "type": "String"})
	items.append({"category": "运行状态", "name": "FSM Tick", "value": str(int(fsm_state.get("tick", 0))), "type": "int"})
	if not String(controller.last_error).is_empty():
		items.append({"category": "运行状态", "name": "最近错误", "value": String(controller.last_error).substr(0, 256), "type": "String"})
	# Duck-typed custom attributes protocol: get_debug_attributes() or debug_attributes()
	for provider in providers:
		if items.size() >= MAX_ITEMS: break
		var raw: Variant = null
		if provider.has_method("get_debug_attributes"):
			raw = provider.call("get_debug_attributes")
		elif provider.has_method("debug_attributes"):
			raw = provider.call("debug_attributes")
		if raw is Dictionary:
			for key in raw:
				if items.size() >= MAX_ITEMS: break
				var entry: Variant = raw[key]
				if entry is Dictionary:
					items.append({
						"category": str(entry.get("category", "自定义属性")).substr(0, 64),
						"name": str(entry.get("name", key)).substr(0, 64),
						"value": _format_any(entry.get("value", "")),
						"max": _format_any(entry.get("max", "")) if entry.has("max") else "",
						"type": str(entry.get("type", "attr")).substr(0, 32),
					})
				else:
					items.append({
						"category": "自定义属性",
						"name": str(key).substr(0, 64),
						"value": _format_any(entry),
						"type": type_string(typeof(entry)),
					})
		elif raw is Array:
			for entry in raw:
				if items.size() >= MAX_ITEMS: break
				if not entry is Dictionary: continue
				items.append({
					"category": str(entry.get("category", "自定义属性")).substr(0, 64),
					"name": str(entry.get("name", entry.get("id", "属性"))).substr(0, 64),
					"value": _format_any(entry.get("value", "")),
					"max": _format_any(entry.get("max", "")) if entry.has("max") else "",
					"type": str(entry.get("type", "attr")).substr(0, 32),
				})
	return items


static func _collect_tags(fsm_state: Dictionary, providers: Array[Object]) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var existing := {}
	for entry in fsm_state.get("tags", []):
		if not entry is Dictionary: continue
		var copy: Dictionary = entry.duplicate(true)
		copy["source"] = "托管 Tag" if bool(copy.get("managed", false)) else "动作标签"
		items.append(copy)
		existing[String(copy.get("id", ""))] = true
	for provider in providers:
		if items.size() >= MAX_ITEMS: break
		var raw: Variant = null
		if provider.has_method("get_debug_tags"):
			raw = provider.call("get_debug_tags")
		elif provider.has_method("debug_tags"):
			raw = provider.call("debug_tags")
		if raw is Array:
			for entry in raw:
				if items.size() >= MAX_ITEMS: break
				if entry is Dictionary:
					var id := str(entry.get("id", entry.get("name", "")))
					if id.is_empty() or existing.has(id): continue
					existing[id] = true
					items.append({
						"id": id.substr(0, 96),
						"name": str(entry.get("name", id)).substr(0, 96),
						"count": int(entry.get("count", 1)),
						"managed": bool(entry.get("managed", false)),
						"source": str(entry.get("source", "组件 Tag")).substr(0, 48),
					})
				elif entry is String or entry is StringName:
					var id := String(entry)
					if id.is_empty() or existing.has(id): continue
					existing[id] = true
					items.append({"id": id.substr(0, 96), "name": id.substr(0, 96), "count": 1, "managed": false, "source": "组件 Tag"})
		elif raw is Dictionary:
			for key in raw:
				if items.size() >= MAX_ITEMS: break
				var id := str(key)
				if id.is_empty() or existing.has(id): continue
				existing[id] = true
				items.append({"id": id.substr(0, 96), "name": id.substr(0, 96), "count": int(raw[key]), "managed": false, "source": "组件 Tag"})
	return items


static func _collect_buffs(providers: Array[Object]) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	for provider in providers:
		if items.size() >= MAX_ITEMS: break
		var raw: Variant = null
		if provider.has_method("get_debug_buffs"):
			raw = provider.call("get_debug_buffs")
		elif provider.has_method("debug_buffs"):
			raw = provider.call("debug_buffs")
		if not raw is Array: continue
		for entry in raw:
			if items.size() >= MAX_ITEMS: break
			if not entry is Dictionary: continue
			items.append({
				"id": str(entry.get("id", "")).substr(0, 96),
				"name": str(entry.get("name", entry.get("id", "未命名 Buff"))).substr(0, 96),
				"stacks": int(entry.get("stacks", 1)),
				"remaining": float(entry.get("remaining", -1.0)),
				"duration": float(entry.get("duration", 0.0)),
				"source": str(entry.get("source", "")).substr(0, 96),
				"description": str(entry.get("description", "")).substr(0, 256),
				"is_debuff": bool(entry.get("is_debuff", false)),
			})
	return items


static func _sanitize_value(value: Variant) -> Variant:
	if typeof(value) not in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_VECTOR2, TYPE_VECTOR3]:
		return null
	return value.substr(0, 2048) if value is String else value


static func _format_vec3(v: Vector3) -> String:
	return "%.2f, %.2f, %.2f" % [v.x, v.y, v.z]


static func _format_any(value: Variant) -> String:
	if value is float: return str(snappedf(value, 0.001))
	if value is Vector2: return "%.2f, %.2f" % [value.x, value.y]
	if value is Vector3: return _format_vec3(value)
	return str(value).substr(0, 128)
