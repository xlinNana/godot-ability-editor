@tool
extends VBoxContainer

const Track = preload("res://addons/ability_editor/resources/action_track.gd")
const Tag = preload("res://addons/ability_editor/resources/behaviors/action_tag.gd")
const Movement = preload("res://addons/ability_editor/resources/behaviors/movement_policy.gd")
const VelocityChange = preload("res://addons/ability_editor/resources/behaviors/velocity_change.gd")
const CaptureAnimationVelocity = preload("res://addons/ability_editor/resources/behaviors/capture_animation_velocity.gd")
const ApplyAnimationVelocity = preload("res://addons/ability_editor/resources/behaviors/apply_animation_velocity.gd")
const Blueprint = preload("res://addons/ability_editor/blueprint/interval_behavior.gd")
const CustomEvent = preload("res://addons/ability_editor/resources/behaviors/send_event.gd")
const TagBridge = preload("res://addons/ability_editor/editor/tag_bridge.gd")
const SystemState = preload("res://addons/ability_editor/resources/behaviors/system_state.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")

## Register new interval behavior types here. Their exported fields are edited below.
const TYPES_BY_TRACK = {
	Track.Kind.BEHAVIOR: [
		{"label": "角色运动策略", "script": Movement, "defaults": {},
			"description": "按帧区间覆盖角色运动方式（事件输入移动、停止、强制位移或自定义 Root Motion）。"},
		{"label": "改变移速", "script": VelocityChange, "defaults": {},
			"description": "按帧区间沿角色局部 3D 方向每帧叠加移速，与 Root Motion 及运动策略直接向量叠加。"},
		{"label": "捕获动画速度", "script": CaptureAnimationVelocity, "defaults": {},
			"description": "采集区间内动画 Root Motion 位移换算的角色局部速度（最后一帧瞬时或区间平均），供紧接着的下一个动作继承。"},
		{"label": "应用动画速度", "script": ApplyAnimationVelocity, "defaults": {},
			"description": "继承上一个动作捕获的动画速度：水平分量区间内恒速跟随朝向，垂直分量首次进入时注入物理重力初速。"},
		{"label": "自定义事件", "script": CustomEvent, "defaults": {"event_name": &"custom_event"},
			"description": "在区间开始、持续每物理帧与结束/打断时通过事件关键字触发蓝图「监听自定义事件」，并在开始帧触发 FSM「收到事件」。"},
	],
	Track.Kind.STATE: [
		{"label": "系统状态", "script": SystemState, "defaults": {},
			"description": "按帧区间启用既定系统状态；结束或打断时自动释放。"},
	],
	Track.Kind.BLUEPRINT: [
		{"label": "运行蓝图", "script": Blueprint, "defaults": {},
			"description": "区间开始时启动动作蓝图并持续运行，结束或打断时自动终止清理。"},
	],
	Track.Kind.TAG: [
		{"label": "Tag标签", "script": Tag, "defaults": {},
			"description": "区间内激活项目级托管 Tag，供 FSM 条件与能力组件查询；结束或打断时自动释放。"},
	],
}

const EXCLUDED_CUSTOM_BEHAVIOR_CLASSES: Array[StringName] = [
	&"PXActionBehavior",
	&"PXMovementPolicy",
	&"PXVelocityChange",
	&"PXCaptureAnimationVelocity",
	&"PXApplyAnimationVelocity",
	&"PXSystemState",
	&"PXActionTag",
	&"PXBlueprintIntervalBehavior",
	&"PXSendEvent",
	&"PXCharacterEvent",
]

signal behavior_selected(behavior: Resource)
## The owning workbench routes nested resources into its own property window.
var resource_inspection: Callable
var _kind: int = Track.Kind.BEHAVIOR
var _behavior: Resource
var _description_label: Label
var _section_label: Label
var _type_selector: OptionButton
var _watched_resource: Resource
var _parameters: EditorInspector
var _polish_pending: bool = false
var _disposed: bool = false


func _enter_tree() -> void:
	if _disposed:
		return
	_attach_watch()
	_refresh_description()
	if is_instance_valid(_parameters) and _behavior != null and _parameters.get_edited_object() != _behavior:
		_parameters.edit(_behavior)
		_queue_polish_parameters()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		dispose()


static func available_types_for_track(kind: int) -> Array:
	var result: Array = TYPES_BY_TRACK.get(kind, []).duplicate()
	if kind != Track.Kind.BEHAVIOR:
		return result
	var custom_entries := _discover_custom_interval_behaviors()
	for entry in custom_entries:
		var duplicate_script := false
		for existing in result:
			if existing.script == entry.script:
				duplicate_script = true
				break
		if not duplicate_script:
			result.append(entry)
	return result


static func _discover_custom_interval_behaviors() -> Array:
	var global_classes: Array[Dictionary] = ProjectSettings.get_global_class_list()
	if global_classes.is_empty():
		return []
	var by_name: Dictionary = {}
	for item in global_classes:
		var cls_name := StringName(item.get("class", ""))
		if not cls_name.is_empty():
			by_name[cls_name] = item
	var entries: Array = []
	for item in global_classes:
		var cls_name := StringName(item.get("class", ""))
		if cls_name.is_empty() or cls_name in EXCLUDED_CUSTOM_BEHAVIOR_CLASSES:
			continue
		if not _inherits_action_behavior(cls_name, by_name):
			continue
		var path := String(item.get("path", ""))
		if path.is_empty() or not ResourceLoader.exists(path):
			continue
		var loaded := ResourceLoader.load(path)
		if not (loaded is Script):
			continue
		var script := loaded as Script
		if not _script_supports_interval(script):
			continue
		var label := _script_display_name(script, String(cls_name))
		var description := _script_brief_description(script, label)
		entries.append({
			"label": label,
			"script": script,
			"defaults": {},
			"description": description,
		})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("label", "")) < String(b.get("label", ""))
	)
	return entries


static func _inherits_action_behavior(cls_name: StringName, by_name: Dictionary) -> bool:
	var current := cls_name
	var guard := 0
	while not current.is_empty() and guard < 32:
		guard += 1
		var info: Variant = by_name.get(current)
		if not (info is Dictionary):
			return false
		var base := StringName((info as Dictionary).get("base", ""))
		if base == &"PXActionBehavior":
			return true
		current = base
	return false


static func _script_supports_interval(script: Script) -> bool:
	if script == null:
		return false
	if script.is_tool() and _script_has_method(script, &"supports_interval"):
		var supported: Variant = script.call(&"supports_interval")
		if supported is bool:
			return supported
	return true


static func _script_display_name(script: Script, fallback: String) -> String:
	if script != null and script.is_tool() and _script_has_method(script, &"behavior_display_name"):
		var custom_name: Variant = script.call(&"behavior_display_name")
		if custom_name is String and not String(custom_name).strip_edges().is_empty():
			return String(custom_name).strip_edges()
	return fallback


static func _script_brief_description(script: Script, label: String) -> String:
	if script != null and script.is_tool() and script.can_instantiate():
		var sample: Variant = script.new()
		if sample is Resource and sample.has_method(&"brief_description"):
			var desc := String(sample.call(&"brief_description")).strip_edges()
			if not desc.is_empty():
				return desc
	return "自定义区间行为「%s」，在区间起止帧内持续生效，结束或打断时自动清理。" % label


static func _script_has_method(script: Script, method_name: StringName) -> bool:
	var current := script
	var guard := 0
	while current != null and guard < 32:
		guard += 1
		for m in current.get_script_method_list():
			if StringName(m.get("name", "")) == method_name:
				return true
		current = current.get_base_script()
	return false


static func behavior_name(behavior: Resource) -> String:
	if behavior == null: return ""
	if behavior is SystemState: return SystemState.state_name(behavior.state)
	if behavior is Movement: return Movement.mode_name(behavior.mode)
	if behavior is Tag: return TagBridge.behavior_label(behavior)
	if behavior is CustomEvent:
		return "自定义事件 · %s" % behavior.event_name if not String(behavior.event_name).strip_edges().is_empty() else "自定义事件"
	var script: Script = behavior.get_script()
	if script == null: return behavior.resource_name
	for kind in TYPES_BY_TRACK:
		for entry in TYPES_BY_TRACK[kind]:
			if entry.script == script: return entry.label
	var script_name := String(script.get_global_name())
	var fallback := script.resource_path.get_file().get_basename() if script_name.is_empty() else script_name
	return _script_display_name(script, fallback)


static func behavior_description(behavior: Resource, track_kind: int = -1) -> String:
	if behavior == null:
		match track_kind:
			Track.Kind.STATE: return "未绑定系统状态，请在配置页选择系统状态。"
			Track.Kind.BLUEPRINT: return "未绑定动作蓝图，请在配置页绑定蓝图资源。"
			Track.Kind.TAG: return "未绑定托管 Tag，请在配置页选择项目 Tag。"
		return "未绑定区间行为，请在配置页选择需要执行的行为。"
	if behavior.has_method("brief_description"):
		var text := String(behavior.brief_description()).strip_edges()
		if not text.is_empty(): return text
	var label := behavior_name(behavior)
	return "自定义区间行为「%s」，在区间起止帧内持续生效，结束或打断时自动清理。" % label if not label.is_empty() else "自定义区间行为，在区间起止帧内持续生效，结束或打断时自动清理。"


func _section_title_for_behavior(kind: int, behavior: Resource) -> String:
	if behavior is Movement:
		return "运动参数"
	if behavior is SystemState or kind == Track.Kind.STATE:
		return "系统状态"
	if behavior is Tag or kind == Track.Kind.TAG:
		return "动作标签"
	if behavior is Blueprint or kind == Track.Kind.BLUEPRINT:
		return "蓝图配置"
	if behavior is CustomEvent:
		return "事件参数"
	return "行为参数"


func configure(kind: int, behavior: Resource, watch_resource: Resource = null) -> void:
	_clear_watch()
	_disposed = false
	_polish_pending = false
	_kind = kind
	_behavior = behavior
	_description_label = null
	_section_label = null
	_type_selector = null
	if is_instance_valid(_parameters):
		_parameters.edit(null)
	_parameters = null
	for child in get_children():
		remove_child(child)
		child.queue_free()

	theme = WorkspaceTheme.workspace()
	add_theme_constant_override("separation", 10)

	var types: Array = available_types_for_track(kind)
	var script: Script = behavior.get_script() if behavior != null else null
	var selected := -1
	for index in range(types.size()):
		if types[index].script == script:
			selected = index
			break
	var single_bound_type: bool = types.size() == 1 and selected == 0

	# Type selector card (hidden for single-type tracks like State/Tag/Blueprint)
	var type_section := VBoxContainer.new()
	type_section.name = "IntervalBehaviorTypeSection"
	type_section.add_theme_constant_override("separation", 5)
	var type_heading := Label.new()
	type_heading.text = "系统状态" if kind == Track.Kind.STATE else "行为类型"
	type_heading.theme_type_variation = "TimelineMutedLabel"
	type_heading.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
	type_section.add_child(type_heading)

	var type_card := PanelContainer.new()
	type_card.name = "IntervalBehaviorTypeCard"
	type_card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2(10, 7)))
	type_section.add_child(type_card)

	var type_row := HBoxContainer.new()
	type_row.name = "IntervalBehaviorTypeRow"
	type_row.add_theme_constant_override("separation", 8)
	type_card.add_child(type_row)
	var type_label := Label.new()
	type_label.text = "类型"
	type_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	type_label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	type_row.add_child(type_label)
	var options := OptionButton.new()
	options.name = "IntervalBehaviorType"
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	options.clip_text = true
	options.tooltip_text = "状态轨道只标记既定系统状态。" if kind == Track.Kind.STATE else "选择需要配置参数的逻辑行为。"
	type_row.add_child(options)
	_type_selector = options
	add_child(type_section)

	for index in range(types.size()):
		options.add_item(types[index].label)
		options.set_item_tooltip(index, types[index].get("description", ""))
	if selected < 0:
		selected = options.item_count
		var current := "请选择行为"
		var current_name := behavior_name(behavior)
		if not current_name.is_empty(): current = "已绑定 · %s" % current_name
		options.add_item(current)
		options.set_item_disabled(selected, true)
	options.select(selected)
	type_section.visible = not single_bound_type
	type_row.visible = not single_bound_type
	options.visible = not single_bound_type
	options.disabled = types.is_empty() or single_bound_type or (kind == Track.Kind.TAG and not TagBridge.is_available())
	options.item_selected.connect(func(index: int) -> void:
		if index == selected or index >= types.size(): return
		if kind == Track.Kind.TAG and not TagBridge.is_available(): return
		var entry: Dictionary = types[index]
		var replacement: Resource = entry.script.new()
		for field in entry.defaults:
			replacement.set(field, entry.defaults[field])
		if kind == Track.Kind.TAG:
			replacement.managed = true
		behavior_selected.emit(replacement))

	_watched_resource = watch_resource
	_attach_watch()

	if behavior != null:
		var param_section := VBoxContainer.new()
		param_section.name = "IntervalBehaviorParamSection"
		param_section.add_theme_constant_override("separation", 5)
		add_child(param_section)

		_section_label = Label.new()
		_section_label.name = "IntervalBehaviorSectionTitle"
		_section_label.text = _section_title_for_behavior(kind, behavior)
		_section_label.theme_type_variation = "TimelineMutedLabel"
		_section_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		param_section.add_child(_section_label)

		var param_card := PanelContainer.new()
		param_card.name = "IntervalBehaviorParamCard"
		param_card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_MD, Vector2(6, 4)))
		param_section.add_child(param_card)

		if Engine.is_editor_hint():
			_parameters = EditorInspector.new()
			_parameters.name = "IntervalBehaviorParameters"
			_parameters.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
			_parameters.follow_focus = false
			_parameters.focus_mode = Control.FOCUS_NONE
			_parameters.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
			_parameters.property_edited.connect(func(_property: String) -> void:
				_refresh_description()
				_queue_polish_parameters())
			_parameters.child_entered_tree.connect(func(_child: Node) -> void: _queue_polish_parameters())
			_parameters.resource_selected.connect(func(resource: Resource, _path: String) -> void:
				if resource_inspection.is_valid(): resource_inspection.call(resource)
				else: EditorInterface.edit_resource(resource))
			param_card.add_child(_parameters)
			_parameters.edit.call_deferred(behavior)
			call_deferred("_queue_polish_parameters")
		else:
			_build_standalone_parameter_list(param_card, behavior)

	_refresh_description()


func _build_standalone_parameter_list(parent_card: PanelContainer, behavior: Resource) -> void:
	var value_rows: Array[Dictionary] = []
	var bool_rows: Array[Dictionary] = []
	for prop in behavior.get_property_list():
		var usage: int = int(prop.get("usage", 0))
		if (usage & PROPERTY_USAGE_EDITOR) == 0:
			continue
		var prop_name := String(prop.get("name", ""))
		if prop_name in ["script", "resource_name", "resource_path", "resource_local_to_scene"]:
			continue
		if int(prop.get("type", TYPE_NIL)) == TYPE_BOOL:
			bool_rows.append(prop)
		else:
			value_rows.append(prop)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 0)
	parent_card.add_child(box)
	var all_rows := value_rows + bool_rows
	for idx in range(all_rows.size()):
		var prop: Dictionary = all_rows[idx]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var row_margin := MarginContainer.new()
		row_margin.add_theme_constant_override("margin_left", 6)
		row_margin.add_theme_constant_override("margin_right", 6)
		row_margin.add_theme_constant_override("margin_top", 5)
		row_margin.add_theme_constant_override("margin_bottom", 5)
		row_margin.add_child(row)
		var prop_name := String(prop.get("name", ""))
		var lbl := Label.new()
		lbl.text = prop_name
		lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var prop_type := int(prop.get("type", TYPE_NIL))
		var cur_val: Variant = behavior.get(prop_name)
		if prop_type == TYPE_BOOL:
			var toggle := CheckButton.new()
			toggle.focus_mode = Control.FOCUS_NONE
			toggle.set_pressed_no_signal(bool(cur_val))
			toggle.toggled.connect(func(v: bool) -> void: behavior.set(prop_name, v))
			row.add_child(toggle)
		elif prop_type == TYPE_INT and int(prop.get("hint", PROPERTY_HINT_NONE)) == PROPERTY_HINT_ENUM:
			var opt := OptionButton.new()
			var items := String(prop.get("hint_string", "")).split(",")
			for i in range(items.size()):
				opt.add_item(items[i].get_slice(":", 0))
			if cur_val is int and cur_val >= 0 and cur_val < opt.item_count:
				opt.select(cur_val)
			opt.item_selected.connect(func(i: int) -> void: behavior.set(prop_name, i))
			row.add_child(opt)
		elif prop_type in [TYPE_INT, TYPE_FLOAT]:
			var spin := SpinBox.new()
			spin.step = 1.0 if prop_type == TYPE_INT else 0.05
			spin.min_value = -10000.0
			spin.max_value = 10000.0
			spin.allow_greater = true
			spin.allow_lesser = true
			spin.value = float(cur_val)
			spin.value_changed.connect(func(v: float) -> void: behavior.set(prop_name, int(roundi(v)) if prop_type == TYPE_INT else v))
			row.add_child(spin)
		else:
			var edit := LineEdit.new()
			edit.text = str(cur_val)
			edit.custom_minimum_size.x = 110
			edit.text_submitted.connect(func(v: String) -> void: behavior.set(prop_name, StringName(v) if prop_type == TYPE_STRING_NAME else v))
			row.add_child(edit)
		box.add_child(row_margin)
		if idx < all_rows.size() - 1:
			var sep := HSeparator.new()
			sep.add_theme_constant_override("separation", 1)
			box.add_child(sep)


func _queue_polish_parameters() -> void:
	if _disposed or _polish_pending or not is_instance_valid(_parameters):
		return
	_polish_pending = true
	call_deferred("_polish_parameters_inspector")


func _polish_parameters_inspector() -> void:
	_polish_pending = false
	if _disposed or not is_instance_valid(_parameters):
		return
	var ws_theme := WorkspaceTheme.workspace()
	var toggle_on := ws_theme.get_icon("checked", "CheckButton")
	var toggle_off := ws_theme.get_icon("unchecked", "CheckButton")
	var toggle_on_dis := ws_theme.get_icon("checked_disabled", "CheckButton")
	var toggle_off_dis := ws_theme.get_icon("unchecked_disabled", "CheckButton")
	var props: Array[Control] = []
	_collect_editor_properties(_parameters, props)
	var row_divider := StyleBoxFlat.new()
	row_divider.bg_color = Color.TRANSPARENT
	row_divider.border_color = Color(WorkspaceTheme.BORDER_SUBTLE.r, WorkspaceTheme.BORDER_SUBTLE.g, WorkspaceTheme.BORDER_SUBTLE.b, 0.65)
	row_divider.border_width_bottom = 1
	row_divider.content_margin_left = 4
	row_divider.content_margin_right = 4
	row_divider.content_margin_top = 4
	row_divider.content_margin_bottom = 5
	var last_row := StyleBoxFlat.new()
	last_row.bg_color = Color.TRANSPARENT
	last_row.content_margin_left = 4
	last_row.content_margin_right = 4
	last_row.content_margin_top = 4
	last_row.content_margin_bottom = 4
	for idx in range(props.size()):
		var prop_ctrl := props[idx]
		if not is_instance_valid(prop_ctrl):
			continue
		var style := row_divider if idx < props.size() - 1 else last_row
		prop_ctrl.add_theme_stylebox_override("bg", style)
		prop_ctrl.add_theme_stylebox_override("bg_selected", style)
		_upgrade_checkboxes_to_switches(prop_ctrl, toggle_on, toggle_off, toggle_on_dis, toggle_off_dis)


func _collect_editor_properties(node: Node, out: Array[Control]) -> void:
	if not is_instance_valid(node):
		return
	for child in node.get_children():
		if child is EditorProperty and (child as Control).visible:
			out.append(child as Control)
		else:
			_collect_editor_properties(child, out)


func _upgrade_checkboxes_to_switches(node: Node, on_icon: Texture2D, off_icon: Texture2D, on_dis: Texture2D, off_dis: Texture2D) -> void:
	if not is_instance_valid(node):
		return
	for child in node.get_children():
		if child is CheckBox and not (child is CheckButton):
			var cb := child as CheckBox
			cb.text = ""
			cb.alignment = HORIZONTAL_ALIGNMENT_RIGHT
			cb.focus_mode = Control.FOCUS_NONE
			if on_icon != null:
				cb.add_theme_icon_override("checked", on_icon)
			if off_icon != null:
				cb.add_theme_icon_override("unchecked", off_icon)
			if on_dis != null:
				cb.add_theme_icon_override("checked_disabled", on_dis)
			if off_dis != null:
				cb.add_theme_icon_override("unchecked_disabled", off_dis)
			cb.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
			cb.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
			cb.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
			cb.add_theme_stylebox_override("hover_pressed", StyleBoxEmpty.new())
			cb.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		else:
			_upgrade_checkboxes_to_switches(child, on_icon, off_icon, on_dis, off_dis)


func _refresh_description() -> void:
	if is_queued_for_deletion():
		return
	var desc := behavior_description(_behavior, _kind)
	if is_instance_valid(_section_label):
		_section_label.tooltip_text = desc
	if is_instance_valid(_type_selector):
		_type_selector.tooltip_text = desc
	if is_instance_valid(_description_label):
		_description_label.text = desc


func _attach_watch() -> void:
	if _watched_resource != null and is_instance_valid(_watched_resource) \
			and _watched_resource.has_signal("changed") \
			and not _watched_resource.changed.is_connected(_refresh_description):
		_watched_resource.changed.connect(_refresh_description)


func _detach_watch() -> void:
	if _watched_resource != null and is_instance_valid(_watched_resource) \
			and _watched_resource.changed.is_connected(_refresh_description):
		_watched_resource.changed.disconnect(_refresh_description)


func _clear_watch() -> void:
	_detach_watch()
	_watched_resource = null


func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	_clear_watch()
	if is_instance_valid(_parameters) and not _parameters.is_queued_for_deletion():
		_parameters.edit(null)


func _exit_tree() -> void:
	# Preserve _watched_resource across transient reparenting so _enter_tree()
	# reconnects it cleanly; only clear on dispose() / deletion.
	if _disposed or is_queued_for_deletion():
		dispose()
	else:
		_detach_watch()
