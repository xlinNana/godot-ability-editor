@tool
class_name PXLegacyMigrator
extends RefCounted
## Migrates user projects from legacy `addons/projectx_fsm` and
## `addons/projectx_blueprint` paths to `addons/ability_editor`.

const LEGACY_FSM_DIR := "res://addons/projectx_fsm"
const LEGACY_BP_DIR := "res://addons/projectx_blueprint"
const LEGACY_FSM_PREFIX := "res://addons/projectx_fsm/"
const LEGACY_BP_PREFIX := "res://addons/projectx_blueprint/"
const LEGACY_BP_PLUGIN_SCRIPT := "res://addons/projectx_blueprint/editor/plugin.gd"

const NEW_ROOT_PREFIX := "res://addons/ability_editor/"
const NEW_BP_PREFIX := "res://addons/ability_editor/blueprint/"
const NEW_PLUGIN_SCRIPT := "res://addons/ability_editor/editor/plugin.gd"
const NEW_PLUGIN_CFG := "res://addons/ability_editor/plugin.cfg"

const LEGACY_FSM_PLUGIN_CFG := "res://addons/projectx_fsm/plugin.cfg"
const LEGACY_BP_PLUGIN_CFG := "res://addons/projectx_blueprint/plugin.cfg"
const LEGACY_FPS_SETTING := "projectx_fsm/timing/default_frames_per_second"
const NEW_FPS_SETTING := "ability_editor/timing/default_frames_per_second"

const SCAN_EXTENSIONS := ["gd", "tscn", "tres", "cfg", "json"]


static func detect_legacy_addon_dirs() -> PackedStringArray:
	var found := PackedStringArray()
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(LEGACY_FSM_DIR)):
		found.append(LEGACY_FSM_DIR)
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(LEGACY_BP_DIR)):
		found.append(LEGACY_BP_DIR)
	return found


static func map_legacy_path(path: String) -> String:
	if path == LEGACY_BP_PLUGIN_SCRIPT:
		return NEW_PLUGIN_SCRIPT
	if path.begins_with(LEGACY_BP_PREFIX):
		return NEW_BP_PREFIX + path.substr(LEGACY_BP_PREFIX.length())
	if path.begins_with(LEGACY_FSM_PREFIX):
		return NEW_ROOT_PREFIX + path.substr(LEGACY_FSM_PREFIX.length())
	if path == LEGACY_FSM_DIR:
		return "res://addons/ability_editor"
	if path == LEGACY_BP_DIR:
		return "res://addons/ability_editor/blueprint"
	return path


static func rewrite_text_content(text: String, is_project_godot: bool = false) -> Dictionary:
	var updated := text
	var replacements := 0
	var samples := PackedStringArray()

	if is_project_godot:
		var pg_result := _rewrite_project_godot(updated)
		updated = pg_result.text
		replacements += int(pg_result.replacements)
		for sample in pg_result.samples:
			if samples.size() < 6:
				samples.append(sample)

	var pairs := [
		[LEGACY_BP_PLUGIN_SCRIPT, NEW_PLUGIN_SCRIPT],
		[LEGACY_BP_PREFIX, NEW_BP_PREFIX],
		[LEGACY_FSM_PREFIX, NEW_ROOT_PREFIX],
	]
	for pair in pairs:
		var old_str: String = pair[0]
		var new_str: String = pair[1]
		var count := updated.count(old_str)
		if count > 0:
			if samples.size() < 6:
				_collect_line_samples(updated, old_str, samples, 6)
			updated = updated.replace(old_str, new_str)
			replacements += count

	return {
		"text": updated,
		"changed": updated != text,
		"replacements": replacements,
		"samples": samples,
	}


static func _rewrite_project_godot(text: String) -> Dictionary:
	var lines := text.split("\n", true)
	var replacements := 0
	var samples := PackedStringArray()
	var in_editor_plugins := false
	var has_new_fps := text.contains(NEW_FPS_SETTING + "=")

	for i in range(lines.size()):
		var raw_line := lines[i]
		var trimmed := raw_line.strip_edges()
		if trimmed.begins_with("[") and trimmed.ends_with("]"):
			in_editor_plugins = (trimmed == "[editor_plugins]")
			continue
		if in_editor_plugins and trimmed.begins_with("enabled=PackedStringArray("):
			if raw_line.contains(LEGACY_FSM_PLUGIN_CFG) or raw_line.contains(LEGACY_BP_PLUGIN_CFG):
				var new_line := _rewrite_enabled_plugins_line(raw_line)
				if new_line != raw_line:
					if samples.size() < 6:
						samples.append("L%d: %s" % [i + 1, trimmed])
					lines[i] = new_line
					replacements += 1
		elif not has_new_fps and trimmed.begins_with(LEGACY_FPS_SETTING + "="):
			if samples.size() < 6:
				samples.append("L%d: %s" % [i + 1, trimmed])
			lines[i] = raw_line.replace(LEGACY_FPS_SETTING, NEW_FPS_SETTING)
			replacements += 1

	return {
		"text": "\n".join(lines),
		"replacements": replacements,
		"samples": samples,
	}


static func _rewrite_enabled_plugins_line(line: String) -> String:
	var start := line.find("PackedStringArray(")
	var end := line.rfind(")")
	if start < 0 or end <= start:
		return line
	var inner_start := start + "PackedStringArray(".length()
	var inner := line.substr(inner_start, end - inner_start)
	var entries: Array[String] = []
	var has_ability_editor := false
	for token in inner.split(","):
		var cleaned := token.strip_edges()
		if cleaned.is_empty():
			continue
		var unquoted := cleaned
		if unquoted.begins_with("\"") and unquoted.ends_with("\"") and unquoted.length() >= 2:
			unquoted = unquoted.substr(1, unquoted.length() - 2)
		if unquoted == LEGACY_FSM_PLUGIN_CFG or unquoted == LEGACY_BP_PLUGIN_CFG:
			continue
		if unquoted == NEW_PLUGIN_CFG:
			has_ability_editor = true
		entries.append("\"%s\"" % unquoted)
	if not has_ability_editor:
		entries.insert(0, "\"%s\"" % NEW_PLUGIN_CFG)
	entries.sort()
	return line.substr(0, inner_start) + ", ".join(entries) + line.substr(end)


static func _collect_line_samples(text: String, needle: String, out: PackedStringArray, max_count: int) -> void:
	var lines := text.split("\n", true)
	for i in range(lines.size()):
		if out.size() >= max_count:
			return
		if lines[i].contains(needle):
			var snippet := lines[i].strip_edges()
			if snippet.length() > 140:
				snippet = snippet.substr(0, 140) + "..."
			out.append("L%d: %s" % [i + 1, snippet])


static func scan_project(root_dir: String = "res://", include_addons: bool = false) -> Dictionary:
	var files: Array[Dictionary] = []
	var total_replacements := 0
	var candidates := PackedStringArray()
	_collect_candidate_files(root_dir, include_addons, candidates)
	candidates.sort()

	for path in candidates:
		var text := FileAccess.get_file_as_string(path)
		if text.is_empty() and FileAccess.get_open_error() != OK:
			continue
		var is_pg := path.ends_with("/project.godot") or path == "res://project.godot"
		var result := rewrite_text_content(text, is_pg)
		if bool(result.changed):
			files.append({
				"path": path,
				"hits": int(result.replacements),
				"samples": result.samples,
			})
			total_replacements += int(result.replacements)

	return {
		"legacy_dirs": detect_legacy_addon_dirs(),
		"files": files,
		"total_files": files.size(),
		"total_replacements": total_replacements,
	}


static func apply_migration(root_dir: String = "res://", include_addons: bool = false) -> Dictionary:
	var updated_files := PackedStringArray()
	var errors := PackedStringArray()
	var total_replacements := 0
	var candidates := PackedStringArray()
	_collect_candidate_files(root_dir, include_addons, candidates)
	candidates.sort()

	for path in candidates:
		var text := FileAccess.get_file_as_string(path)
		if text.is_empty() and FileAccess.get_open_error() != OK:
			errors.append("读取失败：%s" % path)
			continue
		var is_pg := path.ends_with("/project.godot") or path == "res://project.godot"
		var result := rewrite_text_content(text, is_pg)
		if not bool(result.changed):
			continue
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			errors.append("写入失败：%s（错误码 %d）" % [path, FileAccess.get_open_error()])
			continue
		file.store_string(String(result.text))
		file.close()
		updated_files.append(path)
		total_replacements += int(result.replacements)

	return {
		"updated_files": updated_files,
		"total_replacements": total_replacements,
		"errors": errors,
	}


static func _collect_candidate_files(dir_path: String, include_addons: bool, out: PackedStringArray) -> void:
	var normalized := dir_path.rstrip("/")
	var dir := DirAccess.open(normalized if not normalized.is_empty() else "res://")
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry == "." or entry == ".." or entry == ".godot" or entry == ".git":
			entry = dir.get_next()
			continue
		var full := ("res://" + entry) if normalized == "res:" or normalized == "res://" else (normalized + "/" + entry)
		if dir.current_is_dir():
			if entry == "addons" and (normalized == "res:" or normalized == "res://") and not include_addons:
				entry = dir.get_next()
				continue
			if full == "res://addons/ability_editor" or full == LEGACY_FSM_DIR or full == LEGACY_BP_DIR:
				entry = dir.get_next()
				continue
			_collect_candidate_files(full, include_addons, out)
		else:
			var ext := entry.get_extension().to_lower()
			if entry == "project.godot" or ext in SCAN_EXTENSIONS:
				out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()
