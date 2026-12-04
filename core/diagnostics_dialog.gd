@tool
extends AcceptDialog
## Editor dialog for inspecting AbilityEditor logs, adjusting log levels,
## copying diagnostic summaries, or exporting a report file for cross-device debugging.

const Exporter = preload("res://addons/ability_editor/core/diagnostics_exporter.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")

var plugin_ref: Node
var _console_level_option: OptionButton
var _file_level_option: OptionButton
var _status_label: Label
var _report_text: TextEdit


func _init() -> void:
	title = "AbilityEditor — 日志与诊断报告"
	ok_button_text = "关闭"
	min_size = Vector2i(820, 580)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	add_child(root)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	root.add_child(bar)

	var cl_lbl := Label.new()
	cl_lbl.text = "控制台等级："
	bar.add_child(cl_lbl)

	_console_level_option = _create_level_option()
	_console_level_option.item_selected.connect(_on_console_level_selected)
	bar.add_child(_console_level_option)

	var fl_lbl := Label.new()
	fl_lbl.text = "文件日志等级："
	bar.add_child(fl_lbl)

	_file_level_option = _create_level_option()
	_file_level_option.item_selected.connect(_on_file_level_selected)
	bar.add_child(_file_level_option)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)

	var refresh_btn := Button.new()
	refresh_btn.text = "刷新"
	refresh_btn.pressed.connect(refresh_report)
	bar.add_child(refresh_btn)

	var copy_btn := Button.new()
	copy_btn.text = "复制到剪贴板"
	copy_btn.pressed.connect(_on_copy_pressed)
	bar.add_child(copy_btn)

	var export_btn := Button.new()
	export_btn.text = "导出报告文件"
	export_btn.pressed.connect(_on_export_pressed)
	bar.add_child(export_btn)

	var open_dir_btn := Button.new()
	open_dir_btn.text = "打开日志目录"
	open_dir_btn.pressed.connect(_on_open_dir_pressed)
	bar.add_child(open_dir_btn)

	var clear_btn := Button.new()
	clear_btn.text = "清空内存缓冲"
	clear_btn.pressed.connect(_on_clear_pressed)
	bar.add_child(clear_btn)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status_label)

	_report_text = TextEdit.new()
	_report_text.editable = false
	_report_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_report_text.wrap_mode = TextEdit.LINE_WRAPPING_NONE
	root.add_child(_report_text)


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
	popup_centered_clamped(Vector2i(880, 620))


func _sync_level_options() -> void:
	var c_idx := _console_level_option.get_item_index(Log.console_level())
	if c_idx >= 0:
		_console_level_option.select(c_idx)
	var f_idx := _file_level_option.get_item_index(Log.file_level())
	if f_idx >= 0:
		_file_level_option.select(f_idx)


func refresh_report() -> void:
	_report_text.text = Exporter.build_report(plugin_ref)
	_status_label.text = "日志文件位置：%s（可直接复制或导出发给开发者定位跨设备问题）" % Log.log_file_path()


func _on_console_level_selected(index: int) -> void:
	Log.set_console_level(_console_level_option.get_item_id(index))
	refresh_report()


func _on_file_level_selected(index: int) -> void:
	Log.set_file_level(_file_level_option.get_item_id(index))
	refresh_report()


func _on_copy_pressed() -> void:
	DisplayServer.clipboard_set(_report_text.text)
	_status_label.text = "已将完整诊断报告复制到剪贴板（%d 字符）。" % _report_text.text.length()


func _on_export_pressed() -> void:
	var res := Exporter.export_report_to_file(plugin_ref)
	if bool(res.get("ok", false)):
		_report_text.text = String(res.get("report", _report_text.text))
		_status_label.text = "已导出诊断报告：%s" % String(res.get("path", ""))
	else:
		_status_label.text = "导出失败：%s" % String(res.get("error", "未知错误"))


func _on_open_dir_pressed() -> void:
	var abs_dir := ProjectSettings.globalize_path(Log.LOG_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	OS.shell_open(abs_dir)


func _on_clear_pressed() -> void:
	Log.clear_memory()
	refresh_report()
	_status_label.text = "已清空当前会话的内存日志与轨迹缓冲（磁盘日志文件未删除）。"
