@tool
extends VBoxContainer

const Types = preload("res://addons/ability_editor/blueprint/types.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const DEFAULTS = [false, 0, 0.0, "", Vector2.ZERO, Vector3.ZERO]
const LABELS = ["布尔", "整数", "小数", "文本", "二维向量", "三维向量"]
const FEEDBACK = {"moving": TYPE_BOOL, "grounded": TYPE_BOOL, "speed": TYPE_FLOAT,
	"vertical_speed": TYPE_FLOAT, "dash_ready": TYPE_BOOL, "attack_ready": TYPE_BOOL}

enum Column { HANDLE, FIELD, DEFAULT_VALUE, CURRENT_VALUE }
enum FieldAction { CHANGE_TYPE, RENAME, DELETE }

signal create_requested
signal edit_requested(resource: Resource, changes: Dictionary, title: String)
var schema: Resource
var _list: Tree
var _status: Label
var _empty: Label
var _schema_button: Button
var _add_button: MenuButton
var _field_menu: PopupMenu
var _type_menu: PopupMenu
var _menu_key: Variant
var _select_after_refresh: Variant
var _rendered_schema: Resource
var _rendered_fields: Dictionary = {}
var _rendered_order: Array = []
var _handle_icon: Texture2D
var _lock_icon: Texture2D
var _unlock_icon: Texture2D
var _runtime_toggle: Button
var _instances: OptionButton
var _selection_card: PanelContainer
var _selection_name: Label
var _selection_type_pill: PanelContainer
var _selection_type_label: Label
var _selection_perm_pill: PanelContainer
var _selection_perm_label: Label
var _delete_button: Button
var _snapshots: Array = []
var _candidates: Array = []
var _selected_instance: String = ""
var _context: Array = ["", "", ""]
var _prefab_context: Array = ["", ""]
var _saved_scroll: Vector2 = Vector2.ZERO
var _has_saved_scroll: bool = false

func _ready() -> void:
	custom_minimum_size.x = 280
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 0)

	# Top ToolbarStrip header
	var header_strip := PanelContainer.new()
	header_strip.theme_type_variation = &"ToolbarStrip"
	add_child(header_strip)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	header_strip.add_child(header)

	var title := Label.new()
	title.text = "共享黑板"
	title.theme_type_variation = &"SectionTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	_runtime_toggle = Button.new()
	_runtime_toggle.toggle_mode = true
	_runtime_toggle.tooltip_text = "选择运行实例并查看字段当前值"
	_runtime_toggle.theme_type_variation = &"ToolbarButton"
	_runtime_toggle.toggled.connect(_set_monitoring)
	header.add_child(_runtime_toggle)

	_schema_button = Button.new()
	_schema_button.theme_type_variation = &"ToolbarButton"
	_schema_button.pressed.connect(func() -> void: create_requested.emit())
	header.add_child(_schema_button)

	_add_button = MenuButton.new()
	_add_button.text = "+ 新增 ▾"
	_add_button.tooltip_text = "选择要创建的变量类型"
	_add_button.add_theme_color_override("font_color", Color.WHITE)
	_add_button.add_theme_color_override("font_hover_color", Color.WHITE)
	_add_button.add_theme_color_override("font_pressed_color", Color.WHITE)
	_add_button.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL, WorkspaceTheme.ACCENT_FILL, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
	_add_button.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL_HOVER, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
	_add_button.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL.darkened(0.12), WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
	header.add_child(_add_button)
	var add_menu := _add_button.get_popup()
	for index in LABELS.size():
		add_menu.add_item(LABELS[index], index)
	add_menu.id_pressed.connect(_add)

	# Padded body container
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 10)
	add_child(margin)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	margin.add_child(body)

	_instances = OptionButton.new()
	_instances.fit_to_longest_item = false
	_instances.clip_text = true
	_instances.tooltip_text = "选择要查看当前值的运行实例"
	_instances.item_selected.connect(func(index: int) -> void:
		_selected_instance = _candidates[index - 1].key if index > 0 and index <= _candidates.size() else ""
		_render_current_values())
	body.add_child(_instances)

	_list = Tree.new()
	_list.hide_root = true
	_list.hide_folding = true
	_list.select_mode = Tree.SELECT_ROW
	_list.column_titles_visible = true
	_list.custom_minimum_size.y = 100
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("v_separation", 6)
	_list.add_theme_constant_override("draw_guides", 1)
	_list.add_theme_color_override("guide_color", Color(WorkspaceTheme.BORDER_SUBTLE.r, WorkspaceTheme.BORDER_SUBTLE.g, WorkspaceTheme.BORDER_SUBTLE.b, 0.65))
	_list.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2(4, 4)))
	_list.gui_input.connect(_on_list_input)
	_list.item_selected.connect(_sync_selection_card)
	_list.nothing_selected.connect(_sync_selection_card)
	_list.item_edited.connect(_on_cell_edited)
	_list.button_clicked.connect(_on_lock_clicked)
	_list.set_drag_forwarding(_get_field_drag, _can_drop_field, _drop_field)
	body.add_child(_list)
	if Engine.is_editor_hint():
		var editor := EditorInterface.get_base_control()
		if editor != null:
			_handle_icon = editor.get_theme_icon("TripleBar", "EditorIcons")
			_lock_icon = editor.get_theme_icon("Lock", "EditorIcons")
			_unlock_icon = editor.get_theme_icon("Unlock", "EditorIcons")

	_field_menu = PopupMenu.new()
	add_child(_field_menu)
	_type_menu = PopupMenu.new()
	for index in LABELS.size():
		_type_menu.add_radio_check_item(LABELS[index], index)
	_type_menu.id_pressed.connect(_change_type)
	_field_menu.add_submenu_node_item("更改类型", _type_menu, FieldAction.CHANGE_TYPE)
	_field_menu.add_item("重命名", FieldAction.RENAME)
	_field_menu.add_separator()
	_field_menu.add_item("删除变量", FieldAction.DELETE)
	_field_menu.id_pressed.connect(_on_field_action)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_hide_popups())

	_empty = Label.new()
	_empty.theme_type_variation = &"TimelineMutedLabel"
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_empty)

	# Selected field metadata footer (calm soft pills + quiet danger button)
	_selection_card = PanelContainer.new()
	_selection_card.add_theme_stylebox_override("panel", WorkspaceTheme.tonal_footer_surface(Vector2(10, 8)))
	_selection_card.hide()
	body.add_child(_selection_card)

	var sel_row := HBoxContainer.new()
	sel_row.add_theme_constant_override("separation", 6)
	_selection_card.add_child(sel_row)

	_selection_name = Label.new()
	_selection_name.theme_type_variation = &"SectionTitle"
	_selection_name.clip_text = true
	_selection_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_selection_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_row.add_child(_selection_name)

	_selection_type_pill = PanelContainer.new()
	_selection_type_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sel_row.add_child(_selection_type_pill)

	_selection_type_label = Label.new()
	_selection_type_label.add_theme_font_size_override("font_size", 11)
	_selection_type_pill.add_child(_selection_type_label)

	_selection_perm_pill = PanelContainer.new()
	_selection_perm_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sel_row.add_child(_selection_perm_pill)

	_selection_perm_label = Label.new()
	_selection_perm_label.add_theme_font_size_override("font_size", 11)
	_selection_perm_pill.add_child(_selection_perm_label)

	_delete_button = Button.new()
	_delete_button.text = "删除"
	_delete_button.theme_type_variation = &"DangerButton"
	_delete_button.tooltip_text = "删除当前选中的黑板变量"
	_delete_button.pressed.connect(_delete_selected_field)
	sel_row.add_child(_delete_button)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
	body.add_child(_status)
	_set_status("")
	_set_monitoring(false)
	set_schema(schema)
	set_runtime_snapshots([])

func _enter_tree() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	if is_instance_valid(_list):
		_refresh_fields.call_deferred()

func _exit_tree() -> void:
	# Preserve schema, runtime context, snapshots, and bindings across reparenting.
	_hide_popups()

func prepare_for_reparent() -> void:
	_hide_popups()
	if is_instance_valid(_list):
		_saved_scroll = _list.get_scroll()
		_has_saved_scroll = true

func after_reparent() -> void:
	owner = null
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	theme = WorkspaceTheme.workspace()
	if is_instance_valid(_list):
		_refresh_fields.call_deferred()
		if _has_saved_scroll:
			_restore_saved_scroll.call_deferred()

func _restore_saved_scroll() -> void:
	if not _has_saved_scroll or not is_instance_valid(_list):
		return
	var pos := _saved_scroll
	_has_saved_scroll = false
	for child in _list.get_children(true):
		if child is HScrollBar:
			child.value = pos.x
		elif child is VScrollBar:
			child.value = pos.y

func _hide_popups() -> void:
	if is_instance_valid(_field_menu): _field_menu.hide()
	if is_instance_valid(_add_button):
		var add_popup := _add_button.get_popup()
		if is_instance_valid(add_popup): add_popup.hide()
	if is_instance_valid(_instances):
		var inst_popup := _instances.get_popup()
		if is_instance_valid(inst_popup): inst_popup.hide()
	if is_instance_valid(_list):
		for child in _list.get_children(true):
			if child is Popup and child.visible: child.hide()

func set_schema(value: Resource) -> void:
	var changed := schema != value
	schema = value
	if _list == null: return
	var bound := schema != null
	_schema_button.text = "配置" if bound else "新建并绑定"
	_schema_button.tooltip_text = "查看黑板配置" if bound else "新建并绑定共享黑板"
	_add_button.visible = bound
	_runtime_toggle.visible = bound
	if changed:
		_menu_key = null
		_select_after_refresh = null
		_list.deselect_all()
		_hide_popups()
		_set_status("")
		_set_monitoring(false)
	_empty.text = "还没有字段" if bound else "尚未绑定黑板"
	# Editing a Tree cell can synchronously refresh its document while the Tree handles input.
	_refresh_fields.call_deferred()

func _refresh_fields() -> void:
	if not is_instance_valid(_list): return
	var fields: Dictionary = schema.fields if schema != null else {}
	var order: Array = schema.ordered_keys() if schema != null else []
	if schema != _rendered_schema or fields != _rendered_fields or order != _rendered_order:
		_render_values()

func _set_monitoring(expanded: bool) -> void:
	_runtime_toggle.set_pressed_no_signal(expanded)
	_runtime_toggle.text = ("▾ " if expanded else "▸ ") + "运行监看"
	_instances.visible = expanded and schema != null
	var titles := ["", "字段", "初始值", "当前值"] if expanded else ["", "字段", "初始值"]
	if _list.columns == titles.size(): return
	_list.columns = titles.size()
	for column in range(titles.size()):
		_list.set_column_title(column, titles[column])
		_list.set_column_title_alignment(column, HORIZONTAL_ALIGNMENT_LEFT)
		_list.set_column_custom_minimum_width(column, 26 if column == Column.HANDLE else 60)
		_list.set_column_expand(column, column != Column.HANDLE)
		_list.set_column_expand_ratio(column, 2 if column == Column.FIELD else 1)
	_list.set_column_title_tooltip_text(Column.HANDLE, "拖动变量调整位置或创建蓝图节点")
	_list.set_column_title_tooltip_text(Column.DEFAULT_VALUE, "点击初始值即可编辑，修改在下一次运行时生效。")
	_render_values()

func _render_values() -> void:
	if not is_instance_valid(_list): return
	var fields: Dictionary = schema.fields if schema != null else {}
	_rendered_schema = schema
	_rendered_fields = fields.duplicate(true)
	_rendered_order = schema.ordered_keys() if schema != null else []
	_list.visible = not fields.is_empty()
	_empty.visible = fields.is_empty()
	var selection := _list.get_selected()
	var selected_key: Variant = _select_after_refresh
	if selected_key == null and selection != null:
		selected_key = selection.get_metadata(Column.FIELD)
	_select_after_refresh = null
	_list.drop_mode_flags = Tree.DROP_MODE_DISABLED
	_list.clear()
	# Clear the old edit target before closing the Tree's inline editor.
	for child in _list.get_children(true):
		if child is Popup and child.visible: child.hide()
	var root := _list.create_item()
	for key in _rendered_order:
		var item := _list.create_item(root)
		item.set_metadata(Column.FIELD, key)
		for column in _list.columns:
			item.set_text_overrun_behavior(column, TextServer.OVERRUN_TRIM_ELLIPSIS)
		if _handle_icon != null:
			item.set_cell_mode(Column.HANDLE, TreeItem.CELL_MODE_ICON)
			item.set_icon(Column.HANDLE, _handle_icon)
			item.set_icon_modulate(Column.HANDLE, WorkspaceTheme.MUTED)
		else:
			item.set_text(Column.HANDLE, "≡")
			item.set_text_alignment(Column.HANDLE, HORIZONTAL_ALIGNMENT_CENTER)
		item.set_tooltip_text(Column.HANDLE, "拖动排序，或拖入蓝图画布创建节点")
		item.set_text(Column.FIELD, str(key))
		if key == selected_key: item.select(Column.FIELD)
		if not fields[key] is Dictionary:
			item.set_text(Column.DEFAULT_VALUE, "无效定义")
			continue
		var field: Dictionary = fields[key]
		var value_type := int(field.get("type", TYPE_NIL))
		var type_index: int = Types.SUPPORTED.find(value_type)
		var field_type: String = LABELS[type_index] if type_index >= 0 else "无效类型"
		item.set_icon(Column.FIELD, _type_dot_texture())
		item.set_icon_modulate(Column.FIELD, WorkspaceTheme.pin_color(value_type))
		var writable: bool = bool(field.get("writable", true))
		var permission := "允许蓝图写入" if writable else "蓝图只读"
		item.set_tooltip_text(Column.FIELD, "%s\n%s · %s\n双击重命名" % [key, field_type, permission])
		var icon := _unlock_icon if writable else _lock_icon
		if icon != null:
			var tooltip := "允许蓝图写入，点击锁定" if writable else "蓝图只读，点击解锁"
			item.add_button(Column.FIELD, icon, 0, false, tooltip)
		if value_type == TYPE_BOOL:
			item.set_cell_mode(Column.DEFAULT_VALUE, TreeItem.CELL_MODE_CHECK)
		item.set_custom_font(Column.DEFAULT_VALUE, WorkspaceTheme.mono_font())
		item.set_custom_font_size(Column.DEFAULT_VALUE, 11)
		item.set_custom_bg_color(Column.DEFAULT_VALUE, WorkspaceTheme.INPUT_BG)
		if _list.columns > Column.CURRENT_VALUE:
			item.set_custom_font(Column.CURRENT_VALUE, WorkspaceTheme.mono_font())
			item.set_custom_font_size(Column.CURRENT_VALUE, 11)
			item.set_custom_bg_color(Column.CURRENT_VALUE, WorkspaceTheme.INPUT_BG)
		item.set_editable(Column.DEFAULT_VALUE, type_index >= 0)
		_set_cell_value(item, field.get("default"))
	_render_current_values()
	_list.ensure_cursor_is_visible()
	_sync_selection_card()

func _sync_selection_card() -> void:
	if not is_instance_valid(_selection_card) or not is_instance_valid(_list):
		return
	var item := _list.get_selected()
	if item == null or schema == null or not schema.fields.has(item.get_metadata(Column.FIELD)):
		_selection_card.hide()
		return
	var key: Variant = item.get_metadata(Column.FIELD)
	var field: Variant = schema.fields.get(key)
	_selection_name.text = str(key)
	var type_index: int = Types.SUPPORTED.find(field.get("type")) if field is Dictionary else -1
	var type_text: String = LABELS[type_index] if type_index >= 0 else "无效类型"
	var type_accent := _type_accent_color(field.get("type", TYPE_NIL) if field is Dictionary else TYPE_NIL)
	_selection_type_label.text = type_text
	_selection_type_label.add_theme_color_override("font_color", type_accent)
	_selection_type_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(Color(type_accent.r, type_accent.g, type_accent.b, 0.14), Color(type_accent.r, type_accent.g, type_accent.b, 0.32), Vector2(8, 2)))
	var writable: bool = field is Dictionary and bool(field.get("writable", true))
	var perm_accent := WorkspaceTheme.SUCCESS if writable else WorkspaceTheme.MUTED
	_selection_perm_label.text = "可写" if writable else "只读"
	_selection_perm_label.add_theme_color_override("font_color", perm_accent)
	_selection_perm_pill.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(Color(perm_accent.r, perm_accent.g, perm_accent.b, 0.12), Color(perm_accent.r, perm_accent.g, perm_accent.b, 0.28), Vector2(8, 2)))
	_selection_card.show()

func _type_accent_color(value_type: int) -> Color:
	return WorkspaceTheme.pin_color(value_type)


var _dot_tex: Texture2D
func _type_dot_texture() -> Texture2D:
	if _dot_tex == null:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		var center := Vector2(3.5, 3.5)
		for y in 8:
			for x in 8:
				var d := Vector2(x, y).distance_to(center)
				if d <= 3.6:
					var a := clampf(4.0 - d, 0.0, 1.0)
					img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
		_dot_tex = ImageTexture.create_from_image(img)
	return _dot_tex

func _delete_selected_field() -> void:
	if not is_instance_valid(_list) or schema == null: return
	var item := _list.get_selected()
	if item == null: return
	var key: Variant = item.get_metadata(Column.FIELD)
	if not schema.fields.has(key): return
	var fields: Dictionary = schema.fields.duplicate(true)
	fields.erase(key)
	var order: Array = schema.ordered_keys()
	order.erase(key)
	_commit(fields, "删除黑板变量", order)

func _set_cell_value(item: TreeItem, value: Variant) -> void:
	var display := value_text(value)
	if item.get_cell_mode(Column.DEFAULT_VALUE) == TreeItem.CELL_MODE_CHECK:
		item.set_checked(Column.DEFAULT_VALUE, value is bool and value)
	else:
		item.set_text(Column.DEFAULT_VALUE, display)
	var hint := "点击编辑初始值"
	if value is Vector2 or value is Vector3: hint += "，向量分量用逗号分隔"
	item.set_tooltip_text(Column.DEFAULT_VALUE, "%s\n%s" % [display, hint] if item.is_editable(Column.DEFAULT_VALUE) else display)

func _render_current_values() -> void:
	if not is_instance_valid(_list) or _list.columns <= Column.CURRENT_VALUE: return
	var root := _list.get_root()
	if root == null: return
	var current := current_values()
	var item := root.get_first_child()
	while item != null:
		var key: Variant = item.get_metadata(Column.FIELD)
		var has_live := current.has(key)
		var display := value_text(current[key]) if has_live else "—"
		if item.get_text(Column.CURRENT_VALUE) != display:
			item.set_text(Column.CURRENT_VALUE, display)
			item.set_tooltip_text(Column.CURRENT_VALUE, display)
		item.set_custom_color(Column.CURRENT_VALUE, WorkspaceTheme.SUCCESS if has_live else WorkspaceTheme.MUTED)
		item = item.get_next()

func current_values() -> Dictionary:
	for actor in _candidates:
		if actor.key == _selected_instance and actor.get("running", false): return actor.values.duplicate(true)
	return {}

func set_runtime_context(fsm_path: String, profile_path: String = "", graph_id: String = "") -> void:
	var context: Array = [fsm_path, profile_path, graph_id]
	if context == _context: return
	_context = context
	_selected_instance = ""
	set_runtime_snapshots(_snapshots)

func set_prefab_context(scene_path: String, node_path: String = ".") -> void:
	var context: Array = [scene_path, node_path]
	if context == _prefab_context: return
	_prefab_context = context
	_selected_instance = ""
	set_runtime_snapshots(_snapshots)


func select_runtime_instance(actor_key: String) -> void:
	if actor_key.is_empty(): return
	for index in range(_candidates.size()):
		if String(_candidates[index].get("key", "")) == actor_key:
			_selected_instance = actor_key
			if _instances != null and index + 1 < _instances.item_count:
				_instances.select(index + 1)
			_render_current_values()
			return


func set_runtime_snapshots(actors: Array) -> void:
	_snapshots = actors.duplicate(true)
	if _instances == null: return
	_candidates.clear()
	_instances.clear()
	_instances.add_item("请选择运行实例")
	for actor in _snapshots:
		if not actor is Dictionary: continue
		var matches: bool
		if not _prefab_context[0].is_empty():
			var actor_entity_node := String(actor.get("actor_entity_node", ""))
			if _prefab_context[1] in ["", "."]:
				matches = actor.get("prefab_scene", "") == _prefab_context[0] or actor.get("actor_scene", "") == _prefab_context[0]
			else:
				matches = (actor.get("actor_scene", "") == _prefab_context[0] and (actor_entity_node.is_empty() or actor_entity_node == _prefab_context[1])) \
					or (actor.get("scene", "") == _prefab_context[0] and actor.get("scene_node", "") == _prefab_context[1])
		else:
			matches = actor.get("profile", "") == _context[1] if not _context[1].is_empty() else actor.get("fsm", "") == _context[0] if not _context[0].is_empty() else _context[2] in actor.get("graphs", []) if not _context[2].is_empty() else false
		if not matches: continue
		_candidates.append(actor)
		_instances.add_item("%s #%s%s" % [actor.get("path", "对象"), actor.get("id", ""), "（暂停快照）" if actor.get("paused", false) else ""])
		if actor.get("key", "") == _selected_instance: _instances.select(_candidates.size())
	if _instances.selected == 0:
		_selected_instance = ""
		if _candidates.size() == 1:
			_selected_instance = _candidates[0].key
			_instances.select(1)
	if _candidates.is_empty():
		_instances.set_item_text(0, "没有匹配的运行实例")
	_instances.disabled = _candidates.is_empty()
	_render_current_values()

func _set_status(message: String) -> void:
	_status.text = message
	_status.visible = not message.is_empty()

static func value_text(value: Variant) -> String:
	if value is Vector2: return "%s, %s" % [value.x, value.y]
	if value is Vector3: return "%s, %s, %s" % [value.x, value.y, value.z]
	return str(value)

static func parse_value(text: String, type: int) -> Dictionary:
	text = text.strip_edges() if type != TYPE_STRING else text
	var value: Variant
	match type:
		TYPE_STRING: value = text
		TYPE_BOOL:
			if text not in ["true", "false"]: return {}
			value = text == "true"
		TYPE_INT:
			if not text.is_valid_int(): return {}
			value = text.to_int()
		TYPE_FLOAT:
			if not text.is_valid_float(): return {}
			value = text.to_float()
		TYPE_VECTOR2, TYPE_VECTOR3:
			var parts := text.split(",")
			if parts.size() != (2 if type == TYPE_VECTOR2 else 3): return {}
			for part in parts:
				if not part.strip_edges().is_valid_float(): return {}
			value = Vector2(parts[0].to_float(), parts[1].to_float()) if type == TYPE_VECTOR2 else Vector3(parts[0].to_float(), parts[1].to_float(), parts[2].to_float())
	if not Types.matches(value, type): return {}
	return {"value": value}

func _add(type_index: int) -> void:
	if schema == null: return
	var fields: Dictionary = schema.fields.duplicate(true)
	var key := "new_variable"
	var suffix := 2
	while fields.has(key):
		key = "new_variable_%d" % suffix
		suffix += 1
	fields[key] = {"type": Types.SUPPORTED[type_index], "default": DEFAULTS[type_index], "writable": true}
	var order: Array = schema.ordered_keys()
	order.append(key)
	_select_after_refresh = key
	_commit(fields, "新增黑板变量", order)

func _on_list_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed): return
	var rename: bool = event.button_index == MOUSE_BUTTON_LEFT and event.double_click
	if not rename and event.button_index != MOUSE_BUTTON_RIGHT: return
	var item := _list.get_item_at_position(event.position)
	if item == null or schema == null or schema != _rendered_schema: return
	var key: Variant = item.get_metadata(Column.FIELD)
	if not schema.fields.has(key): return
	if rename:
		if _list.get_column_at_position(event.position) == Column.FIELD and _list.get_button_id_at_position(event.position) < 0:
			_list.accept_event()
			_start_rename.call_deferred(item)
		return
	_list.accept_event()
	item.select(Column.FIELD)
	_menu_key = key
	var field: Variant = schema.fields[key]
	_field_menu.set_item_disabled(_field_menu.get_item_index(FieldAction.CHANGE_TYPE), not field is Dictionary)
	for index in LABELS.size():
		_type_menu.set_item_checked(index, field is Dictionary and field.get("type") == Types.SUPPORTED[index])
	_field_menu.position = Vector2i(_list.get_screen_transform() * event.position)
	_field_menu.popup()

func _start_rename(item: TreeItem) -> void:
	if not is_instance_valid(item) or not _list.is_visible_in_tree() or schema != _rendered_schema: return
	item.select(Column.FIELD)
	_list.edit_selected(true)

func _get_field_drag(position: Vector2) -> Variant:
	if schema == null or schema != _rendered_schema or _list.get_column_at_position(position) != Column.HANDLE:
		return null
	var item := _list.get_item_at_position(position)
	if item == null: return null
	var key: Variant = item.get_metadata(Column.FIELD)
	if not schema.fields.has(key): return null
	if get_viewport().gui_is_dragging():
		var preview := PanelContainer.new()
		preview.add_theme_stylebox_override("panel", WorkspaceTheme.pill_surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.ACCENT, Vector2(10, 4)))
		var label := Label.new()
		label.text = str(key)
		label.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
		preview.add_child(label)
		_list.set_drag_preview(preview)
	return {"kind": Types.FIELD_DRAG_KIND, "schema": schema, "key": key}

func _can_drop_field(position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary and data.get("kind") == Types.FIELD_DRAG_KIND and data.get("schema") == schema):
		return false
	if schema == null or schema != _rendered_schema or not schema.fields.has(data.get("key")):
		return false
	var target := _list.get_item_at_position(position)
	var can_insert: bool = target != null and target.get_metadata(Column.FIELD) != data.key
	_list.drop_mode_flags = Tree.DROP_MODE_INBETWEEN if can_insert else Tree.DROP_MODE_DISABLED
	return can_insert

func _drop_field(position: Vector2, data: Variant) -> void:
	if not _can_drop_field(position, data): return
	var section := _list.get_drop_section_at_position(position)
	if section not in [-1, 1]: return
	var target: Variant = _list.get_item_at_position(position).get_metadata(Column.FIELD)
	var previous_order: Array = schema.ordered_keys()
	var order := previous_order.duplicate()
	order.erase(data.key)
	var index := order.find(target)
	if index < 0: return
	order.insert(index + int(section > 0), data.key)
	if order == previous_order: return
	_select_after_refresh = data.key
	_apply_schema_changes({"field_order": order}, "调整黑板变量顺序")

func _on_field_action(action: int) -> void:
	if schema == null or not schema.fields.has(_menu_key): return
	match action:
		FieldAction.RENAME:
			var item := _list.get_selected()
			if item != null and item.get_metadata(Column.FIELD) == _menu_key:
				_start_rename.call_deferred(item)
		FieldAction.DELETE:
			var fields: Dictionary = schema.fields.duplicate(true)
			fields.erase(_menu_key)
			var order: Array = schema.ordered_keys()
			order.erase(_menu_key)
			_commit(fields, "删除黑板变量", order)

func _change_type(type_index: int) -> void:
	if schema == null: return
	var fields: Dictionary = schema.fields.duplicate(true)
	var field: Variant = fields.get(_menu_key)
	if not field is Dictionary or field.get("type") == Types.SUPPORTED[type_index]: return
	field.type = Types.SUPPORTED[type_index]
	field.default = DEFAULTS[type_index]
	_commit(fields, "更改黑板变量类型")

func _on_lock_clicked(item: TreeItem, column: int, _id: int, mouse_button: int) -> void:
	if column != Column.FIELD or mouse_button != MOUSE_BUTTON_LEFT or schema == null or schema != _rendered_schema: return
	var fields: Dictionary = schema.fields.duplicate(true)
	var field: Variant = fields.get(item.get_metadata(Column.FIELD))
	if not field is Dictionary: return
	field.writable = not field.get("writable", true)
	_commit(fields, "切换蓝图写入权限")

func _on_cell_edited() -> void:
	var item := _list.get_edited()
	if item == null or schema == null or schema != _rendered_schema: return
	var key: Variant = item.get_metadata(Column.FIELD)
	var column := _list.get_edited_column()
	if column == Column.FIELD:
		_rename(key, item.get_text(Column.FIELD).strip_edges())
		item.set_text(Column.FIELD, str(key))
		return
	if column != Column.DEFAULT_VALUE: return
	var fields: Dictionary = schema.fields.duplicate(true)
	var field: Variant = fields.get(key)
	if not field is Dictionary: return
	var parsed: Dictionary
	if field.get("type") == TYPE_BOOL:
		parsed = {"value": item.is_checked(Column.DEFAULT_VALUE)}
	else:
		parsed = parse_value(item.get_text(Column.DEFAULT_VALUE), field.get("type", TYPE_NIL))
	if parsed.is_empty():
		_set_cell_value(item, field.get("default"))
		_set_status("初始值与变量类型不匹配。")
		return
	_set_cell_value(item, parsed.value)
	if field.get("default") == parsed.value:
		_set_status("")
		return
	field.default = parsed.value
	_commit(fields, "编辑黑板变量初始值")

func _rename(key: Variant, new_key: String) -> void:
	if not schema.fields.has(key): return
	if new_key == key:
		_set_status("")
		return
	if new_key.is_empty() or schema.fields.has(new_key):
		_set_status("请输入唯一的变量名。")
		return
	var fields: Dictionary = {}
	for field_key: Variant in schema.fields:
		fields[new_key if field_key == key else field_key] = schema.fields[field_key]
	var order: Array = schema.ordered_keys()
	order[order.find(key)] = new_key
	_select_after_refresh = new_key
	_commit(fields.duplicate(true), "重命名黑板变量", order)

func _commit(fields: Dictionary, title: String, order: Variant = null) -> void:
	var changes := {"fields": fields}
	if order != null:
		changes.field_order = order
	_apply_schema_changes(changes, title)

func _apply_schema_changes(changes: Dictionary, title: String) -> void:
	_set_status("")
	edit_requested.emit(schema, changes, title)
	_refresh_fields.call_deferred()
