@tool
class_name PXSendEvent
extends "res://addons/ability_editor/resources/action_behavior.gd"

@export var event_name: StringName


func fire(context: RefCounted, info: Dictionary) -> void:
	context.send_event(event_name, {}, info.execution_id)


func begin(context: RefCounted, info: Dictionary) -> Variant:
	context.send_event(event_name, {}, info.execution_id)
	return {"event_name": event_name, "last_step": -1}


func update(context: RefCounted, token: Variant, _info: Dictionary,
		from_seconds: float, to_seconds: float) -> void:
	if to_seconds <= from_seconds or not (token is Dictionary):
		return
	var step_idx: int = int(context.step_index)
	if int(token.get("last_step", -1)) == step_idx:
		return
	token["last_step"] = step_idx
	var bp_host: Variant = context.capabilities.get(&"blueprints")
	if bp_host != null and bp_host.has_method("enqueue_custom_event"):
		bp_host.enqueue_custom_event(event_name, &"tick")


func end(context: RefCounted, _token: Variant, _info: Dictionary) -> void:
	var bp_host: Variant = context.capabilities.get(&"blueprints")
	if bp_host != null and bp_host.has_method("enqueue_custom_event"):
		bp_host.enqueue_custom_event(event_name, &"end")


func validate() -> PackedStringArray:
	if String(event_name).strip_edges().is_empty():
		return PackedStringArray(["Event name is required"])
	return PackedStringArray()


func brief_description() -> String:
	if String(event_name).strip_edges().is_empty():
		return "通过事件关键字触发蓝图「监听自定义事件」与 FSM「收到事件」（尚未填写事件关键字）。"
	return "通过事件关键字「%s」在帧事件触发帧或行为区间开始帧触发 FSM「收到事件」与蓝图「仅开始时运行」，区间持续期间每物理帧触发「每帧运行」，结束或打断时触发「仅结束时运行」。" % event_name
