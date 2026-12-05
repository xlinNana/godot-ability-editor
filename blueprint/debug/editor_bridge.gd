@tool
extends EditorDebuggerPlugin

const LiveCodec = preload("res://addons/ability_editor/blueprint/debug/live_reload_codec.gd")

signal snapshots_changed(actors: Array)
signal selected_actor_changed(actor_key: String)
signal live_reload_acknowledged(result: Dictionary)
signal session_state_changed(active: bool)

var _packets: Dictionary = {}
var _actors: Array = []
var _active_sessions: Dictionary = {}
var _staged_files: Array[String] = []
var selected_actor_key: String = ""


func _has_capture(prefix: String) -> bool:
	return prefix == "projectx_blackboard" or prefix == "projectx_live"


func _capture(message: String, data: Array, session_id: int) -> bool:
	if message == "projectx_live:reload_ack":
		if data.size() == 1 and data[0] is Dictionary:
			var result: Dictionary = (data[0] as Dictionary).duplicate(true)
			result["session_id"] = session_id
			live_reload_acknowledged.emit(result)
		return true
	if message != "projectx_blackboard:snapshot": return false
	if data.size() != 1 or not data[0] is Dictionary: return true
	var packet: Dictionary = data[0]
	if packet.get("version") != 1 or not packet.get("actors") is Array or packet.actors.size() > 64: return true
	if _packets.has(session_id) and packet.get("sequence", 0) <= _packets[session_id].get("sequence", 0): return true
	_packets[session_id] = packet.duplicate(true)
	_active_sessions[session_id] = true
	_emit()
	return true


func _setup_session(session_id: int) -> void:
	var session := get_session(session_id)
	session.started.connect(_on_session_started.bind(session_id))
	session.stopped.connect(_on_session_stopped.bind(session_id))


func has_active_session() -> bool:
	for sid in _active_sessions.keys():
		var session := get_session(int(sid))
		if session != null and session.is_active():
			return true
		_active_sessions.erase(sid)
	return false


func send_live_reload(packet: Dictionary) -> bool:
	var sent := false
	for sid in _active_sessions.keys():
		var session := get_session(int(sid))
		if session == null or not session.is_active():
			_active_sessions.erase(sid)
			continue
		session.send_message("projectx_live:reload", [packet])
		sent = true
	var fsm_stage := String(packet.get("fsm_stage_path", ""))
	if not fsm_stage.is_empty():
		_track_staged_file(fsm_stage)
	var blend_stage := String(packet.get("blend_stage_path", ""))
	if not blend_stage.is_empty():
		_track_staged_file(blend_stage)
	return sent


func _track_staged_file(path: String) -> void:
	_staged_files.append(path)
	while _staged_files.size() > 16:
		var old_path: String = _staged_files.pop_front()
		LiveCodec.delete_staged_file(old_path)


func cleanup_staged_files() -> void:
	for path in _staged_files:
		LiveCodec.delete_staged_file(path)
	_staged_files.clear()
	LiveCodec.cleanup_staging_dir()


func _on_session_started(session_id: int) -> void:
	_active_sessions[session_id] = true
	_clear(session_id)
	session_state_changed.emit(true)


func _on_session_stopped(session_id: int) -> void:
	_active_sessions.erase(session_id)
	_clear(session_id)
	if not has_active_session():
		cleanup_staged_files()
		session_state_changed.emit(false)


func get_actors() -> Array:
	return _actors.duplicate(true) if _actors is Array else []


func get_actor(key: String) -> Dictionary:
	if not _actors is Array: return {}
	for actor in _actors:
		if actor is Dictionary and String(actor.get("key", "")) == key:
			return actor.duplicate(true)
	return {}


func select_actor(key: String) -> void:
	var current: String = selected_actor_key if selected_actor_key is String else ""
	if current == key: return
	selected_actor_key = key
	selected_actor_changed.emit(selected_actor_key)


func _clear(session_id: int) -> void:
	if _packets is Dictionary:
		_packets.erase(session_id)
	_emit()


func _emit() -> void:
	if not _packets is Dictionary:
		_packets = {}
	var actors: Array = []
	var keys := {}
	for session in _packets:
		var packet: Dictionary = _packets[session]
		for source in packet.actors:
			if not source is Dictionary or not source.get("values") is Dictionary: continue
			var actor: Dictionary = source.duplicate(true)
			var key := "%s:%s" % [session, actor.get("id", "")]
			actor["key"] = key
			actor["session_id"] = session
			actor["paused"] = packet.get("paused", false)
			if not actor.has("time_msec"):
				actor["time_msec"] = int(packet.get("time_msec", 0))
			actors.append(actor)
			keys[key] = true
	_actors = actors
	var prev_selected: String = selected_actor_key if selected_actor_key is String else ""
	var next_selected: String = prev_selected
	if not next_selected.is_empty() and not keys.has(next_selected):
		next_selected = ""
	if next_selected.is_empty() and actors.size() == 1:
		next_selected = String(actors[0].get("key", ""))
	selected_actor_key = next_selected
	snapshots_changed.emit(actors)
	if next_selected != prev_selected:
		selected_actor_changed.emit(next_selected)
