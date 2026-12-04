@tool
class_name PXLog
extends RefCounted
## Lightweight structured logger for AbilityEditor and companion ProjectX plugins.
## Supports severity filtering, high-frequency throttling, rotating file logs
## under `user://projectx_logs/`, in-memory ring buffers for diagnostics export,
## and zero-dependency cross-plugin bridging via `Engine.set_meta(&"projectx_logger")`.

enum Level {
	DEBUG = 0,
	INFO = 1,
	WARN = 2,
	ERROR = 3,
	OFF = 4,
}

const SETTING_CONSOLE_LEVEL := "ability_editor/logging/console_level"
const SETTING_FILE_LEVEL := "ability_editor/logging/file_level"
const SETTING_FILE_ENABLED := "ability_editor/logging/file_enabled"

const LOG_DIR := "user://projectx_logs"
const LOG_FILE_NAME := "ability_editor.log"
const MAX_FILE_BYTES := 2 * 1024 * 1024
const MAX_ROTATED_FILES := 5
const MAX_RING_ENTRIES := 300
const MAX_TRACE_ENTRIES := 80
const META_LOGGER := &"projectx_logger"
const META_TRACE := &"projectx_trace"

static var _ring: PackedStringArray = PackedStringArray()
static var _traces: PackedStringArray = PackedStringArray()
static var _throttle: Dictionary = {}
static var _file: FileAccess = null
static var _file_dir_ready: bool = false
static var _session_header_written: bool = false


static func ensure_project_settings() -> void:
	_register_level_setting(SETTING_CONSOLE_LEVEL, Level.WARN)
	_register_level_setting(SETTING_FILE_LEVEL, Level.INFO)
	if not ProjectSettings.has_setting(SETTING_FILE_ENABLED):
		ProjectSettings.set_setting(SETTING_FILE_ENABLED, true)
	ProjectSettings.set_initial_value(SETTING_FILE_ENABLED, true)
	ProjectSettings.add_property_info({
		"name": SETTING_FILE_ENABLED,
		"type": TYPE_BOOL,
	})


static func _register_level_setting(key: String, default_level: int) -> void:
	if not ProjectSettings.has_setting(key):
		ProjectSettings.set_setting(key, default_level)
	ProjectSettings.set_initial_value(key, default_level)
	ProjectSettings.add_property_info({
		"name": key,
		"type": TYPE_INT,
		"hint": PROPERTY_HINT_ENUM,
		"hint_string": "DEBUG:0,INFO:1,WARN:2,ERROR:3,OFF:4",
	})


static func install_bridge() -> void:
	ensure_project_settings()
	Engine.set_meta(META_LOGGER, Callable(PXLog, "log_from_bridge"))
	Engine.set_meta(META_TRACE, Callable(PXLog, "trace"))


static func uninstall_bridge() -> void:
	flush()
	close_file()
	if Engine.has_meta(META_LOGGER):
		Engine.remove_meta(META_LOGGER)
	if Engine.has_meta(META_TRACE):
		Engine.remove_meta(META_TRACE)


static func console_level() -> int:
	if ProjectSettings.has_setting(SETTING_CONSOLE_LEVEL):
		return clampi(int(ProjectSettings.get_setting(SETTING_CONSOLE_LEVEL)), Level.DEBUG, Level.OFF)
	return Level.WARN


static func file_level() -> int:
	if ProjectSettings.has_setting(SETTING_FILE_LEVEL):
		return clampi(int(ProjectSettings.get_setting(SETTING_FILE_LEVEL)), Level.DEBUG, Level.OFF)
	return Level.INFO


static func is_file_enabled() -> bool:
	if ProjectSettings.has_setting(SETTING_FILE_ENABLED):
		return bool(ProjectSettings.get_setting(SETTING_FILE_ENABLED))
	return true


static func set_console_level(level: int) -> void:
	ProjectSettings.set_setting(SETTING_CONSOLE_LEVEL, clampi(level, Level.DEBUG, Level.OFF))


static func set_file_level(level: int) -> void:
	ProjectSettings.set_setting(SETTING_FILE_LEVEL, clampi(level, Level.DEBUG, Level.OFF))


static func debug(module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> void:
	log_entry(Level.DEBUG, module, subsystem, code, message, context)


static func info(module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> void:
	log_entry(Level.INFO, module, subsystem, code, message, context)


static func warn(module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> void:
	log_entry(Level.WARN, module, subsystem, code, message, context)


static func error(module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> void:
	log_entry(Level.ERROR, module, subsystem, code, message, context)


static func log_from_bridge(level_value: Variant, module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> void:
	log_entry(_parse_level(level_value), module, subsystem, code, message, context)


static func log_throttled(level: int, module: String, subsystem: String, code: String, message: String, context: Dictionary = {}, interval_msec: int = 1000) -> void:
	var key := "%s|%s|%s|%s" % [level, module, subsystem, code]
	var now := Time.get_ticks_msec()
	var state: Dictionary = _throttle.get(key, {})
	if not state.is_empty() and now - int(state.get("last_msec", 0)) < interval_msec:
		state["suppressed"] = int(state.get("suppressed", 0)) + 1
		_throttle[key] = state
		return
	var suppressed := int(state.get("suppressed", 0))
	_throttle[key] = {"last_msec": now, "suppressed": 0}
	var merged := context
	if suppressed > 0:
		merged = context.duplicate()
		merged["suppressed_repeats"] = suppressed
	log_entry(level, module, subsystem, code, message, merged)


static func trace(module: String, event_name: String, details: Dictionary = {}) -> void:
	var line := "[%s][%s] %s" % [_timestamp(), module, event_name]
	if not details.is_empty():
		line += " " + _format_context(details)
	_traces.append(line)
	if _traces.size() > MAX_TRACE_ENTRIES:
		_traces = _traces.slice(_traces.size() - MAX_TRACE_ENTRIES)


static func log_entry(level: int, module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> void:
	var min_console := console_level()
	var min_file := file_level() if is_file_enabled() else Level.OFF
	if level < min_console and level < min_file and level < Level.INFO:
		return

	var line := format_line(level, module, subsystem, code, message, context)

	# Always retain INFO+ (or enabled DEBUG) in memory ring for diagnostics export.
	if level >= Level.INFO or level >= min_console or level >= min_file:
		_ring.append(line)
		if _ring.size() > MAX_RING_ENTRIES:
			_ring = _ring.slice(_ring.size() - MAX_RING_ENTRIES)

	if level >= min_file:
		_write_file_line(line, level >= Level.WARN)

	if level >= min_console:
		match level:
			Level.ERROR:
				push_error(line)
			Level.WARN:
				push_warning(line)
			_:
				print(line)


static func format_line(level: int, module: String, subsystem: String, code: String, message: String, context: Dictionary = {}) -> String:
	var lvl := level_tag(level)
	var clean_msg := message.replace("\r", " ").replace("\n", " | ").strip_edges()
	var parts := "[%s][PX][%s][%s][%s]" % [_timestamp(), module, subsystem, lvl]
	if not code.is_empty():
		parts += " code=%s" % code
	parts += " msg=\"%s\"" % clean_msg.replace("\"", "'")
	if not context.is_empty():
		parts += " " + _format_context(context)
	return parts


static func level_tag(level: int) -> String:
	match level:
		Level.DEBUG: return "DBG"
		Level.INFO: return "INF"
		Level.WARN: return "WRN"
		Level.ERROR: return "ERR"
		_: return "OFF"


static func _parse_level(value: Variant) -> int:
	if value is int:
		return clampi(value, Level.DEBUG, Level.OFF)
	var s := String(value).strip_edges().to_upper()
	match s:
		"DEBUG", "DBG": return Level.DEBUG
		"INFO", "INF": return Level.INFO
		"WARN", "WARNING", "WRN": return Level.WARN
		"ERROR", "ERR": return Level.ERROR
		"OFF": return Level.OFF
		_: return Level.INFO


static func sanitize_path(path: String) -> String:
	if path.is_empty():
		return ""
	if path.begins_with("res://") or path.begins_with("user://") or path.begins_with("uid://"):
		return path
	var normalized := path.replace("\\", "/")
	if normalized.contains(":/") or normalized.begins_with("/"):
		return "<external>/" + normalized.get_file()
	return path


static func recent_entries(limit: int = MAX_RING_ENTRIES) -> PackedStringArray:
	if limit <= 0 or _ring.is_empty():
		return PackedStringArray()
	if _ring.size() <= limit:
		return _ring.duplicate()
	return _ring.slice(_ring.size() - limit)


static func recent_traces(limit: int = MAX_TRACE_ENTRIES) -> PackedStringArray:
	if limit <= 0 or _traces.is_empty():
		return PackedStringArray()
	if _traces.size() <= limit:
		return _traces.duplicate()
	return _traces.slice(_traces.size() - limit)


static func clear_memory() -> void:
	_ring = PackedStringArray()
	_traces = PackedStringArray()
	_throttle.clear()


static func log_file_path() -> String:
	return LOG_DIR + "/" + LOG_FILE_NAME


static func flush() -> void:
	if _file != null:
		_file.flush()


static func close_file() -> void:
	if _file != null:
		_file.flush()
		_file.close()
		_file = null


static func read_file_tail(max_lines: int = 120) -> PackedStringArray:
	flush()
	var path := log_file_path()
	if not FileAccess.file_exists(path):
		return PackedStringArray()
	var content := FileAccess.get_file_as_string(path)
	if content.is_empty():
		return PackedStringArray()
	var all_lines := content.split("\n", false)
	if all_lines.size() <= max_lines:
		return all_lines
	return all_lines.slice(all_lines.size() - max_lines)


static func _write_file_line(line: String, force_flush: bool) -> void:
	if not _ensure_file_open():
		return
	if _file.get_length() >= MAX_FILE_BYTES:
		_rotate_files()
		if not _ensure_file_open():
			return
	_file.seek_end()
	_file.store_line(line)
	if force_flush:
		_file.flush()


static func _ensure_file_open() -> bool:
	if _file != null and _file.is_open():
		return true
	if not _file_dir_ready:
		var abs_dir := ProjectSettings.globalize_path(LOG_DIR)
		var err := DirAccess.make_dir_recursive_absolute(abs_dir)
		if err != OK and err != ERR_ALREADY_EXISTS:
			return false
		_file_dir_ready = true
	var path := log_file_path()
	if FileAccess.file_exists(path):
		_file = FileAccess.open(path, FileAccess.READ_WRITE)
	else:
		_file = FileAccess.open(path, FileAccess.WRITE)
	if _file == null:
		return false
	_file.seek_end()
	if not _session_header_written:
		_session_header_written = true
		var mode := "editor" if Engine.is_editor_hint() else "runtime"
		var ver := Engine.get_version_info()
		_file.store_line("=== AbilityEditor Log Session (%s | Godot %s | %s | %s) ===" % [
			_timestamp(),
			String(ver.get("string", "unknown")),
			OS.get_name(),
			mode,
		])
		_file.flush()
	return true


static func _rotate_files() -> void:
	close_file()
	var base_abs := ProjectSettings.globalize_path(log_file_path())
	for idx in range(MAX_ROTATED_FILES, 0, -1):
		var src := base_abs if idx == 1 else "%s.%d" % [base_abs, idx - 1]
		var dst := "%s.%d" % [base_abs, idx]
		if FileAccess.file_exists(dst):
			DirAccess.remove_absolute(dst)
		if FileAccess.file_exists(src):
			DirAccess.rename_absolute(src, dst)
	_session_header_written = false


static func _timestamp() -> String:
	var dt := Time.get_datetime_dict_from_system(false)
	var msec := Time.get_ticks_msec() % 1000
	return "%04d-%02d-%02d %02d:%02d:%02d.%03d" % [
		int(dt.year), int(dt.month), int(dt.day),
		int(dt.hour), int(dt.minute), int(dt.second),
		msec,
	]


static func _format_context(context: Dictionary) -> String:
	var keys := context.keys()
	keys.sort()
	var pairs := PackedStringArray()
	for k in keys:
		var val: Variant = context[k]
		var rendered: String
		if val is String or val is StringName:
			var s := String(val)
			if String(k).ends_with("path") or String(k).ends_with("scene") or String(k).ends_with("file"):
				s = sanitize_path(s)
			rendered = "\"%s\"" % s.replace("\r", " ").replace("\n", " | ").replace("\"", "'")
		elif val is Resource:
			var res := val as Resource
			rendered = "\"%s\"" % (sanitize_path(res.resource_path) if not res.resource_path.is_empty() else res.get_class())
		else:
			rendered = str(val)
		pairs.append("%s=%s" % [String(k), rendered])
	return " ".join(pairs)
