@tool
class_name PXCaptureAnimationVelocity
extends "res://addons/ability_editor/resources/action_behavior.gd"
## Captures pure animation Root Motion velocity in character-local 3D space
## during the interval and stores it on PXFsmContext for the immediate next action.

enum SampleMode { LAST_FRAME, AVERAGE }

@export var sample_mode: SampleMode = SampleMode.LAST_FRAME


static func behavior_display_name() -> String:
	return "捕获动画速度"


static func sample_mode_name(value: int) -> String:
	match value:
		SampleMode.LAST_FRAME: return "最后一帧瞬时速度"
		SampleMode.AVERAGE: return "区间平均速度"
	return "无效采样方式"


func brief_description() -> String:
	match sample_mode:
		SampleMode.LAST_FRAME:
			return "仅采集动画 Root Motion 位移（角色局部空间），取区间结束或被打断前最后一帧的瞬时速度，供紧接着的下一个动作应用。"
		SampleMode.AVERAGE:
			return "仅采集动画 Root Motion 位移（角色局部空间），按区间内累计位移 / 累计动作时长计算平均速度，供紧接着的下一个动作应用。"
	return "采样方式无效，请选择有效的捕获模式。"


func begin(context: RefCounted, _info: Dictionary) -> Variant:
	var motor: Variant = context.capabilities.get(&"motor")
	if not (motor is Object and is_instance_valid(motor)) or not motor.has_method("root_motion_to_local_displacement"):
		context.fail("Capture animation velocity requires a character motor")
		return null
	return {
		"has_sample": false,
		"last_velocity": Vector3.ZERO,
		"total_displacement": Vector3.ZERO,
		"total_seconds": 0.0,
		"committed": false,
	}


func update(context: RefCounted, token: Variant, _info: Dictionary,
		from_seconds: float, to_seconds: float) -> void:
	if not (token is Dictionary):
		return
	var action_seconds := to_seconds - from_seconds
	if action_seconds <= 0.0 or not is_finite(action_seconds):
		return
	var motor: Variant = context.capabilities.get(&"motor")
	if not (motor is Object and is_instance_valid(motor)):
		return
	var adapter: Variant = context.capabilities.get(&"animation")
	if not (adapter is Object and is_instance_valid(adapter)):
		return
	if adapter.has_method("has_root_motion") and not bool(adapter.has_root_motion()):
		return
	var motion_delta: Transform3D = adapter.root_motion_delta(from_seconds, to_seconds)
	if not adapter.last_error.is_empty():
		context.fail(adapter.last_error)
		return
	var local_disp: Vector3 = motor.root_motion_to_local_displacement(motion_delta)
	if not local_disp.is_finite():
		return
	var inst_vel := local_disp / action_seconds
	if not inst_vel.is_finite():
		return
	token["has_sample"] = true
	token["last_velocity"] = inst_vel
	token["total_displacement"] = (token.get("total_displacement", Vector3.ZERO) as Vector3) + local_disp
	token["total_seconds"] = float(token.get("total_seconds", 0.0)) + action_seconds


func end(context: RefCounted, token: Variant, _info: Dictionary) -> void:
	if not (token is Dictionary) or bool(token.get("committed", false)):
		return
	token["committed"] = true
	if not bool(token.get("has_sample", false)):
		return
	var captured := Vector3.ZERO
	if sample_mode == SampleMode.AVERAGE:
		var total_seconds := float(token.get("total_seconds", 0.0))
		if total_seconds <= 0.0:
			return
		captured = (token.get("total_displacement", Vector3.ZERO) as Vector3) / total_seconds
	else:
		captured = token.get("last_velocity", Vector3.ZERO) as Vector3
	if captured.is_finite():
		context.store_captured_animation_velocity(captured)


func validate() -> PackedStringArray:
	if sample_mode not in [SampleMode.LAST_FRAME, SampleMode.AVERAGE]:
		return PackedStringArray(["Invalid sample mode: %s" % sample_mode])
	return PackedStringArray()
