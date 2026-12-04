@tool
class_name PXBlueprintGraph
extends Resource
## Source data only. Stable node IDs are independent of editor position/name.

@export var format_version: int = 1
@export var graph_id: StringName = StringName("blueprint_" + Resource.generate_scene_unique_id())
@export var display_name: String = "新蓝图"
@export var variables: Dictionary = {}
@export var events: Dictionary = {}
@export_storage var nodes: Array[Dictionary] = []
