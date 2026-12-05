@tool
class_name PXActionBehavior
extends Resource
## Definitions are shared and immutable. Store per-activation data in the token.
## Report execution errors through context.fail(), never in resource fields.

func fire(_context: RefCounted, _info: Dictionary) -> void:
	pass


func begin(_context: RefCounted, _info: Dictionary) -> Variant:
	return null


func update(_context: RefCounted, _token: Variant, _info: Dictionary,
		_from_seconds: float, _to_seconds: float) -> void:
	pass


func end(_context: RefCounted, _token: Variant, _info: Dictionary) -> void:
	pass


func cancel(context: RefCounted, token: Variant, info: Dictionary) -> void:
	end(context, token, info)


func validate() -> PackedStringArray:
	return PackedStringArray()


func brief_description() -> String:
	return ""


## Optional editor display label for custom PXActionBehavior subclasses.
static func behavior_display_name() -> String:
	return ""


## Return false for frame-event-only behaviors that should not appear in interval pickers.
static func supports_interval() -> bool:
	return true


## Optional editor-only 3D shape descriptors rendered in Timeline's AnimationPreview.
## Pure visual presentation; never executes gameplay logic.
## Each entry supports: shape (Shape3D), anchor (&"actor" | &"bone"), bone_name (StringName),
## local_offset (Vector3), local_rotation_degrees (Vector3), color (Color),
## wire_opacity (float), fill_opacity (float).
func editor_preview_shapes() -> Array[Dictionary]:
	return []
