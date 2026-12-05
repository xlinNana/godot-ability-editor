@tool
extends PanelContainer
## Drag-to-reorder outgoing animation transition priority list for concrete FSM states.

const State = preload("res://addons/ability_editor/resources/state.gd")
const Definition = preload("res://addons/ability_editor/resources/fsm_definition.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")

const DRAG_TYPE := "px_state_transition_priority"
const CLICK_DRAG_THRESHOLD := 6.0

var state: State
var definition_provider: Callable
var apply_edit: Callable
var route_focus: Callable

var _rows_box: VBoxContainer
var _empty_label: Label
var _count_label: Label
var _connected_definition: Resource
var _entries: Array[Dictionary] = []
var _active_target_id: StringName = &""
var _drag_from_index: int = -1
var _drop_insert_index: int = -1


class TransitionTargetRow extends PanelContainer:
	var owner_list: Control
	var row_index: int = -1
	var entry: Dictionary = {}
	var is_active: bool = false
	var is_hovered: bool = false
	var drop_edge: int = 0 # -1 = above, 0 = none, 1 = below

	var _press_pos: Vector2 = Vector2.ZERO
	var _pressing: bool = false

	func _init() -> void:
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func _ready() -> void:
		mouse_entered.connect(_on_mouse_entered)
		mouse_exited.connect(_on_mouse_exited)
		_refresh_style()

	func configure(list_owner: Control, idx: int, item: Dictionary, active: bool) -> void:
		owner_list = list_owner
		row_index = idx
		entry = item
		is_active = active
		_build_contents()
		_refresh_style()

	func set_active(active: bool) -> void:
		if is_active == active:
			return
		is_active = active
		_refresh_style()

	func set_drop_edge(edge: int) -> void:
		if drop_edge == edge:
			return
		drop_edge = edge
		queue_redraw()

	func _build_contents() -> void:
		for child in get_children():
			child.queue_free()

		var target_state: State = entry.get("target_state") as State
		var target_id: StringName = entry.get("target_id", &"")
		var target_name := _format_state_name(target_state, target_id)
		var anim_text := _format_animation_label(target_state)
		var is_self := bool(entry.get("is_self", false))
		var all_paused := bool(entry.get("all_paused", false))
		var routes: Array = entry.get("routes", [])

		var tip_lines: PackedStringArray = [
			"目标状态：%s" % target_name,
			"绑定动画：%s" % anim_text,
			"优先级顺位：#%d（靠上优先）" % (row_index + 1),
		]
		if routes.size() > 1:
			tip_lines.append("可达路径：%d 条" % routes.size())
		if all_paused:
			tip_lines.append("状态：所有路径均未设置条件（已暂停）")
		tip_lines.append("单击定位画布路径，上下拖拽调整优先级。")
		tooltip_text = "\n".join(tip_lines)

		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 5)
		add_child(row)

		var grip := Label.new()
		grip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		grip.text = "⋮⋮"
		grip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		grip.add_theme_font_size_override("font_size", 10)
		grip.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		row.add_child(grip)

		var rank_panel := PanelContainer.new()
		rank_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rank_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var rank_bg := WorkspaceTheme.ACCENT_SOFT if row_index == 0 else WorkspaceTheme.SURFACE_ELEVATED
		var rank_border := WorkspaceTheme.ACCENT if row_index == 0 else WorkspaceTheme.LINE
		rank_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(rank_bg, rank_border, 3, Vector2(3, 0)))
		row.add_child(rank_panel)

		var rank_label := Label.new()
		rank_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rank_label.text = str(row_index + 1)
		rank_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		rank_label.custom_minimum_size = Vector2(12, 0)
		rank_label.add_theme_font_size_override("font_size", 10)
		rank_label.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW if row_index == 0 else WorkspaceTheme.TEXT_SECONDARY)
		rank_panel.add_child(rank_label)

		var name_label := Label.new()
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_label.text = target_name
		name_label.add_theme_font_size_override("font_size", 12)
		name_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED if all_paused else WorkspaceTheme.TEXT)
		row.add_child(name_label)

		if is_self:
			row.add_child(_make_badge("自身", WorkspaceTheme.FSM_BLEND))
		if all_paused:
			row.add_child(_make_badge("已暂停", WorkspaceTheme.WARNING))

		var anim_label := Label.new()
		anim_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		anim_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		anim_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		anim_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		anim_label.clip_text = true
		anim_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		anim_label.text = anim_text
		anim_label.add_theme_font_size_override("font_size", 11)
		anim_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		row.add_child(anim_label)

	func _make_badge(text: String, color: Color) -> PanelContainer:
		var pill := PanelContainer.new()
		pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var bg := Color(color.r, color.g, color.b, 0.16)
		var border := Color(color.r, color.g, color.b, 0.48)
		pill.add_theme_stylebox_override("panel", WorkspaceTheme.surface(bg, border, 3, Vector2(4, 0)))
		var lbl := Label.new()
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.text = text
		lbl.add_theme_font_size_override("font_size", 10)
		lbl.add_theme_color_override("font_color", color.lightened(0.22))
		pill.add_child(lbl)
		return pill

	func _refresh_style() -> void:
		var bg := WorkspaceTheme.SURFACE
		var border := WorkspaceTheme.BORDER_SUBTLE
		if is_active:
			bg = WorkspaceTheme.ACCENT_SOFT
			border = WorkspaceTheme.ACCENT
		elif is_hovered:
			bg = WorkspaceTheme.SURFACE_HOVER
			border = WorkspaceTheme.BORDER_STRONG
		add_theme_stylebox_override("panel", WorkspaceTheme.surface(bg, border, 4, Vector2(5, 2)))

	func _on_mouse_entered() -> void:
		is_hovered = true
		_refresh_style()

	func _on_mouse_exited() -> void:
		is_hovered = false
		set_drop_edge(0)
		_refresh_style()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var mb := event as InputEventMouseButton
			if mb.pressed:
				_pressing = true
				_press_pos = mb.position
			elif _pressing:
				_pressing = false
				if mb.position.distance_to(_press_pos) <= CLICK_DRAG_THRESHOLD and is_instance_valid(owner_list):
					owner_list.call("_on_row_clicked", entry)
					accept_event()

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if not is_instance_valid(owner_list):
			return null
		_pressing = false
		owner_list.call("_begin_drag", row_index)
		var preview := PanelContainer.new()
		preview.add_theme_stylebox_override("panel", WorkspaceTheme.elevated_popup_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.ACCENT, 5, Vector2(8, 4)))
		var target_state: State = entry.get("target_state") as State
		var target_id: StringName = entry.get("target_id", &"")
		var label := Label.new()
		label.text = "#%d  %s" % [row_index + 1, _format_state_name(target_state, target_id)]
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
		preview.add_child(label)
		set_drag_preview(preview)
		return {
			"type": DRAG_TYPE,
			"list_id": owner_list.get_instance_id(),
			"index": row_index,
			"target_id": target_id,
		}

	func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
		if not _is_valid_drag(data):
			return false
		var edge := -1 if at_position.y < size.y * 0.5 else 1
		var insert_idx := row_index if edge < 0 else row_index + 1
		owner_list.call("_update_drop_indicator", row_index, edge, insert_idx)
		return true

	func _drop_data(at_position: Vector2, data: Variant) -> void:
		if not _is_valid_drag(data):
			return
		var from_idx := int((data as Dictionary).get("index", -1))
		var insert_idx := row_index if at_position.y < size.y * 0.5 else row_index + 1
		owner_list.call("_commit_drop", from_idx, insert_idx)

	func _is_valid_drag(data: Variant) -> bool:
		return data is Dictionary \
			and (data as Dictionary).get("type", "") == DRAG_TYPE \
			and is_instance_valid(owner_list) \
			and int((data as Dictionary).get("list_id", 0)) == owner_list.get_instance_id()

	func _draw() -> void:
		if drop_edge == 0:
			return
		var y := 1.0 if drop_edge < 0 else size.y - 1.0
		draw_line(Vector2(4.0, y), Vector2(size.x - 4.0, y), WorkspaceTheme.ACCENT, 2.5, true)
		draw_circle(Vector2(5.0, y), 3.0, WorkspaceTheme.ACCENT)
		draw_circle(Vector2(size.x - 5.0, y), 3.0, WorkspaceTheme.ACCENT)

	static func _format_state_name(target_state: State, fallback_id: StringName) -> String:
		if target_state != null and not target_state.display_name.strip_edges().is_empty():
			return target_state.display_name
		return String(fallback_id) if not fallback_id.is_empty() else "未命名状态"

	static func _format_animation_label(target_state: State) -> String:
		if target_state == null:
			return "未绑定动画"
		if target_state.kind == State.Kind.BLEND_2D:
			if target_state.blend_space != null:
				var key := String(target_state.blend_space.blend_key).strip_edges()
				if not key.is_empty():
					return "2D 混合 · %s" % key
				return "2D 混合（%d 个采样点）" % target_state.blend_space.points.size()
			return "2D 混合状态"
		if target_state.action != null and not target_state.action.animation_name.is_empty():
			return String(target_state.action.animation_name)
		return "未绑定动画"


func _init() -> void:
	name = "StateTransitionList"
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _ready() -> void:
	add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, 5, Vector2(6, 5)))
	var shell := VBoxContainer.new()
	shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shell.add_theme_constant_override("separation", 4)
	add_child(shell)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", 6)
	shell.add_child(header)

	var title := Label.new()
	title.text = "动画跳转列表"
	title.theme_type_variation = "SectionTitle"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	header.add_child(title)

	_count_label = Label.new()
	_count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count_label.add_theme_font_size_override("font_size", 11)
	_count_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	header.add_child(_count_label)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "TransitionPriorityRows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 2)
	shell.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.text = "暂无可跳转目标（从画布连线后自动显示）"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", 11)
	_empty_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	_empty_label.visible = false
	shell.add_child(_empty_label)

	_reconnect_definition()
	_refresh()


func _enter_tree() -> void:
	_reconnect_definition()
	if is_instance_valid(_rows_box):
		_refresh()


func _exit_tree() -> void:
	_disconnect_definition()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		_clear_drop_indicators()
		_drag_from_index = -1
		_drop_insert_index = -1
	elif what == NOTIFICATION_PREDELETE:
		_disconnect_definition()


func _definition() -> Definition:
	if not definition_provider.is_valid():
		return null
	return definition_provider.call() as Definition


func _reconnect_definition() -> void:
	var def := _definition()
	if _connected_definition == def and is_instance_valid(_connected_definition) \
			and _connected_definition.changed.is_connected(_on_definition_changed):
		return
	_disconnect_definition()
	if def != null and is_instance_valid(def):
		_connected_definition = def
		if not def.changed.is_connected(_on_definition_changed):
			def.changed.connect(_on_definition_changed, CONNECT_DEFERRED)


func _disconnect_definition() -> void:
	if _connected_definition != null and is_instance_valid(_connected_definition):
		if _connected_definition.changed.is_connected(_on_definition_changed):
			_connected_definition.changed.disconnect(_on_definition_changed)
	_connected_definition = null


func _on_definition_changed() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	_refresh()


func _refresh() -> void:
	if not is_instance_valid(_rows_box):
		return
	_reconnect_definition()
	for child in _rows_box.get_children():
		child.queue_free()
	_entries.clear()
	var def := _definition()
	if state == null or def == null or not state.is_concrete():
		_empty_label.visible = true
		_count_label.text = ""
		return
	_entries = def.reachable_targets_for_state(state.id)
	var active_still_exists := false
	for item in _entries:
		if item.get("target_id", &"") == _active_target_id:
			active_still_exists = true
			break
	if not active_still_exists:
		_active_target_id = &""

	if _entries.is_empty():
		_empty_label.visible = true
		_count_label.text = ""
		return

	_empty_label.visible = false
	_count_label.text = "%d 项 · 拖拽排序" % _entries.size() if _entries.size() > 1 else "1 项"
	for i in range(_entries.size()):
		var item: Dictionary = _entries[i]
		var row := TransitionTargetRow.new()
		row.configure(self, i, item, item.get("target_id", &"") == _active_target_id)
		_rows_box.add_child(row)


func _on_row_clicked(entry: Dictionary) -> void:
	var target_id: StringName = entry.get("target_id", &"")
	_active_target_id = target_id
	if is_instance_valid(_rows_box):
		for child in _rows_box.get_children():
			if child is TransitionTargetRow:
				var row := child as TransitionTargetRow
				row.set_active(row.entry.get("target_id", &"") == _active_target_id)
	if route_focus.is_valid():
		var edge_ids: Array[StringName] = []
		var raw_edges: Variant = entry.get("edge_ids", [])
		if raw_edges is Array:
			for eid in raw_edges:
				edge_ids.append(StringName(eid))
		route_focus.call(edge_ids, target_id)


func _begin_drag(from_index: int) -> void:
	_drag_from_index = from_index
	_drop_insert_index = -1
	_clear_drop_indicators()


func _update_drop_indicator(target_row_index: int, edge: int, insert_index: int) -> void:
	_drop_insert_index = insert_index
	if not is_instance_valid(_rows_box):
		return
	for child in _rows_box.get_children():
		if child is TransitionTargetRow:
			var row := child as TransitionTargetRow
			row.set_drop_edge(edge if row.row_index == target_row_index else 0)


func _clear_drop_indicators() -> void:
	if not is_instance_valid(_rows_box):
		return
	for child in _rows_box.get_children():
		if child is TransitionTargetRow:
			(child as TransitionTargetRow).set_drop_edge(0)


func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary) or (data as Dictionary).get("type", "") != DRAG_TYPE:
		return false
	if int((data as Dictionary).get("list_id", 0)) != get_instance_id():
		return false
	if _entries.is_empty():
		return false
	var last_idx := _entries.size() - 1
	var edge := -1 if at_position.y < size.y * 0.5 else 1
	var target_row := 0 if edge < 0 else last_idx
	var insert_idx := 0 if edge < 0 else _entries.size()
	_update_drop_indicator(target_row, edge, insert_idx)
	return true


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	if not (data is Dictionary) or (data as Dictionary).get("type", "") != DRAG_TYPE:
		return
	if int((data as Dictionary).get("list_id", 0)) != get_instance_id():
		return
	var from_idx := int((data as Dictionary).get("index", -1))
	var insert_idx := _drop_insert_index if _drop_insert_index >= 0 else _entries.size()
	_commit_drop(from_idx, insert_idx)


func _commit_drop(from_index: int, insert_index: int) -> void:
	_clear_drop_indicators()
	_drag_from_index = -1
	_drop_insert_index = -1
	if state == null or not apply_edit.is_valid():
		return
	if from_index < 0 or from_index >= _entries.size():
		return
	var order: Array[StringName] = []
	for item in _entries:
		order.append(StringName(item.get("target_id", &"")))
	var moved_id := order[from_index]
	var target_index := clampi(insert_index, 0, order.size())
	if target_index > from_index:
		target_index -= 1
	if target_index == from_index:
		return
	order.remove_at(from_index)
	order.insert(target_index, moved_id)
	if order == state.transition_priority_order:
		return
	apply_edit.call(state, {"transition_priority_order": order}, "调整动画跳转优先级")
	_refresh()
