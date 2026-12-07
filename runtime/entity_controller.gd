class_name PXEntityController
extends Node
## Per-entity assembly and lifecycle. Physics bodies and business capabilities
## remain scene components; this node owns the FSM/blueprint clocks and data.

const Profile = preload("res://addons/ability_editor/resources/entity_profile.gd")
const Runner = preload("res://addons/ability_editor/runtime/fsm_runner.gd")
const Context = preload("res://addons/ability_editor/runtime/context.gd")
const Host = preload("res://addons/ability_editor/blueprint/host.gd")
const Registry = preload("res://addons/ability_editor/blueprint/registry.gd")
const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const AnimationAdapter = preload("res://addons/ability_editor/runtime/skeleton_animation_adapter.gd")
const BlueprintInterval = preload("res://addons/ability_editor/blueprint/interval_behavior.gd")
const BlendResolver = preload("res://addons/ability_editor/resources/animation_blend_resolver.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")

signal context_created(entity_context: RefCounted)
signal execution_failed(message: String)

@export var entity_profile: Profile
@export var autostart: bool = true
@export var automatic_physics: bool = true
@export var automatic_frame: bool = true
@export var playback_speed_scale: float = 1.0:
	set(value):
		playback_speed_scale = value
		if is_instance_valid(fsm):
			fsm.playback_speed_scale = value
## Paths are relative to this controller and belong to the scene, not a template.
@export var capability_paths: Dictionary[StringName, NodePath] = {}

var fsm: Runner
var context: Context
var blueprint_host: RefCounted
var last_error: String = ""
var _registry := Registry.new()
var _capabilities: Dictionary = {}
var _feedback_types: Dictionary = {}
var _profile: Profile
var _initialized: bool = false
var _operation: StringName
var _inside_runner: bool = false
var _stop_requested: bool = false
var _requested_reason: StringName = &"stopped"
var _reporting_error: bool = false
var _pending_hot_reload: Dictionary = {}


func _ready() -> void:
	if autostart and (fsm == null or not fsm.running): start()
	elif fsm != null and fsm.running: preload("res://addons/ability_editor/blueprint/debug/runtime_monitor.gd").attach(self)


func register_action(id: StringName, inputs: Dictionary, handler: Callable, optional_defaults: Dictionary = {}) -> bool:
	if _initialized: return false
	return _registry.register_action(id, inputs, handler, optional_defaults) if not optional_defaults.is_empty() else _registry.register_action(id, inputs, handler)


func register_feedback(key: StringName, value_type: int) -> bool:
	if _initialized or key.is_empty() or value_type not in Types.SUPPORTED or _feedback_types.has(key): return false
	_feedback_types[key] = value_type
	return true


func bind_capability(key: StringName, capability: Object) -> bool:
	if _initialized or key.is_empty() or key == &"blueprints" or not is_instance_valid(capability) or _capabilities.has(key): return false
	_capabilities[key] = capability
	return true


func initialize(capabilities: Dictionary = {}, animation_adapter: Node = null) -> bool:
	if _initialized: return true
	last_error = ""
	if entity_profile == null: return _fail("Entity controller requires an entity profile")
	if animation_adapter != null and (not is_instance_valid(animation_adapter) or not animation_adapter is AnimationAdapter):
		return _fail("Unsupported entity animation adapter")
	var errors := entity_profile.validate()
	if not errors.is_empty(): return _fail("; ".join(errors))
	var feedback_error := validate_feedback()
	if not feedback_error.is_empty(): return _fail(feedback_error)
	var bound := _capabilities.duplicate()
	for key in capabilities:
		if not Types.identifier(key) or key == &"blueprints" or not capabilities[key] is Object or not is_instance_valid(capabilities[key]): return _fail("Invalid entity capability: " + str(key))
		if bound.has(key) and bound[key] != capabilities[key]: return _fail("Duplicate entity capability: " + String(key))
		bound[key] = capabilities[key]
	for key in capability_paths:
		if key.is_empty(): return _fail("Capability name is required")
		var node := get_node_or_null(capability_paths[key])
		if node == null or key == &"blueprints": return _fail("Missing capability node: " + String(key))
		if bound.has(key) and bound[key] != node: return _fail("Duplicate entity capability: " + String(key))
		bound[key] = node
	# Snapshot behavior only. Presentation contains shared meshes and animations
	# and is never copied or instantiated by the behavior controller.
	_profile = entity_profile.duplicate() as Profile
	_profile.fsm = entity_profile.fsm.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
	if entity_profile.object_blueprint != null: _profile.object_blueprint = entity_profile.object_blueprint.duplicate(true)
	if entity_profile.blackboard_schema != null: _profile.blackboard_schema = entity_profile.blackboard_schema.duplicate(true)
	_capabilities = bound
	if animation_adapter != null:
		var typed_adapter := animation_adapter as AnimationAdapter
		if typed_adapter.blend_config == null and entity_profile.visual_profile != null and entity_profile.visual_profile.animation_blend_config != null:
			typed_adapter.set_blend_config(entity_profile.visual_profile.animation_blend_config)
		_register_builtin_animation_actions(typed_adapter)
	fsm = Runner.new()
	fsm.name = "FSM"
	fsm.automatic_physics = false
	fsm.animation_adapter = animation_adapter
	fsm.playback_speed_scale = playback_speed_scale
	fsm.execution_failed.connect(_on_runner_failed)
	add_child(fsm)
	if _profile.blackboard_schema != null:
		var graphs := {}
		for graph in _profile.blueprint_graphs():
			graphs[graph.graph_id] = graph
		blueprint_host = Host.new()
		if not blueprint_host.configure(fsm, _profile.blackboard_schema, graphs, _registry):
			var message: String = blueprint_host.last_error
			blueprint_host = null
			remove_child(fsm)
			fsm.free()
			fsm = null
			return _fail(message)
	_initialized = true
	return true


func _register_builtin_animation_actions(adapter: AnimationAdapter) -> void:
	if adapter == null or _registry.has_action(&"play_animation"):
		return
	var inputs: Dictionary = Registry.play_animation_input_schema()
	var optional_defaults: Dictionary = Registry.play_animation_default_inputs()
	var handler := func(args: Dictionary, _identity: Dictionary) -> bool:
		if not is_instance_valid(adapter):
			return false
		var anim_name := StringName(str(args.get("animation_name", "")))
		var looping := bool(args.get("looping", false))
		var speed := float(args.get("speed", 1.0))
		var blend_override := {}
		var blend_seconds := float(args.get("blend_seconds", -1.0))
		if is_finite(blend_seconds) and blend_seconds >= 0.0:
			blend_override["blend_seconds"] = blend_seconds
		var blend_curve := int(args.get("blend_curve", -1))
		if blend_curve >= 0:
			blend_override["blend_curve"] = blend_curve
		return adapter.play_animation(anim_name, looping, speed, blend_override)
	_registry.register_action(&"play_animation", inputs, handler, optional_defaults)


func validate_feedback() -> String:
	return _validate_feedback_for_schema(entity_profile.blackboard_schema if entity_profile != null else null)


func _validate_feedback_for_schema(schema: Resource) -> String:
	if schema == null: return ""
	for key in _feedback_types:
		if not schema.fields.has(key): continue
		var field: Variant = schema.fields[key]
		if not field is Dictionary or field.get("type") != _feedback_types[key] or field.get("writable", true) != false:
			return "Entity feedback field must preserve its type and be read-only: " + String(key)
	return ""


func can_apply_hot_reload_now() -> bool:
	if not _initialized or fsm == null or not fsm.running:
		return false
	if not _operation.is_empty() or fsm.is_executing():
		return false
	if blueprint_host != null and blueprint_host.is_dispatching():
		return false
	return true


func queue_hot_reload(payload: Dictionary) -> Dictionary:
	if can_apply_hot_reload_now():
		var res := apply_hot_reload(payload)
		var cb: Variant = payload.get("on_complete")
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call(res)
		return res
	if not _initialized or fsm == null or not fsm.running:
		var err := {"ok": false, "error": "Entity controller is not running", "reentered": false, "reloaded_graphs": 0}
		var cb: Variant = payload.get("on_complete")
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call(err)
		return err
	_pending_hot_reload = payload.duplicate(false)
	return {"ok": true, "deferred": true, "error": "", "reentered": false, "reloaded_graphs": 0}


func apply_hot_reload(payload: Dictionary) -> Dictionary:
	if not can_apply_hot_reload_now():
		return {"ok": false, "error": "Entity controller is busy or not running", "reentered": false, "reloaded_graphs": 0}
	var new_fsm: Resource = payload.get("fsm") as Resource
	var new_schema: Resource = payload.get("blackboard_schema") as Resource
	var raw_graphs: Variant = payload.get("graphs", {})
	var partial_graphs: bool = bool(payload.get("partial_graphs", false))
	var has_object_bp_override: bool = payload.has("object_blueprint_id")
	var new_object_bp_id: StringName = StringName(payload.get("object_blueprint_id", &""))
	var new_blend_config: Resource = payload.get("blend_config") as Resource
	var reload_global_blend: bool = bool(payload.get("reload_global_blend", false))

	var effective_fsm: Resource = new_fsm if new_fsm != null else (_profile.fsm if _profile != null else null)
	var effective_schema: Resource = new_schema if new_schema != null else (_profile.blackboard_schema if _profile != null else null)
	var candidate_fields: Dictionary = effective_schema.fields if effective_schema != null else {}

	# 1. Validate schema and feedback contract
	if new_schema != null:
		var schema_errors: PackedStringArray = new_schema.validate()
		if not schema_errors.is_empty():
			return {"ok": false, "error": "; ".join(schema_errors), "reentered": false, "reloaded_graphs": 0}
		var fb_err := _validate_feedback_for_schema(new_schema)
		if not fb_err.is_empty():
			return {"ok": false, "error": fb_err, "reentered": false, "reloaded_graphs": 0}

	# 2. Validate FSM against schema & animation adapter
	if effective_fsm != null and (new_fsm != null or new_schema != null):
		var fsm_errors: PackedStringArray = fsm.validate_hot_reload(effective_fsm)
		if not candidate_fields.is_empty():
			fsm_errors.append_array(effective_fsm.validate_against_schema(candidate_fields))
		for state in effective_fsm.states:
			if state != null and state.blend_space != null:
				fsm_errors.append_array(state.blend_space.validate_parameters(candidate_fields))
		if not fsm_errors.is_empty():
			return {"ok": false, "error": "; ".join(fsm_errors), "reentered": false, "reloaded_graphs": 0}

	# 3. Collect and pre-compile candidate blueprint graphs atomically
	var candidate_graphs := {}
	if not partial_graphs:
		if not has_object_bp_override and _profile != null and _profile.object_blueprint != null and not _profile.object_blueprint.graph_id.is_empty():
			candidate_graphs[_profile.object_blueprint.graph_id] = _profile.object_blueprint
		if new_fsm != null:
			for state in new_fsm.states:
				if state == null or state.action == null: continue
				for interval in state.action.intervals:
					if interval != null and interval.behavior is BlueprintInterval and interval.behavior.graph != null:
						var g: Resource = interval.behavior.graph
						if not g.graph_id.is_empty():
							candidate_graphs[g.graph_id] = g
		elif _profile != null and _profile.fsm != null:
			for state in _profile.fsm.states:
				if state == null or state.action == null: continue
				for interval in state.action.intervals:
					if interval != null and interval.behavior is BlueprintInterval and interval.behavior.graph != null:
						var g: Resource = interval.behavior.graph
						if not g.graph_id.is_empty():
							candidate_graphs[g.graph_id] = g
	if raw_graphs is Dictionary:
		for gid_key in raw_graphs:
			var g: Resource = raw_graphs[gid_key] as Resource
			if g != null and not g.graph_id.is_empty():
				candidate_graphs[g.graph_id] = g
	elif raw_graphs is Array:
		for g_item in raw_graphs:
			var g: Resource = g_item as Resource
			if g != null and not g.graph_id.is_empty():
				candidate_graphs[g.graph_id] = g

	var need_bp_update: bool = new_schema != null or not candidate_graphs.is_empty() or has_object_bp_override
	var compiled_bp := {}
	var created_new_host := false
	var candidate_host: RefCounted = null
	if need_bp_update:
		if effective_schema == null:
			return {"ok": false, "error": "Blueprint bindings require the entity's shared blackboard schema", "reentered": false, "reloaded_graphs": 0}
		if blueprint_host != null:
			compiled_bp = blueprint_host.compile_candidate(candidate_graphs, new_schema, partial_graphs)
			if not bool(compiled_bp.get("ok", false)):
				return {"ok": false, "error": str(compiled_bp.get("error", "Blueprint compile failed")), "reentered": false, "reloaded_graphs": 0}
		else:
			candidate_host = Host.new()
			if not candidate_host.configure(fsm, effective_schema, candidate_graphs, _registry):
				return {"ok": false, "error": candidate_host.last_error, "reentered": false, "reloaded_graphs": 0}
			created_new_host = true

	# 4. Commit atomically: blend config -> blueprint/blackboard -> FSM
	if reload_global_blend:
		BlendResolver.reload_global_config()
	if new_blend_config != null and fsm.animation_adapter != null and fsm.animation_adapter.has_method("set_blend_config"):
		fsm.animation_adapter.set_blend_config(new_blend_config.duplicate_deep(Resource.DEEP_DUPLICATE_ALL))

	var reloaded_graphs := 0
	if need_bp_update:
		if created_new_host:
			blueprint_host = candidate_host
			var role_to_start := new_object_bp_id if has_object_bp_override else (&"" if _profile == null or _profile.object_blueprint == null else _profile.object_blueprint.graph_id)
			if not blueprint_host.start(role_to_start, context):
				var msg: String = blueprint_host.last_error
				blueprint_host.stop("hot_reload_failed")
				blueprint_host = null
				return {"ok": false, "error": msg, "reentered": false, "reloaded_graphs": 0}
			reloaded_graphs = blueprint_host.program_ids().size()
		else:
			var bp_res: Dictionary = blueprint_host.apply_compiled_reload(
				compiled_bp,
				new_schema,
				new_object_bp_id,
				not has_object_bp_override
			)
			if not bool(bp_res.get("ok", false)):
				return {"ok": false, "error": str(bp_res.get("error", "Blueprint hot reload failed")), "reentered": false, "reloaded_graphs": 0}
			reloaded_graphs = int(bp_res.get("reloaded_graphs", 0))
		if _profile != null:
			if new_schema != null:
				_profile.blackboard_schema = new_schema.duplicate(true)
			if has_object_bp_override:
				_profile.object_blueprint = candidate_graphs.get(new_object_bp_id, null).duplicate(true) if candidate_graphs.has(new_object_bp_id) else null
			elif _profile.object_blueprint != null and candidate_graphs.has(_profile.object_blueprint.graph_id):
				_profile.object_blueprint = candidate_graphs[_profile.object_blueprint.graph_id].duplicate(true)

	var reentered := false
	if new_fsm != null:
		_inside_runner = true
		var fsm_res: Dictionary = fsm.hot_reload_definition(new_fsm)
		_inside_runner = false
		if not bool(fsm_res.get("ok", false)):
			return {"ok": false, "error": str(fsm_res.get("error", "FSM hot reload failed")), "reentered": bool(fsm_res.get("reentered", false)), "reloaded_graphs": reloaded_graphs}
		reentered = bool(fsm_res.get("reentered", false))
		if _profile != null:
			_profile.fsm = new_fsm.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)

	if blueprint_host != null and context != null:
		blueprint_host.blackboard.publish(context.parameters)
	return {"ok": true, "error": "", "reentered": reentered, "reloaded_graphs": reloaded_graphs}


func start(feedback: Dictionary = {}) -> bool:
	if not _begin_operation(&"start"): return false
	var started := _start_session(feedback)
	var completed := _end_operation()
	return started and completed


func _start_session(feedback: Dictionary) -> bool:
	if not _initialized and not initialize(): return false
	_stop_now(&"restarted")
	if _stop_requested: return false
	if fsm.running: return _fail("Cannot restart an entity during FSM execution")
	last_error = ""
	context = Context.new()
	context.capabilities = _capabilities.duplicate()
	if not set_feedback(feedback): return false
	context_created.emit(context)
	if _stop_requested: return false
	var object_id: StringName = _profile.object_blueprint.graph_id if _profile.object_blueprint != null else &""
	if blueprint_host != null and not blueprint_host.start(object_id, context):
		var message: String = blueprint_host.last_error
		blueprint_host.stop("execution_error")
		return _fail(message)
	if _stop_requested: return false
	_inside_runner = true
	var started := fsm.start(_profile.fsm, context)
	_inside_runner = false
	if not started:
		if _stop_requested: return false
		if blueprint_host != null: blueprint_host.stop("execution_error")
		return _fail(fsm.last_error)
	if _stop_requested: return false
	if not _flush(): return false
	if is_inside_tree(): preload("res://addons/ability_editor/blueprint/debug/runtime_monitor.gd").attach(self)
	return true


func stop(reason: StringName = &"stopped") -> void:
	if not _operation.is_empty():
		_stop_requested = true
		_requested_reason = reason
		if context != null: context.cancel_requested = true
		# Runner.stop only requests cancellation while its own operation is busy.
		# Host exits run after the active blueprint entry has returned.
		if _inside_runner and fsm != null: fsm.stop(reason)
		return
	_operation = &"stop"
	_stop_now(reason)
	_operation = &""
	_stop_requested = false


func _stop_now(reason: StringName) -> void:
	_pending_hot_reload.clear()
	if fsm != null: fsm.stop(reason)
	if blueprint_host != null and (fsm == null or not fsm.running): blueprint_host.stop(String(reason))


func set_feedback(values: Dictionary) -> bool:
	if context == null: return _fail("Entity context has not started")
	for key in values:
		if not Types.identifier(key): return _fail("Invalid feedback field name: " + str(key))
		if _feedback_types.has(StringName(key)) and not Types.matches(values[key], _feedback_types[StringName(key)]):
			return _fail("Entity feedback type mismatch: " + String(key))
	for key in values: context.set_parameter(StringName(key), values[key])
	# A business callback may report feedback during a blueprint entry. Update
	# the board immediately so Host's value projection cannot overwrite it.
	if blueprint_host != null and not blueprint_host.blackboard.import_feedback(context.parameters):
		return _fail(blueprint_host.blackboard.last_error)
	return true


func step(delta: float, feedback: Dictionary = {}, events: Array[StringName] = [], pressed_inputs: Array[StringName] = [], released_inputs: Array[StringName] = []) -> bool:
	if fsm == null or not fsm.running: return false
	if not _pending_hot_reload.is_empty() and can_apply_hot_reload_now():
		var pending := _pending_hot_reload
		_pending_hot_reload = {}
		var reload_res := apply_hot_reload(pending)
		var cb: Variant = pending.get("on_complete")
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call(reload_res)
	if not _begin_operation(&"step"): return false
	var advanced := _step_session(delta, feedback, events, pressed_inputs, released_inputs)
	var completed := _end_operation()
	return advanced and completed


func _step_session(delta: float, feedback: Dictionary, events: Array[StringName], pressed_inputs: Array[StringName], released_inputs: Array[StringName]) -> bool:
	if not is_finite(delta) or delta < 0.0: return _fail_running("Invalid entity physics delta")
	if not set_feedback(feedback):
		stop(&"execution_error")
		return false
	for action in pressed_inputs:
		fsm.press_input(action)
	for action in released_inputs:
		fsm.release_input(action)
	if blueprint_host != null and not blueprint_host.update(delta): return _fail_running(blueprint_host.last_error)
	if _stop_requested: return false
	for event in events:
		if not fsm.send_event(event): return _fail_running(context.error_message)
	_inside_runner = true
	fsm.advance(delta)
	_inside_runner = false
	if _stop_requested: return false
	if not _flush(): return false
	return fsm.running


func frame(delta: float) -> bool:
	if fsm == null or not fsm.running: return false
	if not _begin_operation(&"frame"): return false
	var advanced := _frame_session(delta)
	var completed := _end_operation()
	return advanced and completed


func _frame_session(delta: float) -> bool:
	if not is_finite(delta) or delta < 0.0: return _fail_running("Invalid entity frame delta")
	if blueprint_host != null and not blueprint_host.update(delta, false): return _fail_running(blueprint_host.last_error)
	return not _stop_requested


func _begin_operation(operation: StringName) -> bool:
	if not _operation.is_empty() or (fsm != null and fsm.is_executing()):
		var message := "Recursive entity lifecycle operation: " + String(operation)
		if context != null: context.fail(message)
		stop(&"execution_error")
		return _fail(message)
	_operation = operation
	_stop_requested = false
	return true


func _end_operation() -> bool:
	var cancelled := _stop_requested
	if cancelled:
		_operation = &"stop"
		_stop_now(_requested_reason)
	_operation = &""
	_inside_runner = false
	_stop_requested = false
	return not cancelled


func send_event(name: StringName, payload: Dictionary = {}, execution_id: int = 0) -> bool:
	return fsm != null and fsm.send_event(name, payload, execution_id)


func press_input(action: StringName) -> bool:
	return fsm != null and fsm.press_input(action)


func release_input(action: StringName) -> bool:
	return fsm != null and fsm.release_input(action)


func send_custom_event(event_key: StringName, timing: StringName = &"begin") -> bool:
	if blueprint_host == null or not blueprint_host.has_method("enqueue_custom_event"):
		return false
	return bool(blueprint_host.enqueue_custom_event(event_key, timing))


func set_playback_speed_scale(scale: float) -> bool:
	if not is_finite(scale) or scale < 0.0:
		return _fail("Playback speed scale must be finite and nonnegative")
	playback_speed_scale = scale
	return true


func get_playback_speed_scale() -> float:
	return fsm.get_playback_speed_scale() if is_instance_valid(fsm) else playback_speed_scale


func set_action_playback_speed(speed: float) -> bool:
	if not is_finite(speed) or speed < 0.0:
		return _fail("Action playback speed must be finite and nonnegative")
	return fsm != null and fsm.set_action_playback_speed(speed)


func send_blueprint_event(name: StringName, payload: Dictionary = {}, target_execution: int = 0, expected_session: int = -1, target_activation: int = 0) -> bool:
	return blueprint_host != null and blueprint_host.send_event(name, payload, target_execution, expected_session, target_activation)


func _flush() -> bool:
	if blueprint_host == null: return true
	if not blueprint_host.blackboard.import_feedback(context.parameters): return _fail_running(blueprint_host.blackboard.last_error)
	blueprint_host.flush()
	if not blueprint_host.last_error.is_empty(): return _fail_running(blueprint_host.last_error)
	return true


func _fail_running(message: String) -> bool:
	if context != null: context.fail(message)
	stop(&"execution_error")
	return _fail(message)


func _fail(message: String) -> bool:
	if last_error != message:
		last_error = message
		Log.error("FSM", "EntityController", "CONTROLLER_FAILED", message, {
			"node": String(name),
			"profile_path": entity_profile.resource_path if entity_profile != null else "",
		})
		if not _reporting_error:
			_reporting_error = true
			execution_failed.emit(message)
			_reporting_error = false
	return false


func _on_runner_failed(message: String) -> void:
	_fail(message)


func _physics_process(delta: float) -> void:
	if automatic_physics: step(delta)


func _process(delta: float) -> void:
	if automatic_frame: frame(delta)


func _exit_tree() -> void:
	stop(&"host_released")


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE: stop(&"host_released")
