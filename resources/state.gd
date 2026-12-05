@tool
class_name PXState
extends Resource

const ActionClip = preload("res://addons/ability_editor/resources/action_clip.gd")
const Condition = preload("res://addons/ability_editor/resources/condition.gd")
const BlendSpace = preload("res://addons/ability_editor/resources/blend_space_2d.gd")
enum Kind { STATE, ALIAS, CONDUIT, BLEND_2D }
enum AliasMode { SINGLE, ANYSTATE, NORMAL }
@export_storage var id: StringName
@export var display_name: String
@export_storage var kind: Kind = Kind.STATE
@export var action: ActionClip
@export var blend_space: BlendSpace
@export var alias_mode: AliasMode = AliasMode.SINGLE
@export var alias_states: Array[StringName] = []
@export var conduit_condition: Condition
@export var editor_position: Vector2
## Ordered list of reachable concrete target state IDs (earlier = higher priority).
@export_storage var transition_priority_order: Array[StringName] = []


func accepts_incoming() -> bool:
	return kind != Kind.ALIAS or alias_mode == AliasMode.SINGLE


func is_concrete() -> bool:
	return kind in [Kind.STATE, Kind.BLEND_2D]
