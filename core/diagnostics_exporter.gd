@tool
class_name PXDiagnosticsExporter
extends RefCounted
## Collects a sanitized cross-device diagnostic report containing environment
## info, installed AbilityEditor / ProjectX plugins, active editor context,
## recent operational traces, and log history.

const Migrator = preload("res://addons/ability_editor/core/legacy_migrator.gd")
const Log = preload("res://addons/ability_editor/core/px_log.gd")


static func build_report(plugin_ref: Node = null) -> String:
	var sections := PackedStringArray()
	var dt := Time.get_datetime_dict_from_system(false)
	var ver := Engine.get_version_info()
	var rendering_method := String(ProjectSettings.get_setting("rendering/renderer/rendering_method", "unknown"))
	var project_name := String(ProjectSettings.get_setting("application/config/name", "Unnamed"))

	sections.append("# AbilityEditor Diagnostic Report")
	sections.append("Generated: %04d-%02d-%02d %02d:%02d:%02d (local)" % [
		int(dt.year), int(dt.month), int(dt.day),
		int(dt.hour), int(dt.minute), int(dt.second),
	])
	sections.append("")

	sections.append("## 1. Environment")
	sections.append("- Project: %s" % project_name)
	sections.append("- Godot: %s" % String(ver.get("string", "unknown")))
	sections.append("- Mode: %s | Debug Build: %s" % [
		"Editor" if Engine.is_editor_hint() else "Runtime",
		str(OS.is_debug_build()),
	])
	sections.append("- OS: %s (%s) | CPU Threads: %d" % [
		OS.get_name(),
		Engine.get_architecture_name(),
		OS.get_processor_count(),
	])
	sections.append("- Rendering: method=%s | adapter=%s" % [
		rendering_method,
		RenderingServer.get_video_adapter_name() if RenderingServer.get_rendering_device() != null else "n/a",
	])
	sections.append("- Logging Config: console=%s | file=%s | file_enabled=%s | log_path=%s" % [
		Log.level_tag(Log.console_level()),
		Log.level_tag(Log.file_level()),
		str(Log.is_file_enabled()),
		Log.log_file_path(),
	])
	sections.append("")

	sections.append("## 2. Plugins & Legacy Check")
	var plugins := _collect_plugins()
	if plugins.is_empty():
		sections.append("- (no AbilityEditor / ProjectX plugins found under res://addons)")
	else:
		for p in plugins:
			sections.append("- %s (v%s) | enabled=%s | path=%s" % [p.name, p.version, str(p.enabled), p.path])
	var legacy_dirs := Migrator.detect_legacy_addon_dirs()
	if legacy_dirs.is_empty():
		sections.append("- Legacy plugin directories: none")
	else:
		sections.append("- WARNING Legacy plugin directories still present: %s" % ", ".join(legacy_dirs))
	sections.append("")

	sections.append("## 3. Active Editor Context")
	_append_editor_context(sections, plugin_ref)
	sections.append("")

	sections.append("## 4. Recent Operation Traces (last 50)")
	var traces := Log.recent_traces(50)
	if traces.is_empty():
		sections.append("(no traces recorded in current session)")
	else:
		for t in traces:
			sections.append(t)
	sections.append("")

	sections.append("## 5. Recent In-Memory Logs (last 150)")
	var entries := Log.recent_entries(150)
	if entries.is_empty():
		sections.append("(no in-memory log entries)")
	else:
		for e in entries:
			sections.append(e)
	sections.append("")

	sections.append("## 6. Log File Tail (last 100 lines)")
	var tail := Log.read_file_tail(100)
	if tail.is_empty():
		sections.append("(log file empty or disabled)")
	else:
		for line in tail:
			sections.append(line)

	return "\n".join(sections) + "\n"


static func export_report_to_file(plugin_ref: Node = null) -> Dictionary:
	var report := build_report(plugin_ref)
	var abs_dir := ProjectSettings.globalize_path(Log.LOG_DIR)
	var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK and mk_err != ERR_ALREADY_EXISTS:
		return {"ok": false, "path": "", "os_path": "", "report": report, "error": "无法创建日志目录（错误码 %d）" % mk_err}
	var dt := Time.get_datetime_dict_from_system(false)
	var filename := "diagnostic_report_%04d%02d%02d_%02d%02d%02d.txt" % [
		int(dt.year), int(dt.month), int(dt.day),
		int(dt.hour), int(dt.minute), int(dt.second),
	]
	var user_path := Log.LOG_DIR + "/" + filename
	var file := FileAccess.open(user_path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "path": user_path, "os_path": "", "report": report, "error": "无法写入报告文件（错误码 %d）" % FileAccess.get_open_error()}
	file.store_string(report)
	file.close()
	Log.info("CORE", "Diagnostics", "REPORT_EXPORTED", "Exported diagnostic report", {"path": user_path})
	return {
		"ok": true,
		"path": user_path,
		"os_path": ProjectSettings.globalize_path(user_path),
		"report": report,
		"error": "",
	}


static func _collect_plugins() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var enabled_raw: Variant = ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray())
	var enabled_list := PackedStringArray()
	if enabled_raw is PackedStringArray:
		enabled_list = enabled_raw
	var dir := DirAccess.open("res://addons")
	if dir == null:
		return result
	dir.list_dir_begin()
	var folder := dir.get_next()
	while not folder.is_empty():
		if dir.current_is_dir() and not folder.begins_with("."):
			if folder == "ability_editor" or folder.begins_with("projectx_") or folder == "godot_ai":
				var cfg_path := "res://addons/%s/plugin.cfg" % folder
				if FileAccess.file_exists(cfg_path):
					var cfg := ConfigFile.new()
					var err := cfg.load(cfg_path)
					var pname := folder
					var pver := "unknown"
					if err == OK:
						pname = String(cfg.get_value("plugin", "name", folder))
						pver = String(cfg.get_value("plugin", "version", "unknown"))
					var is_enabled := enabled_list.has(cfg_path)
					if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
						var ei: Object = Engine.get_singleton(&"EditorInterface")
						if ei != null and ei.has_method(&"is_plugin_enabled"):
							is_enabled = bool(ei.call(&"is_plugin_enabled", folder))
					result.append({
						"folder": folder,
						"name": pname,
						"version": pver,
						"enabled": is_enabled,
						"path": cfg_path,
					})
		folder = dir.get_next()
	dir.list_dir_end()
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.folder) < String(b.folder))
	return result


static func _append_editor_context(out: PackedStringArray, plugin_ref: Node) -> void:
	if not Engine.is_editor_hint():
		out.append("- Running outside Godot Editor.")
		return
	if Engine.has_singleton(&"EditorInterface"):
		var ei: Object = Engine.get_singleton(&"EditorInterface")
		var root: Node = ei.call(&"get_edited_scene_root") as Node if ei != null else null
		out.append("- Edited Scene: %s" % (Log.sanitize_path(root.scene_file_path) if root != null and not root.scene_file_path.is_empty() else "(none / unsaved)"))
		var inspector: Object = ei.call(&"get_inspector") if ei != null else null
		var inspected: Object = inspector.call(&"get_edited_object") if inspector != null else null
		if inspected != null:
			var desc := inspected.get_class()
			if inspected is Resource and not (inspected as Resource).resource_path.is_empty():
				desc += " (%s)" % Log.sanitize_path((inspected as Resource).resource_path)
			elif inspected is Node:
				desc += " (%s)" % String((inspected as Node).name)
			out.append("- Inspector Target: %s" % desc)
	if plugin_ref != null and is_instance_valid(plugin_ref):
		var ws: Variant = plugin_ref.get("workspace")
		if ws is Node and is_instance_valid(ws):
			if ws.has_method("active_editor"):
				var active: Variant = ws.call("active_editor")
				if active != null and is_instance_valid(active):
					var def: Variant = active.get("definition")
					var def_path := Log.sanitize_path((def as Resource).resource_path) if def is Resource else ""
					out.append("- Active Workspace Tab: %s (definition=%s)" % [active.get_class(), def_path if not def_path.is_empty() else "(embedded/none)"])
					if active.has_method("animation_profile"):
						var profile: Variant = active.call("animation_profile")
						if profile is Resource:
							var p_res := profile as Resource
							var vp: Variant = p_res.get("visual_profile")
							var vs_path := ""
							if vp is Resource:
								var vs: Variant = (vp as Resource).get("visual_scene")
								if vs is Resource:
									vs_path = Log.sanitize_path((vs as Resource).resource_path)
							out.append("- Active EntityProfile: %s | visual_profile=%s | visual_scene=%s" % [
								Log.sanitize_path(p_res.resource_path) if not p_res.resource_path.is_empty() else "(embedded)",
								"set" if vp != null else "null",
								vs_path if not vs_path.is_empty() else "null",
							])
	out.append("- ProjectX Tags Bridge Enabled: %s" % str(bool(Engine.get_meta(&"projectx_tags_enabled", false))))
