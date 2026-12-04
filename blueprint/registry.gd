@tool
class_name PXBlueprintRegistry
extends RefCounted
## Trusted code registers dedicated handlers. Graphs cannot choose object methods.

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
var _actions: Dictionary = {}

static func play_animation_input_schema() -> Dictionary:
	return {
		"animation_name": TYPE_STRING,
		"looping": TYPE_BOOL,
		"speed": TYPE_FLOAT,
		"blend_seconds": TYPE_FLOAT,
		"blend_curve": TYPE_INT,
	}

static func play_animation_default_inputs() -> Dictionary:
	return {
		"looping": false,
		"speed": 1.0,
		"blend_seconds": -1.0,
		"blend_curve": -1,
	}

static func builtin_action_specs() -> Dictionary:
	return {
		&"notify": {
			"inputs": {"message": TYPE_STRING},
			"defaults": {},
		},
		&"play_animation": {
			"inputs": play_animation_input_schema(),
			"defaults": play_animation_default_inputs(),
		},
	}

static func register_builtin_editor_actions(registry: PXBlueprintRegistry) -> void:
	if registry == null: return
	var noop := func(_args: Dictionary, _identity: Dictionary) -> bool: return true
	var specs := builtin_action_specs()
	for action_id in specs:
		if registry.has_action(action_id): continue
		var spec: Dictionary = specs[action_id]
		registry.register_action(action_id, spec.inputs, noop, spec.defaults)

func has_action(id: StringName) -> bool:
	return _actions.has(id)

func register_action(id: StringName, inputs: Dictionary, handler: Callable, optional_defaults: Dictionary = {}) -> bool:
	if id.is_empty() or _actions.has(id) or not handler.is_valid(): return false
	for key in inputs:
		if not Types.identifier(key) or not inputs[key] is int or inputs[key] not in Types.SUPPORTED: return false
	for key in optional_defaults:
		if not inputs.has(key) or not Types.matches(optional_defaults[key], inputs[key]): return false
	_actions[id] = {
		"inputs": inputs.duplicate(true),
		"handler": handler,
		"defaults": optional_defaults.duplicate(true),
	}
	return true

func snapshot() -> Dictionary:
	return _actions.duplicate(true)
