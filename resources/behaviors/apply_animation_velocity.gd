@tool
class_name PXApplyAnimationVelocity
extends "res://addons/ability_editor/resources/action_behavior.gd"
## Applies the character-local animation velocity captured by the immediately preceding action:
## - Horizontal (XZ) is held at constant speed in character-local space during the interval
##   (following current facing and scaling with action playback speed), clearing on end/cancel.
## - Vertical (Y) is injected once per action execution into PXCharacterMotor's gravity velocity
##   so gravity continues accelerating naturally across loop iterations.

@export var apply_horizontal: bool = true
@export var apply_vertical: bool = true


static func behavior_display_name() -> String:
	return "应用动画速度"


func brief_description() -> String:
	if apply_horizontal and apply_vertical:
		return "继承上一个动作捕获的动画速度（角色局部空间）：水平方向在区间内恒速维持并跟随朝向，垂直方向首次进入时注入物理重力初速。"
	if apply_horizontal:
		return "继承上一个动作捕获的水平动画速度（角色局部空间），在区间内恒速维持并跟随朝向，离开区间或打断时清零。"
	if apply_vertical:
		return "继承上一个动作捕获的垂直动画速度，首次进入区间时一次性注入物理重力初速，随后由重力自然接管。"
	return "水平与垂直开关均已关闭，运行时不应用任何继承速度。"


func begin(context: RefCounted, info: Dictionary) -> Variant:
	var motor: Variant = context.capabilities.get(&"motor")
	if not (motor is Object and is_instance_valid(motor)) or not motor.has_method("integrate_additive_velocity") or not motor.has_method("set_gravity_velocity"):
		context.fail("Apply animation velocity requires a character motor")
		return null
	var exec_id: int = int(info.get("execution_id", 0))
	if not context.has_inherited_animation_velocity(exec_id):
		return {"active": false, "horizontal_local": Vector3.ZERO}
	var inherited: Vector3 = context.get_inherited_animation_velocity(exec_id)
	if apply_vertical:
		var v_res: Dictionary = context.consume_inherited_vertical_velocity(exec_id)
		if bool(v_res.get("applied", false)):
			motor.set_gravity_velocity(float(v_res.get("value", 0.0)))
	var horiz := Vector3(inherited.x, 0.0, inherited.z) if apply_horizontal else Vector3.ZERO
	return {"active": true, "horizontal_local": horiz}


func update(context: RefCounted, token: Variant, _info: Dictionary,
		from_seconds: float, to_seconds: float) -> void:
	if not (token is Dictionary) or not bool(token.get("active", false)):
		return
	var horiz: Vector3 = token.get("horizontal_local", Vector3.ZERO) as Vector3
	if horiz.is_zero_approx():
		return
	var action_seconds := to_seconds - from_seconds
	if action_seconds <= 0.0 or not is_finite(action_seconds):
		return
	var motor: Variant = context.capabilities.get(&"motor")
	if not (motor is Object and is_instance_valid(motor)):
		return
	motor.integrate_additive_velocity(horiz, horiz.length(), action_seconds)


func end(_context: RefCounted, token: Variant, _info: Dictionary) -> void:
	if token is Dictionary:
		token["active"] = false


func validate() -> PackedStringArray:
	return PackedStringArray()
