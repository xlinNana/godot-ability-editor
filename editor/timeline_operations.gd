@tool
extends RefCounted
## Apply a batch to a private draft. The caller validates and commits it once.

const Definition = preload("res://addons/ability_editor/resources/fsm_definition.gd")
const Clip = preload("res://addons/ability_editor/resources/action_clip.gd")
const Track = preload("res://addons/ability_editor/resources/action_track.gd")
const Interval = preload("res://addons/ability_editor/resources/action_interval.gd")
const FrameEvent = preload("res://addons/ability_editor/resources/frame_event.gd")
const ActionTiming = preload("res://addons/ability_editor/editor/action_timing.gd")
const Values = preload("res://addons/ability_editor/editor/timeline_values.gd")

const CLIP_FIELDS := ["id", "display_name", "frames_per_second", "total_frames", "speed",
	"looping", "animation_name", "blueprint_id", "root_motion_track"]
const TRACK_FIELDS := ["display_name", "kind", "enabled"]
const INTERVAL_FIELDS := ["id", "display_name", "track", "start_frame", "end_frame"]
const EVENT_FIELDS := ["id", "track", "frame"]


static func snapshot(definition: Definition, state_id: String, paths: Dictionary = {}) -> Array:
	var result := []
	for state in definition.states:
		if state == null or (not state_id.is_empty() and state.id != state_id): continue
		var entry := {
			"state_id": String(state.id), "display_name": state.display_name, "kind": state.kind,
			"clip": null, "tracks": [], "intervals": [], "events": [],
		}
		result.append(entry)
		var clip := state.action
		if clip == null: continue
		entry.clip = Values.fields(clip, CLIP_FIELDS)
		for track in clip.materialized_tracks():
			var row := Values.fields(track, TRACK_FIELDS)
			row.index = entry.tracks.size()
			entry.tracks.append(row)
		entry.intervals = _items(clip.intervals, INTERVAL_FIELDS, paths)
		entry.events = _items(clip.events, EVENT_FIELDS, paths)
	return result


static func _items(items: Array, fields: Array, paths: Dictionary) -> Array:
	var result := []
	for item in items:
		if item == null:
			result.append(null)
			continue
		var data := Values.fields(item, fields)
		data.index = result.size()
		data.behavior = Values.describe(item.behavior, paths)
		result.append(data)
	return result


static func apply(definition: Definition, operations: Array, state_id: String) -> PackedStringArray:
	if operations.is_empty(): return PackedStringArray(["operations 不能为空"])
	for index in range(operations.size()):
		var operation: Variant = operations[index]
		if not operation is Dictionary:
			return PackedStringArray(["operations[%d] 必须是对象" % index])
		var error := _apply_one(definition, operation.duplicate(), state_id)
		if not error.is_empty():
			return PackedStringArray(["operations[%d] %s: %s" % [index, operation.get("op", ""), error]])
	return PackedStringArray()


static func _apply_one(definition: Definition, fields: Dictionary, state_id: String) -> String:
	var op: Variant = fields.get("op")
	var target: Variant = fields.get("state_id", state_id)
	if not op is String: return "缺少 op"
	if not target is String or target.is_empty(): return "需要 state_id"
	if not state_id.is_empty() and target != state_id: return "state_id 与请求不一致"
	var state := definition.find_state(target)
	if state == null or not state.is_concrete(): return "状态不存在或不能持有动作：%s" % target
	fields.erase("op")
	fields.erase("state_id")
	var changes: Variant = fields.get("changes", {})
	if not changes is Dictionary: return "changes 必须是对象"
	fields.erase("changes")
	for key in changes:
		if fields.has(key): return "重复字段：%s" % key
		fields[key] = changes[key]
	var clip := state.action
	if clip == null:
		if op != "update_clip" and not op.begins_with("add_"): return "该状态尚无动作"
		clip = Clip.new()
		clip.id = StringName("action_" + Resource.generate_scene_unique_id())
		clip.display_name = state.display_name
		clip.frames_per_second = Clip.default_frames_per_second()
		clip.total_frames = maxi(1, roundi(clip.frames_per_second))
		state.action = clip
	match op:
		"update_clip":
			return _update_clip(clip, fields)
		"add_track", "update_track", "remove_track", "reorder_track":
			return _edit_track(clip, op, fields)
		"add_interval", "update_interval", "remove_interval", "add_event", "update_event", "remove_event":
			return _edit_item(clip, op, fields)
	return "未知时间轴操作"


static func _update_clip(clip: Clip, fields: Dictionary) -> String:
	if fields.is_empty(): return "缺少动作字段"
	var frames: Variant = fields.get("total_frames", clip.total_frames)
	if not Values.is_integer(frames) or frames <= 0: return "total_frames 必须是正整数"
	if frames != clip.total_frames:
		# Match the inspector: keep existing events and intervals at their normalized times.
		for edit in ActionTiming.scale_total_frames_edits(clip, int(frames)):
			for key in edit.changes: edit.object.set(key, edit.changes[key])
	return Values.patch(clip, fields, CLIP_FIELDS)


static func _edit_track(clip: Clip, op: String, fields: Dictionary) -> String:
	var tracks := clip.materialized_tracks()
	var from_index: Variant = fields.get("index", tracks.size() if op == "add_track" else null)
	fields.erase("index")
	if op == "reorder_track" and fields.has("from_index"):
		if from_index != null: return "index 与 from_index 不能同时传入"
		from_index = fields.from_index
		fields.erase("from_index")
	if not Values.is_integer(from_index) or from_index < 0 or from_index > tracks.size() \
			or (from_index == tracks.size() and op != "add_track"):
		return "轨道索引越界：%s" % str(from_index)
	var index := int(from_index)
	var to_index := index
	match op:
		"add_track", "update_track":
			if op == "add_track": tracks.insert(index, Track.new())
			elif fields.is_empty(): return "缺少轨道字段"
			var error := Values.patch(tracks[index], fields, TRACK_FIELDS)
			if not error.is_empty(): return error
		"remove_track":
			if not fields.is_empty(): return "删除轨道仅需 index"
			tracks.remove_at(index)
		"reorder_track":
			if fields.size() != 1 or not Values.is_integer(fields.get("to_index")) \
					or fields.to_index < 0 or fields.to_index >= tracks.size():
				return "需要有效的目标索引 to_index"
			to_index = int(fields.to_index)
			var track := tracks[index]
			tracks.remove_at(index)
			tracks.insert(to_index, track)
	clip.tracks = tracks
	for items in [clip.events, clip.intervals]:
		for i in range(items.size() - 1, -1, -1):
			var item: Resource = items[i]
			if item == null: continue
			var row: int = item.track
			match op:
				"add_track":
					if row >= index: item.track += 1
				"remove_track":
					if row == index: items.remove_at(i)
					elif row > index: item.track -= 1
				"reorder_track":
					if row == index: item.track = to_index
					elif index < row and row <= to_index: item.track -= 1
					elif to_index <= row and row < index: item.track += 1
	return ""


static func _edit_item(clip: Clip, op: String, fields: Dictionary) -> String:
	var interval := op.ends_with("_interval")
	var items: Array = clip.intervals if interval else clip.events
	var adding := op.begins_with("add_")
	var item: Resource
	if fields.has("id") and (not fields.id is String or fields.id.strip_edges().is_empty()):
		return "id 必须是非空字符串"
	if adding:
		if fields.has("index"): return "新增区间或事件不能指定 index"
		item = Interval.new() if interval else FrameEvent.new()
		item.id = StringName(("interval_" if interval else "event_") + Resource.generate_scene_unique_id())
	else:
		if fields.has("id") == fields.has("index"): return "请用 id 或 index 唯一指定区间或事件"
		var index := -1
		if fields.has("id"):
			for i in range(items.size()):
				if items[i] != null and items[i].id == fields.id:
					if index != -1: return "重复的 id：%s" % fields.id
					index = i
			fields.erase("id")
		elif Values.is_integer(fields.index):
			index = int(fields.index)
			fields.erase("index")
		if index < 0 or index >= items.size(): return "找不到指定的区间或事件"
		if op.begins_with("remove_"):
			if not fields.is_empty(): return "删除区间或事件仅需 id 或 index"
			items.remove_at(index)
			return ""
		item = items[index]
		if item == null or fields.is_empty(): return "目标或变更字段为空"
	# Validate before materialization: legacy track_count() infers rows from item.track.
	var row: Variant = fields.get("track", item.track)
	if not Values.is_integer(row) or row < 0 or row >= clip.track_count():
		return "无效的轨道索引：%s" % str(row)
	if not interval and fields.has("event_name"):
		if fields.has("behavior"): return "event_name 与 behavior 不能同时传入"
		fields.behavior = {"properties": {"event_name": fields.event_name}}
		fields.erase("event_name")
	if fields.has("behavior") or adding:
		var track := clip.materialized_tracks()[int(row)]
		var behavior_error := Values.set_behavior(item, fields.get("behavior", {}), track.kind)
		if not behavior_error.is_empty(): return behavior_error
		fields.erase("behavior")
	var error := Values.patch(item, fields, INTERVAL_FIELDS if interval else EVENT_FIELDS)
	if not error.is_empty(): return error
	if adding: items.append(item)
	return ""
