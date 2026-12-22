@tool
extends RefCounted
## The godot-ai registry creates one lazy handler per tool. Resolve the current
## workspace on each call so that neither plugin owns the other's lifetime.

const Document = preload("res://addons/ability_editor/editor/timeline_document.gd")
const REGISTRY := "res://addons/godot_ai/custom_tools/mcp_tool_registry.gd"
const SPEC := "res://addons/godot_ai/custom_tools/mcp_custom_tool_spec.gd"
const SOURCE := "res://addons/ability_editor/plugin.cfg"
const HANDLER := "res://addons/ability_editor/editor/timeline_mcp_handler.gd"
const TOOLS := {
	"timeline_get_document": "Read the current FSM timeline draft or disk snapshot, including disk_hash, draft_revision, tracks, intervals, events and behavior properties. Supply fsm_path or prefab_path.",
	"timeline_apply_edits": "Apply an ordered array of timeline edits atomically. Use disk_hash and draft_revision from timeline_get_document. Open FSMs use the shared undo history. Closed FSMs save by default. Each operation needs a state_id unless supplied at the top level.",
	"timeline_validate": "Validate an FSM or one state's timeline with AbilityEditor rules, including interval overlaps.",
	"timeline_save": "Safely save only the open FSM file after checking disk_hash and optional draft_revision. Never resolve conflicts by overwriting.",
}
const OPERATIONS := ["add_track", "update_track", "remove_track", "reorder_track",
	"add_interval", "update_interval", "remove_interval", "add_event", "update_event", "remove_event", "update_clip"]


static func _registry() -> Variant:
	if not ResourceLoader.exists(REGISTRY) or not ResourceLoader.exists(SPEC): return null
	var script: Variant = load(REGISTRY)
	if script == null or not script.has_method("get_instance"): return null
	return script.call("get_instance")


static func sync_registration() -> void:
	var registry: Variant = _registry()
	if registry == null or not registry.call("is_ready"): return
	for tool in TOOLS:
		if registry.call("get_spec", tool) != null: continue
		var spec_script: Variant = load(SPEC)
		if spec_script == null: return
		var spec: Variant = spec_script.new()
		spec.name = tool
		spec.description = TOOLS[tool]
		spec.method = StringName(tool)
		spec.script_path = HANDLER
		spec.source_path = SOURCE
		spec.source = "AbilityEditor"
		spec.promoted = true
		spec.requires_writable = tool in ["timeline_apply_edits", "timeline_save"]
		spec.params_schema = _schema(tool)
		registry.call("register", spec)


static func unregister() -> void:
	var registry: Variant = _registry()
	if registry != null: registry.call("unregister_source", SOURCE)


static func _schema(tool: String) -> Dictionary:
	var fields := {
		"fsm_path": {"type": "string", "description": "External res:// FSM .tres or .res"},
		"prefab_path": {"type": "string", "description": "res:// prefab .tscn or .scn referencing an external FSM"},
		"node_path": {"type": "string", "description": "Entity node inside the prefab (required if ambiguous)"},
	}
	var required := []
	if tool != "timeline_save": fields.state_id = {"type": "string"}
	if tool in ["timeline_apply_edits", "timeline_save"]:
		required.append("expected_hash")
		fields.expected_hash = {"type": "string", "description": "disk_hash from timeline_get_document"}
		fields.expected_revision = {"type": "integer", "description": "draft_revision of the open workspace draft"}
	if tool == "timeline_apply_edits":
		required.append("operations")
		fields.auto_save = {"type": "boolean", "description": "Defaults to false when open, true on disk. False on disk previews the result."}
		fields.operations = {"type": "array", "minItems": 1, "items": {
			"type": "object", "required": ["op"],
			"description": "Use index for tracks, from_index/to_index to reorder, id for items. Set fields directly or under changes. Example: {op:'add_event',id:'hit',track:0,frame:5,behavior:{type:'send_event',properties:{event_name:'hit'}}}.",
			"properties": {
				"op": {"type": "string", "enum": OPERATIONS}, "state_id": {"type": "string"},
				"index": {"type": "integer"}, "track": {"type": "integer"}, "id": {"type": "string"},
				"from_index": {"type": "integer"}, "to_index": {"type": "integer"},
				"changes": {"type": "object"}, "behavior": {"description": "type alias, class_name or script_path and properties"},
			},
		}}
	return {"type": "object", "properties": fields, "required": required, "additionalProperties": false,
		"anyOf": [{"required": ["fsm_path"]}, {"required": ["prefab_path"]}]}


func quiesce_for_script_swap() -> Dictionary:
	return {"ok": true}


func timeline_get_document(params: Dictionary, _ctx: Variant = null) -> Dictionary:
	return _invoke("get", params)


func timeline_apply_edits(params: Dictionary, _ctx: Variant = null) -> Dictionary:
	return _invoke("apply", params)


func timeline_validate(params: Dictionary, _ctx: Variant = null) -> Dictionary:
	return _invoke("validate", params)


func timeline_save(params: Dictionary, _ctx: Variant = null) -> Dictionary:
	return _invoke("save", params)


func _invoke(operation: String, params: Dictionary) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	var plugin := tree.get_first_node_in_group("ability_editor_plugin") if tree != null else null
	var result := Document.new().execute(operation, params, plugin.workspace if plugin != null else null)
	if result.has("code"):
		return {"status": "error", "error": {"code": result.code, "message": result.message, "data": result}}
	return {"data": result}
