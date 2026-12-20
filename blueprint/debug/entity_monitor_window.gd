@tool
extends Window
## Standalone native window wrapper and reusable dockable panel for inspecting a
## selected runtime entity's attributes, blackboard, blueprint variables, tags,
## system states, buffs, and FSM history.

const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const SystemState = preload("res://addons/ability_editor/resources/behaviors/system_state.gd")
const BlackboardPanel = preload("res://addons/ability_editor/blueprint/editor/blackboard_panel.gd")

signal actor_selected(actor_key: String)
signal open_fsm_requested(actor: Dictionary)
signal open_blueprint_requested(actor: Dictionary)


class EntityMonitorPanel extends PanelContainer:
	signal actor_selected(actor_key: String)
	signal open_fsm_requested(actor: Dictionary)
	signal open_blueprint_requested(actor: Dictionary)
	signal pin_toggled(pinned: bool)

	var _actors: Array = []
	var _selected_key: String = ""
	var _pinned: bool = false
	var _show_pin_button: bool = false
	var _filter_text: String = ""
	var _prev_values: Dictionary = {}
	var _changed_until_msec: Dictionary = {}
	var _changed_text: Dictionary = {}
	var _bridge: Object = null
	var _dirty_view: bool = true
	var _last_handled_event_id: int = -1
	var _saved_tab: int = -1
	var _saved_scrolls: Dictionary = {}

	var _status_pill: PanelContainer
	var _status_badge: Label
	var _pin_button: Button
	var _actor_picker: OptionButton
	var _open_fsm_btn: Button
	var _open_bp_btn: Button
	var _summary_panel: PanelContainer
	var _summary_path: Label
	var _summary_state_pill: PanelContainer
	var _summary_state: Label
	var _summary_progress: ProgressBar
	var _summary_time: Label
	var _summary_pills_box: HBoxContainer
	var _tab_strip: PanelContainer
	var _tab_bar: TabBar
	var _filter_input: LineEdit
	var _tabs: TabContainer
	var _attr_tree: Tree
	var _tag_tree: Tree
	var _state_tree: Tree
	var _buff_tree: Tree
	var _buff_hint: Label
	var _history_tree: Tree
	var _history_detail: Label
	var _selected_history_key: String = ""
	var _empty_label: Label
	var _footer_status_dot: ColorRect
	var _footer_status_label: Label
	var _footer_count_label: Label


	func _init() -> void:
		name = "EntityMonitorPanel"
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		custom_minimum_size = Vector2(360, 320)


	func _ready() -> void:
		_build_ui()
		_connect_bridge_signals()
		if not visibility_changed.is_connected(_on_visibility_changed):
			visibility_changed.connect(_on_visibility_changed)
		_sync_actor_picker()
		_refresh_view()


	func _enter_tree() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		_connect_bridge_signals()
		if is_instance_valid(_tabs) and _dirty_view and is_visible_in_tree():
			_sync_actor_picker()
			_refresh_view()


	func _exit_tree() -> void:
		# Transient reparenting fires EXIT_TREE -> ENTER_TREE; preserve actors,
		# bridge reference, selection, and tab state, only closing open popups.
		_hide_popups()


	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			_disconnect_bridge_signals()


	func dispose() -> void:
		_disconnect_bridge_signals()
		_bridge = null


	func set_show_pin_button(show_pin: bool) -> void:
		_show_pin_button = show_pin
		if is_instance_valid(_pin_button):
			_pin_button.visible = show_pin


	func set_pinned(value: bool) -> void:
		_pinned = value
		if is_instance_valid(_pin_button):
			_pin_button.set_pressed_no_signal(value)
			_pin_button.text = "已置顶" if value else "置顶"
			_style_pin_button()


	func set_bridge(bridge: Object) -> void:
		if _bridge == bridge:
			_connect_bridge_signals()
			return
		_disconnect_bridge_signals()
		_bridge = bridge
		_connect_bridge_signals()
		if _bridge != null and is_instance_valid(_bridge):
			var actors: Array = _bridge.get_actors() if _bridge.has_method("get_actors") else []
			var raw_key: Variant = _bridge.get("selected_actor_key")
			var preferred_key := String(raw_key) if raw_key != null else ""
			set_runtime_snapshots(actors, preferred_key)


	func get_bridge() -> Object:
		return _bridge if is_instance_valid(_bridge) else null


	func set_runtime_snapshots(actors: Array, preferred_actor_key: String = "") -> void:
		_actors = actors.duplicate(true)
		if not preferred_actor_key.is_empty():
			for actor in _actors:
				if actor is Dictionary and String(actor.get("key", "")) == preferred_actor_key:
					_selected_key = preferred_actor_key
					break
		var found := false
		for actor in _actors:
			if actor is Dictionary and String(actor.get("key", "")) == _selected_key:
				found = true
				break
		if not found:
			_selected_key = String(_actors[0].get("key", "")) if not _actors.is_empty() and _actors[0] is Dictionary else ""
			_prev_values.clear()
			_changed_until_msec.clear()
			_changed_text.clear()
		_sync_actor_picker()
		if is_instance_valid(_tabs) and (is_visible_in_tree() or (not is_inside_tree() and visible)):
			_refresh_view()
		else:
			_dirty_view = true


	func select_actor(actor_key: String, emit_signal: bool = true) -> void:
		if _selected_key == actor_key: return
		_selected_key = actor_key
		_prev_values.clear()
		_changed_until_msec.clear()
		_changed_text.clear()
		_sync_actor_picker()
		if is_instance_valid(_tabs) and (is_visible_in_tree() or (not is_inside_tree() and visible)):
			_refresh_view()
		else:
			_dirty_view = true
		if emit_signal:
			actor_selected.emit(_selected_key)


	func refresh_now() -> void:
		if _bridge != null and is_instance_valid(_bridge) and _bridge.has_method("get_actors"):
			var raw_key: Variant = _bridge.get("selected_actor_key")
			var preferred_key := String(raw_key) if raw_key != null else ""
			_actors = _bridge.get_actors()
			if _selected_key.is_empty() and not preferred_key.is_empty():
				_selected_key = preferred_key
		_sync_actor_picker()
		_refresh_view()


	func handle_shortcut(event: InputEventKey) -> bool:
		if event == null or not event.pressed or event.echo:
			return false
		if event.keycode == KEY_F and event.is_command_or_control_pressed() and not event.alt_pressed:
			if is_instance_valid(_filter_input):
				_last_handled_event_id = event.get_instance_id()
				_filter_input.grab_focus()
				_filter_input.select_all()
				return true
		if event.keycode == KEY_F5 and not event.ctrl_pressed and not event.meta_pressed and not event.alt_pressed and not event.shift_pressed:
			_last_handled_event_id = event.get_instance_id()
			refresh_now()
			return true
		if event.keycode == KEY_ESCAPE and is_instance_valid(_filter_input) and _filter_input.has_focus() and not _filter_input.text.is_empty():
			_last_handled_event_id = event.get_instance_id()
			_filter_input.clear()
			return true
		return false


	func prepare_for_reparent() -> void:
		_hide_popups()
		if is_instance_valid(_tabs):
			_saved_tab = _tabs.current_tab
		_saved_scrolls.clear()
		for tree_key in _all_trees():
			var tree: Tree = _all_trees()[tree_key]
			if is_instance_valid(tree):
				_saved_scrolls[tree_key] = tree.get_scroll()


	func after_reparent() -> void:
		owner = null
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		theme = WorkspaceTheme.workspace()
		if is_instance_valid(_tabs) and _saved_tab >= 0 and _saved_tab < _tabs.get_tab_count():
			_tabs.current_tab = _saved_tab
			if is_instance_valid(_tab_bar) and _saved_tab < _tab_bar.tab_count:
				_tab_bar.current_tab = _saved_tab
		if _dirty_view and is_visible_in_tree():
			_sync_actor_picker()
			_refresh_view()
		if not _saved_scrolls.is_empty():
			_restore_saved_scrolls.call_deferred()


	func _restore_saved_scrolls() -> void:
		if not is_inside_tree():
			return
		var trees := _all_trees()
		for tree_key in _saved_scrolls:
			var tree: Tree = trees.get(tree_key)
			if not is_instance_valid(tree): continue
			var pos: Vector2 = _saved_scrolls[tree_key]
			for child in tree.get_children(true):
				if child is HScrollBar:
					child.value = pos.x
				elif child is VScrollBar:
					child.value = pos.y
		_saved_scrolls.clear()


	func _all_trees() -> Dictionary:
		return {
			"attr": _attr_tree,
			"tag": _tag_tree,
			"state": _state_tree,
			"buff": _buff_tree,
			"history": _history_tree,
		}


	func _hide_popups() -> void:
		if is_instance_valid(_actor_picker):
			var popup := _actor_picker.get_popup()
			if is_instance_valid(popup):
				popup.hide()


	func _on_visibility_changed() -> void:
		if not is_visible_in_tree():
			_hide_popups()
			return
		if _dirty_view and is_instance_valid(_tabs):
			_sync_actor_picker()
			_refresh_view()


	func _unhandled_key_input(event: InputEvent) -> void:
		if not is_visible_in_tree(): return
		if not event is InputEventKey: return
		if event.get_instance_id() == _last_handled_event_id: return
		if handle_shortcut(event):
			var vp := get_viewport()
			if vp != null: vp.set_input_as_handled()


	func _connect_bridge_signals() -> void:
		if _bridge == null or not is_instance_valid(_bridge): return
		if _bridge.has_signal("snapshots_changed") and not _bridge.is_connected("snapshots_changed", _on_bridge_snapshots_changed):
			_bridge.connect("snapshots_changed", _on_bridge_snapshots_changed)
		if _bridge.has_signal("selected_actor_changed") and not _bridge.is_connected("selected_actor_changed", _on_bridge_selected_actor_changed):
			_bridge.connect("selected_actor_changed", _on_bridge_selected_actor_changed)


	func _disconnect_bridge_signals() -> void:
		if _bridge == null or not is_instance_valid(_bridge): return
		if _bridge.has_signal("snapshots_changed") and _bridge.is_connected("snapshots_changed", _on_bridge_snapshots_changed):
			_bridge.disconnect("snapshots_changed", _on_bridge_snapshots_changed)
		if _bridge.has_signal("selected_actor_changed") and _bridge.is_connected("selected_actor_changed", _on_bridge_selected_actor_changed):
			_bridge.disconnect("selected_actor_changed", _on_bridge_selected_actor_changed)


	func _on_bridge_snapshots_changed(actors: Array) -> void:
		var raw_key: Variant = _bridge.get("selected_actor_key") if is_instance_valid(_bridge) else ""
		var selected_key := String(raw_key) if raw_key != null else ""
		set_runtime_snapshots(actors, selected_key)


	func _on_bridge_selected_actor_changed(actor_key: String) -> void:
		select_actor(actor_key, false)


	func _build_ui() -> void:
		if is_instance_valid(_tabs): return
		theme = WorkspaceTheme.workspace()
		add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))

		var shell := VBoxContainer.new()
		shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		shell.add_theme_constant_override("separation", 0)
		add_child(shell)

		# 1. Sleek Top Header: title + live status pill + actor picker | 打开 FSM / 打开蓝图 / 置顶
		var top_strip := PanelContainer.new()
		top_strip.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 8)))
		shell.add_child(top_strip)

		var header := HBoxContainer.new()
		header.add_theme_constant_override("separation", 8)
		top_strip.add_child(header)

		var heading := Label.new()
		heading.text = "实体监控"
		heading.theme_type_variation = &"TimelineTitle"
		header.add_child(heading)

		_status_pill = PanelContainer.new()
		_status_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_status_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_SUBTLE, Vector2(9, 2)))
		header.add_child(_status_pill)

		_status_badge = Label.new()
		_status_badge.add_theme_font_size_override("font_size", 11)
		_status_badge.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_status_pill.add_child(_status_badge)

		_actor_picker = OptionButton.new()
		_actor_picker.custom_minimum_size = Vector2(160, 28)
		_actor_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_actor_picker.fit_to_longest_item = false
		_actor_picker.clip_text = true
		_actor_picker.item_selected.connect(func(index: int) -> void:
			if index >= 0 and index < _actors.size():
				select_actor(String(_actors[index].get("key", "")), true))
		header.add_child(_actor_picker)

		_open_fsm_btn = Button.new()
		_open_fsm_btn.text = "打开 FSM"
		_open_fsm_btn.focus_mode = Control.FOCUS_NONE
		_open_fsm_btn.custom_minimum_size.y = 28
		_open_fsm_btn.tooltip_text = "在 FSM / 蓝图编辑器中打开该实体的 FSM 并同步高亮"
		_open_fsm_btn.pressed.connect(func() -> void:
			var actor := _current_actor()
			if not actor.is_empty(): open_fsm_requested.emit(actor))
		header.add_child(_open_fsm_btn)

		_open_bp_btn = Button.new()
		_open_bp_btn.text = "打开蓝图"
		_open_bp_btn.focus_mode = Control.FOCUS_NONE
		_open_bp_btn.custom_minimum_size.y = 28
		_open_bp_btn.tooltip_text = "在 FSM / 蓝图编辑器中打开该实体的对象蓝图并同步高亮"
		_open_bp_btn.pressed.connect(func() -> void:
			var actor := _current_actor()
			if not actor.is_empty(): open_blueprint_requested.emit(actor))
		header.add_child(_open_bp_btn)

		_pin_button = Button.new()
		_pin_button.toggle_mode = true
		_pin_button.focus_mode = Control.FOCUS_NONE
		_pin_button.custom_minimum_size.y = 28
		_pin_button.text = "已置顶" if _pinned else "置顶"
		_pin_button.set_pressed_no_signal(_pinned)
		_pin_button.tooltip_text = "保持实体监控窗口位于其他窗口上方"
		_pin_button.visible = _show_pin_button
		_pin_button.toggled.connect(func(value: bool) -> void:
			set_pinned(value)
			pin_toggled.emit(value))
		header.add_child(_pin_button)
		_style_pin_button()

		# 2. Compact Non-Boxy Summary Band (path | 当前状态 pill | slim progress + time | tag pills)
		_summary_panel = PanelContainer.new()
		_summary_panel.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 7)))
		shell.add_child(_summary_panel)

		var sum_row := HBoxContainer.new()
		sum_row.add_theme_constant_override("separation", 10)
		_summary_panel.add_child(sum_row)

		_summary_path = Label.new()
		_summary_path.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_summary_path.add_theme_font_size_override("font_size", 11)
		_summary_path.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_summary_path.clip_text = true
		_summary_path.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_summary_path.custom_minimum_size.x = 120
		_summary_path.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sum_row.add_child(_summary_path)

		var sum_sep := VSeparator.new()
		sum_sep.custom_minimum_size.y = 14
		sum_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sum_row.add_child(sum_sep)

		_summary_state_pill = PanelContainer.new()
		_summary_state_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_summary_state_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45), Vector2(9, 2)))
		sum_row.add_child(_summary_state_pill)

		_summary_state = Label.new()
		_summary_state.add_theme_font_size_override("font_size", 11)
		_summary_state.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
		_summary_state_pill.add_child(_summary_state)

		_summary_progress = ProgressBar.new()
		_summary_progress.custom_minimum_size = Vector2(96, 6)
		_summary_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_summary_progress.max_value = 100.0
		_summary_progress.show_percentage = false
		_summary_progress.add_theme_stylebox_override("background", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2.ZERO))
		_summary_progress.add_theme_stylebox_override("fill", WorkspaceTheme.surface(WorkspaceTheme.ACCENT, Color.TRANSPARENT, 3, Vector2.ZERO))
		sum_row.add_child(_summary_progress)

		_summary_time = Label.new()
		_summary_time.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_summary_time.add_theme_font_size_override("font_size", 11)
		_summary_time.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		sum_row.add_child(_summary_time)

		_summary_pills_box = HBoxContainer.new()
		_summary_pills_box.add_theme_constant_override("separation", 6)
		_summary_pills_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sum_row.add_child(_summary_pills_box)

		# 3. Clean Tab Strip with Godot-blue active underline + inline filter input
		_tab_strip = PanelContainer.new()
		_tab_strip.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 0)))
		shell.add_child(_tab_strip)

		var tab_row := HBoxContainer.new()
		tab_row.add_theme_constant_override("separation", 10)
		_tab_strip.add_child(tab_row)

		_tab_bar = TabBar.new()
		_tab_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_tab_bar.tab_alignment = TabBar.ALIGNMENT_LEFT
		_tab_bar.clip_tabs = true
		_style_underline_tab_bar(_tab_bar)
		for title_text in ["属性与黑板", "当前 TAG (0)", "动作阶段 (0)", "Buff (0)", "FSM 历史 (0)"]:
			_tab_bar.add_tab(title_text)
		_tab_bar.tab_changed.connect(func(idx: int) -> void:
			if is_instance_valid(_tabs) and idx >= 0 and idx < _tabs.get_tab_count():
				_tabs.current_tab = idx)
		tab_row.add_child(_tab_bar)

		var filter_wrap := MarginContainer.new()
		filter_wrap.add_theme_constant_override("margin_top", 5)
		filter_wrap.add_theme_constant_override("margin_bottom", 5)
		tab_row.add_child(filter_wrap)

		_filter_input = LineEdit.new()
		_filter_input.custom_minimum_size = Vector2(210, 28)
		_filter_input.placeholder_text = "过滤字段、Tag 或历史记录..."
		_filter_input.clear_button_enabled = true
		_filter_input.text_changed.connect(func(text: String) -> void:
			_filter_text = text.strip_edges().to_lower()
			_refresh_view())
		filter_wrap.add_child(_filter_input)

		# 4. Padded Body Area (Empty State or Recessed Hairline Live Tables)
		var margin := MarginContainer.new()
		margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
		margin.add_theme_constant_override("margin_left", 12)
		margin.add_theme_constant_override("margin_right", 12)
		margin.add_theme_constant_override("margin_top", 10)
		margin.add_theme_constant_override("margin_bottom", 10)
		shell.add_child(margin)

		var root := VBoxContainer.new()
		root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		root.size_flags_vertical = Control.SIZE_EXPAND_FILL
		root.add_theme_constant_override("separation", 8)
		margin.add_child(root)

		_empty_label = Label.new()
		_empty_label.text = "当前没有运行中的实体。\n启动游戏（F5 / F6）后将自动同步场景中全部实体的属性、黑板、Tag、系统状态、Buff 与 FSM 数据。"
		_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_empty_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_empty_label.theme_type_variation = &"TimelineMutedLabel"
		root.add_child(_empty_label)

		_tabs = TabContainer.new()
		_tabs.tabs_visible = false
		_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_tabs.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		root.add_child(_tabs)

		# Tab 0: Attributes & Blackboard (5 columns matching neutral studio table)
		var attr_page := VBoxContainer.new()
		attr_page.name = "属性与黑板"
		_tabs.add_child(attr_page)
		_attr_tree = _make_tree(["字段名", "来源", "类型", "当前运行值", "变化"], [1.8, 1.2, 0.85, 1.3, 1.25])
		_attr_tree.set_column_title_alignment(3, HORIZONTAL_ALIGNMENT_RIGHT)
		_attr_tree.set_column_title_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
		attr_page.add_child(_attr_tree)

		# Tab 1: Active Tags
		var tag_page := VBoxContainer.new()
		tag_page.name = "当前 TAG"
		_tabs.add_child(tag_page)
		_tag_tree = _make_tree(["Tag 名称", "来源 / 稳定 ID", "引用计数"], [2.0, 2.2, 0.8])
		_tag_tree.set_column_title_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
		tag_page.add_child(_tag_tree)

		# Tab 2: Active System States / Action Phases
		var state_page := VBoxContainer.new()
		state_page.name = "动作阶段"
		_tabs.add_child(state_page)
		_state_tree = _make_tree(["系统状态 / 动作阶段", "说明", "引用计数"], [1.5, 2.7, 0.8])
		_state_tree.set_column_title_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
		state_page.add_child(_state_tree)

		# Tab 3: Buffs
		var buff_page := VBoxContainer.new()
		buff_page.name = "Buff"
		buff_page.add_theme_constant_override("separation", 8)
		_tabs.add_child(buff_page)
		_buff_tree = _make_tree(["Buff 名称", "层数", "剩余 / 总时长", "来源 / 说明"], [1.8, 0.7, 1.3, 2.2])
		buff_page.add_child(_buff_tree)
		_buff_hint = Label.new()
		_buff_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_buff_hint.theme_type_variation = &"TimelineMutedLabel"
		_buff_hint.text = "提示：在实体或能力组件上实现 get_debug_buffs() -> Array[Dictionary]（字段：id, name, stacks, remaining, duration, source, description, is_debuff）即可在此实时显示 Buff。"
		buff_page.add_child(_buff_hint)

		# Tab 4: FSM History
		var hist_page := VBoxContainer.new()
		hist_page.name = "FSM 历史"
		hist_page.add_theme_constant_override("separation", 8)
		_tabs.add_child(hist_page)
		_history_tree = _make_tree(["序号", "状态 / 动作", "持续", "满足条件（进入跳转）", "离开方式"], [0.65, 1.5, 0.7, 2.5, 1.15])
		_history_tree.select_mode = Tree.SELECT_ROW
		_history_tree.item_selected.connect(_on_history_row_selected)
		hist_page.add_child(_history_tree)

		var detail_panel := PanelContainer.new()
		detail_panel.add_theme_stylebox_override("panel", WorkspaceTheme.tonal_footer_surface(Vector2(12, 10)))
		hist_page.add_child(detail_panel)
		_history_detail = Label.new()
		_history_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_history_detail.add_theme_font_size_override("font_size", 12)
		_history_detail.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		_history_detail.text = "点击上方任意历史动作，可查看完整的进入条件与跳出条件。"
		detail_panel.add_child(_history_detail)

		# 5. Bottom Status Strip
		var footer := PanelContainer.new()
		var footer_box := WorkspaceTheme.tonal_footer_surface(Vector2(12, 6))
		footer_box.bg_color = WorkspaceTheme.BG_DEEP
		footer_box.set_corner_radius_all(0)
		footer.add_theme_stylebox_override("panel", footer_box)
		shell.add_child(footer)

		var footer_row := HBoxContainer.new()
		footer_row.add_theme_constant_override("separation", 7)
		footer.add_child(footer_row)

		_footer_status_dot = ColorRect.new()
		_footer_status_dot.custom_minimum_size = Vector2(7, 7)
		_footer_status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_footer_status_dot.color = WorkspaceTheme.MUTED
		footer_row.add_child(_footer_status_dot)

		_footer_status_label = Label.new()
		_footer_status_label.add_theme_font_size_override("font_size", 11)
		_footer_status_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_footer_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_footer_status_label.text = "等待运行会话 · F5 手动刷新"
		footer_row.add_child(_footer_status_label)

		_footer_count_label = Label.new()
		_footer_count_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_footer_count_label.add_theme_font_size_override("font_size", 11)
		_footer_count_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		_footer_count_label.text = ""
		footer_row.add_child(_footer_count_label)


	func _style_pin_button() -> void:
		if not is_instance_valid(_pin_button): return
		if _pinned:
			_pin_button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.55), WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
			_pin_button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
			_pin_button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG.lightened(0.08), WorkspaceTheme.ACCENT_GLOW, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
			_pin_button.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
			_pin_button.add_theme_color_override("font_pressed_color", WorkspaceTheme.ACCENT_GLOW)
		else:
			_pin_button.remove_theme_stylebox_override("normal")
			_pin_button.remove_theme_stylebox_override("pressed")
			_pin_button.remove_theme_stylebox_override("hover")
			_pin_button.remove_theme_color_override("font_color")
			_pin_button.remove_theme_color_override("font_pressed_color")


	func _style_underline_tab_bar(bar: TabBar) -> void:
		var sel := StyleBoxFlat.new()
		sel.bg_color = Color.TRANSPARENT
		sel.border_color = WorkspaceTheme.ACCENT
		sel.border_width_bottom = 2
		sel.border_width_top = 0
		sel.border_width_left = 0
		sel.border_width_right = 0
		sel.content_margin_left = 10
		sel.content_margin_right = 10
		sel.content_margin_top = 9
		sel.content_margin_bottom = 8

		var unsel := StyleBoxFlat.new()
		unsel.bg_color = Color.TRANSPARENT
		unsel.set_border_width_all(0)
		unsel.content_margin_left = 10
		unsel.content_margin_right = 10
		unsel.content_margin_top = 9
		unsel.content_margin_bottom = 10

		var hov := unsel.duplicate() as StyleBoxFlat
		hov.bg_color = Color(1.0, 1.0, 1.0, 0.03)

		bar.add_theme_stylebox_override("tab_selected", sel)
		bar.add_theme_stylebox_override("tab_unselected", unsel)
		bar.add_theme_stylebox_override("tab_hovered", hov)
		bar.add_theme_stylebox_override("tab_focus", StyleBoxEmpty.new())
		bar.add_theme_color_override("font_selected_color", WorkspaceTheme.TEXT)
		bar.add_theme_color_override("font_unselected_color", WorkspaceTheme.MUTED)
		bar.add_theme_color_override("font_hovered_color", WorkspaceTheme.TEXT_SECONDARY)
		bar.add_theme_font_size_override("font_size", 12)


	func _make_tree(headers: Array, ratios: Array) -> Tree:
		var tree := Tree.new()
		tree.hide_root = true
		tree.columns = headers.size()
		tree.column_titles_visible = true
		tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
		tree.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_LG, Vector2.ZERO))

		var hdr_box := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 7))
		tree.add_theme_stylebox_override("title_button_normal", hdr_box)
		tree.add_theme_stylebox_override("title_button_hover", hdr_box)
		tree.add_theme_stylebox_override("title_button_pressed", hdr_box)
		tree.add_theme_color_override("title_button_color", WorkspaceTheme.TEXT_SECONDARY)
		tree.add_theme_color_override("guide_color", WorkspaceTheme.BORDER_SUBTLE)
		tree.add_theme_constant_override("draw_guides", 1)
		tree.add_theme_constant_override("draw_relationship_lines", 0)
		tree.add_theme_constant_override("v_separation", 9)
		tree.add_theme_constant_override("h_separation", 8)
		tree.add_theme_constant_override("inner_item_margin_left", 10)
		tree.add_theme_constant_override("inner_item_margin_right", 10)

		for i in range(headers.size()):
			tree.set_column_title(i, String(headers[i]))
			tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
			tree.set_column_expand(i, true)
			tree.set_column_expand_ratio(i, int(round(float(ratios[i]) * 10.0)))
		return tree


	func _sync_actor_picker() -> void:
		if not is_instance_valid(_actor_picker): return
		_actor_picker.clear()
		if _actors.is_empty():
			_actor_picker.add_item("暂无运行中的实体")
			_actor_picker.disabled = true
			return
		_actor_picker.disabled = false
		for i in range(_actors.size()):
			var actor: Dictionary = _actors[i]
			var fsm_state: Dictionary = actor.get("fsm_state", {})
			var state_name := String(fsm_state.get("current_state_name", ""))
			var caption := String(actor.get("name", actor.get("path", "实体")))
			if not state_name.is_empty():
				caption += " · " + state_name
			if bool(actor.get("paused", false)):
				caption += "（暂停）"
			_actor_picker.add_item(caption)
			_actor_picker.set_item_tooltip(i, String(actor.get("path", "")))
			if String(actor.get("key", "")) == _selected_key:
				_actor_picker.select(i)


	func _current_actor() -> Dictionary:
		for actor in _actors:
			if actor is Dictionary and String(actor.get("key", "")) == _selected_key:
				return actor
		return {}


	func _set_status_pill_style(accent: Color, bg_tint: Color, active: bool) -> void:
		if is_instance_valid(_status_badge):
			_status_badge.add_theme_color_override("font_color", accent)
		if is_instance_valid(_status_pill):
			var bg := bg_tint if active else WorkspaceTheme.SURFACE_ELEVATED
			var border := Color(accent.r, accent.g, accent.b, 0.38) if active else WorkspaceTheme.BORDER_SUBTLE
			_status_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(bg, border, Vector2(9, 2)))


	func _rebuild_summary_pills(tags: Array, fsm_state: Dictionary) -> void:
		if not is_instance_valid(_summary_pills_box): return
		for child in _summary_pills_box.get_children():
			_summary_pills_box.remove_child(child)
			child.queue_free()

		var shown := 0
		for entry in tags:
			if shown >= 2: break
			if not entry is Dictionary: continue
			var tname := String(entry.get("name", entry.get("id", "")))
			if tname.is_empty(): continue
			_add_summary_pill(tname, WorkspaceTheme.PURPLE, Color("221F35"))
			shown += 1

		var grounded := bool(fsm_state.get("on_ground", false))
		_add_summary_pill("Grounded" if grounded else "Airborne", WorkspaceTheme.SUCCESS if grounded else WorkspaceTheme.WARNING, WorkspaceTheme.SUCCESS_SOFT if grounded else WorkspaceTheme.WARNING_SOFT)

		var buffered := String(fsm_state.get("buffered_input", ""))
		if not buffered.is_empty():
			_add_summary_pill("预输入: " + buffered, WorkspaceTheme.WARNING, WorkspaceTheme.WARNING_SOFT)
		elif tags.size() > 2:
			_add_summary_pill("+%d" % (tags.size() - 2), WorkspaceTheme.TEXT_SECONDARY, WorkspaceTheme.SURFACE_ELEVATED)


	func _add_summary_pill(text: String, fg: Color, bg: Color) -> void:
		var pill := PanelContainer.new()
		pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(bg, Color(fg.r, fg.g, fg.b, 0.42), Vector2(8, 2)))
		var lbl := Label.new()
		lbl.text = text
		lbl.add_theme_font_size_override("font_size", 11)
		lbl.add_theme_color_override("font_color", fg)
		pill.add_child(lbl)
		_summary_pills_box.add_child(pill)


	func _refresh_view() -> void:
		if not is_instance_valid(_tabs): return
		_dirty_view = false
		var actor := _current_actor()
		var has_actor := not actor.is_empty()
		_summary_panel.visible = has_actor
		_tab_strip.visible = has_actor
		_tabs.visible = has_actor
		_empty_label.visible = not has_actor
		_open_fsm_btn.disabled = not has_actor
		_open_bp_btn.disabled = not has_actor or String(actor.get("object_blueprint", "")).is_empty()
		if not has_actor:
			_status_badge.text = "● 未连接"
			_set_status_pill_style(WorkspaceTheme.MUTED, WorkspaceTheme.SURFACE_ELEVATED, false)
			if is_instance_valid(_footer_status_dot): _footer_status_dot.color = WorkspaceTheme.MUTED
			if is_instance_valid(_footer_status_label): _footer_status_label.text = "未连接运行实例 · 启动游戏后自动同步 (F5 手动刷新)"
			if is_instance_valid(_footer_count_label): _footer_count_label.text = ""
			return

		var paused := bool(actor.get("paused", false))
		_status_badge.text = ("⏸ 已暂停 · %d 实例" if paused else "● 运行中 · %d 实例") % _actors.size()
		_set_status_pill_style(WorkspaceTheme.WARNING if paused else WorkspaceTheme.SUCCESS, WorkspaceTheme.WARNING_SOFT if paused else WorkspaceTheme.SUCCESS_SOFT, true)

		var fsm_state: Dictionary = actor.get("fsm_state", {})
		var action: Dictionary = fsm_state.get("action", {})
		var tags: Array = actor.get("tags", [])
		var sys_states: Array = actor.get("system_states", [])
		var buffs: Array = actor.get("buffs", [])
		var recent: Array = fsm_state.get("recent_actions", [])

		var actor_path := String(actor.get("path", actor.get("name", "实体")))
		_summary_path.text = actor_path
		_summary_path.tooltip_text = actor_path

		var state_name := String(fsm_state.get("current_state_name", fsm_state.get("current_state", "未运行")))
		var action_name := String(action.get("name", ""))
		var state_caption := "%s (%s)" % [state_name, action_name] if not action_name.is_empty() and action_name != state_name else state_name
		_summary_state.text = "当前状态: %s" % state_caption

		if bool(action.get("has_action", false)):
			var frame_val := float(action.get("frame", 0.0))
			var total_frames := int(action.get("total_frames", 0))
			var progress := clampf(float(action.get("progress", 0.0)), 0.0, 1.0)
			var elapsed := float(fsm_state.get("state_elapsed", 0.0))
			_summary_progress.value = progress * 100.0
			_summary_time.text = "%.2fs (帧 %d/%d)" % [elapsed, roundi(frame_val), total_frames]
		else:
			_summary_progress.value = 100.0 if bool(fsm_state.get("running", false)) else 0.0
			_summary_time.text = "驻留 %.2fs" % float(fsm_state.get("state_elapsed", 0.0))

		_rebuild_summary_pills(tags, fsm_state)

		var attr_stats := _populate_attributes_tree(actor)
		var attr_count: int = attr_stats.total
		var changed_count: int = attr_stats.changed
		_populate_tags_and_states(tags, sys_states)
		_populate_buffs(buffs)
		_populate_history(fsm_state, recent)

		if is_instance_valid(_tab_bar):
			_tab_bar.set_tab_title(0, "属性与黑板")
			_tab_bar.set_tab_title(1, "当前 TAG (%d)" % tags.size())
			_tab_bar.set_tab_title(2, "动作阶段 (%d)" % sys_states.size())
			_tab_bar.set_tab_title(3, "Buff (%d)" % buffs.size())
			_tab_bar.set_tab_title(4, "FSM 历史 (%d)" % recent.size())

		if is_instance_valid(_footer_status_dot):
			_footer_status_dot.color = WorkspaceTheme.WARNING if paused else WorkspaceTheme.SUCCESS
		if is_instance_valid(_footer_status_label):
			_footer_status_label.text = "已连接本地运行实例 · %s (F5 手动刷新)" % ("已暂停" if paused else "自动刷新中")
		if is_instance_valid(_footer_count_label):
			if changed_count > 0:
				_footer_count_label.text = "共 %d 项 · %d 项刚更新" % [attr_count, changed_count]
			else:
				_footer_count_label.text = "共 %d 项" % attr_count


	func _matches_filter(a: String, b: String = "", c: String = "") -> bool:
		if _filter_text.is_empty(): return true
		return a.to_lower().contains(_filter_text) or b.to_lower().contains(_filter_text) or c.to_lower().contains(_filter_text)


	func _track_value_change(key: String, value_str: String) -> Dictionary:
		var now := Time.get_ticks_msec()
		if _prev_values.has(key) and String(_prev_values[key]) != value_str:
			var prev := String(_prev_values[key])
			_changed_until_msec[key] = now + 900
			if prev.is_valid_float() and value_str.is_valid_float() and (prev.contains(".") or value_str.contains(".")):
				var delta := value_str.to_float() - prev.to_float()
				var sign_prefix := "+" if delta >= 0.0 else ""
				_changed_text[key] = "%s%.2f (刚更新)" % [sign_prefix, delta]
			else:
				_changed_text[key] = "%s → %s (刚更新)" % [prev, value_str]
		_prev_values[key] = value_str
		var active := int(_changed_until_msec.get(key, 0)) > now
		return {"changed": active, "delta": String(_changed_text.get(key, "")) if active else ""}


	func _style_attr_row(row: TreeItem, field_name: String, source_text: String, type_text: String, value_text: String, change_info: Dictionary, source_color: Color = WorkspaceTheme.TEXT_SECONDARY) -> void:
		var mono := WorkspaceTheme.mono_font()
		var is_changed := bool(change_info.get("changed", false))
		var delta_text := String(change_info.get("delta", ""))

		row.set_text(0, field_name)
		row.set_text(1, source_text)
		row.set_text(2, type_text if not type_text.is_empty() else "—")
		row.set_text(3, value_text)
		row.set_text(4, delta_text if is_changed else "—")

		row.set_custom_font(0, mono)
		row.set_custom_font(3, mono)
		row.set_text_alignment(3, HORIZONTAL_ALIGNMENT_RIGHT)
		row.set_text_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)

		row.set_custom_color(0, WorkspaceTheme.TEXT)
		row.set_custom_color(1, source_color)
		row.set_custom_color(2, WorkspaceTheme.MUTED)

		var val_color := WorkspaceTheme.TEXT
		if is_changed:
			val_color = WorkspaceTheme.ACCENT_GLOW
		elif value_text == "true":
			val_color = WorkspaceTheme.SUCCESS
		elif value_text == "false" or value_text == "—":
			val_color = WorkspaceTheme.MUTED
		row.set_custom_color(3, val_color)
		row.set_custom_color(4, WorkspaceTheme.ACCENT if is_changed else WorkspaceTheme.DISABLED)

		if is_changed:
			var hl := Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.11)
			for c in range(5):
				row.set_custom_bg_color(c, hl)


	func _populate_attributes_tree(actor: Dictionary) -> Dictionary:
		_attr_tree.clear()
		var root := _attr_tree.create_item()
		var total := 0
		var changed := 0

		# 1. Builtin & custom attributes
		var attrs: Array = actor.get("attributes", [])
		for entry in attrs:
			if not entry is Dictionary: continue
			var cat := String(entry.get("category", "自定义属性"))
			var attr_name := String(entry.get("name", ""))
			var val := String(entry.get("value", ""))
			var max_val := String(entry.get("max", ""))
			var type_str := String(entry.get("type", ""))
			var display_val := "%s / %s" % [val, max_val] if not max_val.is_empty() else val
			if not _matches_filter(attr_name, cat, display_val): continue
			var row := _attr_tree.create_item(root)
			var ch := _track_value_change("attr:" + cat + ":" + attr_name, display_val)
			if ch.changed: changed += 1
			_style_attr_row(row, attr_name, cat, type_str, display_val, ch, WorkspaceTheme.TEXT_SECONDARY)
			total += 1

		# 2. Shared Blackboard fields
		var bb_meta: Array = actor.get("blackboard_meta", [])
		for field in bb_meta:
			if not field is Dictionary: continue
			var key := String(field.get("key", ""))
			var val_text := BlackboardPanel.value_text(field.get("value")) if field.get("value") != null else "—"
			var type_label := Types.type_name(int(field.get("type", TYPE_NIL)))
			var writable := bool(field.get("writable", true))
			var src_label := "共享黑板" if writable else "角色反馈"
			var display_key := key if writable else (key + " (只读)")
			if not _matches_filter(key, src_label + " " + type_label, val_text): continue
			var row := _attr_tree.create_item(root)
			var ch := _track_value_change("bb:" + key, val_text)
			if ch.changed: changed += 1
			_style_attr_row(row, display_key, src_label, type_label, val_text, ch, WorkspaceTheme.TEXT_SECONDARY)
			total += 1

		# 3. Blueprint private variables (object + active action intervals)
		var bp: Dictionary = actor.get("blueprint", {})
		var role_vars: Dictionary = bp.get("role_variables", {})
		for key in role_vars:
			var val_text := BlackboardPanel.value_text(role_vars[key])
			if not _matches_filter(String(key), "蓝图变量 对象蓝图私有", val_text): continue
			var row := _attr_tree.create_item(root)
			var ch := _track_value_change("bp:role:" + String(key), val_text)
			if ch.changed: changed += 1
			_style_attr_row(row, String(key), "蓝图变量", Types.type_name(typeof(role_vars[key])), val_text, ch, WorkspaceTheme.ACCENT)
			total += 1
		for active_act in bp.get("active_actions", []):
			if not active_act is Dictionary: continue
			var gid := String(active_act.get("graph_id", "动作图"))
			var vars: Dictionary = active_act.get("variables", {})
			for key in vars:
				var val_text := BlackboardPanel.value_text(vars[key])
				var src := "动作图 · %s" % gid
				if not _matches_filter(String(key), src, val_text): continue
				var row := _attr_tree.create_item(root)
				var ch := _track_value_change("bp:" + src + ":" + String(key), val_text)
				if ch.changed: changed += 1
				_style_attr_row(row, String(key), src, Types.type_name(typeof(vars[key])), val_text, ch, WorkspaceTheme.PURPLE)
				total += 1

		# 4. Capabilities summary
		var caps: Array = actor.get("capabilities", [])
		if not caps.is_empty():
			var cap_text := ", ".join(PackedStringArray(caps))
			if _matches_filter("能力组件", "capabilities", cap_text):
				var row := _attr_tree.create_item(root)
				_style_attr_row(row, "Capabilities", "能力组件", "%d 个" % caps.size(), cap_text, {"changed": false, "delta": ""}, WorkspaceTheme.MUTED)
				total += 1

		if total == 0:
			var empty := _attr_tree.create_item(root)
			empty.set_text(0, "没有匹配当前过滤条件的字段")
			empty.set_custom_color(0, WorkspaceTheme.MUTED)

		return {"total": total, "changed": changed}


	func _populate_tags_and_states(tags: Array, sys_states: Array) -> void:
		var mono := WorkspaceTheme.mono_font()
		_tag_tree.clear()
		var tag_root := _tag_tree.create_item()
		var shown_tags := 0
		for entry in tags:
			if not entry is Dictionary: continue
			var tname := String(entry.get("name", entry.get("id", "")))
			var tid := String(entry.get("id", ""))
			var src := String(entry.get("source", "标签"))
			var detail := "%s · %s" % [src, tid] if tid != tname and not tid.is_empty() else src
			if not _matches_filter(tname, detail, tid): continue
			var row := _tag_tree.create_item(tag_root)
			row.set_text(0, tname)
			row.set_text(1, detail)
			row.set_text(2, "×%d" % int(entry.get("count", 1)))
			row.set_custom_font(1, mono)
			row.set_custom_font(2, mono)
			row.set_text_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
			row.set_custom_color(0, WorkspaceTheme.TEXT)
			row.set_custom_color(1, WorkspaceTheme.MUTED)
			row.set_custom_color(2, WorkspaceTheme.ACCENT)
			shown_tags += 1
		if shown_tags == 0:
			var empty := _tag_tree.create_item(tag_root)
			empty.set_text(0, "当前没有激活的 Tag")
			empty.set_custom_color(0, WorkspaceTheme.MUTED)

		_state_tree.clear()
		var state_root := _state_tree.create_item()
		var shown_states := 0
		for entry in sys_states:
			if not entry is Dictionary: continue
			var state_enum := int(entry.get("state", -1))
			var sname := String(entry.get("name", SystemState.state_name(state_enum)))
			var desc := SystemState.state_description(state_enum)
			if not _matches_filter(sname, desc): continue
			var row := _state_tree.create_item(state_root)
			row.set_text(0, sname)
			row.set_text(1, desc)
			row.set_text(2, "×%d" % int(entry.get("count", 1)))
			row.set_custom_font(2, mono)
			row.set_text_alignment(2, HORIZONTAL_ALIGNMENT_RIGHT)
			row.set_tooltip_text(1, desc)
			row.set_custom_color(0, WorkspaceTheme.SUCCESS)
			row.set_custom_color(1, WorkspaceTheme.TEXT_SECONDARY)
			row.set_custom_color(2, WorkspaceTheme.SAGE)
			shown_states += 1
		if shown_states == 0:
			var empty := _state_tree.create_item(state_root)
			empty.set_text(0, "当前没有激活的系统状态")
			empty.set_custom_color(0, WorkspaceTheme.MUTED)


	func _populate_buffs(buffs: Array) -> void:
		var mono := WorkspaceTheme.mono_font()
		_buff_tree.clear()
		var root := _buff_tree.create_item()
		var shown := 0
		for entry in buffs:
			if not entry is Dictionary: continue
			var bname := String(entry.get("name", entry.get("id", "Buff")))
			var stacks := int(entry.get("stacks", 1))
			var remaining := float(entry.get("remaining", -1.0))
			var duration := float(entry.get("duration", 0.0))
			var source := String(entry.get("source", ""))
			var desc := String(entry.get("description", ""))
			var detail := source if desc.is_empty() else ("%s · %s" % [source, desc] if not source.is_empty() else desc)
			if not _matches_filter(bname, detail): continue
			var time_text := "永久"
			if remaining >= 0.0:
				time_text = "%.1fs / %.1fs" % [remaining, duration] if duration > 0.0 else "%.1fs" % remaining
			var row := _buff_tree.create_item(root)
			row.set_text(0, bname)
			row.set_text(1, "%d 层" % stacks)
			row.set_text(2, time_text)
			row.set_text(3, detail if not detail.is_empty() else "—")
			row.set_custom_font(2, mono)
			row.set_custom_color(0, WorkspaceTheme.DANGER if bool(entry.get("is_debuff", false)) else WorkspaceTheme.SUCCESS)
			row.set_custom_color(1, WorkspaceTheme.WARNING)
			row.set_custom_color(2, WorkspaceTheme.ACCENT_GLOW)
			row.set_custom_color(3, WorkspaceTheme.TEXT_SECONDARY)
			shown += 1
		if shown == 0:
			var empty := _buff_tree.create_item(root)
			empty.set_text(0, "暂无生效中的 Buff")
			empty.set_custom_color(0, WorkspaceTheme.MUTED)


	func _populate_history(fsm_state: Dictionary, recent: Array) -> void:
		var mono := WorkspaceTheme.mono_font()
		_history_tree.clear()
		if not _selected_history_key is String: _selected_history_key = ""
		var root := _history_tree.create_item()
		var selected_detail := ""
		var first_detail := ""
		# Show current running action at top
		var cur_name := str(fsm_state.get("current_state_name", ""))
		if not cur_name.is_empty():
			var action: Dictionary = fsm_state.get("action", {})
			var act_name := str(action.get("name", ""))
			var state_col := "%s (%s)" % [cur_name, act_name] if not act_name.is_empty() and act_name != cur_name else cur_name
			var entry_from := str(fsm_state.get("current_entry_from", ""))
			var entry_cond := str(fsm_state.get("current_entry_condition", "初始状态"))
			if entry_cond.is_empty(): entry_cond = "初始状态"
			var cond_col := ("← %s：%s" % [entry_from, entry_cond]) if not entry_from.is_empty() else entry_cond
			var detail := _format_history_detail(cur_name, act_name, entry_from, entry_cond, "", "", "播放中")
			if _matches_filter(state_col, cond_col, "当前"):
				var cur_row := _history_tree.create_item(root)
				cur_row.set_metadata(0, {"key": "current", "detail": detail})
				cur_row.set_text(0, "▶ 当前")
				cur_row.set_text(1, state_col)
				cur_row.set_text(2, "%.2fs" % float(fsm_state.get("state_elapsed", 0.0)))
				cur_row.set_text(3, cond_col)
				cur_row.set_text(4, "播放中")
				cur_row.set_custom_font(2, mono)
				cur_row.set_custom_color(0, WorkspaceTheme.SUCCESS)
				cur_row.set_custom_color(1, WorkspaceTheme.SUCCESS)
				cur_row.set_custom_color(3, WorkspaceTheme.WARNING)
				var active_bg := Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.08)
				for c in range(5):
					cur_row.set_custom_bg_color(c, active_bg)
					cur_row.set_tooltip_text(c, detail)
				if first_detail.is_empty(): first_detail = detail
				if _selected_history_key == "current":
					cur_row.select(0)
					selected_detail = detail
		# Show historical actions (newest first for rapid debugging scan)
		for i in range(recent.size() - 1, -1, -1):
			var entry: Dictionary = recent[i]
			if not entry is Dictionary: continue
			var st_name := str(entry.get("state_name", entry.get("state_id", "")))
			var act_name := str(entry.get("action_name", ""))
			var state_col := "%s (%s)" % [st_name, act_name] if not act_name.is_empty() and act_name != st_name else st_name
			var entry_from := str(entry.get("entry_from_state", ""))
			var entry_cond := str(entry.get("entry_condition", "初始状态"))
			if entry_cond.is_empty(): entry_cond = "初始状态"
			var cond_col := ("← %s：%s" % [entry_from, entry_cond]) if not entry_from.is_empty() else entry_cond
			var reason := str(entry.get("exit_reason", ""))
			var exit_to := str(entry.get("exit_to_state", ""))
			var exit_cond := str(entry.get("exit_condition", ""))
			var exit_col := _reason_label(reason)
			if not exit_to.is_empty():
				exit_col += " → " + exit_to
			if not _matches_filter(state_col, cond_col, exit_cond + " " + exit_col): continue
			var row_key := "%s:%.3f" % [str(entry.get("state_id", "")), float(entry.get("entered_time", 0.0))]
			var detail := _format_history_detail(st_name, act_name, entry_from, entry_cond, exit_to, exit_cond, _reason_label(reason))
			var row := _history_tree.create_item(root)
			row.set_metadata(0, {"key": row_key, "detail": detail})
			row.set_text(0, "#%d" % (recent.size() - i))
			row.set_text(1, state_col)
			row.set_text(2, "%.2fs" % float(entry.get("duration", 0.0)))
			row.set_text(3, cond_col)
			row.set_text(4, exit_col)
			row.set_custom_font(0, mono)
			row.set_custom_font(2, mono)
			row.set_custom_color(0, WorkspaceTheme.MUTED)
			row.set_custom_color(3, WorkspaceTheme.WARNING if not entry_from.is_empty() else WorkspaceTheme.MUTED)
			row.set_custom_color(4, WorkspaceTheme.SAGE if not exit_to.is_empty() else WorkspaceTheme.MUTED)
			for c in range(5):
				row.set_tooltip_text(c, detail)
			if first_detail.is_empty(): first_detail = detail
			if _selected_history_key == row_key:
				row.select(0)
				selected_detail = detail
		if is_instance_valid(_history_detail):
			var shown_detail := selected_detail if not selected_detail.is_empty() else first_detail
			_history_detail.text = shown_detail if not shown_detail.is_empty() else "暂无历史跳转记录。"


	func _on_history_row_selected() -> void:
		if not is_instance_valid(_history_tree): return
		var selected := _history_tree.get_selected()
		if selected == null: return
		var meta: Variant = selected.get_metadata(0)
		if meta is Dictionary:
			_selected_history_key = str(meta.get("key", ""))
			if is_instance_valid(_history_detail):
				_history_detail.text = str(meta.get("detail", ""))


	static func _format_history_detail(state_name: String, action_name: String, entry_from: String, entry_cond: String, exit_to: String, exit_cond: String, exit_reason: String) -> String:
		var lines := PackedStringArray()
		var title_part := "%s (%s)" % [state_name, action_name] if not action_name.is_empty() and action_name != state_name else state_name
		lines.append("动作：%s" % title_part)
		if not entry_from.is_empty():
			lines.append("进入跳转：%s → %s" % [entry_from, state_name])
			lines.append("进入满足条件：%s" % entry_cond)
		else:
			lines.append("进入来源：%s" % entry_cond)
		if not exit_to.is_empty():
			lines.append("离开跳转：%s → %s（%s）" % [state_name, exit_to, exit_reason])
			if not exit_cond.is_empty():
				lines.append("离开满足条件：%s" % exit_cond)
		elif not exit_reason.is_empty():
			lines.append("当前状态：%s" % exit_reason)
		return "\n".join(lines)


	static func _reason_label(reason: String) -> String:
		match reason:
			"transition": return "正常跳转"
			"interrupted": return "打断跳转"
			"stopped": return "停止"
			"restarted": return "重启"
			"execution_error": return "执行错误"
			"host_released": return "宿主释放"
		return reason if not reason.is_empty() else "—"


var _panel: EntityMonitorPanel
var _pinned: bool = false
var _has_shown: bool = false


static func create_panel(show_pin_button: bool = false) -> EntityMonitorPanel:
	var panel := EntityMonitorPanel.new()
	panel.set_show_pin_button(show_pin_button)
	return panel


func _init() -> void:
	title = "实体运行监控"
	visible = false
	force_native = true
	transient = false
	exclusive = false
	size = Vector2i(760, 620)
	min_size = Vector2i(480, 440)
	initial_position = Window.WINDOW_INITIAL_POSITION_CENTER_MAIN_WINDOW_SCREEN
	close_requested.connect(_on_close_requested)


func _ready() -> void:
	theme = WorkspaceTheme.workspace()
	var panel := get_or_create_panel()
	if panel.get_parent() == null:
		add_child(panel)
		panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.set_pinned(_pinned)


func get_or_create_panel() -> EntityMonitorPanel:
	if not is_instance_valid(_panel):
		_panel = create_panel(true)
		_panel.actor_selected.connect(func(key: String) -> void: actor_selected.emit(key))
		_panel.open_fsm_requested.connect(func(actor: Dictionary) -> void: open_fsm_requested.emit(actor))
		_panel.open_blueprint_requested.connect(func(actor: Dictionary) -> void: open_blueprint_requested.emit(actor))
		_panel.pin_toggled.connect(set_pinned)
	return _panel


func show_monitor(preferred_actor_key: String = "") -> void:
	var panel := get_or_create_panel()
	if not preferred_actor_key.is_empty():
		panel.select_actor(preferred_actor_key, false)
	if not _has_shown:
		_has_shown = true
		popup_centered(size)
	else:
		show()
	always_on_top = _pinned
	grab_focus()
	panel.refresh_now()


func set_pinned(value: bool) -> void:
	_pinned = value
	always_on_top = value
	if is_instance_valid(_panel):
		_panel.set_pinned(value)


func set_bridge(bridge: Object) -> void:
	get_or_create_panel().set_bridge(bridge)


func set_runtime_snapshots(actors: Array, preferred_actor_key: String = "") -> void:
	get_or_create_panel().set_runtime_snapshots(actors, preferred_actor_key)


func select_actor(actor_key: String, emit_signal: bool = true) -> void:
	get_or_create_panel().select_actor(actor_key, emit_signal)


func refresh_now() -> void:
	if is_instance_valid(_panel):
		_panel.refresh_now()


func handle_shortcut(event: InputEventKey) -> bool:
	return is_instance_valid(_panel) and _panel.handle_shortcut(event)


func _on_close_requested() -> void:
	hide()
