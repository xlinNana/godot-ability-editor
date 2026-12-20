@tool
extends Control
## Selection is local; visual edits request undoable changes from the host.

signal scrubbed(frame: float)
signal item_selected(item: Resource)
signal track_selected(index: int)
signal empty_clicked
signal delete_requested
signal edit_requested(item: Resource, changes: Dictionary)
signal rename_requested(item: Resource, display_name: String)
signal blueprint_open_requested(item: Resource)
signal track_reorder_requested(from_row: int, to_row: int)
signal track_toggle_requested(row: int, enabled: bool)
signal copy_requested
signal paste_requested(row: int, frame: int)
signal interval_create_requested(row: int, frame: int)
signal track_create_requested(kind: int)
signal zoom_changed(value: float)
signal animation_bar_selected_changed(selected: bool)
signal animation_bar_open_requested

const BlueprintBehavior = preload("res://addons/ability_editor/blueprint/interval_behavior.gd")
const IntervalBehaviorEditor = preload("res://addons/ability_editor/editor/interval_behavior_editor.gd")
const Track = preload("res://addons/ability_editor/resources/action_track.gd")
const TagBridge = preload("res://addons/ability_editor/editor/tag_bridge.gd")
const SystemState = preload("res://addons/ability_editor/resources/behaviors/system_state.gd")
const Movement = preload("res://addons/ability_editor/resources/behaviors/movement_policy.gd")
const Palette = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/ability_editor/editor/icon_library.gd")

const EDGE_HIT_MARGIN: float = 9.0
const TRACK_DRAG_THRESHOLD: float = 5.0
const HEADER_WIDTH: float = 164.0
const CONTENT_LEFT: float = HEADER_WIDTH + 10.0
const CONTENT_RIGHT: float = 16.0
const RULER_HEIGHT: float = 32.0
const ROW_HEIGHT: float = 34.0
const MASTER_ANIM_ROW_Y: float = RULER_HEIGHT
const TRACKS_TOP: float = RULER_HEIGHT + ROW_HEIGHT
const BAR_HEIGHT: float = 22.0
const BAR_Y_OFFSET: float = (ROW_HEIGHT - BAR_HEIGHT) * 0.5
const BAR_RADIUS: int = 6
const BASE_OUT_OF_RANGE_RATIO: float = 0.16
const ZOOM_MIN: float = 0.5
const ZOOM_MAX: float = 4.0
const HOVER_HINT_OFFSET := Vector2(14.0, 18.0)
const HOVER_HINT_MAX_WIDTH: float = 340.0

const TEXT := Palette.TEXT
const MUTED := Palette.MUTED
const BLUE := Palette.ACCENT
const STATE_COLOR := Palette.TRACK_STATE
const BEHAVIOR_COLOR := Palette.TRACK_BEHAVIOR
const TAG_COLOR := Palette.TRACK_TAG
const BLUEPRINT_COLOR := Palette.TRACK_BLUEPRINT
const CONFLICT := Palette.CONFLICT

enum MenuAction { EDIT_EVENT, DELETE, CREATE_INTERVAL, CREATE_TRACK, TOGGLE_TRACK, SELECT_ANIM_BAR }

var clip: Resource
var playhead: float = 0.0
var zoom: float = 1.0
var selected_item: Resource
var selected_track: int = -1
var animation_bar_selected: bool = false
var _hover_master_anim: bool = false
var _hit_regions: Array[Dictionary] = []
var _drag_item: Resource
var _drag_kind: String
var _drag_origin: int
var _press_position: Vector2
var _drag_started: bool = false
var _drag_track: int = -1
var _drop_track: int = -1
var _hover_item: Resource
var _prev_hover_item: Resource
var _hover_fade: float = 0.0
var _hover_kind: String = ""
var _scrubbing: bool = false
var _ghost: Dictionary = {}
var _menu: PopupMenu
var _menu_actions: Array[Dictionary] = []
var _name_editor: LineEdit
var _rename_item: Resource
var _rename_initial_text: String = ""
var _rename_is_track: bool = false
var _hover_track: int = -1
var _hover_toggle_track: int = -1
var _styles: Dictionary = {}
var _hover_hint: PanelContainer
var _hover_hint_style: StyleBoxFlat
var _hover_title: Label
var _hover_description: Label
var _hover_meta: Label
var _hover_hint_key: String = ""


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and clip != null and zoom > 1.005:
		call_deferred("_update_minimum_size")


func _ready() -> void:
	ensure_interaction()


func ensure_interaction() -> void:
	focus_mode = Control.FOCUS_ALL
	tooltip_text = "双击名称重命名 · 拖动轨道标题排序 · 右键新建或删除 · Ctrl+滚轮缩放 · Ctrl+C / Ctrl+V 复制粘贴"
	if not mouse_exited.is_connected(_on_mouse_exited): mouse_exited.connect(_on_mouse_exited)
	if not visibility_changed.is_connected(_on_visibility_changed): visibility_changed.connect(_on_visibility_changed)
	if not resized.is_connected(queue_redraw): resized.connect(queue_redraw)
	if _menu == null:
		_menu = PopupMenu.new()
		_menu.id_pressed.connect(_on_menu_action)
		add_child(_menu)
	if _name_editor == null:
		_name_editor = LineEdit.new()
		_name_editor.text_submitted.connect(_on_name_submitted)
		_name_editor.focus_exited.connect(_on_name_focus_exited)
		_name_editor.gui_input.connect(_on_name_gui_input)
		_name_editor.hide()
		add_child(_name_editor)
	_ensure_hover_hint()


func _ensure_hover_hint() -> void:
	if is_instance_valid(_hover_hint): return
	_hover_hint = PanelContainer.new()
	_hover_hint.name = "IntervalHoverHint"
	_hover_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_hint.top_level = true
	_hover_hint.z_as_relative = false
	_hover_hint.z_index = 100
	_hover_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_hint_style = Palette.elevated_popup_surface(Color(Palette.SURFACE_ELEVATED.r, Palette.SURFACE_ELEVATED.g, Palette.SURFACE_ELEVATED.b, 0.98), Palette.BORDER_STRONG, Palette.RADIUS_MD, Vector2(12, 10))
	_hover_hint.add_theme_stylebox_override("panel", _hover_hint_style)
	var content := VBoxContainer.new()
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_theme_constant_override("separation", 4)
	_hover_hint.add_child(content)
	_hover_title = Label.new()
	_hover_title.name = "HoverTitle"
	_hover_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_title.add_theme_font_size_override("font_size", Palette.FONT_HEADING)
	_hover_title.add_theme_color_override("font_color", TEXT)
	content.add_child(_hover_title)
	_hover_description = Label.new()
	_hover_description.name = "HoverDescription"
	_hover_description.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_description.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_description.add_theme_font_size_override("font_size", 12)
	_hover_description.add_theme_color_override("font_color", Palette.TEXT_SECONDARY)
	content.add_child(_hover_description)
	_hover_meta = Label.new()
	_hover_meta.name = "HoverMeta"
	_hover_meta.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hover_meta.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hover_meta.add_theme_font_size_override("font_size", 11)
	_hover_meta.add_theme_color_override("font_color", MUTED)
	content.add_child(_hover_meta)
	_hover_hint.hide()
	add_child(_hover_hint)


func _hide_hover_hint() -> void:
	if is_instance_valid(_hover_hint):
		_hover_hint.hide()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_hide_hover_hint()


func set_zoom(value: float, notify: bool = false) -> void:
	var clamped := clampf(value, ZOOM_MIN, ZOOM_MAX)
	if is_equal_approx(zoom, clamped):
		return
	zoom = clamped
	_update_minimum_size()
	queue_redraw()
	if notify:
		zoom_changed.emit(zoom)


func set_clip(value: Resource) -> void:
	if clip != value:
		_finish_rename(false)
		clip = value
		playhead = 0.0
		clear_selection()
	if _menu != null: _menu.hide()
	_menu_actions.clear()
	playhead = clampf(playhead, 0.0, clip.total_frames) if clip != null else 0.0
	_reset_drag()
	_hover_item = null
	_hover_kind = ""
	_hover_track = -1
	_hover_toggle_track = -1
	_hover_master_anim = false
	_hover_hint_key = ""
	_hide_hover_hint()
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	_hit_regions.clear()
	if selected_item != null and not _contains_item(selected_item): clear_selection()
	if selected_track >= 0 and (clip == null or selected_track >= clip.track_count()): clear_selection()
	if _rename_item != null and not _rename_target_exists(): _finish_rename(false)
	_update_minimum_size()
	queue_redraw()


func _viewport_width() -> float:
	var parent_ctrl := get_parent() as Control
	if parent_ctrl is ScrollContainer and parent_ctrl.size.x > 1.0:
		return maxf(650.0, parent_ctrl.size.x - 2.0)
	return maxf(650.0, size.x)


func _pixels_per_frame() -> float:
	var total := maxf(1.0, float(clip.total_frames)) if clip != null else 30.0
	var active_span := maxf(240.0, _viewport_width() - CONTENT_LEFT - CONTENT_RIGHT) * (1.0 - BASE_OUT_OF_RANGE_RATIO)
	return clampf((active_span / total) * zoom, 3.0, 72.0)


func _update_minimum_size() -> void:
	var track_rows := maxi(clip.track_count(), 1) if clip != null else 1
	var target_h := TRACKS_TOP + float(track_rows) * ROW_HEIGHT + 14.0
	var target_w := 650.0
	if clip != null and zoom > 1.005:
		var total := maxf(1.0, float(clip.total_frames))
		target_w = maxf(650.0, CONTENT_LEFT + total * _pixels_per_frame() / (1.0 - BASE_OUT_OF_RANGE_RATIO) + CONTENT_RIGHT)
	var next_min := Vector2(target_w, target_h)
	if absf(custom_minimum_size.x - next_min.x) > 0.5 or absf(custom_minimum_size.y - next_min.y) > 0.5:
		custom_minimum_size = next_min


static func _join_distinct_label(custom_name: String, fallback_label: String) -> String:
	var custom := custom_name.strip_edges()
	var base := fallback_label.strip_edges()
	if custom.is_empty():
		return base
	if base.is_empty() or custom.nocasecmp_to(base) == 0:
		return custom
	return "%s · %s" % [custom, base]


func _interval_name(item: Resource) -> String:
	if item.behavior is BlueprintBehavior:
		return item.behavior.graph.display_name if item.behavior.graph != null else "未绑定蓝图"
	if item.behavior is SystemState:
		var state_label := SystemState.state_name(item.behavior.state)
		return _join_distinct_label(item.display_name, state_label)
	if item.behavior is Movement:
		var mode_label := Movement.mode_name(item.behavior.mode)
		return _join_distinct_label(item.display_name, mode_label)
	if _track_kind(item.track) == Track.Kind.TAG:
		var label := TagBridge.behavior_label(item.behavior)
		return _join_distinct_label(item.display_name, label)
	if not item.display_name.is_empty(): return item.display_name
	var behavior_name := IntervalBehaviorEditor.behavior_name(item.behavior)
	return String(item.id) if behavior_name.is_empty() else behavior_name


func _event_label(item: Resource) -> String:
	if item == null:
		return ""
	if item.behavior != null:
		var ev_name: Variant = item.behavior.get("event_name")
		if (ev_name is StringName or ev_name is String) and not String(ev_name).strip_edges().is_empty():
			return String(ev_name).strip_edges()
		var behavior_name := IntervalBehaviorEditor.behavior_name(item.behavior)
		if not behavior_name.is_empty():
			return behavior_name
	return String(item.id)


func _rename_target_exists() -> bool:
	if clip == null or _rename_item == null: return false
	return clip.tracks.has(_rename_item) if _rename_is_track else _contains_item(_rename_item)


func _try_rename_at(point: Vector2) -> bool:
	if point.x < HEADER_WIDTH:
		if _track_toggle_at(point) >= 0: return false
		var row := _track_at(point)
		if row < 0: return false
		select_track(row)
		if row >= clip.tracks.size() or clip.tracks[row] == null: return false
		_begin_rename(clip.tracks[row], true, Rect2(24, _track_y(row) + 4.0, HEADER_WIDTH - 30.0, 26))
		return true
	var hits := _hits_at(point)
	if not hits.is_empty() and hits[0].interval and hits[0].rect.has_point(point):
		select_item(hits[0].item)
		if hits[0].item.behavior is BlueprintBehavior:
			blueprint_open_requested.emit(hits[0].item)
			return true
		_begin_rename(hits[0].item, false, hits[0].rect)
		return true
	return false


func _begin_rename(item: Resource, is_track: bool, rect: Rect2) -> void:
	if _name_editor == null or item == null: return
	_finish_rename(true)
	_reset_drag()
	_hide_hover_hint()
	_rename_item = item
	_rename_is_track = is_track
	_rename_initial_text = _track_name(selected_track) if is_track else item.display_name if (_track_kind(item.track) in [Track.Kind.TAG, Track.Kind.STATE] or item.behavior is Movement) else _interval_name(item)
	_name_editor.text = _rename_initial_text
	var width := minf(maxf(rect.size.x, 160.0) if not is_track else rect.size.x, size.x - 12.0)
	_name_editor.position = Vector2(clampf(rect.position.x, 4.0, size.x - width - 4.0), rect.position.y)
	_name_editor.size = Vector2(width, 26)
	_name_editor.tooltip_text = "Enter 确认，Esc 取消；点击其他位置确认。"
	_name_editor.show()
	_name_editor.move_to_front()
	call_deferred("_focus_name_editor")
	queue_redraw()


func _focus_name_editor() -> void:
	if _rename_item == null or not _name_editor.is_visible_in_tree(): return
	_name_editor.grab_focus()
	_name_editor.select_all()


func _finish_rename(commit: bool) -> void:
	if _rename_item == null: return
	var item := _rename_item
	var value := _name_editor.text.strip_edges()
	var changed := commit and _rename_target_exists() and not value.is_empty() and value != _rename_initial_text
	_rename_item = null
	_name_editor.hide()
	if changed: rename_requested.emit(item, value)
	queue_redraw()


func _on_name_submitted(_value: String) -> void:
	_finish_rename(true)
	grab_focus()


func _on_name_focus_exited() -> void:
	_finish_rename(true)


func _on_name_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_finish_rename(false)
		_name_editor.accept_event()
		grab_focus()


func _contains_item(item: Resource) -> bool:
	if clip == null: return false
	for candidate in clip.events + clip.intervals:
		if candidate == item: return true
	return false


func clear_selection() -> void:
	var was_anim_selected := animation_bar_selected
	selected_item = null
	selected_track = -1
	animation_bar_selected = false
	queue_redraw()
	if was_anim_selected:
		animation_bar_selected_changed.emit(false)


func select_item(item: Resource, notify: bool = true) -> void:
	if not _contains_item(item): return
	var was_anim_selected := animation_bar_selected
	selected_item = item
	selected_track = -1
	animation_bar_selected = false
	queue_redraw()
	if was_anim_selected and notify:
		animation_bar_selected_changed.emit(false)
	if notify: item_selected.emit(item)


func select_track(index: int, notify: bool = true) -> void:
	if clip == null or index < 0 or index >= clip.track_count(): return
	var was_anim_selected := animation_bar_selected
	selected_item = null
	selected_track = index
	animation_bar_selected = false
	queue_redraw()
	if was_anim_selected and notify:
		animation_bar_selected_changed.emit(false)
	if notify: track_selected.emit(index)


func select_animation_bar(notify: bool = true) -> void:
	if clip == null:
		return
	var changed := not animation_bar_selected or selected_item != null or selected_track >= 0
	selected_item = null
	selected_track = -1
	animation_bar_selected = true
	queue_redraw()
	if notify and changed:
		animation_bar_selected_changed.emit(true)


func active_track() -> int:
	return selected_item.track if selected_item != null else maxi(0, selected_track)


func _x(frame_pos: float) -> float:
	return CONTENT_LEFT + frame_pos * _pixels_per_frame()


func _frame(x_pos: float) -> int:
	if clip == null:
		return 0
	return clampi(roundi((x_pos - CONTENT_LEFT) / maxf(0.001, _pixels_per_frame())), 0, clip.total_frames)


func _track_y(row: int) -> float:
	return TRACKS_TOP + float(row) * ROW_HEIGHT


func _is_master_anim_row(point: Vector2) -> bool:
	return point.y >= MASTER_ANIM_ROW_Y and point.y < TRACKS_TOP


func _master_anim_rect() -> Rect2:
	if clip == null:
		return Rect2()
	var end_x := _x(clip.total_frames)
	var anim_w := maxf(12.0, end_x - _x(0.0))
	return Rect2(_x(0.0), MASTER_ANIM_ROW_Y + BAR_Y_OFFSET, anim_w, BAR_HEIGHT)


func _master_anim_hit(point: Vector2) -> bool:
	return clip != null and _is_master_anim_row(point) and (point.x < HEADER_WIDTH or _master_anim_rect().has_point(point))


func _track_at(point: Vector2) -> int:
	if clip == null or point.y < TRACKS_TOP:
		return -1
	var row := floori((point.y - TRACKS_TOP) / ROW_HEIGHT)
	return row if row >= 0 and row < clip.track_count() else -1


func _drop_track_at(y: float) -> int:
	if clip == null or clip.track_count() <= 0:
		return 0
	return clampi(floori((y - TRACKS_TOP) / ROW_HEIGHT), 0, clip.track_count() - 1)


func _reset_drag() -> void:
	_drag_item = null
	_drag_track = -1
	_drop_track = -1
	_drag_started = false
	_scrubbing = false
	_ghost.clear()


func _drag_blocked() -> bool:
	if _drag_item == null or _drag_kind == "frame" or _ghost.is_empty(): return false
	var row: int = _ghost.get("track", _drag_item.track)
	if row < 0 or _track_kind(row) != TagBridge.behavior_kind(_drag_item.behavior): return true
	var start: int = _ghost.get("start_frame", _drag_item.start_frame)
	var end: int = _ghost.get("end_frame", _drag_item.end_frame)
	return clip.interval_conflict(row, start, end, _drag_item) != null


func _update_drag_preview(point: Vector2) -> void:
	var delta := _frame(point.x) - _drag_origin
	match _drag_kind:
		"frame": _ghost = {"frame": clampi(_drag_item.frame + delta, 0, clip.total_frames)}
		"start_frame": _ghost = {"start_frame": clampi(_drag_item.start_frame + delta, 0, _drag_item.end_frame - 1)}
		"end_frame": _ghost = {"end_frame": clampi(_drag_item.end_frame + delta, _drag_item.start_frame + 1, clip.total_frames)}
		"move":
			var length: int = _drag_item.end_frame - _drag_item.start_frame
			var start := clampi(_drag_item.start_frame + delta, 0, maxi(0, clip.total_frames - length))
			_ghost = {"start_frame": start, "end_frame": start + length, "track": _track_at(point)}
			mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN if _drag_blocked() else Control.CURSOR_MOVE


func _hits_at(point: Vector2) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if point.x < HEADER_WIDTH: return result
	_rebuild_hit_regions()
	# Match paint order: diamonds take precedence over intervals underneath.
	for index in range(_hit_regions.size() - 1, -1, -1):
		var hit := _hit_regions[index]
		if hit.interval:
			var rect: Rect2 = hit.rect
			if not rect.grow_individual(EDGE_HIT_MARGIN, 4, EDGE_HIT_MARGIN, 4).has_point(point): continue
			var kind := _interval_drag_kind(rect, point)
			if kind == "move" and not rect.has_point(point): continue
			var picked := hit.duplicate()
			picked["kind"] = kind
			# Selected handles are painted above diamonds, and remain reachable
			# even when an event lies exactly on an interval boundary.
			if hit.item == selected_item and kind != "move": result.push_front(picked)
			else: result.append(picked)
		elif hit.rect.has_point(point): result.append(hit)
	return result


func _interval_rect(item: Resource) -> Rect2:
	var preview := _ghost if item == _drag_item else {}
	var start: int = preview.get("start_frame", item.start_frame)
	var end: int = preview.get("end_frame", item.end_frame)
	var row: int = preview.get("track", item.track)
	if row < 0: row = item.track
	var x0 := _x(start)
	var x1 := _x(end)
	var raw_w := x1 - x0
	if raw_w > 10.0:
		return Rect2(x0 + 1.0, _track_y(row) + BAR_Y_OFFSET, raw_w - 2.0, BAR_HEIGHT)
	return Rect2(x0, _track_y(row) + BAR_Y_OFFSET, maxf(6.0, raw_w), BAR_HEIGHT)


func _event_point(item: Resource) -> Vector2:
	var frame_pos: int = _ghost.get("frame", item.frame) if item == _drag_item else item.frame
	return Vector2(_x(frame_pos), _track_y(item.track) + ROW_HEIGHT * 0.5)


func _rebuild_hit_regions() -> void:
	# Input may follow a data/layout refresh before the next paint.
	_hit_regions.clear()
	if clip == null: return
	for item in clip.intervals:
		if item != null: _hit_regions.append({"rect": _interval_rect(item), "item": item, "interval": true})
	for item in clip.events:
		if item != null:
			_hit_regions.append({"rect": Rect2(_event_point(item) - Vector2(9, 11), Vector2(18, 22)), "item": item, "interval": false})


func _interval_drag_kind(rect: Rect2, point: Vector2) -> String:
	var left := absf(point.x - rect.position.x)
	var right := absf(point.x - rect.end.x)
	# Keep a small middle grip for moving even a one-frame interval.
	if rect.has_point(point) and absf(point.x - rect.get_center().x) < minf(3.0, rect.size.x * 0.2): return "move"
	if minf(left, right) <= EDGE_HIT_MARGIN:
		return "start_frame" if left <= right else "end_frame"
	return "move"


func _process(delta: float) -> void:
	if _hover_item == null:
		set_process(false)
		return
	_hover_fade = minf(1.0, _hover_fade + delta / 0.12)
	queue_redraw()
	if _hover_fade >= 1.0:
		set_process(false)


func _update_hover(point: Vector2) -> void:
	_hover_toggle_track = _track_toggle_at(point)
	_hover_track = _track_at(point) if clip != null and point.x < HEADER_WIDTH and _hover_toggle_track < 0 else -1
	var hits := _hits_at(point) if clip != null else []
	_hover_item = hits[0].item if not hits.is_empty() else null
	_hover_kind = hits[0].get("kind", "frame") if not hits.is_empty() else ""
	_hover_master_anim = hits.is_empty() and _master_anim_hit(point)
	if _hover_item != _prev_hover_item:
		_prev_hover_item = _hover_item
		_hover_fade = 0.0
		set_process(_hover_item != null)
	var kind := _drag_kind if _drag_item != null else _hover_kind
	if _hover_toggle_track >= 0 and _drag_track < 0 and _drag_item == null:
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	elif _hover_master_anim and _drag_track < 0 and _drag_item == null:
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	elif _drag_track >= 0 or _hover_track >= 0:
		mouse_default_cursor_shape = Control.CURSOR_MOVE
	else:
		mouse_default_cursor_shape = Control.CURSOR_HSIZE if kind in ["start_frame", "end_frame"] else (
			Control.CURSOR_MOVE if kind == "move" else Control.CURSOR_POINTING_HAND if kind == "frame" else Control.CURSOR_ARROW)
	_update_hover_hint(point)
	queue_redraw()


func _on_mouse_exited() -> void:
	_hover_track = -1
	_hover_toggle_track = -1
	_hover_master_anim = false
	_hover_item = null
	_prev_hover_item = null
	_hover_fade = 0.0
	_hover_kind = ""
	set_process(false)
	_hide_hover_hint()
	if _drag_item == null and _drag_track < 0: mouse_default_cursor_shape = Control.CURSOR_ARROW
	queue_redraw()


func interval_title(item: Resource) -> String:
	if item == null: return ""
	if item.behavior is BlueprintBehavior:
		return "蓝图 · %s" % _interval_name(item)
	if item.behavior is SystemState:
		return "系统状态 · %s" % _interval_name(item)
	if _track_kind(item.track) == Track.Kind.TAG:
		return "Tag · %s" % _interval_name(item)
	if item.behavior is Movement:
		return "角色运动策略 · %s" % _interval_name(item)
	return "%s [%s]" % [_interval_name(item), item.id]


func interval_description(item: Resource) -> String:
	if item == null: return ""
	return IntervalBehaviorEditor.behavior_description(item.behavior, _track_kind(item.track))


func hover_info_at(at_position: Vector2) -> Dictionary:
	if clip == null: return {}
	var hits := _hits_at(at_position)
	if hits.is_empty(): return {}
	var hit: Dictionary = hits[0]
	var track_disabled := not _track_enabled(hit.item.track)
	var disabled_suffix := "（轨道已禁用）" if track_disabled else ""
	if not hit.interval:
		var ev_label := _event_label(hit.item)
		var event_title := "帧事件 · %s（第 %s 帧）%s" % [ev_label, hit.item.frame, disabled_suffix]
		var event_desc := IntervalBehaviorEditor.behavior_description(hit.item.behavior, Track.Kind.BEHAVIOR) if hit.item.behavior != null else "未绑定帧事件行为，请在配置页选择。"
		var event_meta := "拖动调整触发帧 · 右键编辑或删除"
		return {
			"title": event_title,
			"description": event_desc,
			"meta": event_meta,
			"accent": Palette.MUTED if track_disabled else Palette.TRACK_BEHAVIOR,
			"text": "%s\n%s\n%s" % [event_title, event_desc, event_meta],
		}
	var gesture := "拖动中部移动区间，可移到同类型轨道"
	if hit.kind == "start_frame": gesture = "拖动左手柄调整起始帧"
	elif hit.kind == "end_frame": gesture = "拖动右手柄调整结束帧"
	var length: int = hit.item.end_frame - hit.item.start_frame
	var action_hint := "在配置页选择区间行为；双击可设置区间名称"
	var accent := Palette.TRACK_BEHAVIOR
	if hit.item.behavior is BlueprintBehavior:
		action_hint = "双击进入蓝图编辑"
		accent = Palette.TRACK_BLUEPRINT
	elif hit.item.behavior is SystemState:
		action_hint = "在配置页选择系统状态；双击可设置区间名称"
		accent = Palette.TRACK_STATE
	elif _track_kind(hit.item.track) == Track.Kind.TAG:
		action_hint = "在配置页选择 Tag；双击可设置区间名称"
		accent = Palette.TRACK_TAG
	elif hit.item.behavior is Movement:
		action_hint = "在配置页选择运动方式与参数；双击可设置区间名称"
	var title := interval_title(hit.item) + disabled_suffix
	var description := interval_description(hit.item)
	var meta := "%s — %s 帧（共 %s 帧，结束帧不含）· %s\n%s" % [hit.item.start_frame, hit.item.end_frame, length, gesture, action_hint]
	return {
		"title": title,
		"description": description,
		"meta": meta,
		"accent": Palette.MUTED if track_disabled else accent,
		"text": "%s\n%s\n%s" % [title, description, meta],
	}


func _wrap_text(font: Font, value: String, max_width: float, font_size: int) -> String:
	if font == null or max_width <= 0.0 or value.is_empty(): return value
	var paragraphs := value.split("\n")
	var output: PackedStringArray = []
	for paragraph in paragraphs:
		if font.get_string_size(paragraph, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
			output.append(paragraph)
			continue
		var tokens := PackedStringArray()
		var index := 0
		var length := paragraph.length()
		while index < length:
			var ch := paragraph[index]
			if _is_ascii_word_char(ch):
				var end := index + 1
				while end < length and _is_ascii_word_char(paragraph[end]):
					end += 1
				tokens.append(paragraph.substr(index, end - index))
				index = end
			else:
				tokens.append(ch)
				index += 1
		var current := ""
		for token in tokens:
			if current.is_empty():
				current = token.lstrip(" ")
				continue
			var candidate := current + token
			if font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
				current = candidate
			else:
				output.append(current.strip_edges(false, true))
				current = token.lstrip(" ")
		if not current.is_empty():
			output.append(current.strip_edges(false, true))
	return "\n".join(output)


static func _is_ascii_word_char(ch: String) -> bool:
	var code := ch.unicode_at(0)
	return (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or ch in ["_", "-", "."]


func _update_hover_hint(point: Vector2) -> void:
	_ensure_hover_hint()
	if clip == null or _drag_item != null or _drag_track >= 0 or _scrubbing or _rename_item != null:
		_hide_hover_hint()
		return
	if _menu != null and _menu.visible:
		_hide_hover_hint()
		return
	if not Rect2(Vector2.ZERO, size).has_point(point):
		_hide_hover_hint()
		return
	var info := hover_info_at(point)
	if info.is_empty():
		_hide_hover_hint()
		return
	if _hover_hint_key != info.text:
		var accent: Color = info.accent
		_hover_title.text = info.title
		_hover_title.add_theme_color_override("font_color", accent.lightened(0.22))
		_hover_hint_style.border_color = accent.darkened(0.15)
		var font := _hover_description.get_theme_font("font", "Label")
		_hover_description.autowrap_mode = TextServer.AUTOWRAP_OFF
		_hover_description.custom_minimum_size = Vector2.ZERO
		_hover_description.text = _wrap_text(font, info.description, HOVER_HINT_MAX_WIDTH, 12)
		_hover_meta.text = info.meta
		_hover_hint_key = info.text
		_hover_hint.reset_size()
	var hint_size := _hover_hint.get_combined_minimum_size()
	_hover_hint.size = hint_size
	var viewport_size := get_viewport_rect().size
	var cursor := get_global_transform_with_canvas() * point
	var x := cursor.x + HOVER_HINT_OFFSET.x
	var y := cursor.y + HOVER_HINT_OFFSET.y
	if x + hint_size.x > viewport_size.x - 8.0:
		x = cursor.x - HOVER_HINT_OFFSET.x - hint_size.x
	if y + hint_size.y > viewport_size.y - 8.0:
		y = cursor.y - HOVER_HINT_OFFSET.y - hint_size.y
	var max_pos := (viewport_size - hint_size - Vector2(8.0, 8.0)).max(Vector2(8.0, 8.0))
	_hover_hint.position = Vector2(clampf(x, 8.0, max_pos.x), clampf(y, 8.0, max_pos.y))
	_hover_hint.show()


func _get_tooltip(at_position: Vector2) -> String:
	if is_instance_valid(_hover_hint) and _hover_hint.visible:
		return ""
	if clip != null and _is_master_anim_row(at_position):
		var anim_label := String(clip.animation_name) if not String(clip.animation_name).is_empty() else "未绑定动画"
		var duration_s: float = float(clip.duration_seconds()) if float(clip.frames_per_second) > 0.0 else 0.0
		return "主动画轨道 · %s\n总帧数：%d 帧 · %.2fs（%.0f FPS）\n点击选中并在右侧检查器切换绑定动画；再次点击或右键可快速切换。" % [anim_label, clip.total_frames, duration_s, clip.frames_per_second]
	if clip != null and at_position.x < HEADER_WIDTH:
		var toggle_row := _track_toggle_at(at_position)
		if toggle_row >= 0:
			if _track_enabled(toggle_row):
				return "已启用：%s\n点击圆点禁用此轨道（运行时跳过该轨道的全部区间与帧事件）。" % _track_name(toggle_row)
			return "已禁用：%s\n点击圆点重新启用此轨道。" % _track_name(toggle_row)
		var row := _track_at(at_position)
		if row >= 0:
			var desc := Track.kind_description(_track_kind(row))
			var state_text := "" if _track_enabled(row) else "（已禁用）"
			return "%s · %s%s\n%s\n拖动排序 · 双击名称重命名 · 点击左侧圆点启停" % [_track_name(row), _track_type_name(row), state_text, desc] if not desc.is_empty() else "%s · %s%s\n拖动排序 · 双击名称重命名" % [_track_name(row), _track_type_name(row), state_text]
	var info := hover_info_at(at_position)
	if not info.is_empty(): return info.text
	return tooltip_text


func _track_enabled(row: int) -> bool:
	return clip.is_track_enabled(row) if clip != null else true


func _track_toggle_hit_rect(row: int) -> Rect2:
	return Rect2(4.0, _track_y(row) + 5.0, 22.0, ROW_HEIGHT - 10.0)


func _track_toggle_at(point: Vector2) -> int:
	if clip == null or point.x < 0.0 or point.x > 26.0: return -1
	var row := _track_at(point)
	if row < 0: return -1
	return row if _track_toggle_hit_rect(row).has_point(point) else -1


func _track_name(row: int) -> String:
	if row < clip.tracks.size() and clip.tracks[row] != null and not clip.tracks[row].display_name.is_empty(): return clip.tracks[row].display_name
	if _track_kind(row) == Track.Kind.TAG: return "Tag轨道 %s" % row
	if _track_kind(row) == Track.Kind.STATE: return "状态轨道 %s" % row
	return "轨道 %s" % row


func _track_type_name(row: int) -> String:
	match _track_kind(row):
		Track.Kind.STATE: return "状态轨道"
		Track.Kind.BLUEPRINT: return "蓝图轨道"
		Track.Kind.TAG: return "Tag轨道" if TagBridge.is_available() else "Tag轨道（Tag插件未启用）"
	return "行为轨道"


func _track_short_type_name(row: int) -> String:
	match _track_kind(row):
		Track.Kind.STATE: return "状态轨"
		Track.Kind.BLUEPRINT: return "蓝图轨"
		Track.Kind.TAG: return "Tag轨"
	return "行为轨"


func _is_blueprint_track(row: int) -> bool:
	return _track_kind(row) == Track.Kind.BLUEPRINT


func _track_kind(row: int) -> int:
	if clip != null and row >= 0 and row < clip.tracks.size() and clip.tracks[row] != null: return clip.tracks[row].kind
	return Track.Kind.BEHAVIOR


func _track_accent(row: int) -> Color:
	match _track_kind(row):
		Track.Kind.STATE: return Palette.TRACK_STATE
		Track.Kind.BLUEPRINT: return Palette.TRACK_BLUEPRINT
		Track.Kind.TAG: return Palette.TRACK_TAG
		_: return Palette.TRACK_BEHAVIOR


func _box(key: String, fill: Color, border: Color, radius: int = BAR_RADIUS, width: int = 1) -> StyleBoxFlat:
	if not _styles.has(key):
		var s := StyleBoxFlat.new()
		s.anti_aliasing = true
		s.anti_aliasing_size = 0.75
		_styles[key] = s
	var style: StyleBoxFlat = _styles[key]
	if style.bg_color != fill: style.bg_color = fill
	if style.border_color != border: style.border_color = border
	var effective_width := width if border.a > 0.0 else 0
	if style.border_width_left != effective_width or style.border_width_top != effective_width or style.border_width_right != effective_width or style.border_width_bottom != effective_width:
		style.set_border_width_all(effective_width)
	if style.corner_radius_top_left != radius or style.corner_radius_top_right != radius or style.corner_radius_bottom_left != radius or style.corner_radius_bottom_right != radius:
		style.set_corner_radius_all(radius)
	return style


func _fit_text(font: Font, value: String, width: float, font_size: int) -> String:
	if width <= 0.0 or value.is_empty(): return ""
	if font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= width: return value
	var suffix := "…"
	var available := width - font.get_string_size(suffix, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if available < 0.0: return ""
	var low := 0
	var high := value.length()
	while low < high:
		var middle := (low + high + 1) / 2
		if font.get_string_size(value.left(middle), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= available: low = middle
		else: high = middle - 1
	return value.left(low) + suffix


func _tick_step() -> int:
	var px_per_frame := _pixels_per_frame()
	for candidate in [5, 10, 20, 25, 50, 100, 200]:
		if float(candidate) * px_per_frame >= 36.0:
			return candidate
	return 200


func _draw_diagonal_hatch(rect: Rect2, step: float, color: Color) -> void:
	if rect.size.x <= 1.0 or rect.size.y <= 1.0:
		return
	var x0 := rect.position.x
	var y0 := rect.position.y
	var w := rect.size.x
	var h := rect.size.y
	var x1 := x0 + w
	var y1 := y0 + h
	var s := step
	while s < w + h:
		var p1 := Vector2(x0 + s, y0) if s <= w else Vector2(x1, y0 + (s - w))
		var p2 := Vector2(x0, y0 + s) if s <= h else Vector2(x0 + (s - h), y1)
		draw_line(p1, p2, color, 1.0, true)
		s += step


func _draw_rounded_outline(rect: Rect2, radius: float, color: Color, width: float = 1.5) -> void:
	var r := minf(radius, minf(rect.size.x * 0.5, rect.size.y * 0.5))
	var inset := 0.5
	var x0 := rect.position.x + inset
	var y0 := rect.position.y + inset
	var x1 := rect.end.x - inset
	var y1 := rect.end.y - inset
	if x1 <= x0 or y1 <= y0:
		return
	var pts := PackedVector2Array()
	const SEGMENTS := 5
	# Top-right, bottom-right, bottom-left, top-left arcs
	var corners := [
		[Vector2(x1 - r, y0 + r), -PI * 0.5, 0.0],
		[Vector2(x1 - r, y1 - r), 0.0, PI * 0.5],
		[Vector2(x0 + r, y1 - r), PI * 0.5, PI],
		[Vector2(x0 + r, y0 + r), PI, PI * 1.5],
	]
	for corner in corners:
		var c: Vector2 = corner[0]
		var a_start: float = corner[1]
		var a_end: float = corner[2]
		for i in range(SEGMENTS + 1):
			var a := lerpf(a_start, a_end, float(i) / float(SEGMENTS))
			pts.append(c + Vector2(cos(a) * r, sin(a) * r))
	if not pts.is_empty():
		pts.append(pts[0])
		draw_polyline(pts, color, width, true)


func _draw_clip_icon(pos: Vector2, color: Color) -> void:
	var box := Rect2(pos, Vector2(10.0, 8.0))
	draw_rect(box, color, false, 1.2)
	draw_rect(Rect2(pos + Vector2(3.5, 2.5), Vector2(3.0, 3.0)), color, true)


func _draw() -> void:
	_rebuild_hit_regions()
	draw_rect(Rect2(Vector2.ZERO, size), Palette.BG_DEEP)
	var font := get_theme_font("font", "Label")
	var mono := Palette.mono_font()
	if clip == null:
		draw_string(font, Vector2(20, 32), "选择一个关联动作的状态", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Palette.MUTED)
		return

	var px_per_frame := _pixels_per_frame()
	var end_x := _x(clip.total_frames)
	var track_count: int = clip.track_count()
	var rows_end: float = TRACKS_TOP + float(track_count) * ROW_HEIGHT
	var active_row: int = selected_item.track if selected_item != null else selected_track
	var row_divider := Color(1.0, 1.0, 1.0, 0.045)

	# --- 1. Row 0: Top Master Animation Track ("动画") ---
	var master_lane_bg := Palette.ROW_ACTIVE if animation_bar_selected else Palette.ROW
	draw_rect(Rect2(0.0, MASTER_ANIM_ROW_Y, size.x, ROW_HEIGHT), master_lane_bg)
	if _hover_master_anim and not animation_bar_selected:
		draw_rect(Rect2(0.0, MASTER_ANIM_ROW_Y, HEADER_WIDTH, ROW_HEIGHT), Palette.SURFACE_HOVER.darkened(0.18))
	draw_line(Vector2(0.0, TRACKS_TOP), Vector2(size.x, TRACKS_TOP), row_divider, 1.0)
	draw_circle(Vector2(15.0, MASTER_ANIM_ROW_Y + ROW_HEIGHT * 0.5), 3.0, Palette.ACCENT)
	draw_string(font, Vector2(26.0, MASTER_ANIM_ROW_Y + 21.0), "动画", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Palette.TEXT if animation_bar_selected else Palette.TEXT_SECONDARY)

	# --- 2. Flat Ungrouped Data Track Rows ---
	for row in range(track_count):
		var y := _track_y(row)
		var active: bool = row == active_row
		var enabled := _track_enabled(row)
		var base_alt := (row % 2 == 0) # Continue clean alternation directly after Row 0 (ROW -> ROW_ALT -> ROW...)
		var lane_bg := Palette.ROW_ACTIVE if active else (Palette.ROW_ALT if base_alt else Palette.ROW)
		if not enabled and not active:
			lane_bg = Palette.BG_DEEP.lightened(0.02 if base_alt else 0.0)
		var header_bg := lane_bg
		if row == _hover_track and not active:
			header_bg = Palette.SURFACE_HOVER.darkened(0.18)
		draw_rect(Rect2(0.0, y, size.x, ROW_HEIGHT), lane_bg)
		if header_bg != lane_bg:
			draw_rect(Rect2(0.0, y, HEADER_WIDTH, ROW_HEIGHT), header_bg)
		draw_line(Vector2(0.0, y + ROW_HEIGHT), Vector2(size.x, y + ROW_HEIGHT), row_divider, 1.0)

		var accent := _track_accent(row)
		var dot_center := Vector2(15.0, y + ROW_HEIGHT * 0.5)
		if row == _hover_toggle_track:
			draw_circle(dot_center, 6.5, Color(accent.r, accent.g, accent.b, 0.18))
		if enabled:
			draw_circle(dot_center, 3.0, accent)
		else:
			draw_arc(dot_center, 3.0, 0.0, TAU, 16, Palette.DISABLED, 1.3, true)

		var name_color := (Palette.TEXT if active else Palette.TEXT_SECONDARY) if enabled else Palette.DISABLED
		var label_text := _track_name(row) if enabled else (_track_name(row) + " · 禁用")
		draw_string(font, Vector2(26.0, y + 21.0), _fit_text(font, label_text, HEADER_WIDTH - 34.0, 12), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, name_color)

	# --- 3. Out-of-Range Zone (right of total_frames) ---
	var out_left := maxf(CONTENT_LEFT, end_x)
	if out_left < size.x:
		var out_rect := Rect2(out_left, RULER_HEIGHT, size.x - out_left, maxf(0.0, size.y - RULER_HEIGHT))
		draw_rect(out_rect, Palette.OUT_OF_RANGE_BG)
		_draw_diagonal_hatch(out_rect, 12.0, Color(1.0, 1.0, 1.0, 0.032))

	# --- 4. Subtle 5-Frame Vertical Guides & End-of-Clip Boundary ---
	var major_step := _tick_step()
	var minor_step := 1 if px_per_frame >= 6.0 else maxi(1, major_step / 5)
	if float(minor_step) * px_per_frame < 5.0:
		minor_step = major_step
	var guide_color := Color(1.0, 1.0, 1.0, 0.035)
	for tick_frame in range(0, clip.total_frames + 1, major_step):
		var gx := _x(tick_frame)
		draw_line(Vector2(gx, RULER_HEIGHT), Vector2(gx, size.y), guide_color, 1.0)
	draw_line(Vector2(end_x, RULER_HEIGHT), Vector2(end_x, size.y), Palette.BORDER_STRONG, 1.0)

	# Track header column right divider
	draw_line(Vector2(HEADER_WIDTH, 0.0), Vector2(HEADER_WIDTH, size.y), Palette.BORDER_SUBTLE, 1.0)

	# --- 5. Master Animation Capsule (Row 0, spanning 0..total_frames) ---
	var anim_rect := _master_anim_rect()
	var anim_fill := Palette.ANIM_CLIP_FILL
	var anim_border := Color("313947")
	if animation_bar_selected:
		anim_fill = anim_fill.lightened(0.08)
		anim_border = Color.TRANSPARENT
	elif _hover_master_anim:
		anim_fill = anim_fill.lightened(0.06)
		anim_border = Palette.BORDER_STRONG
	draw_style_box(_box("master_anim" + ("_sel" if animation_bar_selected else "_hov" if _hover_master_anim else ""), anim_fill, anim_border, BAR_RADIUS, 0 if animation_bar_selected else 1), anim_rect)
	if animation_bar_selected:
		_draw_rounded_outline(anim_rect, float(BAR_RADIUS), Palette.ACCENT, 1.5)
	var anim_name := String(clip.animation_name) if not String(clip.animation_name).is_empty() else "未绑定动画"
	var dur_text := "%.2fs" % clip.duration_seconds() if clip.frames_per_second > 0.0 else ""
	var dur_w := mono.get_string_size(dur_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x if not dur_text.is_empty() else 0.0
	var show_chevron := anim_rect.size.x >= 56.0
	var chevron_space := 16.0 if show_chevron else 0.0
	var show_dur := not dur_text.is_empty() and anim_rect.size.x >= dur_w + 112.0
	var name_left := anim_rect.position.x + 10.0
	if anim_rect.size.x >= 44.0:
		_draw_clip_icon(Vector2(name_left, anim_rect.position.y + 7.0), Palette.ACCENT if animation_bar_selected else Palette.MUTED)
		name_left += 16.0
	var right_reserve := chevron_space + (dur_w + 18.0 if show_dur else 10.0)
	var name_max_w := anim_rect.end.x - name_left - right_reserve
	var anim_text_col := Palette.TEXT if (not String(clip.animation_name).is_empty() or animation_bar_selected) else Palette.MUTED
	draw_string(font, Vector2(name_left, anim_rect.position.y + 15.0), _fit_text(font, anim_name, name_max_w, 11), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, anim_text_col)
	if show_dur:
		draw_string(mono, Vector2(anim_rect.end.x - chevron_space - dur_w - 8.0, anim_rect.position.y + 15.0), dur_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Palette.MUTED)
	if show_chevron:
		var chev_cx := anim_rect.end.x - 12.0
		var chev_cy := anim_rect.get_center().y
		var chev_col := Palette.TEXT if (animation_bar_selected or _hover_master_anim) else Palette.MUTED
		draw_polyline(PackedVector2Array([
			Vector2(chev_cx - 3.2, chev_cy - 1.5),
			Vector2(chev_cx, chev_cy + 1.8),
			Vector2(chev_cx + 3.2, chev_cy - 1.5),
		]), chev_col, 1.3, true)

	# --- 6. Translucent 1-Frame Vertical Playhead Highlight Band ---
	var cursor_x := _x(playhead)
	var band_w := maxf(px_per_frame, 8.0)
	draw_rect(Rect2(cursor_x, RULER_HEIGHT, band_w, maxf(0.0, size.y - RULER_HEIGHT)), Color(1.0, 1.0, 1.0, 0.045))

	# --- 7. Soft-Pill Interval Capsules ---
	var blocked := _drag_blocked()
	var row_intervals: Dictionary = {}
	for item in clip.intervals:
		if item == null: continue
		var rect := _interval_rect(item)
		var preview_row: int = _ghost.get("track", item.track) if item == _drag_item else item.track
		var effective_row: int = preview_row if preview_row >= 0 else int(item.track)
		if not row_intervals.has(effective_row):
			row_intervals[effective_row] = []
		row_intervals[effective_row].append(rect)

		var track_enabled := _track_enabled(effective_row)
		var blueprint: bool = item.behavior is BlueprintBehavior
		var tag_interval := _track_kind(item.track) == Track.Kind.TAG
		var state_interval := _track_kind(item.track) == Track.Kind.STATE
		var invalid: bool = blocked and item == _drag_item
		var selected: bool = item == selected_item
		var hovered: bool = item == _hover_item or item == _drag_item

		var fill := Palette.BLUEPRINT_FILL if blueprint else Palette.TAG_FILL if tag_interval else Palette.STATE_FILL if state_interval else Palette.BEHAVIOR_FILL
		var subtle_border := Color("433763") if blueprint else Color("383e4b") if tag_interval else Color("2a4d3d") if state_interval else Color("524026")
		if selected:
			fill = fill.lightened(0.06)
		elif hovered:
			var amt := 0.06 if item == _drag_item else 0.06 * _hover_fade
			fill = fill.lightened(amt)
			subtle_border = subtle_border.lightened(0.14)
		if invalid:
			fill = Palette.DANGER_SOFT
			subtle_border = Palette.DANGER
		elif not track_enabled:
			fill = Color(fill.r, fill.g, fill.b, 0.34)
			subtle_border = Color(subtle_border.r, subtle_border.g, subtle_border.b, 0.35)

		var style_key := ("blueprint" if blueprint else "tag" if tag_interval else "state" if state_interval else "behavior") + ("_sel" if selected else "_hov" if hovered else "") + ("" if track_enabled else "_dis") + ("_err" if invalid else "")
		var box_border := Color.TRANSPARENT if (selected or invalid) else subtle_border
		var clip_style := _box(style_key, fill, box_border, BAR_RADIUS, 0 if (selected or invalid) else 1)
		if hovered and not selected and not invalid:
			clip_style.bg_color = fill
		draw_style_box(clip_style, rect)

		if invalid:
			_draw_rounded_outline(rect, float(BAR_RADIUS), Palette.DANGER, 1.5)
		elif selected:
			_draw_rounded_outline(rect, float(BAR_RADIUS), Palette.ACCENT, 1.5)

		# Leading icon / dot + clean label inside capsule
		var label_str := _interval_name(item)
		var label_color := Palette.TEXT if (track_enabled or invalid) else Palette.DISABLED
		if state_interval and track_enabled and not invalid:
			label_color = Color("d8efe3") if selected else Color("bfd9cb")
		var side_pad := 11.0 if selected else 9.0
		var inner_left := rect.position.x + side_pad
		var inner_w := maxf(0.0, rect.size.x - side_pad * 2.0)
		var text_y := rect.position.y + 15.0

		if inner_w >= 8.0:
			if state_interval:
				var fitted := _fit_text(font, label_str, inner_w, 11)
				var tw := font.get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
				draw_string(font, Vector2(rect.position.x + (rect.size.x - tw) * 0.5, text_y), fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, label_color)
			elif tag_interval:
				var dot_space := 0.0
				if inner_w >= 20.0:
					var dot_col := Palette.TRACK_TAG if track_enabled else Palette.DISABLED
					draw_circle(Vector2(inner_left + 3.0, rect.get_center().y), 2.5, dot_col)
					dot_space = 11.0
				var fitted := _fit_text(font, label_str, inner_w - dot_space, 11)
				draw_string(font, Vector2(inner_left + dot_space, text_y), fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, label_color)
			elif blueprint:
				var icon_space := 0.0
				if inner_w >= 24.0:
					var bp_icon := IconLibrary.texture(&"track_blueprint", 11)
					if bp_icon != null:
						var ic_col := Palette.TRACK_BLUEPRINT if track_enabled else Palette.DISABLED
						draw_texture(bp_icon, Vector2(inner_left, rect.position.y + 5.5), ic_col)
						icon_space = 15.0
				var fitted := _fit_text(font, label_str, inner_w - icon_space, 11)
				draw_string(font, Vector2(inner_left + icon_space, text_y), fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, label_color)
			else:
				var icon_space := 0.0
				var beh_icon := IconLibrary.texture(&"track_behavior", 11) if inner_w >= 26.0 else null
				if beh_icon != null:
					icon_space = 14.0
				var fitted := _fit_text(font, label_str, inner_w - icon_space, 11)
				var tw := font.get_string_size(fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
				var group_w := icon_space + tw
				var start_x := rect.position.x + (rect.size.x - group_w) * 0.5 if group_w + 4.0 <= inner_w else inner_left
				if beh_icon != null:
					var ic_col := Palette.TRACK_BEHAVIOR if track_enabled else Palette.DISABLED
					draw_texture(beh_icon, Vector2(start_x, rect.position.y + 5.5), ic_col)
				draw_string(font, Vector2(start_x + icon_space, text_y), fitted, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, label_color)

		# Compact light trim handles strictly on selected interval (plus subtle edge cue on direct edge hover)
		if selected:
			for side in ["start_frame", "end_frame"]:
				var handle_x := (rect.position.x + 5.0) if side == "start_frame" else (rect.end.x - 5.0)
				if rect.size.x < 18.0:
					handle_x = (rect.position.x + 2.5) if side == "start_frame" else (rect.end.x - 2.5)
				var active_handle: bool = (item == _drag_item and _drag_kind == side) or (item == _hover_item and _hover_kind == side)
				var handle_color := Color.WHITE if active_handle else Color(0.90, 0.93, 0.98, 0.80)
				draw_line(Vector2(handle_x, rect.position.y + 6.0), Vector2(handle_x, rect.end.y - 6.0), handle_color, 2.0, true)
		elif hovered and _hover_kind in ["start_frame", "end_frame"]:
			var handle_x := (rect.position.x + 4.0) if _hover_kind == "start_frame" else (rect.end.x - 4.0)
			draw_line(Vector2(handle_x, rect.position.y + 6.0), Vector2(handle_x, rect.end.y - 6.0), Color(0.90, 0.93, 0.98, 0.55), 2.0, true)

	# --- 8. Frame Events: Amber Diamond Markers + Clean Borderless Labels ---
	var events_by_row: Dictionary = {}
	for item in clip.events:
		if item == null: continue
		if not events_by_row.has(item.track):
			events_by_row[item.track] = []
		events_by_row[item.track].append(item)

	for row_key in events_by_row:
		var row_events: Array = events_by_row[row_key]
		row_events.sort_custom(func(a: Resource, b: Resource) -> bool:
			return _event_point(a).x < _event_point(b).x)
		var iv_rects: Array = row_intervals.get(row_key, [])
		for idx in range(row_events.size()):
			var item: Resource = row_events[idx]
			var point := _event_point(item)
			var event_enabled := _track_enabled(item.track)
			var is_selected: bool = item == selected_item
			var is_hovered: bool = item == _hover_item or item == _drag_item
			var r_d := 5.5 if not is_selected else 6.0
			var diamond := PackedVector2Array([
				point + Vector2(0.0, -r_d),
				point + Vector2(r_d, 0.0),
				point + Vector2(0.0, r_d),
				point + Vector2(-r_d, 0.0),
			])
			var fill_color := Palette.AMBER if event_enabled else Color(Palette.AMBER.r, Palette.AMBER.g, Palette.AMBER.b, 0.35)
			if event_enabled and (is_selected or is_hovered):
				fill_color = fill_color.lightened(0.14)
			draw_colored_polygon(diamond, fill_color)
			var outline := diamond.duplicate()
			outline.append(diamond[0])
			if is_selected:
				draw_polyline(outline, Palette.ACCENT if event_enabled else Palette.MUTED, 1.6, true)
			else:
				draw_polyline(outline, Palette.CASING, 1.0, true)

			# Clean borderless label to the right of diamond
			var label_x := point.x + 10.0
			var max_x := minf(end_x - 4.0, size.x - 8.0)
			if idx + 1 < row_events.size():
				max_x = minf(max_x, _event_point(row_events[idx + 1]).x - 10.0)
			var collides_interval := false
			for iv_rect in iv_rects:
				if label_x >= iv_rect.position.x - 4.0 and label_x < iv_rect.end.x + 2.0:
					collides_interval = true
					break
				elif iv_rect.position.x > label_x:
					max_x = minf(max_x, iv_rect.position.x - 6.0)
			if not collides_interval:
				var avail_w := max_x - label_x
				if avail_w >= 18.0:
					var ev_text := _fit_text(font, _event_label(item), avail_w, 11)
					var text_col := (Color.WHITE if is_selected else Palette.TEXT) if event_enabled else Palette.DISABLED
					draw_string(font, Vector2(label_x, point.y + 4.0), ev_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, text_col)

	# --- 9. Precision Frame Ruler (top strip) ---
	draw_rect(Rect2(0.0, 0.0, size.x, RULER_HEIGHT), Palette.BG)
	draw_line(Vector2(0.0, RULER_HEIGHT), Vector2(size.x, RULER_HEIGHT), Palette.BORDER_SUBTLE, 1.0)
	draw_line(Vector2(HEADER_WIDTH, 0.0), Vector2(HEADER_WIDTH, RULER_HEIGHT), Palette.BORDER_SUBTLE, 1.0)
	draw_string(font, Vector2(14.0, 19.0), "轨道", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Palette.TEXT_SECONDARY)

	var max_visible_frame: int = int(clip.total_frames)
	if px_per_frame > 0.001 and size.x > end_x:
		max_visible_frame = maxi(int(clip.total_frames), floori((size.x - CONTENT_LEFT - 6.0) / px_per_frame))

	var tick_in_range_minor := Color("2e323b")
	var tick_in_range_major := Color("525866")
	var tick_out_minor := Color("202229")
	var tick_out_major := Color("363a45")
	var num_out_color := Color("4b505d")

	for tick_frame in range(0, max_visible_frame + 1, minor_step):
		var tx := _x(tick_frame)
		if tx > size.x - 4.0:
			break
		var in_range: bool = tick_frame <= int(clip.total_frames)
		var is_major := tick_frame % major_step == 0
		var tick_top := RULER_HEIGHT - (9.0 if is_major else 4.5)
		var tick_col := (tick_in_range_major if is_major else tick_in_range_minor) if in_range else (tick_out_major if is_major else tick_out_minor)
		draw_line(Vector2(tx, tick_top), Vector2(tx, RULER_HEIGHT), tick_col, 1.0)
		if is_major:
			var label := str(tick_frame)
			var lw := mono.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
			# Avoid colliding with the end-of-clip boundary label
			if not (tick_frame != clip.total_frames and absf(tx - end_x) < 20.0):
				var lx := tx if tick_frame == 0 else tx - lw * 0.5
				draw_string(mono, Vector2(lx, 13.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Palette.MUTED if in_range else num_out_color)

	# End-of-clip boundary tick & label on ruler
	draw_line(Vector2(end_x, RULER_HEIGHT - 10.0), Vector2(end_x, RULER_HEIGHT), Palette.TEXT_SECONDARY, 1.0)
	var end_label := str(clip.total_frames)
	var end_lw := mono.get_string_size(end_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	draw_string(mono, Vector2(end_x - end_lw * 0.5, 13.0), end_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Palette.TEXT_SECONDARY)

	# --- 10. Crisp White Thin Needle Playhead + Flat Frame Badge ---
	var needle_color := Color("f2f4f8")
	draw_line(Vector2(cursor_x, RULER_HEIGHT - 2.0), Vector2(cursor_x, size.y), needle_color, 1.5, true)
	var frame_text := ("%.1f" % playhead).trim_suffix(".0")
	var badge_text_w := mono.get_string_size(frame_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
	var badge_w := maxf(24.0, badge_text_w + 10.0)
	var badge_h := 16.0
	var badge := Rect2(clampf(cursor_x - badge_w * 0.5, HEADER_WIDTH + 2.0, maxf(HEADER_WIDTH + 2.0, size.x - badge_w - 3.0)), RULER_HEIGHT - badge_h - 1.0, badge_w, badge_h)
	draw_style_box(_box("playhead_badge", needle_color, Color.TRANSPARENT, 6, 0), badge)
	draw_string(mono, Vector2(badge.position.x + (badge.size.x - badge_text_w) * 0.5, badge.position.y + 11.5), frame_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Palette.BG_DEEP)

	# --- 11. Empty Track Placeholder ---
	if track_count == 0:
		draw_string(font, Vector2(CONTENT_LEFT + 12.0, TRACKS_TOP + 22.0), "暂无轨道。点击上方「+ 新增」或右键轨道区开始配置。", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Palette.MUTED)

	# --- 12. Track Reorder Drop Indicator ---
	if _drop_track >= 0 and _drop_track != _drag_track:
		var boundary := _drop_track + (1 if _drop_track > _drag_track else 0)
		var drop_y := _track_y(boundary)
		draw_line(Vector2(4.0, drop_y), Vector2(size.x - 4.0, drop_y), Palette.ACCENT, 2.0)
		draw_colored_polygon(PackedVector2Array([Vector2(4.0, drop_y - 4.0), Vector2(10.0, drop_y), Vector2(4.0, drop_y + 4.0)]), Palette.ACCENT)


func _gui_input(event: InputEvent) -> void:
	if clip == null: return
	if _rename_item != null: return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_DELETE and (selected_item != null or selected_track >= 0):
			delete_requested.emit()
			accept_event()
		elif event.keycode == KEY_ESCAPE:
			var was_dragging := _drag_item != null or _drag_track >= 0 or _scrubbing
			_reset_drag()
			_update_hover(get_local_mouse_position())
			if was_dragging:
				accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_C:
			copy_requested.emit()
			accept_event()
		elif event.ctrl_pressed and event.keycode == KEY_V:
			paste_requested.emit(active_track(), roundi(playhead))
			accept_event()
		return
	if event is InputEventMouseButton and event.pressed and event.ctrl_pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			set_zoom(zoom * 1.15, true)
			accept_event()
			return
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			set_zoom(zoom / 1.15, true)
			accept_event()
			return
	if event is InputEventMouseButton and event.pressed:
		_hide_hover_hint()
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var toggle_row := _track_toggle_at(event.position)
		if toggle_row >= 0:
			grab_focus()
			_reset_drag()
			track_toggle_requested.emit(toggle_row, not _track_enabled(toggle_row))
			accept_event()
			queue_redraw()
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and event.double_click:
		if _try_rename_at(event.position):
			accept_event()
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		grab_focus()
		_reset_drag()
		_show_menu(event.position)
		queue_redraw()
		accept_event()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			_reset_drag()
			_drag_origin = _frame(event.position.x)
			_press_position = event.position
			var hits := _hits_at(event.position)
			if not hits.is_empty():
				var hit := hits[0]
				_drag_item = hit.item
				_drag_kind = hit.get("kind", "frame")
				select_item(hit.item)
				_update_hover(event.position)
			elif _master_anim_hit(event.position):
				var was_anim_selected := animation_bar_selected
				var clicked_capsule := _master_anim_rect().has_point(event.position)
				select_animation_bar(true)
				if was_anim_selected and clicked_capsule:
					animation_bar_open_requested.emit()
				_update_hover(event.position)
			else:
				var row := _track_at(event.position)
				if row >= 0 and event.position.x < HEADER_WIDTH:
					select_track(row)
					_drag_track = row
				else:
					clear_selection()
					empty_clicked.emit()
				_scrubbing = event.position.x >= HEADER_WIDTH
				if _scrubbing:
					playhead = _drag_origin
					scrubbed.emit(playhead)
			accept_event()
			queue_redraw()
		else:
			var item := _drag_item
			var changes := {}
			if item != null and _drag_started and not _drag_blocked():
				for key in _ghost:
					if _ghost[key] != item.get(key): changes[key] = _ghost[key]
			var from_row := _drag_track
			var to_row := _drop_track_at(event.position.y) if _drop_track >= 0 else from_row
			_reset_drag()
			if from_row >= 0 and from_row != to_row: track_reorder_requested.emit(from_row, to_row)
			if not changes.is_empty(): edit_requested.emit(item, changes)
			_update_hover(event.position)
	elif event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		_hide_hover_hint()
		if _drag_track >= 0:
			if _drop_track >= 0 or event.position.distance_to(_press_position) >= TRACK_DRAG_THRESHOLD:
				_drop_track = _drop_track_at(event.position.y)
		elif _scrubbing:
			playhead = _frame(event.position.x)
			scrubbed.emit(playhead)
		elif _drag_item != null and (_drag_started or event.position.distance_to(_press_position) >= 3.0):
			_drag_started = true
			_update_drag_preview(event.position)
		queue_redraw()
	elif event is InputEventMouseMotion:
		if _drag_item != null or _drag_track >= 0 or _scrubbing:
			_reset_drag()
		_update_hover(event.position)


func _show_menu(point: Vector2) -> void:
	if _menu == null: return
	_hide_hover_hint()
	_menu.clear()
	_menu_actions.clear()
	var hits := _hits_at(point)
	var row := _track_at(point)
	if _master_anim_hit(point):
		select_animation_bar(true)
		_add_menu_action("切换绑定动画", {"kind": MenuAction.SELECT_ANIM_BAR}, "在右侧检查器打开并切换主动画绑定。")
		_menu.position = Vector2i(get_screen_transform() * point)
		_menu.popup()
		return
	if row >= 0 and point.x >= HEADER_WIDTH:
		var tag_row := _track_kind(row) == Track.Kind.TAG
		var label := "新建蓝图区间" if _is_blueprint_track(row) else "新建Tag区间" if tag_row else "新建状态区间" if _track_kind(row) == Track.Kind.STATE else "新建行为区间"
		if not tag_row or TagBridge.is_available():
			_add_menu_action(label, {"kind": MenuAction.CREATE_INTERVAL, "row": row, "frame": _frame(point.x)}, Track.kind_description(_track_kind(row)))
	elif row < 0 and point.x < HEADER_WIDTH:
		_add_menu_action("新建状态轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.STATE}, Track.kind_description(Track.Kind.STATE))
		_add_menu_action("新建行为轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.BEHAVIOR}, Track.kind_description(Track.Kind.BEHAVIOR))
		_add_menu_action("新建蓝图轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.BLUEPRINT}, Track.kind_description(Track.Kind.BLUEPRINT))
		if TagBridge.is_available():
			_add_menu_action("新建Tag轨道", {"kind": MenuAction.CREATE_TRACK, "track_kind": Track.Kind.TAG}, Track.kind_description(Track.Kind.TAG))
	if not hits.is_empty():
		select_item(hits[0].item)
		for hit in hits:
			var label := "区间：%s [%s]" % [_interval_name(hit.item), hit.item.id] if hit.interval else "帧事件：" + _event_label(hit.item)
			if not hit.interval: _add_menu_action("编辑" + label, {"kind": MenuAction.EDIT_EVENT, "item": hit.item})
			_add_menu_action("删除" + label, {"kind": MenuAction.DELETE, "item": hit.item})
	elif row >= 0:
		select_track(row)
		var toggle_label := "禁用轨道 %s" % row if _track_enabled(row) else "启用轨道 %s" % row
		_add_menu_action(toggle_label, {"kind": MenuAction.TOGGLE_TRACK, "row": row})
		_add_menu_action("删除轨道 %s（含全部内容）" % row, {"kind": MenuAction.DELETE, "row": row})
	if _menu_actions.is_empty(): return
	_menu.position = Vector2i(get_screen_transform() * point)
	_menu.popup()


func _add_menu_action(label: String, action: Dictionary, tip: String = "") -> void:
	var idx := _menu.item_count
	_menu.add_item(label, _menu_actions.size())
	if not tip.is_empty():
		_menu.set_item_tooltip(idx, tip)
	_menu_actions.append(action)


func _on_menu_action(index: int) -> void:
	if clip == null or index < 0 or index >= _menu_actions.size(): return
	var action := _menu_actions[index]
	var row: int = action.get("row", -1)
	if action.has("row") and (row < 0 or row >= clip.track_count()): return
	match action.kind:
		MenuAction.CREATE_INTERVAL:
			if _track_kind(row) == Track.Kind.TAG and not TagBridge.is_available(): return
			interval_create_requested.emit(row, action.frame)
			return
		MenuAction.CREATE_TRACK:
			if action.track_kind == Track.Kind.TAG and not TagBridge.is_available(): return
			track_create_requested.emit(action.track_kind)
			return
		MenuAction.TOGGLE_TRACK:
			track_toggle_requested.emit(row, not _track_enabled(row))
			return
		MenuAction.SELECT_ANIM_BAR:
			select_animation_bar(true)
			animation_bar_open_requested.emit()
			return
	if action.has("item"):
		if not _contains_item(action.item): return
		select_item(action.item)
	else:
		select_track(row)
	if action.kind == MenuAction.DELETE: delete_requested.emit()
