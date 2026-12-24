@tool
extends PanelContainer
## The browse list groups interchangeable operators. Searching exposes each v1
## type and the built-in presets without adding new kinds to the graph format.
const Compiler = preload("res://addons/ability_editor/blueprint/compiler.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/ability_editor/editor/icon_library.gd")

signal node_chosen(kind: String, preset: Dictionary)
signal graph_settings_requested

const PANEL_SIZE := Vector2(360, 510)
const BROWSE := ["entry"] + Compiler.LISTENERS + Compiler.CONTROL + [
	"read", "write", "variable", "set_variable", "argument", "constant",
	"add", "math_unary", "math_minmax", "clamp", "lerp", "random_range",
	"equal", "logic_and", "logic_not", "select", "call", "emit", "log",
]
const BROWSE_LABELS := {
	"constant": "常量（复用）",
	"add": "四则运算 (+ - × ÷ %)",
	"math_minmax": "最值（最小 / 最大）",
	"equal": "数值比较 (< ≤ > ≥ == ≠)",
	"logic_and": "布尔逻辑（与 / 或）",
	"select": "条件选择（三元）",
}
const ALIASES := {
	"listen_input": ["输入", "按键"], "listen_custom_event": ["timeline", "监听自定义事件"],
	"argument": ["参数", "参数读取"], "branch": ["if"], "constant": ["常数"],
	"add": ["+"], "sub": ["-", "−"], "mul": ["*", "×"], "div": ["/", "÷"],
	"mod": ["%", "取模"], "less": ["<"], "less_equal": ["<=", "≤"],
	"greater": [">"], "greater_equal": [">=", "≥"], "equal": ["=", "==", "等于"],
	"not_equal": ["!=", "≠", "不等于"], "logic_and": ["&&", "与", "and"],
	"logic_or": ["||", "或", "or"], "logic_not": ["!", "非", "not"],
	"math_minmax": ["min", "max", "最小值", "最大值"], "select": ["?:", "三元"],
	"call": ["业务调用"], "emit": ["发送事件"], "log": ["打印"],
}
const HINTS := {
	"listen_custom_event": "监听动作时间轴（Timeline）的自定义事件",
	"argument": "仅在事件入口（entry）下游生效，监听节点不提供事件参数",
	"constant": "多处复用同一数值时使用。单个输入口优先在抽屉内联填值。",
	"add": "可在配置抽屉切换四则运算和取余",
	"equal": "可在配置抽屉切换比较方式和数据类型",
	"logic_and": "可在配置抽屉切换逻辑与、逻辑或",
	"call": "在配置抽屉填写宿主注册的自定义能力 ID",
	"emit": "发送当前图声明的自定义蓝图事件",
}

var _categories: Dictionary
var _browse: Array[Dictionary] = []
var _searchable: Array[Dictionary] = []
var _search: LineEdit
var _results: ItemList
var _hint: Label
var _settings: Button
var _anchor: Vector2
var _rendered_query: Variant = null


func setup(categories: Dictionary, labels: Dictionary, entries: Dictionary, actions: Dictionary) -> void:
	_categories = categories
	for kind in BROWSE:
		if kind == "call":
			for action in ["play_animation", "notify"]:
				var preset := _item(kind, actions[action], {"action": action}, [action])
				_browse.append(preset)
				_searchable.append(preset)
		var config := {"action": ""} if kind == "call" else {}
		var item := _item(kind, labels[kind], config, ALIASES.get(kind, []))
		_browse.append(item)
		_searchable.append(item)
	for kind in labels:
		if kind not in BROWSE:
			_searchable.append(_item(kind, labels[kind], {}, ALIASES.get(kind, [])))
	for event in entries:
		_searchable.append(_item("entry", entries[event], {"event": event}, [event]))


func _item(kind: String, label: String, preset: Dictionary, aliases: Array) -> Dictionary:
	return {"type": kind, "category": Compiler.category(kind), "label": label,
		"config": preset, "aliases": aliases}


func _init() -> void:
	name = "BlueprintNodePicker"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	get_parent_control().resized.connect(update_placement)
	visibility_changed.connect(func() -> void:
		if visible and not is_visible_in_tree(): close_picker())
	theme = WorkspaceTheme.workspace()
	var surface := WorkspaceTheme.surface(WorkspaceTheme.DRAWER_BG, WorkspaceTheme.BORDER_STRONG,
		WorkspaceTheme.RADIUS_LG, Vector2(10, 10), 1, 16)
	surface.shadow_color = Color(0, 0, 0, 0.56)
	surface.shadow_offset = Vector2(0, 8)
	add_theme_stylebox_override("panel", surface)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	add_child(column)
	_search = LineEdit.new()
	_search.placeholder_text = "搜索节点名称、类型或运算符…"
	_search.clear_button_enabled = true
	_search.text_changed.connect(_refresh)
	column.add_child(_search)
	_results = ItemList.new()
	_results.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_results.focus_mode = Control.FOCUS_NONE
	_results.allow_search = false
	_results.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(
		WorkspaceTheme.RADIUS_MD, Vector2(6, 6)))
	_results.item_clicked.connect(func(index: int, _pos: Vector2, button: int) -> void:
		if button == MOUSE_BUTTON_LEFT: _choose(index))
	column.add_child(_results)
	_hint = Label.new()
	_hint.theme_type_variation = &"TimelineMutedLabel"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.max_lines_visible = 2
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	column.add_child(_hint)
	# Reserve two lines before opening so a wrapped hint never pushes the footer out.
	_hint.custom_minimum_size.y = 2 * _hint.get_line_height() + _hint.get_theme_constant("line_spacing")
	_settings = Button.new()
	_settings.text = "图变量与事件配置"
	_settings.theme_type_variation = &"ToolbarButton"
	_settings.pressed.connect(func() -> void:
		close_picker()
		graph_settings_requested.emit())
	column.add_child(_settings)


func open_at(canvas: Control, point: Vector2) -> void:
	# Convert between siblings in the same viewport. Desktop position and DPI
	# never enter the calculation, even in a detached workspace window.
	var host := get_parent_control()
	var viewport_point := canvas.get_global_transform_with_canvas() * point
	_anchor = host.get_global_transform_with_canvas().affine_inverse() * viewport_point
	_search.text = ""
	_refresh("")
	move_to_front()
	show()
	update_placement()
	_search.grab_focus()


func update_placement() -> void:
	if not is_visible_in_tree(): return
	var host_size := get_parent_control().size
	size = PANEL_SIZE.min(host_size)
	position = _anchor.clamp(Vector2.ZERO, (host_size - size).max(Vector2.ZERO)).round()


func close_picker() -> void:
	if is_instance_valid(_search) and _search.has_focus():
		_search.release_focus()
	hide()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		close_picker()


func _matches(query: String) -> Array[Dictionary]:
	if query.is_empty(): return _browse
	var exact: Array[Dictionary] = []
	var partial: Array[Dictionary] = []
	for item in _searchable:
		var label: String = item.label
		var kind: String = item.type
		var group: String = BROWSE_LABELS.get(kind, "")
		# Match exact symbols before substrings such as "/" in "最小 / 最大",
		# and prefer the bare type over a preset sharing that type.
		if query in item.aliases or query == label.to_lower().get_slice(" (", 0) or (
				query == kind and item.config.get("action", "") == "" and not item.config.has("event")):
			exact.append(item)
		elif label.to_lower().contains(query) or kind.contains(query) or group.contains(query) or (
				item.aliases.any(func(alias: String) -> bool: return alias.contains(query))):
			partial.append(item)
	return exact if not exact.is_empty() else partial


func _refresh(text: String) -> void:
	var query := text.strip_edges().to_lower()
	if _rendered_query != query:
		_rendered_query = query
		_rebuild_results(query)
	if _results.item_count == 0:
		_hint.text = "没有匹配的节点，试试中文名、英文类型或符号。"
	else:
		# Only the unfiltered list starts with a category header.
		_select(1 if query.is_empty() else 0)
	_results.get_v_scroll_bar().value = 0


func _rebuild_results(query: String) -> void:
	_results.clear()
	var category := ""
	for item in _matches(query):
		var color := WorkspaceTheme.bp_color(item.category)
		if query.is_empty() and category != item.category:
			category = item.category
			var header := _results.add_item("●  " + _categories[category])
			_results.set_item_selectable(header, false)
			_results.set_item_custom_fg_color(header, color)
		var title: String = BROWSE_LABELS.get(item.type, item.label) if query.is_empty() else item.label
		var icon := IconLibrary.texture(IconLibrary.icon_name_for_category(item.category))
		var index := _results.add_item(title, icon)
		_results.set_item_icon_modulate(index, color)
		_results.set_item_metadata(index, item)
		_results.set_item_tooltip(index, _description(item))


func _description(item: Dictionary) -> String:
	if item.config.has("event"): return "事件入口 · " + item.config.event
	if item.config.get("action", "") != "": return "调用内置能力 · " + item.config.action
	return HINTS.get(item.type, "%s · %s" % [_categories[item.category], item.type])


func _select(index: int) -> void:
	_results.select(index)
	_results.ensure_current_is_visible()
	_hint.text = _description(_results.get_item_metadata(index))


func _choose(index: int) -> void:
	if not is_visible_in_tree() or not _results.is_item_selectable(index): return
	var item: Dictionary = _results.get_item_metadata(index)
	close_picker()
	node_chosen.emit(item.type, item.config)


func _gui_input(event: InputEvent) -> void:
	# The list gets the first chance to scroll. Consume any remaining events here.
	if event is InputEventMouseButton or event is InputEventGesture:
		accept_event()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree(): return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]: return
		var local: Vector2 = get_global_transform_with_canvas().affine_inverse() * event.position
		if not Rect2(Vector2.ZERO, size).has_point(local):
			close_picker()
			# Let a second right-click reach GraphEdit to open a menu at the new point.
			if event.button_index != MOUSE_BUTTON_RIGHT:
				get_viewport().set_input_as_handled()
		return
	if not event is InputEventKey or not event.pressed: return
	if event.keycode not in [KEY_UP, KEY_DOWN, KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]: return
	get_viewport().set_input_as_handled()
	if event.keycode == KEY_ESCAPE:
		close_picker()
		return
	var selected := _results.get_selected_items()
	if selected.is_empty(): return
	var index := selected[0]
	if event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		if not event.echo: _choose(index)
		return
	var step := 1 if event.keycode == KEY_DOWN else -1
	index += step
	while index >= 0 and index < _results.item_count:
		if _results.is_item_selectable(index):
			_select(index)
			return
		index += step
