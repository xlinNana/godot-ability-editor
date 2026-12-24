@tool
extends VBoxContainer
## Edits are committed through the owning FSM's single undo history.
const Compiler = preload("res://addons/ability_editor/blueprint/compiler.gd")
const Values = preload("res://addons/ability_editor/blueprint/editor/blackboard_panel.gd")
const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const Registry = preload("res://addons/ability_editor/blueprint/registry.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/ability_editor/editor/icon_library.gd")
const ConfigDrawer = preload("res://addons/ability_editor/editor/config_drawer.gd")
const NodePicker = preload("res://addons/ability_editor/blueprint/editor/node_picker.gd")
const InputMapping = preload("res://addons/ability_editor/runtime/input_map.gd")
const TagBridge = preload("res://addons/ability_editor/editor/tag_bridge.gd")
const LISTENER_KINDS = ["listen_input", "listen_tag", "listen_custom_event"]
const ENTRY_LABELS := {
	"enter": "进入 · enter", "exit": "退出 · exit", "physics": "物理帧 · physics", "frame": "渲染帧 · frame",
}
const KINDS = [
	"entry", "listen_input", "listen_tag", "listen_custom_event", "constant", "read", "write",
	"variable", "set_variable", "argument", "add", "less", "equal", "branch", "call", "emit",
	"sub", "mul", "div", "mod", "math_unary", "math_minmax", "clamp", "lerp", "random_range",
	"less_equal", "greater", "greater_equal", "not_equal", "logic_and", "logic_or", "logic_not", "select",
	"sequence", "switch", "do_once", "flip_flop", "gate", "cooldown", "delay", "log",
]
const NAMES = [
	"事件入口", "监听按键输入", "监听 Tag 变化", "监听动作事件", "常量", "读取黑板", "写入黑板",
	"读取私有变量", "写入私有变量", "读取事件参数", "加法", "小于", "相等", "条件分支", "调用自定义能力", "发送蓝图事件",
	"减法", "乘法", "除法", "取余", "一元运算", "最小值 / 最大值", "范围限制", "线性插值", "范围随机数",
	"小于等于", "大于", "大于等于", "不相等", "逻辑与", "逻辑或", "逻辑非", "条件选择",
	"顺序执行", "多路分支", "仅执行一次", "交替执行", "门控", "冷却", "延迟", "输出日志",
]
const LOGIC_LABELS := {"logic_and": "逻辑与 (&&)", "logic_or": "逻辑或 (||)"}
const ARITHMETIC_LABELS := {"add": "加法 (+)", "sub": "减法 (-)", "mul": "乘法 (*)", "div": "除法 (/)", "mod": "取余 (%)"}
const UNARY_LABELS := {"abs": "绝对值", "neg": "取反", "floor": "向下取整", "ceil": "向上取整", "round": "四舍五入", "sqrt": "平方根"}
const MINMAX_LABELS := {"min": "最小值", "max": "最大值"}
const DELAY_MODE_LABELS := {"ignore": "忽略重复触发", "reset": "重新计时"}
const LOG_LEVEL_LABELS := {"debug": "调试", "info": "信息", "warn": "警告", "error": "错误"}
const INPUT_MODE_OPTIONS := [
	{"id": "pressed", "label": "按下"},
	{"id": "released", "label": "松开"},
	{"id": "hold", "label": "长按"},
]
const INPUT_MODE_LABELS := {
	"pressed": "按下",
	"released": "松开",
	"hold": "长按",
}
const TAG_PHASE_OPTIONS := [
	{"id": "added", "label": "添加"},
	{"id": "removed", "label": "移除"},
	{"id": "refreshed", "label": "刷新"},
]
const TAG_PHASE_LABELS := {
	"added": "添加",
	"removed": "移除",
	"refreshed": "刷新",
}
const CUSTOM_EVENT_TIMING_OPTIONS := [
	{"id": "begin", "label": "仅开始时运行", "short": "仅开始"},
	{"id": "tick", "label": "自定义事件每帧运行", "short": "每帧"},
	{"id": "end", "label": "仅结束时运行", "short": "仅结束"},
]
const CUSTOM_EVENT_TIMING_SHORT := {
	"begin": "仅开始",
	"tick": "每帧",
	"end": "仅结束",
}
const DEFAULT_HOLD_SECONDS := 0.3
const PORT_LABELS = {
	"@in": "执行",
	"out": "继续",
	"value": "数值",
	"condition": "条件",
	"true": "为真",
	"false": "为假",
	"success": "成功",
	"failure": "失败",
	"message": "内容",
	"animation_name": "动画名",
	"looping": "循环",
	"speed": "倍速",
	"blend_seconds": "覆盖融合时长",
	"blend_curve": "覆盖融合曲线",
	"a": "A",
	"b": "B",
	"min": "下限",
	"max": "上限",
	"weight": "权重",
	"duration": "时长（秒）",
	"reset": "重置",
	"open": "打开",
	"close": "关闭",
	"toggle": "切换",
	"ready": "就绪",
	"on_cooldown": "冷却中",
	"cancel": "取消",
	"completed": "完成",
	"default": "其他",
}
const ACTION_LABELS := {
	"notify": "业务通知",
	"play_animation": "播放动画",
}
const ACTION_PORT_HINTS := {}
const CATEGORY_LABELS := {
	"event": "事件与触发",
	"control": "流程控制",
	"variable": "变量与数据",
	"data": "运算与判断",
	"business": "动作与调试",
}
const COMPARE_OP_OPTIONS := [
	{"type": "less", "label": "小于 (<)"},
	{"type": "equal", "label": "相等 (==)"},
	{"type": "less_equal", "label": "小于等于 (<=)"},
	{"type": "greater", "label": "大于 (>)"},
	{"type": "greater_equal", "label": "大于等于 (>=)"},
	{"type": "not_equal", "label": "不相等 (!=)"},
]
const _LINK_ICON_SVG := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M6.5 9.5 9.5 6.5M5 7 3.2 8.8a2.3 2.3 0 0 0 3.3 3.3L8.3 10.3M11 9l1.8-1.8a2.3 2.3 0 0 0-3.3-3.3L7.7 5.7" fill="none" stroke="#ffffff" stroke-width="1.8" stroke-linecap="round"/></svg>'
static var _link_icon_tex: Texture2D
static var _pin_dot_tex: Texture2D
const UNRESOLVED_TYPE_TEXT := "类型未解析"
## GraphEdit only starts a drag and only emits disconnection_request when the
## source output slot type is non-negative. Unresolved outputs normally use -1,
## but an unresolved output that still owns a drawn edge must remain removable
## with the mouse, so its slot uses a non-negative sentinel outside
## Types.SUPPORTED. The compiler-facing type remains TYPE_NIL.
const UNRESOLVED_LINKED_SLOT_TYPE := 1000

## GraphEdit's connection input layer covers the ports and passes mouse motion
## to the canvas. Draw the hint on that event, before the viewport tooltip timer.
class PortGraphEdit extends GraphEdit:
	const PORT_HINT_OFFSET := Vector2(14, 18)
	var _port_tooltips: Dictionary = {}
	var _port_hint: Label

	func _ready() -> void:
		_port_hint = Label.new()
		_port_hint.name = "PortTypeHint"
		_port_hint.theme_type_variation = &"TooltipLabel"
		_sync_hint_style()
		_port_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_port_hint.z_index = 1
		_port_hint.hide()
		add_child(_port_hint)
		theme_changed.connect(_sync_hint_style)
		gui_input.connect(_update_port_hint)
		mouse_exited.connect(_port_hint.hide)
		visibility_changed.connect(_port_hint.hide)
		scroll_offset_changed.connect(func(_offset: Vector2) -> void: _port_hint.hide())

	func _draw() -> void:
		draw_texture_rect(WorkspaceTheme.vignette_texture(), Rect2(Vector2.ZERO, size), false)

	func _sync_hint_style() -> void:
		if not is_instance_valid(_port_hint): return
		_port_hint.add_theme_stylebox_override("normal", get_theme_stylebox("panel", "TooltipPanel"))

	func _update_port_hint(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			_port_hint.hide()
		if not event is InputEventMouseMotion: return
		var point: Vector2 = event.position
		var text := port_tooltip_at(point) if event.button_mask == 0 and Rect2(Vector2.ZERO, size).has_point(point) else ""
		if text.is_empty():
			_port_hint.hide()
			return
		if _port_hint.text != text:
			_port_hint.text = text
			_port_hint.reset_size()
		var far_edge := (size - _port_hint.size).max(Vector2.ZERO)
		var offset := PORT_HINT_OFFSET
		if point.x + offset.x > far_edge.x: offset.x = -offset.x - _port_hint.size.x
		if point.y + offset.y > far_edge.y: offset.y = -offset.y - _port_hint.size.y
		_port_hint.position = (point + offset).clamp(Vector2.ZERO, far_edge)
		_port_hint.show()

	func clear_port_tooltips() -> void:
		_port_tooltips.clear()
		_port_hint.hide()

	func set_port_tooltip(node_name: StringName, index: int, output: bool, text: String) -> void:
		var key := String(node_name)
		if not _port_tooltips.has(key):
			_port_tooltips[key] = {"inputs": {}, "outputs": {}}
		_port_tooltips[key]["outputs" if output else "inputs"][index] = text

	func port_tooltip_at(at_position: Vector2) -> String:
		# Match GraphEdit's own hit testing: topmost node first, and stop at the
		# first node under the cursor so hidden ports do not answer.
		for i in range(get_child_count() - 1, -1, -1):
			var node := get_child(i) as GraphNode
			if node == null or not node.is_visible_in_tree(): continue
			var tooltips: Variant = _port_tooltips.get(String(node.name))
			if not tooltips is Dictionary: continue
			var text := _data_port_tooltip(node, tooltips, at_position)
			if not text.is_empty(): return text
			if Rect2(node.position, node.size * node.scale).has_point(at_position): break
		return ""

	func _data_port_tooltip(node: GraphNode, tooltips: Dictionary, at_position: Vector2) -> String:
		for output in [false, true]:
			var indices: Dictionary = tooltips["outputs" if output else "inputs"]
			var count := node.get_output_port_count() if output else node.get_input_port_count()
			for index in indices:
				if index >= count: continue
				var center: Vector2 = node.position + (node.get_output_port_position(index) if output else node.get_input_port_position(index)) * node.scale
				if _in_port_hotzone(node, index, output, at_position, center):
					return indices[index]
		return ""

	func _in_port_hotzone(node: GraphNode, index: int, output: bool, at_position: Vector2, center: Vector2) -> bool:
		# Mirrors GraphEdit::is_in_port_hotzone. Port hotzones are constant in
		# screen space, while the node and its slots are scaled by zoom.
		var port_icon: Texture2D = node.get_theme_icon("port")
		var height := float(port_icon.get_height()) if port_icon != null else 0.0
		var slot := node.get_output_port_slot(index) if output else node.get_input_port_slot(index)
		if slot >= 0 and slot < node.get_child_count():
			var row := node.get_child(slot, false) as Control
			if row != null: height = maxf(height, row.size.y)
		var outer := float(get_theme_constant("port_hotzone_outer_extent"))
		var inner := float(get_theme_constant("port_hotzone_inner_extent"))
		var width := (outer + inner) * node.scale.x
		var left := (inner if output else outer) * node.scale.x
		var hotzone := Rect2(center - Vector2(left, height * node.scale.y * 0.5), Vector2(width, height * node.scale.y))
		return hotzone.has_point(at_position)

class DebugOverlayLayer extends Control:
	var draw_callback: Callable

	func _draw() -> void:
		if draw_callback.is_valid():
			draw_callback.call(self)


enum FieldAction { READ, WRITE }
signal back_requested
signal inspect_requested(resource: Resource)
signal edit_requested(resource: Resource, changes: Dictionary, title: String)
var document: Resource
var schema: Resource
var canvas: PortGraphEdit
var config_drawer: ConfigDrawer
var selected_id: String = ""
var _canvas_stack: Control
var _node_form_parking: Control
var _node_form: VBoxContainer
var _node_id_label: Label
var _config_section_wrap: VBoxContainer
var _config_card_rows: VBoxContainer
var _action_preset_row: HBoxContainer
var _action_preset_sep: HSeparator
var _key_section: VBoxContainer
var _key_sep: HSeparator
var _key_label: Label
var _key_hint: Label
var _blackboard_key_select: OptionButton
var _blackboard_key_warning: Label
var _declaration_select: OptionButton
var _declaration_warning: Label
var _type_section: VBoxContainer
var _type_sep: HSeparator
var _type_label: Label
var _type_hint: Label
var _compare_op_section: VBoxContainer
var _compare_op_sep: HSeparator
var _compare_op_select: OptionButton
var _arithmetic_op_select: OptionButton
var _logic_op_select: OptionButton
var _unary_op_select: OptionButton
var _minmax_op_select: OptionButton
var _sequence_count: SpinBox
var _switch_section: VBoxContainer
var _switch_case_edits: Array[LineEdit] = []
var _switch_case_rows: Array[VBoxContainer] = []
var _switch_add: Button
var _start_closed: CheckBox
var _delay_mode_select: OptionButton
var _log_level_select: OptionButton
var _log_tag: LineEdit
var _config_sections: Dictionary = {}
var _value_section: VBoxContainer
var _value_sep: HSeparator
var _value_label: Label
var _branch_hint: Label
var _input_listener_section: VBoxContainer
var _input_action_select: OptionButton
var _input_map_button: Button
var _input_action_warning: Label
var _input_mode_select: OptionButton
var _input_hold_section: VBoxContainer
var _input_hold_spin: SpinBox
var _tag_listener_section: VBoxContainer
var _tag_select: OptionButton
var _tag_manager_button: Button
var _tag_warning: Label
var _tag_phase_select: OptionButton
var _custom_event_listener_section: VBoxContainer
var _custom_event_key: LineEdit
var _custom_event_timing_select: OptionButton
var _inputs_section_wrap: VBoxContainer
var _inputs_list: VBoxContainer
var _manual_line_edits: Dictionary = {}
var _form_status: Label
var _form_valid_dot: Label
var _form_valid_label: Label
var _apply_button: Button
var _delete_node_button: Button
var _name: LineEdit
var _heading: Label
var _palette: OptionButton
var _action_preset: OptionButton
var _key: LineEdit
var _value: LineEdit
var _type: OptionButton
var _status_dot: Label
var _status: Label
var _status_hint: Label
var _ports: Dictionary = {}
var _back_button: Button
var _node_menu: PopupMenu
var _node_picker: NodePicker
var _spawn_position: Vector2 = Vector2.INF
var _menu_graph_position: Vector2
var _picker_scroll: Vector2
var _picker_zoom: float
var _field_drop_menu: PopupMenu
var _field_drop_data: Dictionary = {}
var _field_drop_position: Vector2
var _marker_layer: Control
var _markers: Array[Dictionary] = []
var _debug_layer: DebugOverlayLayer
var _debug_trace: Dictionary = {}
var _debug_snapshot_time_msec: int = 0
var _debug_snapshot_local_msec: int = 0
var _debug_paused: bool = false
var _debug_anim_time: float = 0.0
var _drag_info: Dictionary = {}
var _rebuild_generation: int = 0
var _edges_connected_generation: int = -1
var _reparent_scroll: Vector2 = Vector2.ZERO
var _reparent_zoom: float = 1.0
var _has_reparent_view: bool = false
var _suppress_selection_events: bool = false
var _syncing_form: bool = false
var _open_drawer_on_rebuild: bool = false
var _menu_target_id: String = ""

func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)

	# Top blueprint toolbar strip
	var toolbar_strip := PanelContainer.new()
	toolbar_strip.theme_type_variation = &"ToolbarStrip"
	add_child(toolbar_strip)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 8)
	toolbar_strip.add_child(toolbar)

	_back_button = Button.new()
	_back_button.text = "← 返回动作时间轴"
	_back_button.theme_type_variation = &"ToolbarButton"
	_back_button.pressed.connect(func() -> void: back_requested.emit())
	toolbar.add_child(_back_button)

	_heading = Label.new()
	_heading.theme_type_variation = &"SectionTitle"
	toolbar.add_child(_heading)

	_name = LineEdit.new()
	_name.custom_minimum_size = Vector2(160, 26)
	_name.placeholder_text = "蓝图名称"
	_name.text_submitted.connect(_rename)
	_name.focus_exited.connect(func() -> void: _rename(_name.text))
	toolbar.add_child(_name)

	var validate_btn := Button.new()
	validate_btn.name = "ValidateBlueprintButton"
	validate_btn.text = "校验"
	validate_btn.theme_type_variation = &"ToolbarButton"
	validate_btn.focus_mode = Control.FOCUS_NONE
	validate_btn.tooltip_text = "校验当前蓝图 (Ctrl+Shift+K)"
	validate_btn.pressed.connect(validate_graph)
	toolbar.add_child(validate_btn)
	_palette = OptionButton.new()
	for label in NAMES: _palette.add_item(label)
	add_child(_palette)
	_palette.hide()
	_canvas_stack = Control.new()
	_canvas_stack.name = "BlueprintCanvasStack"
	_canvas_stack.clip_contents = true
	_canvas_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_canvas_stack)

	canvas = PortGraphEdit.new()
	canvas.custom_minimum_size = Vector2(480, 250)
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.right_disconnects = true
	canvas.connection_lines_thickness = 2.6
	canvas.connection_lines_curvature = 0.45
	canvas.connection_lines_antialiased = true
	# GraphEdit gates connection_request by slot type. Advertise the same
	# conversion pairs the compiler accepts so a mouse drag actually reaches the
	# editor callback for conversions such as float -> int.
	for source_type in Types.SUPPORTED:
		for target_type in Types.SUPPORTED:
			if Types.can_convert(source_type, target_type):
				canvas.add_valid_connection_type(source_type, target_type)
	canvas.connection_request.connect(_connect)
	canvas.disconnection_request.connect(_disconnect)
	canvas.delete_nodes_request.connect(_delete_nodes)
	canvas.popup_request.connect(_popup_nodes)
	canvas.connection_drag_started.connect(_on_connection_drag_started)
	canvas.connection_drag_ended.connect(_on_connection_drag_ended)
	canvas.gui_input.connect(_on_canvas_gui_input)
	canvas.scroll_offset_changed.connect(func(offset: Vector2) -> void:
		_close_picker_if_view_changed(offset)
		if not _drag_info.is_empty() and is_instance_valid(_debug_layer):
			_debug_layer.queue_redraw())
	canvas.set_drag_forwarding(Callable(), _can_drop_blackboard_field, _drop_blackboard_field)
	_canvas_stack.add_child(canvas)
	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_marker_layer = Control.new()
	_marker_layer.name = "ConversionMarkers"
	_marker_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(_marker_layer)
	_marker_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_debug_layer = DebugOverlayLayer.new()
	_debug_layer.name = "RuntimeDebugOverlay"
	_debug_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_debug_layer.draw_callback = _draw_overlay_layer
	canvas.add_child(_debug_layer)
	_debug_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	config_drawer = ConfigDrawer.new()
	config_drawer.name = "BlueprintConfigDrawer"
	_canvas_stack.add_child(config_drawer)
	config_drawer.bind_graph_menu_avoidance(canvas)
	config_drawer.closed.connect(_on_drawer_closed)
	config_drawer.content_detached.connect(_on_drawer_content_detached)

	_build_node_config_form()

	_node_picker = NodePicker.new()
	_canvas_stack.add_child(_node_picker)
	canvas.resized.connect(_node_picker.update_placement)
	_canvas_stack.resized.connect(func() -> void:
		# GraphEdit may clamp its scroll range during layout and report it later.
		if _node_picker.visible: _picker_scroll = canvas.scroll_offset)
	var labels := {}
	for kind in KINDS:
		labels[kind] = _kind_label(kind)
	_node_picker.setup(CATEGORY_LABELS, labels, ENTRY_LABELS, ACTION_LABELS)
	_node_picker.node_chosen.connect(func(kind: String, preset: Dictionary) -> void:
		_create_menu_node(KINDS.find(kind), preset))
	_node_picker.graph_settings_requested.connect(_open_graph_settings)
	_node_menu = PopupMenu.new()
	add_child(_node_menu)
	_node_menu.add_item("配置节点", 102)
	_node_menu.add_item("删除所选节点", 100)
	_node_menu.add_separator()
	_node_menu.add_item("图变量与事件配置", 101)
	_node_menu.id_pressed.connect(func(id: int) -> void:
		if id == 100: delete_selected()
		elif id == 101: _open_graph_settings()
		elif id == 102:
			var target_id := _menu_target_id
			if target_id.is_empty():
				var ids := _selected_node_ids()
				if not ids.is_empty(): target_id = ids[0]
			if not target_id.is_empty():
				_deselect_all_nodes()
				var visual := _visual_name(target_id)
				if visual != &"":
					var gn := canvas.get_node_or_null(NodePath(String(visual))) as GraphNode
					if gn != null:
						var prev_suppress := _suppress_selection_events
						_suppress_selection_events = true
						gn.selected = true
						_suppress_selection_events = prev_suppress
				_select(target_id, true)
		else: _create_menu_node(id))
	_field_drop_menu = PopupMenu.new()
	add_child(_field_drop_menu)
	_field_drop_menu.add_item("读取黑板", FieldAction.READ)
	_field_drop_menu.add_item("写入黑板", FieldAction.WRITE)
	_field_drop_menu.id_pressed.connect(_add_blackboard_node)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_hide_popups()
			_cancel_blackboard_drop())

	# Bottom status footer
	var status_strip := PanelContainer.new()
	var status_style := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 4))
	status_style.border_width_top = 1
	status_style.border_width_bottom = 0
	status_strip.add_theme_stylebox_override("panel", status_style)
	add_child(status_strip)

	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 6)
	status_strip.add_child(status_row)

	_status_dot = Label.new()
	_status_dot.text = "●"
	_status_dot.add_theme_font_size_override("font_size", 10)
	_status_dot.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	status_row.add_child(_status_dot)

	_status = Label.new()
	_status.theme_type_variation = &"TimelineMutedLabel"
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.clip_text = true
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_row.add_child(_status)

	_status_hint = Label.new()
	_status_hint.theme_type_variation = &"TimelineMutedLabel"
	_status_hint.add_theme_color_override("font_color", WorkspaceTheme.DISABLED)
	_status_hint.text = "Ctrl+S 保存 · 右键空白处新建节点"
	status_row.add_child(_status_hint)

static func _get_link_icon() -> Texture2D:
	if _link_icon_tex == null:
		var img := Image.new()
		if img.load_svg_from_string(_LINK_ICON_SVG, 1.5) == OK:
			var tex := ImageTexture.create_from_image(img)
			tex.set_size_override(Vector2i(12, 12))
			_link_icon_tex = tex
	return _link_icon_tex

static func _get_pin_dot_texture() -> Texture2D:
	if _pin_dot_tex == null:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		var center := Vector2(3.5, 3.5)
		for y in 8:
			for x in 8:
				var d := Vector2(x, y).distance_to(center)
				if d <= 3.5:
					img.set_pixel(x, y, Color(1.0, 1.0, 1.0, clampf((3.8 - d) * 1.4, 0.0, 1.0)))
		_pin_dot_tex = ImageTexture.create_from_image(img)
	return _pin_dot_tex

func _make_drawer_hairline() -> HSeparator:
	var sep := HSeparator.new()
	sep.add_theme_constant_override("separation", 1)
	var line := StyleBoxLine.new()
	line.color = WorkspaceTheme.BORDER_SUBTLE
	line.thickness = 1
	sep.add_theme_stylebox_override("separator", line)
	return sep

func _wrap_drawer_row(content: Control) -> MarginContainer:
	var m := MarginContainer.new()
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.add_theme_constant_override("margin_left", 10)
	m.add_theme_constant_override("margin_right", 10)
	m.add_theme_constant_override("margin_top", 7)
	m.add_theme_constant_override("margin_bottom", 7)
	m.add_child(content)
	return m

func _make_row_label(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
	lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.custom_minimum_size.x = 76
	return lbl

func _add_key_select(row: HBoxContainer, control_name: String) -> OptionButton:
	var option := OptionButton.new()
	option.name = control_name
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.fit_to_longest_item = false
	option.clip_text = true
	option.item_selected.connect(func(_index: int) -> void: _apply_config())
	option.hide()
	row.add_child(option)
	return option

func _add_key_warning(control_name: String) -> Label:
	var warning := Label.new()
	warning.name = control_name
	warning.add_theme_font_size_override("font_size", 11)
	warning.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	warning.hide()
	_key_section.add_child(warning)
	return warning

func _build_node_config_form() -> void:
	_node_form_parking = Control.new()
	_node_form_parking.name = "BlueprintNodeFormParking"
	_node_form_parking.hide()
	add_child(_node_form_parking)

	_node_form = VBoxContainer.new()
	_node_form.name = "BlueprintNodeConfigForm"
	_node_form.add_theme_constant_override("separation", 12)
	_node_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_node_form_parking.add_child(_node_form)

	# Keep _node_id_label hidden (do not render redundant ID telemetry bloat in drawer)
	_node_id_label = Label.new()
	_node_id_label.name = "NodeIdLabel"
	_node_id_label.hide()
	_node_form.add_child(_node_id_label)

	# --- Section 1: 节点配置 (Single recessed hairline-divided container) ---
	_config_section_wrap = VBoxContainer.new()
	_config_section_wrap.name = "NodeConfigSectionWrap"
	_config_section_wrap.add_theme_constant_override("separation", 6)
	_config_section_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_node_form.add_child(_config_section_wrap)

	var cfg_heading := Label.new()
	cfg_heading.text = "节点配置"
	cfg_heading.theme_type_variation = &"TimelineMutedLabel"
	cfg_heading.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_config_section_wrap.add_child(cfg_heading)

	var cfg_card := PanelContainer.new()
	cfg_card.name = "NodeConfigRecessedCard"
	cfg_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cfg_card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2.ZERO))
	_config_section_wrap.add_child(cfg_card)

	_config_card_rows = VBoxContainer.new()
	_config_card_rows.add_theme_constant_override("separation", 0)
	_config_card_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cfg_card.add_child(_config_card_rows)

	# Action preset row (only for call nodes)
	_action_preset_row = HBoxContainer.new()
	_action_preset_row.add_theme_constant_override("separation", 8)
	_action_preset_row.add_child(_make_row_label("内置能力"))
	_action_preset = OptionButton.new()
	_action_preset.name = "ActionPresetSelect"
	_action_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_action_preset.fit_to_longest_item = false
	_action_preset.clip_text = true
	_action_preset.tooltip_text = "快速选择内置业务能力，或在下方输入自定义能力 ID"
	_action_preset.add_item("自定义 / 手动输入")
	_action_preset.set_item_metadata(0, "")
	var builtin_specs := Registry.builtin_action_specs()
	for action_id in builtin_specs:
		var action_key := String(action_id)
		var label_text := "%s · %s" % [action_key, String(ACTION_LABELS.get(action_key, action_key))] if ACTION_LABELS.has(action_key) else action_key
		var item_index := _action_preset.item_count
		_action_preset.add_item(label_text)
		_action_preset.set_item_metadata(item_index, action_key)
	_action_preset.item_selected.connect(_on_action_preset_selected)
	_action_preset_row.add_child(_action_preset)
	var preset_wrap := _wrap_drawer_row(_action_preset_row)
	preset_wrap.name = "ActionPresetRowWrap"
	preset_wrap.hide()
	_config_card_rows.add_child(preset_wrap)
	_action_preset_sep = _make_drawer_hairline()
	_action_preset_sep.hide()
	_config_card_rows.add_child(_action_preset_sep)

	# Key row (field / event / action / variable / argument)
	_key_section = VBoxContainer.new()
	_key_section.name = "NodeKeySection"
	_key_section.add_theme_constant_override("separation", 0)
	var key_row := HBoxContainer.new()
	key_row.add_theme_constant_override("separation", 8)
	_key_label = _make_row_label("黑板字段名")
	key_row.add_child(_key_label)
	_key = LineEdit.new()
	_key.name = "NodeKeyInput"
	_key.placeholder_text = "参数名 / 能力标识"
	_key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_key.text_submitted.connect(func(_t: String) -> void: _apply_config())
	_key.focus_exited.connect(_apply_config)
	key_row.add_child(_key)
	_blackboard_key_select = _add_key_select(key_row, "NodeBlackboardFieldSelect")
	_declaration_select = _add_key_select(key_row, "NodeDeclarationSelect")
	_key_section.add_child(_wrap_drawer_row(key_row))
	_blackboard_key_warning = _add_key_warning("NodeBlackboardFieldWarning")
	_declaration_warning = _add_key_warning("NodeDeclarationWarning")
	_key_hint = Label.new()
	_key_hint.theme_type_variation = &"TimelineMutedLabel"
	_key_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_key_hint.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_key_hint.hide()
	_key_section.add_child(_key_hint)
	_config_card_rows.add_child(_key_section)
	_key_sep = _make_drawer_hairline()
	_config_card_rows.add_child(_key_sep)

	# Value type row
	_type_section = VBoxContainer.new()
	_type_section.name = "NodeTypeSection"
	_type_section.add_theme_constant_override("separation", 0)
	var type_row := HBoxContainer.new()
	type_row.add_theme_constant_override("separation", 8)
	_type_label = _make_row_label("比较类型")
	type_row.add_child(_type_label)
	_type = OptionButton.new()
	_type.name = "NodeTypeSelect"
	_type.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for label in Values.LABELS: _type.add_item(label)
	_type.item_selected.connect(_on_type_selected)
	type_row.add_child(_type)
	_type_section.add_child(_wrap_drawer_row(type_row))
	_type_hint = Label.new()
	_type_hint.hide()
	_type_section.add_child(_type_hint)
	_config_card_rows.add_child(_type_section)
	_type_sep = _make_drawer_hairline()
	_config_card_rows.add_child(_type_sep)

	# Comparison operator
	_compare_op_section = VBoxContainer.new()
	_compare_op_section.name = "NodeCompareOpSection"
	_compare_op_section.add_theme_constant_override("separation", 0)
	_compare_op_section.hide()
	var cmp_row := HBoxContainer.new()
	cmp_row.add_theme_constant_override("separation", 8)
	cmp_row.add_child(_make_row_label("比较方式"))
	_compare_op_select = OptionButton.new()
	_compare_op_select.name = "NodeCompareOpSelect"
	_compare_op_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for entry in COMPARE_OP_OPTIONS:
		var idx := _compare_op_select.item_count
		_compare_op_select.add_item(String(entry.label))
		_compare_op_select.set_item_metadata(idx, String(entry.type))
	_compare_op_select.item_selected.connect(_on_compare_op_selected)
	cmp_row.add_child(_compare_op_select)
	_compare_op_section.add_child(_wrap_drawer_row(cmp_row))
	_config_card_rows.add_child(_compare_op_section)
	_compare_op_sep = _make_drawer_hairline()
	_compare_op_sep.hide()
	_config_card_rows.add_child(_compare_op_sep)

	_build_operation_sections()

	# Constant value row
	_value_section = VBoxContainer.new()
	_value_section.name = "NodeValueSection"
	_value_section.add_theme_constant_override("separation", 0)
	var val_row := HBoxContainer.new()
	val_row.add_theme_constant_override("separation", 8)
	_value_label = _make_row_label("常量值")
	val_row.add_child(_value_label)
	_value = LineEdit.new()
	_value.name = "NodeValueInput"
	_value.placeholder_text = "常量值"
	_value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_value.text_submitted.connect(func(_t: String) -> void: _apply_config())
	_value.focus_exited.connect(_apply_config)
	val_row.add_child(_value)
	_value_section.add_child(_wrap_drawer_row(val_row))
	_config_card_rows.add_child(_value_section)
	_value_sep = _make_drawer_hairline()
	_config_card_rows.add_child(_value_sep)

	# Keep _branch_hint hidden (branch has no node config props; shows only 输入参数)
	_branch_hint = Label.new()
	_branch_hint.name = "BranchNodeHint"
	_branch_hint.hide()
	_node_form.add_child(_branch_hint)

	# Input listener section (hairline rows inside unified recessed container)
	_input_listener_section = VBoxContainer.new()
	_input_listener_section.name = "InputListenerSection"
	_input_listener_section.add_theme_constant_override("separation", 0)
	_input_listener_section.hide()
	_config_card_rows.add_child(_input_listener_section)

	var input_action_row := HBoxContainer.new()
	input_action_row.add_theme_constant_override("separation", 6)
	input_action_row.add_child(_make_row_label("按键映射"))
	_input_action_select = OptionButton.new()
	_input_action_select.name = "ListenInputActionSelect"
	_input_action_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input_action_select.fit_to_longest_item = false
	_input_action_select.clip_text = true
	_input_action_select.tooltip_text = "选择监听的逻辑按键映射"
	_input_action_select.item_selected.connect(_on_input_listener_changed)
	input_action_row.add_child(_input_action_select)
	_input_map_button = Button.new()
	_input_map_button.name = "OpenInputMapButton"
	_input_map_button.text = "映射"
	_input_map_button.theme_type_variation = &"ToolbarButton"
	_input_map_button.focus_mode = Control.FOCUS_NONE
	_input_map_button.tooltip_text = "打开按键映射表窗口"
	_input_map_button.pressed.connect(_open_input_map_editor)
	input_action_row.add_child(_input_map_button)
	_input_listener_section.add_child(_wrap_drawer_row(input_action_row))

	_input_action_warning = Label.new()
	_input_action_warning.name = "ListenInputActionWarning"
	_input_action_warning.add_theme_font_size_override("font_size", 11)
	_input_action_warning.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_input_action_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_input_action_warning.hide()
	_input_listener_section.add_child(_input_action_warning)

	_input_listener_section.add_child(_make_drawer_hairline())
	var input_mode_row := HBoxContainer.new()
	input_mode_row.add_theme_constant_override("separation", 8)
	input_mode_row.add_child(_make_row_label("交互方式"))
	_input_mode_select = OptionButton.new()
	_input_mode_select.name = "ListenInputModeSelect"
	_input_mode_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for entry in INPUT_MODE_OPTIONS:
		var idx := _input_mode_select.item_count
		_input_mode_select.add_item(String(entry.label))
		_input_mode_select.set_item_metadata(idx, String(entry.id))
	_input_mode_select.item_selected.connect(_on_input_listener_changed)
	input_mode_row.add_child(_input_mode_select)
	_input_listener_section.add_child(_wrap_drawer_row(input_mode_row))

	_input_hold_section = VBoxContainer.new()
	_input_hold_section.name = "ListenInputHoldSection"
	_input_hold_section.add_theme_constant_override("separation", 0)
	_input_hold_section.hide()
	_input_listener_section.add_child(_input_hold_section)
	_input_hold_section.add_child(_make_drawer_hairline())
	var hold_row := HBoxContainer.new()
	hold_row.add_theme_constant_override("separation", 8)
	hold_row.add_child(_make_row_label("长按时长"))
	_input_hold_spin = SpinBox.new()
	_input_hold_spin.name = "ListenInputHoldSpinBox"
	_input_hold_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input_hold_spin.min_value = 0.01
	_input_hold_spin.max_value = 60.0
	_input_hold_spin.step = 0.05
	_input_hold_spin.suffix = " s"
	_input_hold_spin.value = DEFAULT_HOLD_SECONDS
	_input_hold_spin.tooltip_text = "持续按住达到该时长后触发一次，松开后重置计时"
	_input_hold_spin.value_changed.connect(_on_input_listener_changed)
	hold_row.add_child(_input_hold_spin)
	_input_hold_section.add_child(_wrap_drawer_row(hold_row))

	# Tag listener section
	_tag_listener_section = VBoxContainer.new()
	_tag_listener_section.name = "TagListenerSection"
	_tag_listener_section.add_theme_constant_override("separation", 0)
	_tag_listener_section.hide()
	_config_card_rows.add_child(_tag_listener_section)

	var tag_row := HBoxContainer.new()
	tag_row.add_theme_constant_override("separation", 6)
	tag_row.add_child(_make_row_label("目标 Tag"))
	_tag_select = OptionButton.new()
	_tag_select.name = "ListenTagSelect"
	_tag_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tag_select.fit_to_longest_item = false
	_tag_select.clip_text = true
	_tag_select.tooltip_text = "选择监听的托管 Tag"
	_tag_select.item_selected.connect(_on_tag_listener_changed)
	tag_row.add_child(_tag_select)
	_tag_manager_button = Button.new()
	_tag_manager_button.name = "OpenTagManagerButton"
	_tag_manager_button.text = "管理"
	_tag_manager_button.theme_type_variation = &"ToolbarButton"
	_tag_manager_button.focus_mode = Control.FOCUS_NONE
	_tag_manager_button.tooltip_text = "打开 Tag 管理窗口"
	_tag_manager_button.pressed.connect(_open_tag_manager)
	tag_row.add_child(_tag_manager_button)
	_tag_listener_section.add_child(_wrap_drawer_row(tag_row))

	_tag_warning = Label.new()
	_tag_warning.name = "ListenTagWarning"
	_tag_warning.add_theme_font_size_override("font_size", 11)
	_tag_warning.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_tag_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tag_warning.hide()
	_tag_listener_section.add_child(_tag_warning)

	_tag_listener_section.add_child(_make_drawer_hairline())
	var tag_phase_row := HBoxContainer.new()
	tag_phase_row.add_theme_constant_override("separation", 8)
	tag_phase_row.add_child(_make_row_label("监听阶段"))
	_tag_phase_select = OptionButton.new()
	_tag_phase_select.name = "ListenTagPhaseSelect"
	_tag_phase_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for entry in TAG_PHASE_OPTIONS:
		var idx := _tag_phase_select.item_count
		_tag_phase_select.add_item(String(entry.label))
		_tag_phase_select.set_item_metadata(idx, String(entry.id))
	_tag_phase_select.item_selected.connect(_on_tag_listener_changed)
	tag_phase_row.add_child(_tag_phase_select)
	_tag_listener_section.add_child(_wrap_drawer_row(tag_phase_row))

	# Custom event listener section
	_custom_event_listener_section = VBoxContainer.new()
	_custom_event_listener_section.name = "CustomEventListenerSection"
	_custom_event_listener_section.add_theme_constant_override("separation", 0)
	_custom_event_listener_section.hide()
	_config_card_rows.add_child(_custom_event_listener_section)

	var ce_key_row := HBoxContainer.new()
	ce_key_row.add_theme_constant_override("separation", 8)
	ce_key_row.add_child(_make_row_label("事件关键字"))
	_custom_event_key = LineEdit.new()
	_custom_event_key.name = "ListenCustomEventKeyInput"
	_custom_event_key.placeholder_text = "Timeline 自定义事件关键字"
	_custom_event_key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_event_key.tooltip_text = "开放字符串关键字，与 Timeline 自定义事件区间、帧事件及 send_event 匹配"
	_custom_event_key.text_submitted.connect(func(_t: String) -> void: _apply_config())
	_custom_event_key.focus_exited.connect(_apply_config)
	ce_key_row.add_child(_custom_event_key)
	_custom_event_listener_section.add_child(_wrap_drawer_row(ce_key_row))

	_custom_event_listener_section.add_child(_make_drawer_hairline())
	var ce_timing_row := HBoxContainer.new()
	ce_timing_row.add_theme_constant_override("separation", 8)
	ce_timing_row.add_child(_make_row_label("监听时机"))
	_custom_event_timing_select = OptionButton.new()
	_custom_event_timing_select.name = "ListenCustomEventTimingSelect"
	_custom_event_timing_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for entry in CUSTOM_EVENT_TIMING_OPTIONS:
		var idx := _custom_event_timing_select.item_count
		_custom_event_timing_select.add_item(String(entry.label))
		_custom_event_timing_select.set_item_metadata(idx, String(entry.id))
	_custom_event_timing_select.item_selected.connect(_on_custom_event_listener_changed)
	ce_timing_row.add_child(_custom_event_timing_select)
	_custom_event_listener_section.add_child(_wrap_drawer_row(ce_timing_row))

	# --- Section 2: 输入参数 (Wired = read-only badge; Unwired = editable input control) ---
	_inputs_section_wrap = VBoxContainer.new()
	_inputs_section_wrap.name = "NodeInputsSectionWrap"
	_inputs_section_wrap.add_theme_constant_override("separation", 6)
	_inputs_section_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inputs_section_wrap.hide()
	_node_form.add_child(_inputs_section_wrap)

	var inputs_heading := Label.new()
	inputs_heading.text = "输入参数"
	inputs_heading.theme_type_variation = &"TimelineMutedLabel"
	inputs_heading.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_inputs_section_wrap.add_child(inputs_heading)

	var inputs_card := PanelContainer.new()
	inputs_card.name = "NodeInputsRecessedCard"
	inputs_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inputs_card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2.ZERO))
	_inputs_section_wrap.add_child(inputs_card)

	_inputs_list = VBoxContainer.new()
	_inputs_list.name = "NodeInputsList"
	_inputs_list.add_theme_constant_override("separation", 0)
	_inputs_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inputs_card.add_child(_inputs_list)

	# Keep _form_status for error reporting (displayed inside tonal footer when active)
	_form_status = Label.new()
	_form_status.name = "NodeFormStatus"
	_form_status.hide()
	_node_form.add_child(_form_status)

	# --- Integrated Tonal Footer: validation status left, quiet danger delete right ---
	var footer := PanelContainer.new()
	footer.name = "NodeConfigTonalFooter"
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_theme_stylebox_override("panel", WorkspaceTheme.tonal_footer_surface(Vector2(10, 8)))
	_node_form.add_child(footer)

	var footer_row := HBoxContainer.new()
	footer_row.add_theme_constant_override("separation", 6)
	footer.add_child(footer_row)

	_form_valid_dot = Label.new()
	_form_valid_dot.text = "●"
	_form_valid_dot.add_theme_font_size_override("font_size", 10)
	_form_valid_dot.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_form_valid_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer_row.add_child(_form_valid_dot)

	_form_valid_label = Label.new()
	_form_valid_label.name = "NodeValidationLabel"
	_form_valid_label.text = "节点有效"
	_form_valid_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_form_valid_label.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	_form_valid_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_valid_label.clip_text = true
	_form_valid_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	footer_row.add_child(_form_valid_label)

	_apply_button = Button.new()
	_apply_button.name = "ApplyNodeConfigButton"
	_apply_button.text = "应用"
	_apply_button.hide()
	_apply_button.pressed.connect(_apply_config)
	footer_row.add_child(_apply_button)

	_delete_node_button = Button.new()
	_delete_node_button.name = "DeleteNodeButton"
	_delete_node_button.text = "删除节点"
	_delete_node_button.focus_mode = Control.FOCUS_NONE
	_delete_node_button.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	_delete_node_button.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	_delete_node_button.add_theme_color_override("font_hover_color", Color.WHITE)
	_delete_node_button.add_theme_color_override("font_pressed_color", Color.WHITE)
	_delete_node_button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, WorkspaceTheme.RADIUS_SM, Vector2(8, 3)))
	_delete_node_button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.55), WorkspaceTheme.RADIUS_SM, Vector2(8, 3)))
	_delete_node_button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.CLOSE_HOVER, WorkspaceTheme.DANGER, WorkspaceTheme.RADIUS_SM, Vector2(8, 3)))
	_delete_node_button.pressed.connect(delete_selected)
	footer_row.add_child(_delete_node_button)

func _add_config_section(kinds: Array) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 0)
	section.hide()
	_config_card_rows.add_child(section)
	for kind in kinds: _config_sections[kind] = section
	return section

func _add_config_row(section: VBoxContainer, label: String, control: Control) -> void:
	if section.get_child_count() > 0: section.add_child(_make_drawer_hairline())
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(_make_row_label(label))
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	section.add_child(_wrap_drawer_row(row))

func _add_config_option(section: VBoxContainer, label: String, choices: Dictionary) -> OptionButton:
	var option := OptionButton.new()
	for key in choices:
		option.add_item(choices[key])
		option.set_item_metadata(option.item_count - 1, key)
	_add_config_row(section, label, option)
	return option

func _build_operation_sections() -> void:
	_arithmetic_op_select = _add_config_option(_add_config_section(Compiler.ARITHMETIC), "运算符", ARITHMETIC_LABELS)
	_arithmetic_op_select.item_selected.connect(func(index: int) -> void:
		_change_operator(_arithmetic_op_select.get_item_metadata(index)))
	_logic_op_select = _add_config_option(_add_config_section(LOGIC_LABELS.keys()), "逻辑运算", LOGIC_LABELS)
	_logic_op_select.item_selected.connect(func(index: int) -> void:
		_change_operator(_logic_op_select.get_item_metadata(index)))
	_unary_op_select = _add_config_option(_add_config_section(["math_unary"]), "运算方式", UNARY_LABELS)
	_minmax_op_select = _add_config_option(_add_config_section(["math_minmax"]), "取值方式", MINMAX_LABELS)
	_delay_mode_select = _add_config_option(_add_config_section(["delay"]), "重复触发", DELAY_MODE_LABELS)
	_sequence_count = SpinBox.new()
	_sequence_count.min_value = 2
	_sequence_count.max_value = 8
	_sequence_count.step = 1
	_sequence_count.value_changed.connect(func(_v: float) -> void: _apply_config())
	_add_config_row(_add_config_section(["sequence"]), "执行路数", _sequence_count)

	_switch_section = _add_config_section(["switch"])
	_switch_add = Button.new()
	_switch_add.text = "添加分支"
	_switch_add.pressed.connect(_add_switch_case)
	_add_config_row(_switch_section, "匹配项", _switch_add)

	_start_closed = CheckBox.new()
	_start_closed.text = "初始关闭"
	_start_closed.toggled.connect(func(_checked: bool) -> void: _apply_config())
	_add_config_row(_add_config_section(["do_once", "gate"]), "初始状态", _start_closed)

	var log_section := _add_config_section(["log"])
	_log_level_select = _add_config_option(log_section, "日志级别", LOG_LEVEL_LABELS)
	_log_tag = LineEdit.new()
	_log_tag.placeholder_text = "Graph"
	_log_tag.text_submitted.connect(func(_text: String) -> void: _apply_config())
	_log_tag.focus_exited.connect(_apply_config)
	_add_config_row(log_section, "日志标签", _log_tag)
	for option: OptionButton in [_unary_op_select, _minmax_op_select, _delay_mode_select, _log_level_select]:
		option.item_selected.connect(func(_index: int) -> void: _apply_config())

func _sync_operation_section(kind: String, config: Dictionary) -> void:
	for section in _config_sections.values(): section.visible = section == _config_sections.get(kind)
	_log_tag.editable = kind == "log"
	if kind in Compiler.ARITHMETIC:
		_select_option_by_metadata(_arithmetic_op_select, kind)
	elif kind in LOGIC_LABELS:
		_select_option_by_metadata(_logic_op_select, kind)
	match kind:
		"math_unary": _select_option_by_metadata(_unary_op_select, str(config.get("op", "abs")))
		"math_minmax": _select_option_by_metadata(_minmax_op_select, str(config.get("op", "min")))
		"sequence": _sequence_count.set_value_no_signal(config.count if config.get("count") is int else 2)
		"switch": _sync_switch_cases(config.cases if config.get("cases") is Array else [])
		"do_once", "gate": _start_closed.set_pressed_no_signal(config.get("start_closed", false) == true)
		"delay": _select_option_by_metadata(_delay_mode_select, str(config.get("retrigger_mode", "ignore")))
		"log":
			_select_option_by_metadata(_log_level_select, str(config.get("level", "info")))
			_log_tag.text = str(config.get("tag", ""))

func _sync_switch_cases(cases: Array) -> void:
	_switch_add.disabled = cases.size() >= 16
	# Keep editors alive when the document refreshes while a case has focus.
	while _switch_case_edits.size() < mini(cases.size(), 16):
		var i := _switch_case_edits.size()
		var edit := LineEdit.new()
		_switch_case_edits.append(edit)
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.text_submitted.connect(func(value: String) -> void: _change_switch_case(i, value))
		edit.focus_exited.connect(func() -> void: _change_switch_case(i, edit.text))
		var remove := Button.new()
		remove.text = "移除"
		remove.pressed.connect(_remove_switch_case.bind(i))
		var row := HBoxContainer.new()
		row.add_child(edit)
		row.add_child(remove)
		var container := VBoxContainer.new()
		container.add_theme_constant_override("separation", 0)
		_add_config_row(container, "分支 %d" % (i + 1), row)
		container.add_child(_make_drawer_hairline())
		_switch_section.add_child(container)
		_switch_case_rows.append(container)
	for i in _switch_case_edits.size():
		_switch_case_rows[i].visible = i < cases.size()
		if i < cases.size(): _switch_case_edits[i].text = Values.value_text(cases[i])

func _change_switch_case(index: int, text: String) -> void:
	if _syncing_form or selected_id.is_empty() or document == null: return
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if node.id != selected_id or node.type != "switch": continue
		var cases: Array = node.config.cases
		if index < 0 or index >= cases.size(): return
		var parsed := Values.parse_value(text, node.config.get("value_type", TYPE_NIL))
		if parsed.is_empty():
			_set_form_error("匹配项必须为整数")
			return
		if cases[index] == parsed.value:
			_update_drawer_validation_footer()
			return
		if parsed.value in cases:
			_set_form_error("匹配项不能重复")
			return
		cases[index] = parsed.value
		_commit(nodes, "编辑分支匹配项")

func _add_switch_case() -> void:
	if _syncing_form or selected_id.is_empty() or document == null: return
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if node.id != selected_id or node.type != "switch": continue
		var config: Dictionary = node.get_or_add("config", {})
		if config.get("value_type") not in [TYPE_INT, TYPE_STRING]: config.value_type = TYPE_INT
		if not config.get("cases") is Array: config.cases = []
		var cases: Array = config.cases
		if cases.size() >= 16: return
		for i in range(cases.size() + 1):
			var value: Variant = str(i) if node.config.value_type == TYPE_STRING else i
			if value in cases: continue
			cases.append(value)
			_commit(nodes, "添加分支")
			return

func _remove_switch_case(index: int) -> void:
	if _syncing_form or selected_id.is_empty() or document == null: return
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if node.id != selected_id or node.type != "switch": continue
		var cases: Array = node.config.cases
		if index < 0 or index >= cases.size(): return
		cases.remove_at(index)
		# Port IDs use list indices. Retain the surviving cases' destinations.
		var links: Dictionary = node.get("next", {})
		links.erase("case_%d" % index)
		for i in range(index, cases.size()):
			var old := "case_%d" % (i + 1)
			if links.has(old):
				links["case_%d" % i] = links[old]
				links.erase(old)
		_commit(nodes, "移除分支")

func _enter_tree() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if document != null and is_instance_valid(canvas) and _edges_connected_generation != _rebuild_generation:
		_connect_edges.call_deferred(_rebuild_generation)
	if is_instance_valid(_debug_layer):
		_debug_layer.queue_redraw()

func _exit_tree() -> void:
	_hide_popups()
	_cancel_blackboard_drop()
	if is_queued_for_deletion() and is_instance_valid(config_drawer) and config_drawer.get_content() != null:
		config_drawer.detach_content()

func prepare_for_reparent() -> void:
	_hide_popups()
	_cancel_blackboard_drop()
	if is_instance_valid(canvas):
		_reparent_scroll = canvas.scroll_offset
		_reparent_zoom = canvas.zoom
		_has_reparent_view = true

func after_reparent() -> void:
	owner = null
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if _has_reparent_view and is_instance_valid(canvas):
		canvas.zoom = _reparent_zoom
		canvas.scroll_offset = _reparent_scroll
		_restore_reparent_view.call_deferred()
	if document != null and is_instance_valid(canvas) and _edges_connected_generation != _rebuild_generation:
		_connect_edges.call_deferred(_rebuild_generation)
	if is_instance_valid(_debug_layer):
		_debug_layer.queue_redraw()
	if not _markers.is_empty():
		_layout_markers.call_deferred()

func _restore_reparent_view() -> void:
	if not _has_reparent_view or not is_instance_valid(canvas):
		return
	var target_zoom := _reparent_zoom
	var target_scroll := _reparent_scroll
	_has_reparent_view = false
	canvas.zoom = target_zoom
	canvas.scroll_offset = target_scroll
	canvas.set_deferred("scroll_offset", target_scroll)
	if not _markers.is_empty():
		_layout_markers()

func _hide_popups() -> void:
	if is_instance_valid(_node_picker): _node_picker.close_picker()
	if is_instance_valid(_node_menu): _node_menu.hide()
	if is_instance_valid(_field_drop_menu): _field_drop_menu.hide()
	for opt: OptionButton in [_type, _palette, _action_preset, _blackboard_key_select, _declaration_select,
			_compare_op_select, _logic_op_select,
			_input_action_select, _input_mode_select, _tag_select, _tag_phase_select, _custom_event_timing_select,
			_arithmetic_op_select, _unary_op_select, _minmax_op_select, _delay_mode_select, _log_level_select]:
		if is_instance_valid(opt):
			var popup: PopupMenu = opt.get_popup()
			if is_instance_valid(popup): popup.hide()
	if is_instance_valid(canvas) and is_instance_valid(canvas._port_hint):
		canvas._port_hint.hide()

func _process(delta: float) -> void:
	# GraphEdit owns node and viewport transforms, so marker annotations follow
	# the live controls rather than a snapshot taken while rebuilding.
	if not is_visible_in_tree():
		return
	# Programmatic GraphEdit view changes don't always emit scroll_offset_changed.
	if _node_picker.visible:
		_close_picker_if_view_changed(canvas.scroll_offset)
	if not _markers.is_empty():
		_layout_markers()
	if _debug_trace is Dictionary and not _debug_trace.is_empty() and is_instance_valid(_debug_layer):
		if not _debug_paused:
			_debug_anim_time = (_debug_anim_time if _debug_anim_time is float else 0.0) + delta
		_debug_layer.queue_redraw()


func set_runtime_trace(trace: Dictionary, snapshot_time_msec: int, paused: bool = false) -> void:
	if trace.is_empty():
		clear_runtime_trace()
		return
	_debug_trace = trace.duplicate(true)
	_debug_snapshot_time_msec = snapshot_time_msec
	_debug_snapshot_local_msec = Time.get_ticks_msec()
	_debug_paused = paused
	if is_instance_valid(_debug_layer):
		_debug_layer.queue_redraw()


func clear_runtime_trace() -> void:
	if _debug_trace.is_empty(): return
	_debug_trace.clear()
	if is_instance_valid(_debug_layer):
		_debug_layer.queue_redraw()

func _button(parent: Node, text: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(callback)
	parent.add_child(button)

func set_graph(graph: Resource, board: Resource, context: String = "") -> void:
	if document != graph or schema != board:
		_hide_popups()
		_cancel_blackboard_drop()
	if document != graph:
		selected_id = ""
		_open_drawer_on_rebuild = false
		if is_instance_valid(config_drawer) and config_drawer.is_open():
			config_drawer.close_drawer(false)
		if _key != null:
			_key.text = ""
			_value.text = ""
			_key.editable = false
			_value.editable = false
			_type.disabled = true
		if _custom_event_key != null:
			_custom_event_key.text = ""
			_custom_event_key.editable = false
	document = graph
	schema = board
	if canvas == null: return
	_heading.text = context
	_name.text = graph.display_name
	_rebuild()

func _rename(value: String) -> void:
	value = value.strip_edges()
	if document != null and not value.is_empty() and value != document.display_name:
		edit_requested.emit(document, {"display_name": value}, "重命名蓝图")

func set_back_label(text: String) -> void:
	_back_button.text = text

func _node(id: String) -> Dictionary:
	if document == null: return {}
	for node in document.nodes:
		if String(node.id) == id: return node
	return {}

func _input_names(node: Dictionary) -> Array:
	if node.type in Compiler.ARITHMETIC or node.type in Compiler.COMPARISONS: return ["a", "b"]
	match String(node.type):
		"write", "set_variable": return ["value"]
		"branch": return ["condition"]
		"math_unary", "logic_not", "switch": return ["value"]
		"cooldown", "delay": return ["duration"]
		"log": return ["message"]
		"clamp": return ["value", "min", "max"]
		"lerp": return ["a", "b", "weight"]
		"random_range": return ["min", "max"]
		"select": return ["condition", "a", "b"]
		"math_minmax", "logic_and", "logic_or": return ["a", "b"]
		"call":
			var action_name: Variant = node.get("config", {}).get("action")
			var actions := _editor_actions()
			if actions.has(action_name):
				var action_inputs: Variant = actions[action_name].get("inputs", {})
				if action_inputs is Dictionary:
					return action_inputs.keys()
			return []
		"emit":
			var signature: Variant = document.events.get(node.get("config", {}).get("event"), {})
			return signature.keys() if signature is Dictionary else []
	return []

func _editor_actions() -> Dictionary:
	# Keep port resolution aligned with the compiler context used by validation.
	var registry := Registry.new()
	Registry.register_builtin_editor_actions(registry)
	return registry.snapshot()

func _editor_events() -> Dictionary:
	var events: Dictionary = Compiler.RESERVED.duplicate(true)
	if document.events is Dictionary:
		for name in document.events:
			if document.events[name] is Dictionary:
				events[name] = document.events[name].duplicate(true)
	return events

## resolved_types supplies the compiler's declaration-driven ports first; static
## and stored ports remain visible with an unresolved type when context is gone.
func _display_inputs(node: Dictionary, resolved_types: Dictionary) -> Array:
	var names: Array = []
	for key in resolved_types.keys():
		names.append(key)
	for key in _input_names(node):
		if not names.has(key): names.append(key)
	for key in node.get("inputs", {}).keys():
		if not names.has(key): names.append(key)
	var literals: Variant = node.get("config", {}).get("input_values")
	if literals is Dictionary:
		for key in literals:
			if Types.identifier(key) and not names.has(key): names.append(key)
	return names

func _effective_input(value: Variant, port_type: int) -> Variant:
	if port_type == TYPE_NIL or Types.matches(value, port_type): return value
	return Types.convert(value, port_type).value

func _port_tooltip(type: int, _has_default: bool = false, _default_value: Variant = null, _extra_hint: String = "") -> String:
	if type not in Types.SUPPORTED: return UNRESOLVED_TYPE_TEXT
	return "类型：" + Types.type_name(type)

func _exec_output_label(port: String, config: Dictionary) -> String:
	if port.begins_with("then_"):
		return "顺序 %d" % (port.substr(5).to_int() + 1)
	if port.begins_with("case_") and config.get("cases") is Array:
		var i := port.substr(5).to_int()
		if i < config.cases.size(): return "匹配 %s" % var_to_str(config.cases[i])
	return PORT_LABELS.get(port, port)

func _node_summary(source: Dictionary) -> String:
	var node_type := String(source.get("type", ""))
	var config: Dictionary = source.get("config", {}) if source.get("config", {}) is Dictionary else {}
	var type_name := Types.type_name(config.get("value_type", TYPE_NIL) if config.get("value_type") is int else TYPE_NIL)
	if node_type in Compiler.ARITHMETIC or node_type in Compiler.COMPARISONS:
		return type_name
	match node_type:
		"math_unary": return "%s · %s" % [UNARY_LABELS.get(config.get("op"), "请选择"), type_name]
		"math_minmax": return "%s · %s" % [MINMAX_LABELS.get(config.get("op"), "请选择"), type_name]
		"clamp", "random_range": return type_name
		"lerp": return "A → B"
		"logic_and": return "A 且 B"
		"logic_or": return "A 或 B"
		"logic_not": return "取反"
		"select": return "%s · 真 A / 假 B" % type_name
		"sequence": return "%s 路" % config.get("count", 2)
		"switch": return "%s · %d 项" % [type_name, config.cases.size() if config.get("cases") is Array else 0]
		"do_once", "gate": return "初始关闭" if config.get("start_closed", false) else "初始打开"
		"flip_flop": return "A → B"
		"cooldown": return "就绪 / 冷却中"
		"delay": return DELAY_MODE_LABELS.get(config.get("retrigger_mode", "ignore"), "请选择")
		"log":
			var tag := str(config.get("tag", ""))
			return "%s · %s" % [LOG_LEVEL_LABELS.get(config.get("level", "info"), "请选择"), tag if not tag.is_empty() else "Graph"]
		"listen_input":
			var action_id := String(config.get("action", "")).strip_edges()
			var action_label := "未选择按键"
			if not action_id.is_empty():
				if InputMapping.has_action(StringName(action_id)):
					action_label = InputMapping.get_action_display_name(StringName(action_id))
				else:
					action_label = "未知按键(%s)" % action_id
			var mode := String(config.get("mode", "pressed"))
			var mode_label := String(INPUT_MODE_LABELS.get(mode, mode))
			if mode == "hold":
				var hold_sec := float(config.get("hold_seconds", DEFAULT_HOLD_SECONDS))
				return "%s · %s %.2fs" % [action_label, mode_label, hold_sec]
			return "%s · %s" % [action_label, mode_label]
		"listen_tag":
			var tag_id := String(config.get("tag_id", "")).strip_edges()
			var tag_label := "未选择 Tag"
			if not tag_id.is_empty():
				var resolved := TagBridge.tag_name(StringName(tag_id))
				tag_label = resolved if not resolved.is_empty() else "失效 Tag"
			var phase := String(config.get("phase", "added"))
			var phase_label := String(TAG_PHASE_LABELS.get(phase, phase))
			return "%s · %s" % [tag_label, phase_label]
		"listen_custom_event":
			var event_key := String(config.get("event_key", "")).strip_edges()
			var key_label := event_key if not event_key.is_empty() else "未填写关键字"
			var timing := String(config.get("timing", "begin"))
			var timing_label := String(CUSTOM_EVENT_TIMING_SHORT.get(timing, timing))
			return "%s · %s" % [key_label, timing_label]
	return str(config.get("key", config.get("event", config.get("action", config.get("value", "")))))

func _kind_label(kind: String) -> String:
	if kind in ARITHMETIC_LABELS: return ARITHMETIC_LABELS[kind]
	if kind in LOGIC_LABELS: return LOGIC_LABELS[kind]
	if kind == "logic_not": return "逻辑非 (!)"
	for option in COMPARE_OP_OPTIONS:
		if option.type == kind: return option.label
	var index := KINDS.find(kind)
	return NAMES[index] if index >= 0 else "未知节点"

func _node_title(source: Dictionary) -> String:
	var kind := String(source.get("type", ""))
	var label := _kind_label(kind)
	if kind in LOGIC_LABELS or kind == "logic_not": return label
	var summary := _node_summary(source)
	if kind == "call" and summary in ACTION_LABELS:
		label = ACTION_LABELS[summary]
	return label + (" · " + summary if not summary.is_empty() else "")

func refresh_external_catalogs() -> void:
	if document == null or not is_instance_valid(canvas):
		return
	for node_name in _ports:
		var ports: Dictionary = _ports[node_name]
		var source := _node(String(ports.get("id", "")))
		if source.is_empty():
			continue
		var gn := canvas.get_node_or_null(NodePath(String(node_name))) as GraphNode
		if gn == null:
			continue
		gn.title = _node_title(source)
	if not selected_id.is_empty():
		var selected_node := _node(selected_id)
		if not selected_node.is_empty() and String(selected_node.get("type", "")) in ["listen_input", "listen_tag"]:
			var drawer_open: bool = is_instance_valid(config_drawer) and config_drawer.is_open() and config_drawer.get_content() == _node_form
			_select(selected_id, drawer_open)

func _rebuild() -> void:
	_rebuild_generation += 1
	var generation := _rebuild_generation
	_clear_markers()
	canvas.clear_port_tooltips()
	canvas.clear_connections()
	for child in canvas.get_children():
		if child is GraphNode:
			canvas.remove_child(child)
			child.queue_free()
	_ports.clear()
	var fields: Dictionary = schema.fields if schema != null else {}
	var variables: Dictionary = document.variables if document.variables is Dictionary else {}
	var actions := _editor_actions()
	var events := _editor_events()
	var compiler := Compiler.new()
	# A source whose field/context was removed may still be referenced by an
	# existing target input. Keep those edges removable even though the port
	# type itself no longer resolves.
	var linked_sources := {}
	for node in document.nodes:
		for target in node.get("inputs", {}).values():
			linked_sources[String(target)] = true
	var prev_suppress := _suppress_selection_events
	_suppress_selection_events = true
	for index in range(document.nodes.size()):
		var source: Dictionary = document.nodes[index]
		var node := GraphNode.new()
		node.name = "N%s" % index
		var config: Dictionary = source.get("config", {})
		node.title = _node_title(source)
		node.tooltip_text = "节点标识：" + String(source.id)
		node.position_offset = source.get("position", Vector2(60 + index * 190, 80 + (index % 3) * 100))
		node.selected = String(source.id) == selected_id
		var pure: bool = source.type in Compiler.PURE
		var output_types: Dictionary = {}
		if pure:
			output_types["value"] = compiler.resolve_output_type(source, fields, variables)
		var resolved_inputs := compiler.resolve_input_types(source, fields, variables, actions, events)
		var resolved_defaults := compiler.resolve_input_defaults(source, actions)
		var exec_inputs := Compiler.exec_inputs(source)
		var exec_outputs := Compiler.exec_outputs(source)
		var inputs := exec_inputs.duplicate()
		var outputs := exec_outputs.duplicate()
		var rows: Array = []
		# Slot rows may be one-sided. Only enabled pins contribute a port index.
		# Execution band comes first; data inputs and outputs share the data band below.
		for i in range(maxi(exec_inputs.size(), exec_outputs.size())):
			rows.append({"left": exec_inputs[i] if i < exec_inputs.size() else "",
				"right": exec_outputs[i] if i < exec_outputs.size() else "", "data": false})
		var input_types: Dictionary = {}
		var input_keys := _display_inputs(source, resolved_inputs)
		for key in input_keys:
			input_types[key] = resolved_inputs.get(key, TYPE_NIL)
			inputs.append(key)
		var data_outputs: Array = ["value"] if pure else []
		outputs.append_array(data_outputs)
		for i in range(maxi(input_keys.size(), data_outputs.size())):
			rows.append({"left": input_keys[i] if i < input_keys.size() else "",
				"right": data_outputs[i] if i < data_outputs.size() else "", "data": true})
		var input_values: Dictionary = config.get("input_values", {}) if config.get("input_values", {}) is Dictionary else {}
		var wired_inputs: Dictionary = source.get("inputs", {}) if source.get("inputs", {}) is Dictionary else {}
		for i in range(rows.size()):
			var row: Dictionary = rows[i]
			var slot_row := HBoxContainer.new()
			slot_row.custom_minimum_size = Vector2(148, 22)
			slot_row.add_theme_constant_override("separation", 8)
			slot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var left_label_text: String = PORT_LABELS.get(row.left, row.left)
			var right_label_text: String = PORT_LABELS.get(row.right, row.right) if row.data else _exec_output_label(row.right, config)
			if not left_label_text.is_empty():
				var l_lbl := Label.new()
				l_lbl.text = left_label_text
				l_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
				l_lbl.add_theme_font_size_override("font_size", 12)
				l_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
				l_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				slot_row.add_child(l_lbl)
				if row.data and not wired_inputs.has(row.left) and input_values.has(row.left):
					var chip := PanelContainer.new()
					chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
					chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
					chip.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(6, 1)))
					var chip_lbl := Label.new()
					var effective: Variant = _effective_input(input_values[row.left], input_types[row.left])
					chip_lbl.text = Values.value_text(effective) if effective != null else "类型不匹配"
					chip_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
					chip_lbl.add_theme_font_override("font", WorkspaceTheme.mono_font())
					chip_lbl.add_theme_font_size_override("font_size", 11)
					chip_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
					chip.add_child(chip_lbl)
					slot_row.add_child(chip)
			var spacer := Control.new()
			spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
			slot_row.add_child(spacer)
			if not right_label_text.is_empty():
				var r_lbl := Label.new()
				r_lbl.text = right_label_text
				r_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
				r_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
				r_lbl.add_theme_font_size_override("font_size", 12)
				r_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
				r_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				slot_row.add_child(r_lbl)
			node.add_child(slot_row)
			var left_type := 0
			var right_type := 0
			var left_color := WorkspaceTheme.PIN_EXEC
			var right_color := WorkspaceTheme.PIN_EXEC
			var left_icon: Texture2D = IconLibrary.texture(&"pin_exec_hollow", 12)
			var right_icon: Texture2D = IconLibrary.texture(&"pin_exec_hollow", 12)
			if row.data:
				left_icon = IconLibrary.texture(&"pin_data_hollow", 12)
				right_icon = IconLibrary.texture(&"pin_data_hollow", 12)
				if not row.left.is_empty():
					var input_type: int = input_types.get(row.left, TYPE_NIL)
					left_type = input_type if input_type in Types.SUPPORTED else -1
					left_color = WorkspaceTheme.pin_color(input_type)
				else:
					left_color = WorkspaceTheme.PIN_UNRESOLVED
				if not row.right.is_empty():
					var output_type: int = output_types.get(row.right, TYPE_NIL)
					if output_type in Types.SUPPORTED:
						right_type = output_type
						right_color = WorkspaceTheme.pin_color(output_type)
					elif linked_sources.has(String(source.id)):
						right_type = UNRESOLVED_LINKED_SLOT_TYPE
						right_color = WorkspaceTheme.PIN_UNRESOLVED
					else:
						right_type = -1
						right_color = WorkspaceTheme.PIN_UNRESOLVED
				else:
					right_color = WorkspaceTheme.PIN_UNRESOLVED
			node.set_slot(i, not row.left.is_empty(), left_type, left_color, not row.right.is_empty(), right_type, right_color)
			if not row.left.is_empty():
				node.set_slot_custom_icon_left(i, left_icon)
			if not row.right.is_empty():
				node.set_slot_custom_icon_right(i, right_icon)
		var action_id := String(config.get("action", "")) if source.type == "call" else ""
		var port_hints: Dictionary = ACTION_PORT_HINTS.get(action_id, {})
		for key in input_keys:
			var has_default := resolved_defaults.has(key)
			var default_val: Variant = resolved_defaults.get(key) if has_default else null
			var hint_text := String(port_hints.get(key, ""))
			canvas.set_port_tooltip(node.name, inputs.find(key), false, _port_tooltip(input_types.get(key, TYPE_NIL), has_default, default_val, hint_text))
		for key in data_outputs:
			canvas.set_port_tooltip(node.name, outputs.find(key), true, _port_tooltip(output_types.get(key, TYPE_NIL)))
		canvas.add_child(node)
		preload("res://addons/ability_editor/editor/node_style.gd").apply(node, _node_category(source.type))
		_ports[node.name] = {"id": String(source.id), "inputs": inputs, "outputs": outputs,
			"exec_inputs": exec_inputs, "exec_outputs": exec_outputs,
			"input_types": input_types, "output_types": output_types}
		node.node_selected.connect(_on_graph_node_selected.bind(String(source.id)))
		node.node_deselected.connect(_on_graph_node_deselected.bind(String(source.id)))
		node.dragged.connect(func(_from: Vector2, to: Vector2) -> void: _move(String(source.id), to))
	_suppress_selection_events = prev_suppress
	# GraphEdit cannot draw a connection while its GraphNodes are hidden: their
	# port caches are empty, and the deferred connection draw reads the source
	# ports. Defer the hand-off until the canvas is visible so every connected
	# port index is valid before GraphEdit owns the connection.
	_connect_edges.call_deferred(generation)
	if _marker_layer != null:
		canvas.move_child(_marker_layer, canvas.get_child_count() - 1)
	if is_instance_valid(_debug_layer):
		canvas.move_child(_debug_layer, canvas.get_child_count() - 1)
		_debug_layer.queue_redraw()
	_rebuild_markers()
	var edge_count := 0
	for n in document.nodes:
		edge_count += (n.get("inputs", {}) as Dictionary).size() + (n.get("next", {}) as Dictionary).size()
	_set_graph_status("%d 个节点 · %d 条连线" % [document.nodes.size(), edge_count], false, true)
	if not selected_id.is_empty() and not _node(selected_id).is_empty():
		var keep_open: bool = _open_drawer_on_rebuild or (is_instance_valid(config_drawer) and config_drawer.is_open() and config_drawer.get_content() == _node_form)
		_open_drawer_on_rebuild = false
		_select(selected_id, keep_open)
	else:
		_open_drawer_on_rebuild = false
		if not selected_id.is_empty():
			selected_id = ""
			if is_instance_valid(config_drawer) and config_drawer.is_open() and config_drawer.get_content() == _node_form:
				config_drawer.close_drawer(false)

func _exec_target_id(target: Variant) -> String:
	return str(target.get("node", "")) if target is Dictionary else str(target)

func _exec_target_port(target: Variant) -> String:
	return str(target.get("port", "")) if target is Dictionary else "@in"

func _connect_edges(generation: int) -> void:
	if generation != _rebuild_generation or not is_inside_tree() or not is_instance_valid(canvas): return
	while not canvas.is_visible_in_tree():
		await get_tree().process_frame
		if generation != _rebuild_generation or not is_inside_tree() or not is_instance_valid(canvas): return
	var exec_filled := IconLibrary.texture(&"pin_exec", 12)
	var data_filled := IconLibrary.texture(&"pin_data", 12)
	for node_name in _ports:
		var ports: Dictionary = _ports[node_name]
		var source := _node(ports.id)
		var from_node := canvas.get_node_or_null(NodePath(String(node_name))) as GraphNode
		if from_node == null: continue
		for port in source.get("next", {}):
			var target_name := _visual_name(_exec_target_id(source.next[port]))
			if target_name == &"" or not ports.exec_outputs.has(port): continue
			var to_node := canvas.get_node_or_null(NodePath(String(target_name))) as GraphNode
			if to_node == null: continue
			var from_port: int = ports.exec_outputs.find(port)
			var to_port: int = _ports[target_name].exec_inputs.find(_exec_target_port(source.next[port]))
			if from_port < 0 or from_port >= from_node.get_output_port_count(): continue
			if to_port < 0 or to_port >= to_node.get_input_port_count(): continue
			canvas.connect_node(node_name, from_port, target_name, to_port)
			if exec_filled != null:
				from_node.set_slot_custom_icon_right(from_node.get_output_port_slot(from_port), exec_filled)
				to_node.set_slot_custom_icon_left(to_node.get_input_port_slot(to_port), exec_filled)
		for port in source.get("inputs", {}):
			var from_name := _visual_name(String(source.inputs[port]))
			if from_name == &"" or not ports.input_types.has(port): continue
			var from_ports: Dictionary = _ports[from_name]
			if not from_ports.outputs.has("value"): continue
			var source_node := canvas.get_node_or_null(NodePath(String(from_name))) as GraphNode
			var target_node := canvas.get_node_or_null(NodePath(String(node_name))) as GraphNode
			if source_node == null or target_node == null: continue
			var data_from: int = from_ports.outputs.find("value")
			var data_to: int = ports.inputs.find(port)
			if data_from < 0 or data_to < 0: continue
			if data_from >= source_node.get_output_port_count() or data_to >= target_node.get_input_port_count(): continue
			canvas.connect_node(from_name, data_from, node_name, data_to)
			if data_filled != null:
				source_node.set_slot_custom_icon_right(source_node.get_output_port_slot(data_from), data_filled)
				target_node.set_slot_custom_icon_left(target_node.get_input_port_slot(data_to), data_filled)
	_edges_connected_generation = generation

func _clear_markers() -> void:
	_markers.clear()
	if _marker_layer == null: return
	for child in _marker_layer.get_children():
		_marker_layer.remove_child(child)
		child.free()

func _rebuild_markers() -> void:
	_clear_markers()
	if _marker_layer == null: return
	for node_name in _ports:
		var target_ports: Dictionary = _ports[node_name]
		var target := _node(target_ports.id)
		for port in target.get("inputs", {}):
			var target_index: int = target_ports.inputs.find(port)
			if target_index < 0: continue
			var from_name := _visual_name(String(target.inputs[port]))
			if from_name == &"": continue
			var from_ports: Dictionary = _ports[from_name]
			if not from_ports.outputs.has("value"): continue
			var from_type: int = from_ports.output_types.get("value", TYPE_NIL)
			var to_type: int = target_ports.input_types.get(port, TYPE_NIL)
			if from_type == to_type or from_type == TYPE_NIL or to_type == TYPE_NIL: continue
			if not Types.can_convert(from_type, to_type): continue
			var label := Label.new()
			label.name = "Conversion_%s_%s" % [node_name, port]
			label.text = Types.conversion_label(from_type, to_type)
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			label.add_theme_font_size_override("font_size", 11)
			label.add_theme_color_override("font_color", WorkspaceTheme.WARNING.lightened(0.15))
			var style := WorkspaceTheme.surface(Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.96), WorkspaceTheme.WARNING, WorkspaceTheme.RADIUS_SM, Vector2(6, 1))
			label.add_theme_stylebox_override("normal", style)
			_marker_layer.add_child(label)
			label.reset_size()
			_markers.append({"label": label,
				"from": from_name, "from_port": from_ports.outputs.find("value"),
				"to": node_name, "to_port": target_index})
	_layout_markers()

func _layout_markers() -> void:
	for marker in _markers:
		var label: Label = marker.get("label")
		if not is_instance_valid(label): continue
		var from_node := canvas.get_node_or_null(String(marker.from)) as GraphNode
		var to_node := canvas.get_node_or_null(String(marker.to)) as GraphNode
		if from_node == null or to_node == null: continue
		# GraphNode builds its port caches during the first layout pass; skip a
		# frame rather than querying an out-of-range port on a fresh node.
		if marker.from_port >= from_node.get_output_port_count() or marker.to_port >= to_node.get_input_port_count(): continue
		var start: Vector2 = from_node.position + from_node.get_output_port_position(marker.from_port) * from_node.scale
		var end: Vector2 = to_node.position + to_node.get_input_port_position(marker.to_port) * to_node.scale
		label.position = ((start + end) * 0.5 - label.size * 0.5 + Vector2(0, -14)).round()

## Resolved editor-facing port type. TYPE_NIL means the current document
## context cannot type the port (for example a missing field or signature).
func resolved_port_type(node_id: String, port: String, output: bool = false) -> int:
	for node_name in _ports:
		if _ports[node_name].id != node_id: continue
		var types: Dictionary = _ports[node_name].get("output_types" if output else "input_types", {})
		return types.get(port, TYPE_NIL)
	return TYPE_NIL

func port_index(node_id: String, port: String, output: bool = false) -> int:
	for node_name in _ports:
		if _ports[node_name].id != node_id: continue
		return _ports[node_name].get("outputs" if output else "inputs", []).find(port)
	return -1

func conversion_labels() -> PackedStringArray:
	var result := PackedStringArray()
	for marker in _markers:
		var label: Label = marker.get("label")
		if is_instance_valid(label): result.append(label.text)
	return result

func _visual_name(id: String) -> StringName:
	for key in _ports:
		if _ports[key].id == id: return key
	return &""

func _selected_node_ids() -> Array[String]:
	var result: Array[String] = []
	if not is_instance_valid(canvas): return result
	for child in canvas.get_children():
		if child is GraphNode and child.selected and _ports.has(child.name):
			result.append(String(_ports[child.name].id))
	return result

func _deselect_all_nodes() -> void:
	if not is_instance_valid(canvas): return
	var prev_suppress := _suppress_selection_events
	_suppress_selection_events = true
	for child in canvas.get_children():
		if child is GraphNode and child.selected:
			child.selected = false
	_suppress_selection_events = prev_suppress

func _on_graph_node_selected(id: String) -> void:
	if _suppress_selection_events: return
	var selected := _selected_node_ids()
	if selected.size() > 1:
		selected_id = ""
		if is_instance_valid(config_drawer) and config_drawer.is_open():
			config_drawer.close_drawer(false)
		return
	_select(id, true)

func _on_graph_node_deselected(_id: String) -> void:
	if _suppress_selection_events: return
	var selected := _selected_node_ids()
	if selected.is_empty():
		selected_id = ""
		if is_instance_valid(config_drawer) and config_drawer.is_open() and config_drawer.get_content() == _node_form:
			config_drawer.close_drawer(false)
	elif selected.size() == 1:
		_select(selected[0], true)

func _point_hits_node_or_menu(point: Vector2) -> bool:
	if not is_instance_valid(canvas): return false
	if canvas.show_menu:
		var menu_hbox := canvas.get_menu_hbox()
		if is_instance_valid(menu_hbox) and menu_hbox.visible:
			var menu_ctrl: Control = menu_hbox.get_parent() as Control if menu_hbox.get_parent() is PanelContainer else menu_hbox
			if is_instance_valid(menu_ctrl) and menu_ctrl.visible:
				var menu_rect := Rect2(menu_ctrl.position, menu_ctrl.size)
				if canvas.is_inside_tree() and menu_ctrl.is_inside_tree():
					var g_pos := menu_ctrl.get_global_rect().position - canvas.get_global_rect().position
					menu_rect = Rect2(g_pos, menu_ctrl.get_global_rect().size)
				if menu_rect.has_point(point):
					return true
	var pad := float(canvas.get_theme_constant("port_hotzone_outer_extent"))
	for child in canvas.get_children():
		if child is GraphNode and child.is_visible_in_tree():
			var rect := Rect2(child.position, child.size * child.scale).grow_individual(pad, 0.0, pad, 0.0)
			if rect.has_point(point):
				return true
	return false

func _on_canvas_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if not _point_hits_node_or_menu(event.position):
			if is_instance_valid(config_drawer) and config_drawer.is_open():
				_clear_selection_and_close_drawer()

func clear_node_selection() -> void:
	selected_id = ""
	_open_drawer_on_rebuild = false
	_deselect_all_nodes()

func _on_drawer_closed() -> void:
	clear_node_selection()

func _on_drawer_content_detached(content: Control) -> void:
	if content == _node_form and is_instance_valid(_node_form_parking):
		_node_form.hide()
		if _node_form.get_parent() != _node_form_parking:
			if _node_form.get_parent() != null:
				_node_form.get_parent().remove_child(_node_form)
			_node_form_parking.add_child(_node_form)
		if is_instance_valid(config_drawer) and config_drawer.is_open():
			clear_node_selection()

func _clear_selection_and_close_drawer() -> void:
	clear_node_selection()
	if is_instance_valid(config_drawer) and config_drawer.is_open():
		config_drawer.close_drawer(false)

func close_config_drawer() -> void:
	_clear_selection_and_close_drawer()

func handle_escape() -> bool:
	if is_instance_valid(_node_picker) and _node_picker.is_visible_in_tree():
		_node_picker.close_picker()
		return true
	if is_instance_valid(_node_menu) and _node_menu.visible:
		return false
	if is_instance_valid(_field_drop_menu) and _field_drop_menu.visible:
		return false
	if is_instance_valid(config_drawer):
		return config_drawer.handle_escape()
	return false

func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree(): return
	if not event is InputEventKey or not event.pressed or event.echo: return
	if event.keycode == KEY_ESCAPE and not event.ctrl_pressed and not event.meta_pressed and not event.alt_pressed:
		if handle_escape():
			var vp := get_viewport()
			if vp != null: vp.set_input_as_handled()

func _node_category(node_type: String) -> String:
	return Compiler.category(node_type)

func _node_accent(node_type: String) -> Color:
	return WorkspaceTheme.bp_color(_node_category(node_type))

func _set_graph_status(message: String, is_error: bool = false, is_ok: bool = false) -> void:
	if is_instance_valid(_status):
		_status.text = message
		if is_error:
			_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
		elif is_ok:
			_status.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		else:
			_status.remove_theme_color_override("font_color")
	if is_instance_valid(_status_dot):
		_status_dot.add_theme_color_override("font_color", WorkspaceTheme.DANGER if is_error else (WorkspaceTheme.SUCCESS if is_ok else WorkspaceTheme.MUTED))

func _value_placeholder(value_type: int) -> String:
	match value_type:
		TYPE_BOOL: return "true 或 false"
		TYPE_INT: return "整数（如 0）"
		TYPE_FLOAT: return "小数（如 1.0）"
		TYPE_STRING: return "文本内容"
		TYPE_VECTOR2: return "x, y（如 0, 0）"
		TYPE_VECTOR3: return "x, y, z（如 0, 0, 0）"
	return "常量值"

func _format_key_hint(node_type: String) -> String:
	match node_type:
		"argument":
			return "仅在事件入口（entry）下游生效，监听节点和延迟完成后不可用。参数名与类型须匹配入口声明。"
		"call":
			var actions := _editor_actions()
			var builtin_names := PackedStringArray()
			for id in actions.keys():
				builtin_names.append(String(id))
			return "内置能力：%s（亦可填写自定义宿主能力 ID）" % ", ".join(builtin_names)
	return ""

func _select_option_by_metadata(option: OptionButton, expected: String) -> bool:
	if not is_instance_valid(option): return false
	for i in range(option.item_count):
		if String(option.get_item_metadata(i)) == expected:
			option.select(i)
			return true
	return false

func _open_input_map_editor() -> void:
	if Engine.has_meta(&"projectx_input_map_open_editor"):
		var cb: Variant = Engine.get_meta(&"projectx_input_map_open_editor")
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call()

func _open_tag_manager() -> void:
	TagBridge.open_manager()

func _is_field_available(field: Variant, node_type: String) -> bool:
	return (field is Dictionary and field.get("type") in Types.SUPPORTED
		and (node_type not in ["write", "set_variable"] or bool(field.get("writable", true))))

func _declaration_choices(node_type: String) -> Dictionary:
	var choices := {}
	if node_type in ["entry", "emit"]:
		if node_type == "entry": choices.merge(ENTRY_LABELS)
		for event in document.events:
			if Types.identifier(event) and event not in Compiler.RESERVED and document.events[event] is Dictionary:
				choices[String(event)] = String(event)
	else:
		for key in document.variables:
			var field: Variant = document.variables[key]
			if not Types.identifier(key) or not _is_field_available(field, node_type): continue
			var label: String = Values.LABELS[Types.SUPPORTED.find(field.type)]
			choices[String(key)] = "%s · %s" % [key, label] + ("" if field.get("writable", true) else " · 只读")
	return choices

func _populate_declaration_options(node_type: String, current: String) -> void:
	var choices := _declaration_choices(node_type)
	var subject := "私有变量" if node_type in ["variable", "set_variable"] else "自定义事件"
	if node_type == "entry": subject = "入口事件"
	var option := _declaration_select
	option.clear()
	option.disabled = choices.is_empty()
	var warning := ""
	if current.is_empty():
		option.add_item("暂无可用%s" % subject if option.disabled else "请选择%s…" % subject)
		option.set_item_metadata(0, "")
		option.set_item_disabled(0, true)
		if not option.disabled: warning = "请选择一个%s。" % subject
	for key in choices:
		option.add_item(choices[key])
		option.set_item_metadata(option.item_count - 1, key)
		option.set_item_tooltip(option.item_count - 1, choices[key])
	if not _select_option_by_metadata(option, current):
		var caption := "未知%s" % subject
		var field: Variant = document.variables.get(current)
		if node_type == "emit" and current in Compiler.RESERVED:
			caption = "保留事件"
		elif node_type == "set_variable" and field is Dictionary and not field.get("writable", true):
			caption = "只读私有变量"
		warning = "%s「%s」不可用，请重新选择。" % [caption, current]
		var index := option.item_count
		option.add_item("%s：%s" % [caption, current])
		option.set_item_metadata(index, current)
		option.set_item_disabled(index, true)
		option.select(index)
	if option.disabled:
		warning += "请在「图变量与事件配置」中声明%s。" % ("可写私有变量" if node_type == "set_variable" else subject)
	_declaration_warning.text = warning
	_declaration_warning.visible = not warning.is_empty()
	option.tooltip_text = warning if not warning.is_empty() else option.get_item_tooltip(option.selected)

func _blackboard_field_keys(node_type: String) -> Array[String]:
	var keys: Array[String] = []
	if schema == null: return keys
	for key in schema.ordered_keys():
		if _is_field_available(schema.fields.get(key), node_type):
			keys.append(String(key))
	return keys

func _populate_blackboard_field_options(node_type: String, current_key: String) -> void:
	var option := _blackboard_key_select
	option.clear()
	var keys := _blackboard_field_keys(node_type)
	option.disabled = keys.is_empty()
	var warning_text := ""
	if schema == null:
		option.add_item("未绑定共享黑板" if current_key.is_empty() else "未绑定共享黑板（%s）" % current_key)
		option.set_item_metadata(0, current_key)
		option.select(0)
		warning_text = "当前蓝图尚未绑定共享黑板，请先选择对象配置或新建黑板。"
	else:
		if current_key.is_empty():
			if not keys.is_empty():
				option.add_item("请选择黑板字段…")
				warning_text = "请选择一个黑板字段。"
			elif node_type == "write":
				option.add_item("暂无可写黑板字段")
				warning_text = "请在右侧黑板面板中添加字段或将已有字段设为可写。"
			else:
				option.add_item("暂无可用黑板字段")
				warning_text = "请在右侧黑板面板中添加字段。"
			option.set_item_metadata(0, "")
			option.set_item_disabled(0, true)
		for key in keys:
			var field: Dictionary = schema.fields[key]
			var writable := bool(field.get("writable", true))
			var type_label: String = Values.LABELS[Types.SUPPORTED.find(field.type)]
			var idx := option.item_count
			option.add_item("%s · %s" % [key, type_label] + ("" if writable else " · 只读"))
			option.set_item_metadata(idx, key)
			option.set_item_tooltip(idx, "%s (%s · %s)" % [key, Types.type_name(field.type), "可写" if writable else "只读"])
		if not _select_option_by_metadata(option, current_key):
			var field: Variant = schema.fields.get(current_key)
			var idx := option.item_count
			if node_type == "write" and field is Dictionary and not bool(field.get("writable", true)):
				option.add_item("只读字段：%s" % current_key)
				warning_text = "黑板字段「%s」为只读，无法写入，请重新选择可写字段。" % current_key
			else:
				option.add_item("未知字段：%s" % current_key)
				warning_text = "共享黑板中不存在字段「%s」，请重新选择。" % current_key
			option.set_item_metadata(idx, current_key)
			option.set_item_tooltip(idx, warning_text)
			option.select(idx)
	_blackboard_key_warning.text = warning_text
	_blackboard_key_warning.visible = not warning_text.is_empty()
	option.tooltip_text = warning_text if not warning_text.is_empty() else option.get_item_tooltip(option.selected)

func _populate_input_action_options(current_action: String) -> void:
	if not is_instance_valid(_input_action_select): return
	_input_action_select.clear()
	var actions := InputMapping.get_actions()
	var normalized := current_action.strip_edges()
	var selected_index := -1
	if normalized.is_empty():
		_input_action_select.add_item("请选择按键映射…")
		_input_action_select.set_item_metadata(0, "")
		_input_action_select.set_item_disabled(0, true)
		selected_index = 0
	for action in actions:
		var action_id := String(action.get("id", ""))
		if action_id.is_empty(): continue
		var idx := _input_action_select.item_count
		var label := InputMapping.format_action_with_bindings(StringName(action_id))
		_input_action_select.add_item(label)
		_input_action_select.set_item_metadata(idx, action_id)
		_input_action_select.set_item_tooltip(idx, "%s (%s)" % [String(action.get("display_name", action_id)), action_id])
		if action_id == normalized:
			selected_index = idx
	var missing_action := not normalized.is_empty() and selected_index < 0
	if missing_action:
		var idx := _input_action_select.item_count
		_input_action_select.add_item("未知按键：%s" % normalized)
		_input_action_select.set_item_metadata(idx, normalized)
		_input_action_select.set_item_tooltip(idx, "按键映射表中未找到 ID：%s" % normalized)
		selected_index = idx
	if selected_index >= 0:
		_input_action_select.select(selected_index)
	if is_instance_valid(_input_action_warning):
		if normalized.is_empty():
			_input_action_warning.text = "请选择一个逻辑按键映射。"
			_input_action_warning.visible = true
		elif missing_action:
			_input_action_warning.text = "按键映射「%s」不存在，请重新选择或在按键映射表中确认。" % normalized
			_input_action_warning.visible = true
		else:
			_input_action_warning.text = ""
			_input_action_warning.visible = false
	if is_instance_valid(_input_map_button):
		var open_cb: Variant = Engine.get_meta(&"projectx_input_map_open_editor") if Engine.has_meta(&"projectx_input_map_open_editor") else Callable()
		_input_map_button.disabled = not (open_cb is Callable and (open_cb as Callable).is_valid())

func _populate_tag_options(current_tag_id: String) -> void:
	if not is_instance_valid(_tag_select): return
	_tag_select.clear()
	var available := TagBridge.is_available()
	var normalized := current_tag_id.strip_edges()
	var selected_index := -1
	var warning_text := ""
	_tag_select.disabled = not available
	if not available:
		var caption := "Tag 插件未启用（%s）" % normalized if not normalized.is_empty() else "Tag 插件未启用"
		_tag_select.add_item(caption)
		_tag_select.set_item_metadata(0, normalized)
		_tag_select.select(0)
		warning_text = "未启用 ProjectX Tags 插件，请安装并启用后配置托管 Tag。"
	else:
		var managed_tags := TagBridge.tags()
		if normalized.is_empty():
			var placeholder := "请选择 Tag…" if not managed_tags.is_empty() else "尚未配置 Tag"
			_tag_select.add_item(placeholder)
			_tag_select.set_item_metadata(0, "")
			_tag_select.set_item_disabled(0, true)
			selected_index = 0
			if managed_tags.is_empty():
				warning_text = "当前项目尚未配置托管 Tag，请点击「Tag 管理」新增。"
		for entry in managed_tags:
			var tid := String(entry.get("id", ""))
			if tid.is_empty(): continue
			var tname := String(entry.get("name", tid))
			var idx := _tag_select.item_count
			_tag_select.add_item(tname if not tname.is_empty() else tid)
			_tag_select.set_item_metadata(idx, tid)
			_tag_select.set_item_tooltip(idx, tid)
			if tid == normalized:
				selected_index = idx
		if not normalized.is_empty() and selected_index < 0:
			var idx := _tag_select.item_count
			_tag_select.add_item("失效 Tag（%s）" % normalized)
			_tag_select.set_item_metadata(idx, normalized)
			_tag_select.set_item_tooltip(idx, "Tag ID：%s（已删除或不存在）" % normalized)
			selected_index = idx
			warning_text = "目标 Tag「%s」已失效或被删除，请重新选择或前往 Tag 管理检查。" % normalized
		if selected_index >= 0:
			_tag_select.select(selected_index)
	if is_instance_valid(_tag_warning):
		_tag_warning.text = warning_text
		_tag_warning.visible = not warning_text.is_empty()
	if is_instance_valid(_tag_manager_button):
		var open_cb: Variant = Engine.get_meta(&"projectx_tags_open_manager") if Engine.has_meta(&"projectx_tags_open_manager") else Callable()
		_tag_manager_button.disabled = not (available and open_cb is Callable and (open_cb as Callable).is_valid())

func _on_input_listener_changed(_ignored: Variant = null) -> void:
	if _syncing_form or selected_id.is_empty(): return
	if is_instance_valid(_input_mode_select) and is_instance_valid(_input_hold_section):
		var mode := String(_input_mode_select.get_item_metadata(_input_mode_select.selected)) if _input_mode_select.selected >= 0 else "pressed"
		_input_hold_section.visible = (mode == "hold")
	_apply_config()

func _on_tag_listener_changed(_ignored: Variant = null) -> void:
	if _syncing_form or selected_id.is_empty(): return
	_apply_config()

func _on_custom_event_listener_changed(_ignored: Variant = null) -> void:
	if _syncing_form or selected_id.is_empty(): return
	_apply_config()

func _on_action_preset_selected(index: int) -> void:
	if _syncing_form or selected_id.is_empty() or not is_instance_valid(_action_preset): return
	var preset_id := String(_action_preset.get_item_metadata(index))
	if preset_id.is_empty(): return
	_key.text = preset_id
	_apply_config()

func _on_type_selected(index: int) -> void:
	if _syncing_form or selected_id.is_empty(): return
	if index < 0 or index >= Types.SUPPORTED.size(): return
	var node := _node(selected_id)
	if node.is_empty(): return
	var node_type := String(node.get("type", ""))
	var target_type: int = Types.SUPPORTED[index]
	if node_type == "constant":
		_value.placeholder_text = _value_placeholder(target_type)
		if Values.parse_value(_value.text, target_type).is_empty():
			_value.text = Values.value_text(Values.DEFAULTS[index])
		_apply_config()
	elif _has_value_type(node_type):
		_apply_config()

func _has_value_type(kind: String) -> bool:
	return kind in Compiler.TYPED_OPERANDS or kind in ["argument", "switch"]

func _allowed_types(kind: String, config: Dictionary) -> Array:
	if kind == "switch": return [TYPE_INT, TYPE_STRING]
	if kind == "math_unary" and config.get("op") not in ["abs", "neg"]: return [TYPE_FLOAT]
	if kind in Compiler.TYPED_OPERANDS and kind not in ["equal", "not_equal", "select"]:
		return [TYPE_INT, TYPE_FLOAT]
	return Types.SUPPORTED

func _on_compare_op_selected(index: int) -> void:
	_change_operator(_compare_op_select.get_item_metadata(index))

func _change_operator(next_type: String) -> void:
	if _syncing_form or selected_id.is_empty() or document == null: return
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if node.id != selected_id or node.type == next_type: continue
		var group := Compiler.COMPARISONS if node.type in Compiler.COMPARISONS else Compiler.ARITHMETIC
		if node.type in LOGIC_LABELS: group = LOGIC_LABELS.keys()
		if node.type not in group or next_type not in group: return
		node.type = next_type
		var cfg: Dictionary = node.get("config", {})
		if _has_value_type(next_type) and cfg.get("value_type") not in _allowed_types(next_type, cfg):
			cfg["value_type"] = TYPE_INT
			node["config"] = cfg
		_commit(nodes, "修改运算符")

func _set_form_error(message: String) -> void:
	if is_instance_valid(_form_status):
		_form_status.text = message
	if not message.is_empty():
		_update_drawer_validation_footer(message)
		_set_graph_status(message, true)

func _update_drawer_validation_footer(override_error: String = "") -> void:
	if not is_instance_valid(_form_valid_dot) or not is_instance_valid(_form_valid_label):
		return
	var err_msg := override_error
	# Compilation can stop on a graph-level error before reaching this node.
	if err_msg.is_empty() and _declaration_warning.visible:
		err_msg = _declaration_warning.text
	if err_msg.is_empty() and document != null and not selected_id.is_empty():
		var compiler := Compiler.new()
		compiler.compile(document, schema.fields if schema != null else {}, _editor_actions())
		var prefix := selected_id + ": "
		for err in compiler.errors:
			if err.begins_with(prefix):
				err_msg = err.substr(prefix.length())
				break
	if err_msg.is_empty():
		_form_valid_dot.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
		_form_valid_label.text = "节点有效"
		_form_valid_label.tooltip_text = "当前节点配置有效"
		_form_valid_label.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
	else:
		_form_valid_dot.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
		_form_valid_label.text = err_msg
		_form_valid_label.tooltip_text = err_msg
		_form_valid_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)

func _commit_manual_input(port_key: String, value: Variant, remove_value: bool = false) -> void:
	if _syncing_form or selected_id.is_empty() or document == null: return
	var nodes: Array = document.nodes.duplicate(true)
	var changed := false
	for node in nodes:
		if String(node.id) != selected_id: continue
		# A converted value can have a different type from the source literal.
		var cfg := {}
		cfg.assign(node.get("config", {}))
		var ivals := {}
		if cfg.get("input_values") is Dictionary: ivals.assign(cfg.input_values)
		if remove_value:
			if ivals.has(port_key):
				ivals.erase(port_key)
				changed = true
		else:
			if not ivals.has(port_key) or typeof(ivals[port_key]) != typeof(value) or ivals[port_key] != value:
				ivals[port_key] = value
				changed = true
		if changed:
			if ivals.is_empty():
				cfg.erase("input_values")
			else:
				cfg["input_values"] = ivals
			node["config"] = cfg
	if changed:
		_commit(nodes, "编辑节点输入参数")

func _rebuild_drawer_inputs(node: Dictionary) -> void:
	if not is_instance_valid(_inputs_section_wrap) or not is_instance_valid(_inputs_list):
		return
	_manual_line_edits.clear()
	for child in _inputs_list.get_children():
		_inputs_list.remove_child(child)
		child.queue_free()
	var fields: Dictionary = schema.fields if schema != null else {}
	var variables: Dictionary = document.variables if document != null and document.variables is Dictionary else {}
	var compiler := Compiler.new()
	var actions := _editor_actions()
	var resolved_inputs := compiler.resolve_input_types(node, fields, variables, actions, _editor_events())
	var defaults := compiler.resolve_input_defaults(node, actions)
	var input_keys := _display_inputs(node, resolved_inputs)
	if input_keys.is_empty():
		_inputs_section_wrap.hide()
		return
	_inputs_section_wrap.show()
	var wired_inputs: Dictionary = node.get("inputs", {}) if node.get("inputs", {}) is Dictionary else {}
	var config: Dictionary = node.get("config", {}) if node.get("config", {}) is Dictionary else {}
	var manual_values: Dictionary = config.get("input_values", {}) if config.get("input_values", {}) is Dictionary else {}
	for idx in range(input_keys.size()):
		if idx > 0:
			_inputs_list.add_child(_make_drawer_hairline())
		var port_key := String(input_keys[idx])
		var port_type: int = int(resolved_inputs.get(port_key, TYPE_NIL))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

		var dot := TextureRect.new()
		dot.texture = _get_pin_dot_texture()
		dot.modulate = WorkspaceTheme.pin_color(port_type)
		dot.custom_minimum_size = Vector2(8, 8)
		dot.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(dot)

		var name_lbl := Label.new()
		name_lbl.text = String(PORT_LABELS.get(port_key, port_key))
		name_lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
		name_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_lbl.clip_text = true
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_lbl.tooltip_text = _port_tooltip(port_type)
		row.add_child(name_lbl)

		var is_wired := wired_inputs.has(port_key) and not String(wired_inputs[port_key]).is_empty()
		if is_wired:
			var src_id := String(wired_inputs[port_key])
			var src_node := _node(src_id)
			var src_tip := "已连线来源：%s" % (_node_title(src_node) if not src_node.is_empty() else src_id)
			var badge := PanelContainer.new()
			badge.name = "WiredBadge_%s" % port_key
			badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			badge.tooltip_text = src_tip
			badge.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(
				WorkspaceTheme.ACCENT_BG,
				Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.35),
				Vector2(8, 3)
			))
			var badge_row := HBoxContainer.new()
			badge_row.add_theme_constant_override("separation", 5)
			badge.add_child(badge_row)
			var link_tex := _get_link_icon()
			if link_tex != null:
				var icon_rect := TextureRect.new()
				icon_rect.texture = link_tex
				icon_rect.modulate = WorkspaceTheme.ACCENT
				icon_rect.custom_minimum_size = Vector2(12, 12)
				icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
				icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				badge_row.add_child(icon_rect)
			var badge_lbl := Label.new()
			badge_lbl.text = "已连线"
			badge_lbl.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
			badge_lbl.add_theme_color_override("font_color", WorkspaceTheme.ACCENT)
			badge_row.add_child(badge_lbl)
			row.add_child(badge)
		else:
			var has_manual := manual_values.has(port_key)
			var effective: Variant = _effective_input(manual_values.get(port_key, defaults.get(port_key)), port_type)
			var has_value := effective != null
			if defaults.has(port_key):
				name_lbl.tooltip_text += "\n默认值：" + var_to_str(defaults[port_key])
			match port_type:
				TYPE_BOOL:
					var chk := CheckBox.new()
					chk.name = "ManualInput_%s" % port_key
					chk.text = "true" if effective == true else "false"
					chk.button_pressed = effective == true
					chk.focus_mode = Control.FOCUS_NONE
					chk.toggled.connect(func(pressed: bool) -> void:
						chk.text = "true" if pressed else "false"
						_commit_manual_input(port_key, pressed))
					row.add_child(chk)
				TYPE_INT:
					var spin := SpinBox.new()
					spin.name = "ManualInput_%s" % port_key
					spin.custom_minimum_size = Vector2(104, 26)
					spin.min_value = -1000000
					spin.max_value = 1000000
					spin.step = 1
					spin.rounded = true
					spin.allow_greater = true
					spin.allow_lesser = true
					spin.set_value_no_signal(effective if has_value else 0)
					_manual_line_edits[port_key] = spin.get_line_edit()
					spin.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
					spin.value_changed.connect(func(v: float) -> void:
						_commit_manual_input(port_key, int(roundi(v))))
					row.add_child(spin)
				TYPE_FLOAT:
					var spin := SpinBox.new()
					spin.name = "ManualInput_%s" % port_key
					spin.custom_minimum_size = Vector2(104, 26)
					spin.min_value = -1000000.0
					spin.max_value = 1000000.0
					spin.step = 0.01
					spin.allow_greater = true
					spin.allow_lesser = true
					spin.set_value_no_signal(effective if has_value else 0.0)
					_manual_line_edits[port_key] = spin.get_line_edit()
					spin.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
					spin.value_changed.connect(func(v: float) -> void:
						_commit_manual_input(port_key, v))
					row.add_child(spin)
				_:
					var edit := LineEdit.new()
					edit.name = "ManualInput_%s" % port_key
					edit.custom_minimum_size = Vector2(116, 26)
					edit.alignment = HORIZONTAL_ALIGNMENT_RIGHT if port_type in [TYPE_VECTOR2, TYPE_VECTOR3] else HORIZONTAL_ALIGNMENT_LEFT
					edit.placeholder_text = "x, y" if port_type == TYPE_VECTOR2 else ("x, y, z" if port_type == TYPE_VECTOR3 else "输入值")
					_manual_line_edits[port_key] = edit
					edit.text = Values.value_text(effective) if has_value else ""
					if port_type == TYPE_STRING and has_value and edit.text.is_empty():
						edit.placeholder_text = "空文本"
					var original_text := edit.text
					var commit_text := func() -> void:
						var txt := edit.text
						if txt == original_text and has_value: return
						if txt.is_empty() and port_type != TYPE_STRING:
							_commit_manual_input(port_key, null, true)
							return
						if port_type in Types.SUPPORTED:
							var parsed := Values.parse_value(txt, port_type)
							if parsed.is_empty():
								_set_form_error("输入参数「%s」与类型不匹配" % String(PORT_LABELS.get(port_key, port_key)))
								return
							_commit_manual_input(port_key, parsed.value)
						else:
							_commit_manual_input(port_key, txt)
					edit.text_submitted.connect(func(_t: String) -> void: commit_text.call())
					edit.focus_exited.connect(commit_text)
					row.add_child(edit)
			# A missing port needs an explicit way to commit even a zero or false.
			if has_manual or (not has_value and port_type in Types.SUPPORTED):
				var action := Button.new()
				action.focus_mode = Control.FOCUS_NONE
				action.text = "重置" if has_manual else "填入"
				if has_manual:
					action.tooltip_text = "恢复默认值" if defaults.has(port_key) else "清除输入值"
					action.pressed.connect(_commit_manual_input.bind(port_key, null, true))
				else:
					var initial: Variant = Values.DEFAULTS[Types.SUPPORTED.find(port_type)]
					action.tooltip_text = "使用 %s" % var_to_str(initial)
					action.pressed.connect(_commit_manual_input.bind(port_key, initial))
				row.add_child(action)
		_inputs_list.add_child(_wrap_drawer_row(row))

func _select(id: String, open_drawer: bool = true) -> void:
	var node := _node(id)
	if node.is_empty():
		selected_id = ""
		if is_instance_valid(config_drawer) and config_drawer.is_open() and config_drawer.get_content() == _node_form:
			config_drawer.close_drawer(false)
		return
	selected_id = id
	var node_type := String(node.get("type", ""))
	var config: Dictionary = node.get("config", {})
	var type_index := maxi(0, Types.SUPPORTED.find(config.get("value_type", typeof(config.get("value", 0)))))
	var current_type: int = Types.SUPPORTED[type_index]

	_syncing_form = true
	_key.text = str(config.get("key", config.get("event", config.get("action", ""))))
	_type.select(type_index)
	_value.text = Values.value_text(config.get("value", 0))
	var is_blackboard := node_type in ["read", "write"]
	var is_declaration := node_type in ["entry", "emit", "variable", "set_variable"]
	_key.editable = node_type in ["argument", "call"]
	_key.visible = _key.editable
	_blackboard_key_select.visible = is_blackboard
	if is_blackboard:
		_populate_blackboard_field_options(node_type, String(config.get("key", "")))
	else:
		_blackboard_key_warning.hide()
	_declaration_select.visible = is_declaration
	if is_declaration:
		var field := "event" if node_type in ["entry", "emit"] else "key"
		_populate_declaration_options(node_type, str(config.get(field, "")))
	else:
		_declaration_warning.hide()
	_value.editable = node_type == "constant"
	_type.disabled = node_type != "constant" and not _has_value_type(node_type)
	var allowed := _allowed_types(node_type, config)
	for i in range(Types.SUPPORTED.size()):
		_type.set_item_disabled(i, Types.SUPPORTED[i] not in allowed)
	_sync_operation_section(node_type, config)
	_syncing_form = false

	_set_form_error("")
	if is_instance_valid(_node_id_label):
		_node_id_label.text = "ID: %s" % id

	if is_instance_valid(_key_section):
		_key_section.visible = _key.editable or is_blackboard or is_declaration
		var show_preset := (node_type == "call")
		var preset_wrap := _action_preset_row.get_parent() as Control if is_instance_valid(_action_preset_row) else null
		if is_instance_valid(preset_wrap):
			preset_wrap.visible = show_preset
		if is_instance_valid(_action_preset_sep):
			_action_preset_sep.visible = show_preset
		if is_instance_valid(_action_preset):
			_action_preset.visible = show_preset
			if show_preset:
				var current_action := String(config.get("action", ""))
				var preset_index := 0
				for i in range(1, _action_preset.item_count):
					if String(_action_preset.get_item_metadata(i)) == current_action:
						preset_index = i
						break
				_syncing_form = true
				_action_preset.select(preset_index)
				_syncing_form = false
		match node_type:
			"entry":
				_key_label.text = "触发事件"
			"emit":
				_key_label.text = "事件名"
			"read", "write":
				_key_label.text = "黑板字段名"
			"variable", "set_variable":
				_key_label.text = "私有变量名"
			"argument":
				_key_label.text = "事件参数名"
				_key.placeholder_text = "参数名"
			"call":
				_key_label.text = "业务能力标识"
				_key.placeholder_text = "能力 ID"
		_key.tooltip_text = _format_key_hint(node_type)
		_key_hint.visible = node_type == "argument"
		_key_hint.text = _key.tooltip_text if _key_hint.visible else ""

	if is_instance_valid(_type_section):
		_type_section.visible = not _type.disabled
		match node_type:
			"constant": _type_label.text = "常量类型"
			"argument": _type_label.text = "参数类型"
			"switch": _type_label.text = "匹配类型"
			"select": _type_label.text = "结果类型"
			_: _type_label.text = "比较类型" if node_type in Compiler.COMPARISONS else "运算类型"
		_type.tooltip_text = "可选类型：" + " / ".join(allowed.map(Types.type_name))

	if is_instance_valid(_compare_op_section):
		var is_cmp := node_type in Compiler.COMPARISONS
		_compare_op_section.visible = is_cmp
		if is_cmp:
			_syncing_form = true
			_select_option_by_metadata(_compare_op_select, node_type)
			_syncing_form = false

	if is_instance_valid(_value_section):
		_value_section.visible = _value.editable
		_value.placeholder_text = _value_placeholder(current_type)

	if is_instance_valid(_branch_hint):
		_branch_hint.visible = false

	if is_instance_valid(_input_listener_section):
		var is_input_listener := node_type == "listen_input"
		_input_listener_section.visible = is_input_listener
		if is_input_listener:
			var mode := String(config.get("mode", "pressed"))
			var hold_sec := float(config.get("hold_seconds", DEFAULT_HOLD_SECONDS))
			if not is_finite(hold_sec) or hold_sec <= 0.0:
				hold_sec = DEFAULT_HOLD_SECONDS
			_syncing_form = true
			_populate_input_action_options(String(config.get("action", "")))
			if not _select_option_by_metadata(_input_mode_select, mode):
				_select_option_by_metadata(_input_mode_select, "pressed")
				mode = "pressed"
			if is_instance_valid(_input_hold_spin):
				_input_hold_spin.set_value_no_signal(clampf(hold_sec, _input_hold_spin.min_value, _input_hold_spin.max_value))
			_syncing_form = false
			if is_instance_valid(_input_hold_section):
				_input_hold_section.visible = (mode == "hold")

	if is_instance_valid(_tag_listener_section):
		var is_tag_listener := node_type == "listen_tag"
		_tag_listener_section.visible = is_tag_listener
		if is_tag_listener:
			var phase := String(config.get("phase", "added"))
			_syncing_form = true
			_populate_tag_options(String(config.get("tag_id", "")))
			if not _select_option_by_metadata(_tag_phase_select, phase):
				_select_option_by_metadata(_tag_phase_select, "added")
			_syncing_form = false

	if is_instance_valid(_custom_event_listener_section):
		var is_custom_event := node_type == "listen_custom_event"
		_custom_event_listener_section.visible = is_custom_event
		if is_instance_valid(_custom_event_key):
			_custom_event_key.editable = is_custom_event
		if is_custom_event:
			var timing := String(config.get("timing", "begin"))
			_syncing_form = true
			if is_instance_valid(_custom_event_key):
				_custom_event_key.text = String(config.get("event_key", ""))
			if not _select_option_by_metadata(_custom_event_timing_select, timing):
				_select_option_by_metadata(_custom_event_timing_select, "begin")
			_syncing_form = false

	# Keep internal hairlines cleanly visible ONLY between adjacent visible config rows
	var show_key := is_instance_valid(_key_section) and _key_section.visible
	var show_type := is_instance_valid(_type_section) and _type_section.visible
	var show_cmp := is_instance_valid(_compare_op_section) and _compare_op_section.visible
	var show_val := is_instance_valid(_value_section) and _value_section.visible
	var show_extra := node_type in LISTENER_KINDS or _config_sections.has(node_type)
	if is_instance_valid(_key_sep):
		_key_sep.visible = show_key and (show_type or show_cmp or show_val or show_extra)
	if is_instance_valid(_type_sep):
		_type_sep.visible = show_type and (show_cmp or show_val or show_extra)
	if is_instance_valid(_compare_op_sep):
		_compare_op_sep.visible = show_cmp and (show_val or show_extra)
	if is_instance_valid(_value_sep):
		_value_sep.visible = show_val and show_extra

	if is_instance_valid(_config_section_wrap):
		var has_cfg_props := show_key or show_type or show_cmp or show_val or show_extra
		_config_section_wrap.visible = has_cfg_props

	_syncing_form = true
	_rebuild_drawer_inputs(node)
	_syncing_form = false
	_update_drawer_validation_footer()

	if open_drawer and is_instance_valid(config_drawer):
		var cat_label := String(CATEGORY_LABELS.get(_node_category(node_type), "节点"))
		var node_caption := _node_title(node)
		config_drawer.open_content("节点配置", "%s · %s" % [node_caption, cat_label], _node_form, _node_accent(node_type), false)

func _commit(nodes: Array, title: String) -> void:
	edit_requested.emit(document, {"nodes": nodes}, title)

func _move(id: String, position: Vector2) -> void:
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if String(node.id) == id: node.position = position
	_commit(nodes, "移动蓝图节点")

func add_node(preset: Dictionary = {}) -> void:
	if document == null: return
	var kind: String = KINDS[_palette.selected]
	var config := {}
	match kind:
		"entry": config.event = "enter"
		"emit", "variable", "set_variable":
			var declarations := _declaration_choices(kind).keys()
			config["event" if kind == "emit" else "key"] = declarations[0] if not declarations.is_empty() else ""
		"listen_input": config = {"action": String(InputMapping.default_action_id()), "mode": "pressed", "hold_seconds": DEFAULT_HOLD_SECONDS}
		"listen_tag":
			var default_tag_id := ""
			if TagBridge.is_available():
				var all_tags := TagBridge.tags()
				if not all_tags.is_empty():
					default_tag_id = String(all_tags[0].get("id", ""))
			config = {"tag_id": default_tag_id, "phase": "added"}
		"listen_custom_event": config = {"event_key": "custom_event", "timing": "begin"}
		"constant": config.value = 0
		"read", "write":
			var keys := _blackboard_field_keys(kind)
			config.key = keys[0] if not keys.is_empty() else ""
		"argument": config = {"key": "delta", "value_type": TYPE_FLOAT}
		"math_unary": config = {"op": "abs", "value_type": TYPE_INT}
		"math_minmax": config = {"op": "min", "value_type": TYPE_INT}
		"sequence": config.count = 2
		"switch": config = {"value_type": TYPE_INT, "cases": [0, 1]}
		"do_once", "gate": config.start_closed = false
		"cooldown": config.input_values = {"duration": 1.0}
		"delay": config = {"retrigger_mode": "ignore", "input_values": {"duration": 0.5}}
		"log": config = {"level": "info", "tag": ""}
		"call": config.action = "notify"
		_:
			if _has_value_type(kind): config.value_type = TYPE_INT
	config.merge(preset, true)
	var offset := maxi(0, document.nodes.size() - 2)
	var position := _spawn_position if _spawn_position.is_finite() else canvas.scroll_offset + Vector2(360 + (offset % 3) * 280, 100 + (offset / 3) * 190)
	_spawn_position = Vector2.INF
	_append_node(kind, config, position)

func _append_node(kind: String, config: Dictionary, position: Vector2) -> void:
	var nodes: Array = document.nodes.duplicate(true)
	var id := "node_" + Resource.generate_scene_unique_id()
	nodes.append({"id": id, "type": kind, "config": config, "position": position})
	selected_id = id
	_open_drawer_on_rebuild = true
	_commit(nodes, "新增蓝图节点")

func _apply_config() -> void:
	if _syncing_form or selected_id.is_empty() or document == null: return
	var nodes: Array = document.nodes.duplicate(true)
	var changed := false
	for node in nodes:
		if String(node.id) != selected_id: continue
		var original_config: Dictionary = node.get("config", {})
		var config: Dictionary = original_config.duplicate(true)
		var type: int = Types.SUPPORTED[_type.selected]
		match String(node.type):
			"constant":
				var value := Values.parse_value(_value.text, type)
				if value.is_empty():
					_set_form_error("常量值与类型不匹配")
					return
				config.value = value.value
			"entry", "emit":
				if _declaration_select.selected < 0 or _declaration_select.is_item_disabled(_declaration_select.selected): return
				config.event = String(_declaration_select.get_selected_metadata())
			"read", "write", "variable", "set_variable":
				var is_private: bool = node.type in ["variable", "set_variable"]
				var option := _declaration_select if is_private else _blackboard_key_select
				if option.disabled or option.selected < 0 or option.is_item_disabled(option.selected): return
				config.key = String(option.get_selected_metadata())
				if node.type in ["write", "set_variable"] and config.key != original_config.get("key", ""):
					var field: Variant = document.variables.get(config.key) if is_private else schema.fields.get(config.key)
					var inputs: Variant = config.get("input_values")
					if (inputs is Dictionary and inputs.has("value") and _is_field_available(field, node.type)
							and not Types.matches(inputs.value, field.type)):
						inputs.erase("value")
						if inputs.is_empty(): config.erase("input_values")
			"argument": config.key = _key.text.strip_edges()
			"call": config.action = _key.text.strip_edges()
			"listen_input":
				if is_instance_valid(_input_hold_spin):
					_input_hold_spin.apply()
				var selected_action := ""
				if is_instance_valid(_input_action_select) and _input_action_select.selected >= 0:
					selected_action = String(_input_action_select.get_item_metadata(_input_action_select.selected))
				var selected_mode := "pressed"
				if is_instance_valid(_input_mode_select) and _input_mode_select.selected >= 0:
					selected_mode = String(_input_mode_select.get_item_metadata(_input_mode_select.selected))
				var prev_hold := float(original_config.get("hold_seconds", DEFAULT_HOLD_SECONDS))
				var hold_sec := float(_input_hold_spin.value) if is_instance_valid(_input_hold_spin) else prev_hold
				if selected_mode == "hold" and (not is_finite(hold_sec) or hold_sec <= 0.0):
					_set_form_error("长按时长必须大于 0 秒")
					return
				config["action"] = selected_action
				config["mode"] = selected_mode
				if original_config.has("hold_seconds") and is_equal_approx(prev_hold, hold_sec):
					config["hold_seconds"] = original_config["hold_seconds"]
				else:
					config["hold_seconds"] = snappedf(maxf(0.01, hold_sec), 0.001)
			"listen_tag":
				var selected_tag := ""
				if is_instance_valid(_tag_select) and _tag_select.selected >= 0:
					selected_tag = String(_tag_select.get_item_metadata(_tag_select.selected))
				var selected_phase := "added"
				if is_instance_valid(_tag_phase_select) and _tag_phase_select.selected >= 0:
					selected_phase = String(_tag_phase_select.get_item_metadata(_tag_phase_select.selected))
				config["tag_id"] = selected_tag
				config["phase"] = selected_phase
			"listen_custom_event":
				var event_key := _custom_event_key.text.strip_edges() if is_instance_valid(_custom_event_key) else ""
				var selected_timing := "begin"
				if is_instance_valid(_custom_event_timing_select) and _custom_event_timing_select.selected >= 0:
					selected_timing = String(_custom_event_timing_select.get_item_metadata(_custom_event_timing_select.selected))
				config["event_key"] = event_key
				config["timing"] = selected_timing
			"math_unary":
				config.op = _unary_op_select.get_item_metadata(_unary_op_select.selected)
				if config.op not in ["abs", "neg"]: type = TYPE_FLOAT
			"math_minmax":
				config.op = _minmax_op_select.get_item_metadata(_minmax_op_select.selected)
			"sequence":
				config.count = int(_sequence_count.value)
				for i in range(config.count, 8):
					node.get("next", {}).erase("then_%d" % i)
			"switch":
				if type != config.get("value_type"):
					var cases := []
					var old_cases: Array = config.cases if config.get("cases") is Array else []
					for item in old_cases:
						var parsed := Values.parse_value(Values.value_text(item), type)
						if parsed.is_empty() or parsed.value in cases:
							_type.select(Types.SUPPORTED.find(config.get("value_type")))
							_set_form_error("请先将匹配项改为互不重复的整数")
							return
						cases.append(parsed.value)
					config.cases = cases
			"do_once", "gate": config.start_closed = _start_closed.button_pressed
			"delay": config.retrigger_mode = _delay_mode_select.get_item_metadata(_delay_mode_select.selected)
			"log":
				config.level = _log_level_select.get_item_metadata(_log_level_select.selected)
				config.tag = _log_tag.text
		if _has_value_type(node.type): config.value_type = type
		if config != original_config:
			node.config = config
			changed = true
	_set_form_error("")
	if not changed: return
	_commit(nodes, "编辑蓝图节点配置")

func _matching_port_kinds(from: StringName, from_port: int, to: StringName, to_port: int) -> bool:
	if not _ports.has(from) or not _ports.has(to): return false
	var source: Dictionary = _ports[from]
	var target: Dictionary = _ports[to]
	if from_port < 0 or from_port >= source.outputs.size(): return false
	if to_port < 0 or to_port >= target.inputs.size(): return false
	# Execution ports precede data ports on each side, independent of slot rows.
	return (from_port < source.exec_outputs.size()) == (to_port < target.exec_inputs.size())

func _connect(from: StringName, from_port: int, to: StringName, to_port: int) -> void:
	if not _matching_port_kinds(from, from_port, to, to_port): return
	var a: Dictionary = _ports[from]
	var b: Dictionary = _ports[to]
	var output: String = a.outputs[from_port]
	var input: String = b.inputs[to_port]
	var data: bool = from_port >= a.exec_outputs.size()
	if data:
		var source_type: int = a.output_types.get(output, TYPE_NIL)
		var target_type: int = b.input_types.get(input, TYPE_NIL)
		if source_type == TYPE_NIL or target_type == TYPE_NIL:
			_status.text = "无法连接：%s → %s 的类型未解析" % [a.id, b.id]
			_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
			return
		if not Types.can_convert(source_type, target_type):
			_status.text = "不兼容的数据类型：%s" % Types.conversion_label(source_type, target_type)
			_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
			return
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if String(node.id) == (b.id if data else a.id):
			# Legacy next maps may be typed String -> String. Named links need mixed values.
			var map := {}
			map.assign(node.get("inputs" if data else "next", {}))
			if data:
				map[input] = a.id
			else:
				map[output] = b.id if input == "@in" else {"node": b.id, "port": input}
			node["inputs" if data else "next"] = map
	_commit(nodes, "连接蓝图节点")

func _disconnect(from: StringName, from_port: int, to: StringName, to_port: int) -> void:
	if not _matching_port_kinds(from, from_port, to, to_port): return
	var a: Dictionary = _ports[from]
	var b: Dictionary = _ports[to]
	var data: bool = from_port >= a.exec_outputs.size()
	var nodes: Array = document.nodes.duplicate(true)
	for node in nodes:
		if String(node.id) == (b.id if data else a.id):
			var map: Dictionary = node.get("inputs" if data else "next", {}).duplicate()
			if data:
				if map.get(b.inputs[to_port]) != a.id: return
				map.erase(b.inputs[to_port])
			else:
				var target: Variant = map.get(a.outputs[from_port])
				if _exec_target_id(target) != b.id or _exec_target_port(target) != b.inputs[to_port]: return
				map.erase(a.outputs[from_port])
			node["inputs" if data else "next"] = map
	_commit(nodes, "断开蓝图连线")

func delete_selected() -> void:
	var selected: Array[StringName] = []
	for child in canvas.get_children():
		if child is GraphNode and child.selected: selected.append(child.name)
	if selected.is_empty() and not selected_id.is_empty():
		var visual := _visual_name(selected_id)
		if visual != &"": selected.append(visual)
	_delete_nodes(selected)

func _delete_nodes(names: Array[StringName]) -> void:
	var ids: Array = names.map(func(name: StringName) -> String: return _ports[name].id)
	if ids.is_empty(): return
	var nodes: Array[Dictionary] = []
	for original in document.nodes:
		if String(original.id) in ids: continue
		var node: Dictionary = original.duplicate(true)
		for field in ["inputs", "next"]:
			var links: Dictionary = node.get(field, {})
			for key in links.keys():
				var target := _exec_target_id(links[key]) if field == "next" else String(links[key])
				if target in ids: links.erase(key)
		nodes.append(node)
	selected_id = ""
	_open_drawer_on_rebuild = false
	if is_instance_valid(config_drawer) and config_drawer.is_open():
		config_drawer.close_drawer(false)
	_commit(nodes, "删除蓝图节点及连线")

func validate_graph() -> PackedStringArray:
	var registry := Registry.new()
	Registry.register_builtin_editor_actions(registry)
	var compiler := Compiler.new()
	compiler.compile(document, schema.fields if schema != null else {}, registry.snapshot())
	var ok := compiler.errors.is_empty()
	var edge_count := 0
	if document != null:
		for n in document.nodes:
			edge_count += (n.get("inputs", {}) as Dictionary).size() + (n.get("next", {}) as Dictionary).size()
	var msg := ("编译通过 · %d 个节点 · %d 条连线" % [document.nodes.size() if document != null else 0, edge_count]) if ok else "; ".join(compiler.errors)
	_set_graph_status(msg, not ok, ok)
	if not selected_id.is_empty():
		_update_drawer_validation_footer()
	return compiler.errors

func _open_graph_settings() -> void:
	clear_node_selection()
	inspect_requested.emit(document)

func _create_menu_node(id: int, preset: Dictionary = {}) -> void:
	if id < 0 or id >= KINDS.size(): return
	_palette.select(id)
	_spawn_position = _menu_graph_position
	add_node(preset)

func _close_picker_if_view_changed(offset: Vector2) -> void:
	if is_instance_valid(_node_picker) and _node_picker.visible and (
			not offset.is_equal_approx(_picker_scroll) or not is_equal_approx(canvas.zoom, _picker_zoom)):
		_node_picker.close_picker()

func _popup_nodes(position: Vector2) -> void:
	_hide_popups()
	_cancel_blackboard_drop()
	# A resize can change the scroll offset between the click and confirmation.
	_menu_graph_position = _canvas_to_graph(position)
	_menu_target_id = ""
	var over_node := false
	var prev_suppress := _suppress_selection_events
	_suppress_selection_events = true
	for child in canvas.get_children():
		if child is GraphNode and Rect2(child.position, child.size * child.scale).has_point(position):
			child.selected = true
			if _ports.has(child.name):
				_menu_target_id = String(_ports[child.name].id)
			over_node = true
	_suppress_selection_events = prev_suppress
	if not over_node:
		_picker_scroll = canvas.scroll_offset
		_picker_zoom = canvas.zoom
		_node_picker.open_at(canvas, position)
		return
	_node_menu.position = Vector2i(canvas.get_screen_transform() * position)
	_node_menu.popup()

func _canvas_to_graph(position: Vector2) -> Vector2:
	return (canvas.scroll_offset + position) / canvas.zoom

func _blackboard_field(data: Variant) -> Dictionary:
	if document == null or schema == null or not data is Dictionary:
		return {}
	if data.get("kind") != Types.FIELD_DRAG_KIND or data.get("schema") != schema:
		return {}
	var key: Variant = data.get("key")
	if not Types.identifier(key): return {}
	var field: Variant = schema.fields.get(key)
	if not field is Dictionary or field.get("type") not in Types.SUPPORTED: return {}
	return field

func _can_drop_blackboard_field(position: Vector2, data: Variant) -> bool:
	return Rect2(Vector2.ZERO, canvas.size).has_point(position) and not _blackboard_field(data).is_empty()

func _drop_blackboard_field(position: Vector2, data: Variant) -> void:
	if not _can_drop_blackboard_field(position, data): return
	var field := _blackboard_field(data)
	var writable: bool = field.get("writable", true) == true
	_field_drop_data = data.duplicate()
	_field_drop_position = _canvas_to_graph(position)
	_field_drop_menu.set_item_disabled(FieldAction.WRITE, not writable)
	_field_drop_menu.set_item_tooltip(FieldAction.WRITE, "变量已锁定，蓝图只能读取" if not writable else "")
	_node_picker.close_picker()
	_node_menu.hide()
	_field_drop_menu.position = Vector2i(canvas.get_screen_transform() * position)
	_field_drop_menu.popup()

func _cancel_blackboard_drop() -> void:
	_field_drop_data.clear()
	if _field_drop_menu != null: _field_drop_menu.hide()

func _add_blackboard_node(action: int) -> void:
	var field := _blackboard_field(_field_drop_data)
	var key: Variant = _field_drop_data.get("key")
	_field_drop_data.clear()
	if field.is_empty(): return
	match action:
		FieldAction.READ:
			_append_node("read", {"key": key}, _field_drop_position)
		FieldAction.WRITE:
			if field.get("writable", true) == true:
				_append_node("write", {"key": key}, _field_drop_position)


func _trace_recency(item_time_msec: int) -> float:
	if item_time_msec <= 0 or _debug_snapshot_time_msec <= 0:
		return 0.0
	var local_dt := 0.0 if _debug_paused else float(maxi(0, Time.get_ticks_msec() - _debug_snapshot_local_msec)) / 1000.0
	var age := float(maxi(0, _debug_snapshot_time_msec - item_time_msec)) / 1000.0 + local_dt
	return clampf(1.0 - age / 1.6, 0.0, 1.0)


func _connection_curve(start: Vector2, end: Vector2) -> PackedVector2Array:
	if is_instance_valid(canvas):
		var pts := canvas.get_connection_line(start, end)
		if pts.size() >= 2:
			return pts
	var dx := maxf(48.0 * clampf(canvas.zoom, 0.5, 1.5), absf(end.x - start.x) * 0.45)
	var cp1 := start + Vector2(dx, 0.0)
	var cp2 := end - Vector2(dx, 0.0)
	var out := PackedVector2Array()
	var steps := 24
	out.resize(steps + 1)
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var u := 1.0 - t
		out[i] = u * u * u * start + 3.0 * u * u * t * cp1 + 3.0 * u * t * t * cp2 + t * t * t * end
	return out


func _sample_curve(points: PackedVector2Array, t: float) -> Vector2:
	if points.is_empty(): return Vector2.ZERO
	if points.size() == 1: return points[0]
	var total := 0.0
	for i in range(points.size() - 1):
		total += points[i].distance_to(points[i + 1])
	if total <= 0.001: return points[0]
	var target := clampf(t, 0.0, 1.0) * total
	var acc := 0.0
	for i in range(points.size() - 1):
		var seg := points[i].distance_to(points[i + 1])
		if acc + seg >= target and seg > 0.0001:
			return points[i].lerp(points[i + 1], (target - acc) / seg)
		acc += seg
	return points[points.size() - 1]


func _has_conversion_marker(from_name: StringName, from_port: int, to_name: StringName, to_port: int) -> bool:
	for marker in _markers:
		if marker.get("from") == from_name and int(marker.get("from_port", -1)) == from_port and marker.get("to") == to_name and int(marker.get("to_port", -1)) == to_port:
			return true
	return false


func _draw_rounded_border(layer: Control, rect: Rect2, radius: float, color: Color, width: float) -> void:
	var r := minf(radius, minf(rect.size.x, rect.size.y) * 0.45)
	var pts := PackedVector2Array()
	var corners := [
		[Vector2(rect.end.x - r, rect.position.y + r), -PI * 0.5, 0.0],
		[Vector2(rect.end.x - r, rect.end.y - r), 0.0, PI * 0.5],
		[Vector2(rect.position.x + r, rect.end.y - r), PI * 0.5, PI],
		[Vector2(rect.position.x + r, rect.position.y + r), PI, PI * 1.5],
	]
	for corner in corners:
		var center: Vector2 = corner[0]
		var a0: float = corner[1]
		var a1: float = corner[2]
		for step in range(7):
			var angle := lerpf(a0, a1, float(step) / 6.0)
			pts.append(center + Vector2(cos(angle), sin(angle)) * r)
	if not pts.is_empty():
		pts.append(pts[0])
		layer.draw_polyline(pts, color, width, true)


func _on_connection_drag_started(from_node: StringName, from_port: int, is_output: bool) -> void:
	if not is_instance_valid(canvas):
		return
	var gn := canvas.get_node_or_null(NodePath(String(from_node))) as GraphNode
	if gn == null:
		return
	var from_type := gn.get_output_port_type(from_port) if is_output else gn.get_input_port_type(from_port)
	_drag_info = {
		"from_node": from_node,
		"from_port": from_port,
		"is_output": is_output,
		"from_type": from_type,
	}
	if is_instance_valid(_debug_layer):
		_debug_layer.queue_redraw()


func _on_connection_drag_ended() -> void:
	if _drag_info.is_empty():
		return
	_drag_info.clear()
	if is_instance_valid(_debug_layer):
		_debug_layer.queue_redraw()


func _draw_overlay_layer(layer: Control) -> void:
	_draw_runtime_debug(layer)
	_draw_drag_highlight(layer)


func _draw_drag_highlight(layer: Control) -> void:
	if _drag_info.is_empty() or not is_instance_valid(canvas):
		return
	var from_name: StringName = _drag_info.get("from_node", &"")
	var from_type: int = int(_drag_info.get("from_type", -1))
	var is_output: bool = bool(_drag_info.get("is_output", true))
	var s := clampf(canvas.zoom, 0.55, 1.5)
	var ci := layer.get_canvas_item()
	var dim_style := StyleBoxFlat.new()
	dim_style.bg_color = Color(WorkspaceTheme.BG.r, WorkspaceTheme.BG.g, WorkspaceTheme.BG.b, 0.55)
	dim_style.set_corner_radius_all(roundi(float(WorkspaceTheme.NODE_RADIUS) * s))
	for child in canvas.get_children():
		if not (child is GraphNode) or not child.is_visible_in_tree():
			continue
		var gn := child as GraphNode
		if gn.name == from_name:
			continue
		var count := gn.get_input_port_count() if is_output else gn.get_output_port_count()
		var compatible_pts: Array[Vector2] = []
		for p in range(count):
			var to_type := gn.get_input_port_type(p) if is_output else gn.get_output_port_type(p)
			var compat := false
			if from_type >= 0 and to_type >= 0 and from_type != UNRESOLVED_LINKED_SLOT_TYPE and to_type != UNRESOLVED_LINKED_SLOT_TYPE:
				if from_type == to_type:
					compat = true
				elif from_type in Types.SUPPORTED and to_type in Types.SUPPORTED:
					compat = canvas.is_valid_connection_type(from_type, to_type) if is_output else canvas.is_valid_connection_type(to_type, from_type)
			if compat:
				var port_pos := gn.get_input_port_position(p) if is_output else gn.get_output_port_position(p)
				compatible_pts.append(gn.position + port_pos * gn.scale)
		if compatible_pts.is_empty():
			dim_style.draw(ci, Rect2(gn.position, gn.size * gn.scale))
		else:
			for pt in compatible_pts:
				layer.draw_circle(pt, 10.5 * s, WorkspaceTheme.ACCENT_SOFT)
				layer.draw_arc(pt, 7.0 * s, 0.0, TAU, 24, WorkspaceTheme.ACCENT, 1.8 * s, true)


func _draw_runtime_debug(layer: Control) -> void:
	if _debug_trace.is_empty() or not is_instance_valid(canvas):
		return
	var font := get_theme_default_font()
	if font == null: font = ThemeDB.fallback_font
	var mono := WorkspaceTheme.mono_font()
	var s := clampf(canvas.zoom, 0.55, 1.5)
	var latest_seq := int(_debug_trace.get("exec_seq", -1))
	var last_node_id := String(_debug_trace.get("last_node_id", ""))
	var ci := layer.get_canvas_item()

	# 1. Execution flow wires (debug green animated stream following execution order)
	var flow_edges: Dictionary = _debug_trace.get("flow_edges", {})
	for edge_key in flow_edges:
		var edge: Dictionary = flow_edges[edge_key]
		var from_name := _visual_name(String(edge.get("from", "")))
		var to_name := _visual_name(String(edge.get("to", "")))
		if from_name == &"" or to_name == &"": continue
		var from_node := canvas.get_node_or_null(NodePath(String(from_name))) as GraphNode
		var to_node := canvas.get_node_or_null(NodePath(String(to_name))) as GraphNode
		if from_node == null or to_node == null: continue
		var from_port: int = _ports[from_name].exec_outputs.find(String(edge.get("from_port", "out")))
		var to_port: int = _ports[to_name].exec_inputs.find(String(edge.get("to_port", "@in")))
		if from_port < 0 or to_port < 0 or from_port >= from_node.get_output_port_count() or to_port >= to_node.get_input_port_count():
			continue
		var start: Vector2 = from_node.position + from_node.get_output_port_position(from_port) * from_node.scale
		var end: Vector2 = to_node.position + to_node.get_input_port_position(to_port) * to_node.scale
		var pts := _connection_curve(start, end)
		if pts.size() < 2: continue
		var hot := _trace_recency(int(edge.get("time_msec", 0)))
		var is_latest := int(edge.get("seq", -2)) == latest_seq
		var intensity := lerpf(0.55 if is_latest else 0.25, 1.0, hot)
		var wire_col := WorkspaceTheme.SUCCESS
		wire_col.a = intensity
		var glow_col := Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.30 * intensity)
		layer.draw_polyline(pts, glow_col, 7.6 * s, true)
		layer.draw_polyline(pts, wire_col, 3.0 * s, true)
		var order_offset := float(int(edge.get("order", 0))) * 0.20
		var pulse_count := 2
		for p in range(pulse_count):
			var t := fposmod(_debug_anim_time * 1.15 - order_offset + float(p) / float(pulse_count), 1.0)
			var pt := _sample_curve(pts, t)
			layer.draw_circle(pt, 5.8 * s, Color(WorkspaceTheme.SUCCESS.r, WorkspaceTheme.SUCCESS.g, WorkspaceTheme.SUCCESS.b, 0.35 * intensity))
			layer.draw_circle(pt, 3.0 * s, Color(0.851, 1.0, 0.914, intensity))

	# 2. Data wires + live transferred values displayed directly on the wire
	var data_edges: Dictionary = _debug_trace.get("data_edges", {})
	var value_pills: Array[Dictionary] = []
	for edge_key in data_edges:
		var edge: Dictionary = data_edges[edge_key]
		var from_name := _visual_name(String(edge.get("from", "")))
		var to_name := _visual_name(String(edge.get("to", "")))
		if from_name == &"" or to_name == &"": continue
		var from_node := canvas.get_node_or_null(NodePath(String(from_name))) as GraphNode
		var to_node := canvas.get_node_or_null(NodePath(String(to_name))) as GraphNode
		if from_node == null or to_node == null: continue
		var from_port: int = _ports[from_name].outputs.find("value")
		var to_port: int = _ports[to_name].inputs.find(String(edge.get("to_port", "")))
		if from_port < 0 or to_port < 0 or from_port >= from_node.get_output_port_count() or to_port >= to_node.get_input_port_count():
			continue
		var start: Vector2 = from_node.position + from_node.get_output_port_position(from_port) * from_node.scale
		var end: Vector2 = to_node.position + to_node.get_input_port_position(to_port) * to_node.scale
		var pts := _connection_curve(start, end)
		if pts.size() < 2: continue
		var hot := _trace_recency(int(edge.get("time_msec", 0)))
		var is_latest := int(edge.get("seq", -2)) == latest_seq
		var intensity := lerpf(0.50 if is_latest else 0.28, 1.0, hot)
		var data_col := WorkspaceTheme.ACCENT_GLOW
		data_col.a = intensity
		layer.draw_polyline(pts, Color(WorkspaceTheme.ACCENT_GLOW.r, WorkspaceTheme.ACCENT_GLOW.g, WorkspaceTheme.ACCENT_GLOW.b, 0.26 * intensity), 6.2 * s, true)
		layer.draw_polyline(pts, data_col, 2.4 * s, true)
		var dt := fposmod(_debug_anim_time * 1.05 - float(int(edge.get("order", 0))) * 0.16, 1.0)
		var dpt := _sample_curve(pts, dt)
		layer.draw_circle(dpt, 4.4 * s, Color(WorkspaceTheme.ACCENT_GLOW.r, WorkspaceTheme.ACCENT_GLOW.g, WorkspaceTheme.ACCENT_GLOW.b, 0.30 * intensity))
		layer.draw_circle(dpt, 2.3 * s, Color(WorkspaceTheme.ACCENT_GLOW.lightened(0.5), intensity))
		var val_text := String(edge.get("value", ""))
		if not val_text.is_empty():
			var mid := _sample_curve(pts, 0.5)
			if _has_conversion_marker(from_name, from_port, to_name, to_port):
				mid.y += 15.0 * s
			value_pills.append({"pos": mid, "text": val_text, "intensity": intensity, "hot": hot})

	# 3. Node execution highlights (current/latest node + traversed flow/data nodes)
	var nodes_trace: Dictionary = _debug_trace.get("nodes", {})
	var pulse := 0.5 + 0.5 * sin(_debug_anim_time * 5.0)
	for node_id in nodes_trace:
		var info: Dictionary = nodes_trace[node_id]
		var node_name := _visual_name(String(node_id))
		if node_name == &"": continue
		var gn := canvas.get_node_or_null(NodePath(String(node_name))) as GraphNode
		if gn == null or not gn.is_visible_in_tree(): continue
		var rect := Rect2(gn.position, gn.size * gn.scale)
		var is_current := String(node_id) == last_node_id
		var has_error := not String(info.get("error", "")).is_empty()
		var is_data_node := not String(info.get("value", "")).is_empty()
		var hot := _trace_recency(int(info.get("time_msec", 0)))
		var is_latest := int(info.get("seq", -2)) == latest_seq
		var intensity := 1.0 if (is_current or has_error) else lerpf(0.45 if is_latest else 0.20, 1.0, hot)
		var accent := WorkspaceTheme.DANGER if has_error else (WorkspaceTheme.SUCCESS if is_current else (WorkspaceTheme.ACCENT_GLOW if is_data_node else WorkspaceTheme.SUCCESS))
		accent.a = intensity
		var radius := float(WorkspaceTheme.NODE_RADIUS) * s
		if is_current or has_error or hot > 0.15:
			var glow_box := StyleBoxFlat.new()
			var glow_alpha := lerpf(0.10, 0.24, pulse) if is_current else (0.14 * intensity)
			glow_box.bg_color = Color(accent.r, accent.g, accent.b, glow_alpha)
			glow_box.set_corner_radius_all(roundi(radius + 3.5 * s))
			glow_box.draw(ci, rect.grow(4.5 * s))
		_draw_rounded_border(layer, rect.grow(1.5 * s), radius + 1.5 * s, accent, maxf(2.0, (2.8 if is_current else 2.2) * s))
		if is_current or has_error:
			var tag_text := "✕ 异常" if has_error else ("● 当前节点" if bool(_debug_trace.get("active", true)) else "● 最近执行")
			var tag_font_sz := maxi(9, roundi(11.0 * s))
			var tag_ts := font.get_string_size(tag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, tag_font_sz)
			var pad := Vector2(6.5 * s, 2.0 * s)
			var tag_size := Vector2(tag_ts.x + pad.x * 2.0, maxf(tag_ts.y, font.get_height(tag_font_sz)) + pad.y * 2.0)
			var tag_rect := Rect2(Vector2(rect.end.x - tag_size.x - 4.0 * s, rect.position.y - tag_size.y * 0.65), tag_size)
			var tag_box := StyleBoxFlat.new()
			tag_box.bg_color = WorkspaceTheme.SURFACE
			tag_box.border_color = accent
			tag_box.set_border_width_all(1)
			tag_box.set_corner_radius_all(clampi(roundi(4.0 * s), 3, 6))
			tag_box.draw(ci, tag_rect)
			layer.draw_string(font, Vector2(tag_rect.position.x + pad.x, tag_rect.position.y + (tag_size.y - font.get_height(tag_font_sz)) * 0.5 + font.get_ascent(tag_font_sz)), tag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, tag_font_sz, accent.lightened(0.25))

	# 4. Draw transferred value pills on top of wires & nodes so values are always legible
	var val_font_sz := maxi(9, roundi(11.0 * s))
	for pill in value_pills:
		var text: String = pill.text
		var intensity: float = pill.intensity
		var ts := mono.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, val_font_sz)
		var pad := Vector2(7.0 * s, 2.5 * s)
		var box_size := Vector2(ts.x + pad.x * 2.0, maxf(ts.y, mono.get_height(val_font_sz)) + pad.y * 2.0)
		var center: Vector2 = pill.pos
		var rect := Rect2(center - box_size * 0.5, box_size)
		var casing_style := StyleBoxFlat.new()
		casing_style.bg_color = WorkspaceTheme.CASING
		casing_style.set_corner_radius_all(clampi(roundi(4.0 * s), 3, 6) + 1)
		casing_style.draw(ci, rect.grow(1.0))
		var style := StyleBoxFlat.new()
		style.bg_color = Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.96 * clampf(intensity + 0.25, 0.65, 1.0))
		style.border_color = Color(WorkspaceTheme.ACCENT_GLOW.r, WorkspaceTheme.ACCENT_GLOW.g, WorkspaceTheme.ACCENT_GLOW.b, clampf(intensity, 0.45, 1.0))
		style.set_border_width_all(1)
		style.set_corner_radius_all(clampi(roundi(4.0 * s), 3, 6))
		style.draw(ci, rect)
		var text_col := WorkspaceTheme.TEXT
		text_col.a = clampf(intensity + 0.25, 0.75, 1.0)
		layer.draw_string(mono, Vector2(rect.position.x + pad.x, rect.position.y + (box_size.y - mono.get_height(val_font_sz)) * 0.5 + mono.get_ascent(val_font_sz)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, val_font_sz, text_col)

