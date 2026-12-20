@tool
extends AcceptDialog
## Editor dialog for inspecting AbilityEditor logs, adjusting log levels,
## copying diagnostic summaries, or exporting a report file for cross-device debugging.

const Exporter = preload("res://addons/ability_editor/core/diagnostics_exporter.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")

var plugin_ref: Node
var _console_level_option: OptionButton
var _file_level_option: OptionButton
var _status_label: Label
var _buffer_label: Label
var _report_text: TextEdit


func _init() -> void:
	title = "AbilityEditor — 日志与诊断报告"
	ok_button_text = "关闭"
	min_size = Vector2i(760, 580)
	theme = WorkspaceTheme.workspace()
	add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, 0, Vector2(16, 14)))

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	# Row 1: Log level controls + Refresh
	var level_row := HBoxContainer.new()
	level_row.add_theme_constant_override("separation", 10)
	root.add_child(level_row)

	var cl_lbl := Label.new()
	cl_lbl.text = "控制台等级"
	cl_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	level_row.add_child(cl_lbl)

	_console_level_option = _create_level_option()
	_console_level_option.custom_minimum_size = Vector2(96, 28)
	_console_level_option.item_selected.connect(_on_console_level_selected)
	level_row.add_child(_console_level_option)

	var fl_lbl := Label.new()
	fl_lbl.text = "文件日志等级"
	fl_lbl.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
	level_row.add_child(fl_lbl)

	_file_level_option = _create_level_option()
	_file_level_option.custom_minimum_size = Vector2(96, 28)
	_file_level_option.item_selected.connect(_on_file_level_selected)
	level_row.add_child(_file_level_option)

	var spacer_top := Control.new()
	spacer_top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	level_row.add_child(spacer_top)

	var refresh_btn := Button.new()
	refresh_btn.text = "刷新"
	refresh_btn.focus_mode = Control.FOCUS_NONE
	refresh_btn.custom_minimum_size.y = 28
	refresh_btn.pressed.connect(refresh_report)
	level_row.add_child(refresh_btn)

	# Row 2: Action strip with Godot-blue primary "复制到剪贴板"
	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 8)
	root.add_child(action_row)

	var copy_btn := Button.new()
	copy_btn.text = "复制到剪贴板"
	copy_btn.focus_mode = Control.FOCUS_NONE
	copy_btn.custom_minimum_size.y = 30
	copy_btn.theme_type_variation = &"TimelinePrimaryButton"
	copy_btn.pressed.connect(_on_copy_pressed)
	action_row.add_child(copy_btn)

	var export_btn := Button.new()
	export_btn.text = "导出报告文件"
	export_btn.focus_mode = Control.FOCUS_NONE
	export_btn.custom_minimum_size.y = 30
	export_btn.pressed.connect(_on_export_pressed)
	action_row.add_child(export_btn)

	var open_dir_btn := Button.new()
	open_dir_btn.text = "打开日志目录"
	open_dir_btn.focus_mode = Control.FOCUS_NONE
	open_dir_btn.custom_minimum_size.y = 30
	open_dir_btn.pressed.connect(_on_open_dir_pressed)
	action_row.add_child(open_dir_btn)

	var spacer_act := Control.new()
	spacer_act.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_child(spacer_act)

	var clear_btn := Button.new()
	clear_btn.text = "清空内存缓冲"
	clear_btn.focus_mode = Control.FOCUS_NONE
	clear_btn.custom_minimum_size.y = 30
	clear_btn.theme_type_variation = &"TimelineQuietButton"
	clear_btn.pressed.connect(_on_clear_pressed)
	action_row.add_child(clear_btn)

	# Row 3: Tidy status & buffer metadata line
	var meta_row := HBoxContainer.new()
	meta_row.add_theme_constant_override("separation", 12)
	root.add_child(meta_row)

	_status_label = Label.new()
	_status_label.theme_type_variation = &"TimelineMutedLabel"
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	meta_row.add_child(_status_label)

	_buffer_label = Label.new()
	_buffer_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_buffer_label.add_theme_font_size_override("font_size", 11)
	_buffer_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
	meta_row.add_child(_buffer_label)

	# Recessed monospace log viewer
	_report_text = TextEdit.new()
	_report_text.editable = false
	_report_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_report_text.wrap_mode = TextEdit.LINE_WRAPPING_NONE
	var viewer_box := WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_LG, Vector2(12, 10))
	_report_text.add_theme_stylebox_override("normal", viewer_box)
	_report_text.add_theme_stylebox_override("read_only", viewer_box)
	_report_text.add_theme_stylebox_override("focus", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_LG, Vector2(12, 10)))
	_report_text.add_theme_font_override("font", WorkspaceTheme.mono_font())
	_report_text.add_theme_font_size_override("font_size", 12)
	_report_text.add_theme_color_override("font_readonly_color", WorkspaceTheme.TEXT)
	_report_text.add_theme_color_override("font_color", WorkspaceTheme.TEXT)
	root.add_child(_report_text)

	# Quiet privacy note
	var privacy_note := Label.new()
	privacy_note.text = "诊断信息已脱敏，可直接复制或导出附带至问题工单。"
	privacy_note.theme_type_variation = &"TimelineMutedLabel"
	root.add_child(privacy_note)


func _create_level_option() -> OptionButton:
	var opt := OptionButton.new()
	opt.add_item("DEBUG", Log.Level.DEBUG)
	opt.add_item("INFO", Log.Level.INFO)
	opt.add_item("WARN", Log.Level.WARN)
	opt.add_item("ERROR", Log.Level.ERROR)
	opt.add_item("OFF", Log.Level.OFF)
	return opt


func open_and_refresh() -> void:
	_sync_level_options()
	refresh_report()
	popup_centered_clamped(Vector2i(820, 620))


func _sync_level_options() -> void:
	var c_idx := _console_level_option.get_item_index(Log.console_level())
	if c_idx >= 0:
		_console_level_option.select(c_idx)
	var f_idx := _file_level_option.get_item_index(Log.file_level())
	if f_idx >= 0:
		_file_level_option.select(f_idx)


func _set_status(text: String, color: Color = WorkspaceTheme.MUTED) -> void:
	_status_label.text = text
	_status_label.tooltip_text = text
	_status_label.add_theme_color_override("font_color", color)


func _update_buffer_meta() -> void:
	if not is_instance_valid(_buffer_label): return
	var count := Log.recent_entries(Log.MAX_RING_ENTRIES).size()
	_buffer_label.text = "缓冲区: %d / %d 行" % [count, Log.MAX_RING_ENTRIES]


func refresh_report() -> void:
	_report_text.text = Exporter.build_report(plugin_ref)
	_set_status("日志文件位置：%s" % Log.log_file_path(), WorkspaceTheme.MUTED)
	_update_buffer_meta()


func _on_console_level_selected(index: int) -> void:
	Log.set_console_level(_console_level_option.get_item_id(index))
	refresh_report()


func _on_file_level_selected(index: int) -> void:
	Log.set_file_level(_file_level_option.get_item_id(index))
	refresh_report()


func _on_copy_pressed() -> void:
	DisplayServer.clipboard_set(_report_text.text)
	_set_status("已将完整诊断报告复制到剪贴板（%d 字符）。" % _report_text.text.length(), WorkspaceTheme.SUCCESS)


func _on_export_pressed() -> void:
	var res := Exporter.export_report_to_file(plugin_ref)
	if bool(res.get("ok", false)):
		_report_text.text = String(res.get("report", _report_text.text))
		_set_status("已导出诊断报告：%s" % String(res.get("path", "")), WorkspaceTheme.SUCCESS)
		_update_buffer_meta()
	else:
		_set_status("导出失败：%s" % String(res.get("error", "未知错误")), WorkspaceTheme.DANGER)


func _on_open_dir_pressed() -> void:
	var abs_dir := ProjectSettings.globalize_path(Log.LOG_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	OS.shell_open(abs_dir)


func _on_clear_pressed() -> void:
	Log.clear_memory()
	refresh_report()
	_set_status("已清空当前会话的内存日志与轨迹缓冲（磁盘日志文件未删除）。", WorkspaceTheme.TEXT_SECONDARY)
