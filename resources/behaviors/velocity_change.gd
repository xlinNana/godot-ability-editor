@tool
class_name PXVelocityChange
extends "res://addons/ability_editor/resources/action_behavior.gd"
## Additive per-frame velocity modifier in character-local 3D space.
## Stacks directly on top of Root Motion, PXMovementPolicy, and other PXVelocityChange intervals.

@export var direction: Vector3 = Vector3(0.0, 0.0, -1.0)
@export var speed: float = 0.0


static func behavior_display_name() -> String:
	return "改变移速"


func brief_description() -> String:
	if not direction.is_finite() or not is_finite(speed):
		return "改变移速参数无效，请填写有限的方向向量和速度数值。"
	if direction.is_zero_approx():
		return "区间内每帧沿角色局部方向叠加移速（当前方向为零向量，运行时无位移）。"
	var normalized := direction.normalized()
	return "区间内每帧沿角色局部方向 (%.2f, %.2f, %.2f) 叠加 %.2f m/s 移速（实时跟随朝向并随动作倍速缩放，与 Root Motion 及运动策略直接向量叠加）。" % [
		normalized.x, normalized.y, normalized.z, speed
	]


func begin(context: RefCounted, _info: Dictionary) -> Variant:
	var motor: Node = context.capabilities.get(&"motor")
	if not is_instance_valid(motor) or not motor.has_method("integrate_additive_velocity"):
		context.fail("Velocity change requires a character motor")
		return null
	return true


func update(context: RefCounted, token: Variant, _info: Dictionary,
		from_seconds: float, to_seconds: float) -> void:
	if token == null:
		return
	var motor: Node = context.capabilities.get(&"motor")
	if not is_instance_valid(motor):
		return
	var action_seconds := to_seconds - from_seconds
	if action_seconds <= 0.0:
		return
	motor.integrate_additive_velocity(direction, speed, action_seconds)


func validate() -> PackedStringArray:
	var errors := PackedStringArray()
	if not direction.is_finite():
		errors.append("Velocity change direction must be finite")
	if not is_finite(speed):
		errors.append("Velocity change speed must be finite")
	return errors
