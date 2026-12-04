@tool
extends ConfirmationDialog
## Editor dialog for scanning and migrating legacy `projectx_fsm` and
## `projectx_blueprint` references to `addons/ability_editor`.

const Migrator = preload("res://addons/ability_editor/core/legacy_migrator.gd")

signal migration_completed(result: Dictionary)

var _warning_label: Label
var _summary_label: Label
var _include_addons_check: CheckBox
var _preview_text: TextEdit
var _rescan_button: Button
var _last_scan: Dictionary = {}


func _init() -> void:
	title = "AbilityEditor — 迁移旧版工程路径"
	ok_button_text = "执行迁移"
	cancel_button_text = "关闭"
	min_size = Vector2i(760, 520)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 8)
	add_child(root)

	var intro := Label.new()
	intro.text = "将工程中残留的 res://addons/projectx_fsm/ 与 res://addons/projectx_blueprint/ 引用更新为 res://addons/ability_editor/。\n建议先提交或备份当前工程（Git commit），预览无误后再执行。"
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(intro)

	_warning_label = Label.new()
	_warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.32))
	_warning_label.visible = false
	root.add_child(_warning_label)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 10)
	root.add_child(toolbar)

	_include_addons_check = CheckBox.new()
	_include_addons_check.text = "同时扫描其他第三方 addons/ 目录"
	_include_addons_check.toggled.connect(func(_pressed: bool) -> void: rescan())
	toolbar.add_child(_include_addons_check)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(spacer)

	_rescan_button = Button.new()
	_rescan_button.text = "重新扫描"
	_rescan_button.pressed.connect(rescan)
	toolbar.add_child(_rescan_button)

	_summary_label = Label.new()
	_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_summary_label)

	_preview_text = TextEdit.new()
	_preview_text.editable = false
	_preview_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview_text.wrap_mode = TextEdit.LINE_WRAPPING_NONE
	root.add_child(_preview_text)

	confirmed.connect(_on_confirmed)


func open_and_scan() -> void:
	rescan()
	popup_centered_clamped(Vector2i(820, 560))


func rescan() -> void:
	_last_scan = Migrator.scan_project("res://", _include_addons_check.button_pressed)
	var legacy_dirs: PackedStringArray = _last_scan.get("legacy_dirs", PackedStringArray())
	if not legacy_dirs.is_empty():
		_warning_label.visible = true
		_warning_label.text = "⚠ 检测到旧插件目录仍存在：%s。\n请先在“项目设置 → 插件”停用旧插件并删除旧目录，再重新启用 AbilityEditor，避免重复 UID / class_name 冲突。" % ", ".join(legacy_dirs)
	else:
		_warning_label.visible = false

	var total_files := int(_last_scan.get("total_files", 0))
	var total_replacements := int(_last_scan.get("total_replacements", 0))
	var ok_btn := get_ok_button()
	if total_files == 0:
		_summary_label.text = "未发现需要迁移的旧路径引用，当前工程已完全适配 addons/ability_editor。"
		_preview_text.text = "（无待迁移文件）"
		if ok_btn != null:
			ok_btn.disabled = true
		return

	_summary_label.text = "发现 %d 个文件包含旧路径引用（共 %d 处替换）。以下为变更预览：" % [total_files, total_replacements]
	var lines := PackedStringArray()
	for entry in _last_scan.get("files", []):
		lines.append("• %s  (%d 处)" % [entry.path, int(entry.hits)])
		for sample in entry.samples:
			lines.append("    %s" % sample)
	_preview_text.text = "\n".join(lines)
	if ok_btn != null:
		ok_btn.disabled = false


func _on_confirmed() -> void:
	var result := Migrator.apply_migration("res://", _include_addons_check.button_pressed)
	var updated: PackedStringArray = result.get("updated_files", PackedStringArray())
	var errors: PackedStringArray = result.get("errors", PackedStringArray())
	var total_replacements := int(result.get("total_replacements", 0))

	if Engine.has_meta(&"projectx_logger"):
		var logger_cb: Variant = Engine.get_meta(&"projectx_logger")
		if logger_cb is Callable and logger_cb.is_valid():
			logger_cb.call(
				"WARN" if not errors.is_empty() else "INFO",
				"CORE",
				"LegacyMigrator",
				"MIGRATION_DONE" if errors.is_empty() else "MIGRATION_PARTIAL",
				"Legacy migration updated %d files (%d replacements, %d errors)" % [updated.size(), total_replacements, errors.size()],
				{"updated": updated.size(), "replacements": total_replacements, "errors": errors.size()}
			)

	if Engine.is_editor_hint() and EditorInterface.get_resource_filesystem() != null:
		EditorInterface.get_resource_filesystem().scan()

	migration_completed.emit(result)

	var done_dialog := AcceptDialog.new()
	done_dialog.title = "迁移完成" if errors.is_empty() else "迁移完成（存在部分错误）"
	var msg := "已更新 %d 个文件（共替换 %d 处旧路径）。\n文件系统已触发重新扫描；若当前打开了受影响的场景或资源，请重新加载。" % [updated.size(), total_replacements]
	if not errors.is_empty():
		msg += "\n\n失败项：\n" + "\n".join(errors)
	done_dialog.dialog_text = msg
	done_dialog.confirmed.connect(done_dialog.queue_free)
	done_dialog.canceled.connect(done_dialog.queue_free)
	var host: Node = get_parent() if is_instance_valid(get_parent()) else self
	host.add_child(done_dialog)
	done_dialog.popup_centered()
