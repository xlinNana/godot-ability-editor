@tool
extends "res://addons/ability_editor/resources/action_behavior.gd"
## A graph reference is definition data; the activation token belongs to the host.
const Graph = preload("res://addons/ability_editor/blueprint/graph_definition.gd")
@export var graph: Graph

func validate() -> PackedStringArray:
	if graph == null or graph.graph_id.is_empty(): return PackedStringArray(["Blueprint interval needs a graph"])
	return PackedStringArray()

func begin(context: RefCounted, info: Dictionary) -> Variant:
	var host: RefCounted = context.capabilities.get(&"blueprints")
	if host == null:
		context.fail("Blueprint interval requires an entity blueprint host")
		return null
	return host.begin_interval(graph.graph_id, info)

func end(context: RefCounted, token: Variant, info: Dictionary) -> void:
	var host: RefCounted = context.capabilities.get(&"blueprints")
	if host != null and token != null: host.end_interval(token, info.get("reason", &"interval_ended"))


func brief_description() -> String:
	if graph == null or graph.graph_id.is_empty():
		return "未绑定动作蓝图；区间持续期间执行绑定的动作蓝图逻辑，请在配置页绑定蓝图或双击进入编辑。"
	var label := graph.display_name if not graph.display_name.is_empty() else String(graph.graph_id)
	return "区间开始时启动动作蓝图「%s」并在区间内持续运行，结束或动作打断时自动终止清理。" % label
