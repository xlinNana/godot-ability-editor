@tool
extends Window
## Native editor window wrapper around the dockable AnimationBlendEditorPanel.
## Use AnimationBlendEditor.create_panel() for cross-window docking inside
## DocumentWorkspace; instantiating this Window directly works standalone too.

const Rule = preload("res://addons/ability_editor/resources/animation_blend_rule.gd")
const Config = preload("res://addons/ability_editor/resources/animation_blend_config.gd")
const Resolver = preload("res://addons/ability_editor/resources/animation_blend_resolver.gd")

signal config_saved(config_path: String, config: Config)
signal config_modified(config_path: String, is_global: bool, config: Config)
signal dirty_changed(dirty: bool)
const Clip = preload("res://addons/ability_editor/resources/action_clip.gd")
const Profile = preload("res://addons/ability_editor/resources/entity_profile.gd")
const VisualProfile = preload("res://addons/ability_editor/resources/visual_profile.gd")
const Definition = preload("res://addons/ability_editor/resources/fsm_definition.gd")
const BlendSpace = preload("res://addons/ability_editor/resources/blend_space_2d.gd")
const State = preload("res://addons/ability_editor/resources/state.gd")
const Catalog = preload("res://addons/ability_editor/editor/animation_catalog.gd")
const Preview = preload("res://addons/ability_editor/editor/animation_preview.gd")
const Canvas = preload("res://addons/ability_editor/editor/blend_space_canvas.gd")
const PrefabBinding = preload("res://addons/ability_editor/editor/prefab_binding.gd")
const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")
const IconLibrary = preload("res://addons/ability_editor/editor/icon_library.gd")

const VIEW_LIST := &"list"
const VIEW_MATRIX := &"matrix"
const DURATION_PRESETS := [0.05, 0.10, 0.15, 0.25]

const _FOLDER_SVG := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M2 4.5A1.5 1.5 0 0 1 3.5 3H6l1.5 1.5h5A1.5 1.5 0 0 1 14 6v6a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 12V4.5z" fill="none" stroke="#ffffff" stroke-width="1.5" stroke-linejoin="round"/></svg>'
const _TRASH_SVG := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16"><path d="M3 4.5h10M6 4.5V3h4v1.5M5 4.5l.6 8.5h4.8L11 4.5" fill="none" stroke="#ffffff" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>'

var panel: AnimationBlendEditorPanel


static func create_panel() -> AnimationBlendEditorPanel:
	return AnimationBlendEditorPanel.new()


class _CurvePreviewPad extends Control:
	## Compact read-only visual graph for custom Curve resources (0..1 -> 0..1).
	var curve: Curve:
		set(value):
			if curve == value:
				return
			if is_instance_valid(curve) and curve.changed.is_connected(queue_redraw):
				curve.changed.disconnect(queue_redraw)
			curve = value
			if is_instance_valid(curve) and not curve.changed.is_connected(queue_redraw):
				curve.changed.connect(queue_redraw)
			queue_redraw()

	func _init() -> void:
		custom_minimum_size = Vector2(128, 64)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER

	func _exit_tree() -> void:
		if is_instance_valid(curve) and curve.changed.is_connected(queue_redraw):
			curve.changed.disconnect(queue_redraw)

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		draw_rect(rect, WorkspaceTheme.INPUT_BG, true)
		draw_rect(rect, WorkspaceTheme.BORDER_SUBTLE, false, 1.0)
		var pad := 6.0
		var inner := rect.grow(-pad)
		if inner.size.x <= 2.0 or inner.size.y <= 2.0:
			return
		var mid_y := inner.position.y + inner.size.y * 0.5
		var mid_x := inner.position.x + inner.size.x * 0.5
		draw_line(Vector2(inner.position.x, mid_y), Vector2(inner.end.x, mid_y), WorkspaceTheme.GRID, 1.0)
		draw_line(Vector2(mid_x, inner.position.y), Vector2(mid_x, inner.end.y), WorkspaceTheme.GRID, 1.0)
		var pts := PackedVector2Array()
		var steps := 28
		for i in range(steps + 1):
			var t := float(i) / float(steps)
			var y_val := Rule.evaluate_curve(t, Rule.BlendCurve.CUSTOM, curve)
			var px := inner.position.x + t * inner.size.x
			var py := inner.end.y - clampf(y_val, 0.0, 1.0) * inner.size.y
			pts.append(Vector2(px, py))
		if pts.size() >= 2:
			draw_polyline(pts, WorkspaceTheme.ACCENT_GLOW, 2.0, true)


class _CurveThumbButton extends Button:
	## Tiny 28x24 custom-drawn curve thumbnail button for the bottom segmented curve bar.
	var curve_mode: int = Rule.BlendCurve.LINEAR
	var custom_curve: Curve = null
	var is_active: bool = false:
		set(value):
			if is_active == value:
				return
			is_active = value
			_apply_visual()
			queue_redraw()

	func _init(mode: int = Rule.BlendCurve.LINEAR, tip: String = "") -> void:
		curve_mode = mode
		tooltip_text = tip
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(28, 24)
		_apply_visual()

	func _apply_visual() -> void:
		if is_active:
			add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, 3, Vector2.ZERO))
			add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT_GLOW, 3, Vector2.ZERO))
			add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL, WorkspaceTheme.ACCENT_GLOW, 3, Vector2.ZERO))
		else:
			add_theme_stylebox_override("normal", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, 3, Vector2.ZERO, 0))
			add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2.ZERO))
			add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, 3, Vector2.ZERO))
		add_theme_stylebox_override("disabled", WorkspaceTheme.surface(Color.TRANSPARENT, Color.TRANSPARENT, 3, Vector2.ZERO, 0))

	func _draw() -> void:
		var inner := Rect2(Vector2(6.0, 5.0), Vector2(size.x - 12.0, size.y - 10.0))
		if inner.size.x <= 2.0 or inner.size.y <= 2.0:
			return
		var col := WorkspaceTheme.ACCENT_GLOW if is_active else (WorkspaceTheme.DISABLED if disabled else WorkspaceTheme.TEXT_SECONDARY)
		var pts := PackedVector2Array()
		var steps := 14
		for i in range(steps + 1):
			var t := float(i) / float(steps)
			var y_val := 0.0
			if curve_mode == Rule.BlendCurve.CUSTOM and custom_curve == null:
				# Expressive S-with-inflection glyph when no custom curve sampled yet
				y_val = clampf(t + 0.22 * sin(t * TAU), 0.0, 1.0)
			else:
				y_val = Rule.evaluate_curve(t, curve_mode, custom_curve)
			pts.append(Vector2(inner.position.x + t * inner.size.x, inner.end.y - clampf(y_val, 0.0, 1.0) * inner.size.y))
		if pts.size() >= 2:
			draw_polyline(pts, col, 1.6, true)
		if curve_mode == Rule.BlendCurve.CUSTOM:
			# Subtle bezier control-point dots to distinguish Custom from built-ins
			draw_circle(Vector2(inner.position.x + inner.size.x * 0.28, inner.position.y + inner.size.y * 0.30), 1.6, col)
			draw_circle(Vector2(inner.position.x + inner.size.x * 0.72, inner.position.y + inner.size.y * 0.70), 1.6, col)


class _CustomCurveWidget extends VBoxContainer:
	## Compact widget inside the Custom Curve popup for previewing, presetting, and inspecting a Curve.
	signal curve_modified(curve: Curve)

	static func make_default_curve() -> Curve:
		var curve := Curve.new()
		curve.min_value = 0.0
		curve.max_value = 1.0
		curve.add_point(Vector2(0.0, 0.0), 0.0, 1.0)
		curve.add_point(Vector2(1.0, 1.0), 1.0, 0.0)
		curve.bake()
		return curve

	static func apply_preset(curve: Curve, preset: int) -> void:
		if curve == null:
			return
		curve.clear_points()
		curve.min_value = 0.0
		curve.max_value = 1.0
		match preset:
			0: # 线性
				curve.add_point(Vector2(0.0, 0.0), 0.0, 1.0)
				curve.add_point(Vector2(1.0, 1.0), 1.0, 0.0)
			1: # 平滑 S 型
				curve.add_point(Vector2(0.0, 0.0), 0.0, 0.0)
				curve.add_point(Vector2(1.0, 1.0), 0.0, 0.0)
			2: # 快速切入 (Fast Out)
				curve.add_point(Vector2(0.0, 0.0), 0.0, 2.8)
				curve.add_point(Vector2(0.35, 0.78))
				curve.add_point(Vector2(1.0, 1.0), 0.1, 0.0)
			3: # 延迟蓄力 (Slow In)
				curve.add_point(Vector2(0.0, 0.0), 0.0, 0.1)
				curve.add_point(Vector2(0.65, 0.22))
				curve.add_point(Vector2(1.0, 1.0), 2.8, 0.0)
			_:
				curve.add_point(Vector2(0.0, 0.0), 0.0, 1.0)
				curve.add_point(Vector2(1.0, 1.0), 1.0, 0.0)
		curve.bake()

	var _pad: _CurvePreviewPad
	var _preset: OptionButton
	var _edit_btn: Button
	var _curve: Curve
	var _editable: bool = true
	var _syncing: bool = false

	func _init() -> void:
		add_theme_constant_override("separation", 8)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL

		_pad = _CurvePreviewPad.new()
		_pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(_pad)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		add_child(row)

		_preset = OptionButton.new()
		_preset.name = "CurvePresetChoice"
		_preset.focus_mode = Control.FOCUS_NONE
		_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preset.add_item("预设: 线性", 0)
		_preset.add_item("预设: 平滑S", 1)
		_preset.add_item("预设: 快速切入", 2)
		_preset.add_item("预设: 延迟蓄力", 3)
		_preset.tooltip_text = "快速应用内置曲线形状到自定义 Curve"
		_preset.item_selected.connect(_on_preset_selected)
		row.add_child(_preset)

		_edit_btn = Button.new()
		_edit_btn.name = "EditCustomCurveButton"
		_edit_btn.text = "在检视器编辑"
		_edit_btn.focus_mode = Control.FOCUS_NONE
		_edit_btn.theme_type_variation = "ToolbarButton"
		_edit_btn.tooltip_text = "在 Godot 检视器中精细编辑自定义曲线控制点"
		_edit_btn.pressed.connect(_on_edit_pressed)
		row.add_child(_edit_btn)

	func _exit_tree() -> void:
		_disconnect_curve()

	func set_curve(value: Curve) -> void:
		if _curve == value:
			_pad.curve = value
			return
		_disconnect_curve()
		_curve = value
		if is_instance_valid(_curve) and not _curve.changed.is_connected(_on_curve_changed):
			_curve.changed.connect(_on_curve_changed)
		_pad.curve = _curve

	func set_editable(enabled: bool) -> void:
		_editable = enabled
		_preset.disabled = not enabled
		_edit_btn.disabled = not enabled

	func _disconnect_curve() -> void:
		if is_instance_valid(_curve) and _curve.changed.is_connected(_on_curve_changed):
			_curve.changed.disconnect(_on_curve_changed)

	func _on_preset_selected(index: int) -> void:
		if _syncing or not _editable:
			return
		if _curve == null:
			_curve = make_default_curve()
			if not _curve.changed.is_connected(_on_curve_changed):
				_curve.changed.connect(_on_curve_changed)
			_pad.curve = _curve
		var preset_id := _preset.get_item_id(index)
		apply_preset(_curve, preset_id)
		_pad.queue_redraw()
		curve_modified.emit(_curve)

	func _on_edit_pressed() -> void:
		if not _editable:
			return
		if _curve == null:
			_curve = make_default_curve()
			if not _curve.changed.is_connected(_on_curve_changed):
				_curve.changed.connect(_on_curve_changed)
			_pad.curve = _curve
			curve_modified.emit(_curve)
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			var ei: Object = Engine.get_singleton(&"EditorInterface")
			if ei != null and ei.has_method(&"edit_resource"):
				ei.call(&"edit_resource", _curve)

	func _on_curve_changed() -> void:
		_pad.queue_redraw()
		if not _syncing:
			curve_modified.emit(_curve)


class AnimationBlendEditorPanel extends VBoxContainer:
	## Independent dockable/standalone panel for editing centralized animation
	## blend tables (global default + per-character PXAnimationBlendConfig).

	signal config_saved(config_path: String, config: Config)
	signal config_modified(config_path: String, is_global: bool, config: Config)
	signal dirty_changed(dirty: bool)

	var external_shortcut_routing: bool = false
	static var _folder_icon_tex: Texture2D
	static var _trash_icon_tex: Texture2D

	static func _svg_icon(svg: String, size_px: int = 14) -> Texture2D:
		var img := Image.new()
		if img.load_svg_from_string(svg, float(size_px) * 2.0 / 16.0) != OK:
			return null
		var tex := ImageTexture.create_from_image(img)
		tex.set_size_override(Vector2i(size_px, size_px))
		return tex

	static func _get_folder_icon() -> Texture2D:
		if _folder_icon_tex == null:
			_folder_icon_tex = _svg_icon(_FOLDER_SVG, 14)
		return _folder_icon_tex

	static func _get_trash_icon() -> Texture2D:
		if _trash_icon_tex == null:
			_trash_icon_tex = _svg_icon(_TRASH_SVG, 14)
		return _trash_icon_tex

	var _targets: Array[Dictionary] = []
	var _selected_target_index: int = 0
	var _current_target: Dictionary = {}
	var _config: Config = null
	var _config_path: String = ""
	var _is_global_mode: bool = true
	var _dirty: bool = false
	var _view_mode: StringName = VIEW_LIST
	var _search_text: String = ""

	# Active character & animation key catalog
	var _character_animations: PackedStringArray = PackedStringArray()
	var _blend_spaces_by_key: Dictionary = {}
	var _all_keys: PackedStringArray = PackedStringArray()

	# Rule list & Matrix selection
	var _selected_rule_index: int = -1
	var _selected_pair_from: StringName = &""
	var _selected_pair_to: StringName = &""
	var _matrix_cells: Dictionary = {} # "from||to" -> Button

	# Preview state
	var _preview_targets: Array[Dictionary] = []
	var _preview_visual: VisualProfile = null
	var _preview_fsm: Definition = null
	var _preview_profile_wrapper: Profile = null
	var _preview_viewer: Control = null
	var _preview_available: bool = false
	var _preview_playing: bool = false
	var _preview_loop: bool = true
	var _preview_elapsed: float = 0.0
	var _preview_duration: float = 0.0
	var _preview_source_frame: float = 0.0
	var _preview_source_clip: Clip = null
	var _preview_target_clip: Clip = null
	var _preview_source_space: BlendSpace = null
	var _preview_target_space: BlendSpace = null
	var _preview_source_pos: Vector2 = Vector2.ZERO
	var _preview_target_pos: Vector2 = Vector2.ZERO
	var _preview_sample_from: StringName = &""
	var _preview_sample_to: StringName = &""
	var _preview_resolved: Dictionary = {}
	var _was_playing_before_suspend: bool = false

	# UI references
	var _ui_built: bool = false
	var _disposed: bool = false
	var _syncing_ui: bool = false
	var _last_handled_event_id: int = 0

	var _save_btn: Button
	var _target_option: OptionButton
	var _open_file_btn: Button
	var _list_mode_btn: Button
	var _matrix_mode_btn: Button
	var _default_summary_btn: Button
	var _default_popup: PopupPanel
	var _reload_btn: Button

	var _unbound_banner: PanelContainer
	var _unbound_label: Label
	var _create_bind_btn: Button
	var _bind_existing_btn: Button

	# Fallback popup controls (no permanent 2nd toolbar row!)
	var _default_bar: VBoxContainer
	var _default_override_check: CheckBox
	var _default_seconds_spin: SpinBox
	var _default_curve_option: OptionButton
	var _default_custom_curve: _CustomCurveWidget
	var _default_hint_label: Label

	var _main_split: HSplitContainer
	var _search_edit: LineEdit
	var _add_rule_menu_btn: MenuButton
	var _delete_rule_btn: Button
	var _rule_duplicate_panel: PanelContainer
	var _rule_duplicate_label: Label
	var _list_view_root: VBoxContainer
	var _matrix_view_root: VBoxContainer

	# Rule list & Matrix views (full height on left!)
	var _rule_tree: Tree
	var _matrix_scroll: ScrollContainer
	var _matrix_grid: GridContainer
	var _matrix_empty_label: Label

	# Unified Right Workbench controls (header pills + spacious 3D stage + 2-row bottom controls)
	var _rule_from_edit: LineEdit
	var _rule_from_menu: MenuButton
	var _rule_to_edit: LineEdit
	var _rule_to_menu: MenuButton
	var _rule_editor_keys: Array[StringName] = []
	var _preview_type_badge: PanelContainer
	var _preview_type_label: Label
	var _cell_create_btn: Button
	var _cell_delete_btn: Button

	var _preview_char_row: HBoxContainer
	var _preview_char_option: OptionButton
	var _preview_sample_row: HBoxContainer
	var _preview_sample_from_option: OptionButton
	var _preview_sample_to_option: OptionButton
	var _preview_sample_keys: Array[StringName] = []
	var _preview_viewport_host: PanelContainer
	var _preview_unavailable_label: Label
	var _preview_coord_row: HBoxContainer
	var _preview_source_canvas: Control
	var _preview_target_canvas: Control

	# Bottom Row 1: Single playback slider + inline 切入帧
	var _preview_play_btn: Button
	var _preview_loop_btn: Button
	var _preview_scrubber: HSlider
	var _preview_progress_label: Label
	var _preview_source_frame_spin: SpinBox

	# Bottom Row 2: Unified Duration + Presets + 5 Tiny Curve Thumbnail Strip + Custom Popup
	var _rule_seconds_spin: SpinBox
	var _duration_preset_btns: Array[Button] = []
	var _curve_thumb_btns: Dictionary = {} # BlendCurve int -> _CurveThumbButton
	var _rule_curve_option: OptionButton # hidden synced option preserved for API/smoke-test compatibility
	var _custom_curve_popup: PopupPanel
	var _rule_custom_curve: _CustomCurveWidget

	# Bottom Status Bar
	var _status_dot: Label
	var _status_label: Label
	var _path_label: Label

	# File dialogs (created lazily in Editor mode)
	var _open_config_dialog: FileDialog
	var _create_config_dialog: FileDialog
	var _bind_config_dialog: FileDialog

	var _saved_split_offset: int = 0
	var _has_reparent_state: bool = false

	func _init() -> void:
		name = "AnimationBlendEditorPanel"
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL

	func _ready() -> void:
		_ensure_ui()
		refresh_targets(true)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE:
			dispose()

	func _exit_tree() -> void:
		if _disposed or is_queued_for_deletion():
			dispose()

	func _ensure_ui() -> void:
		if _ui_built and is_instance_valid(_rule_tree):
			return
		_ui_built = true
		theme = WorkspaceTheme.workspace()
		add_theme_constant_override("separation", 0)

		var bg := PanelContainer.new()
		bg.name = "BlendEditorBackground"
		bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bg.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG))
		add_child(bg)

		var shell := VBoxContainer.new()
		shell.add_theme_constant_override("separation", 0)
		shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		bg.add_child(shell)

		_build_toolbar(shell)
		_build_unbound_banner(shell)
		_build_default_popup()

		_main_split = HSplitContainer.new()
		_main_split.name = "BlendEditorMainSplit"
		_main_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_main_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_main_split.add_theme_constant_override("separation", 1)
		shell.add_child(_main_split)

		_build_left_pane(_main_split)
		_build_preview_pane(_main_split)

		# Hidden synced OptionButton preserved for smoke-test/script compatibility
		_rule_curve_option = _make_curve_option("RuleBlendCurveOption")
		_rule_curve_option.visible = false
		_rule_curve_option.item_selected.connect(_on_rule_curve_selected)
		shell.add_child(_rule_curve_option)

		# Slim Bottom Status Strip
		var status_strip := PanelContainer.new()
		status_strip.name = "BlendEditorStatusStrip"
		var status_style := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, Vector2(12, 4))
		status_style.border_width_top = 1
		status_style.border_width_bottom = 0
		status_strip.add_theme_stylebox_override("panel", status_style)
		shell.add_child(status_strip)

		var status_row := HBoxContainer.new()
		status_row.add_theme_constant_override("separation", 6)
		status_strip.add_child(status_row)

		_status_dot = Label.new()
		_status_dot.text = "●"
		_status_dot.add_theme_font_size_override("font_size", 10)
		_status_dot.add_theme_color_override("font_color", WorkspaceTheme.SUCCESS)
		_status_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		status_row.add_child(_status_dot)

		_status_label = Label.new()
		_status_label.name = "BlendEditorStatus"
		_status_label.theme_type_variation = "TimelineMutedLabel"
		_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_status_label.text = "就绪"
		status_row.add_child(_status_label)

		_path_label = Label.new()
		_path_label.name = "BlendConfigPathLabel"
		_path_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_path_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_path_label.add_theme_color_override("font_color", WorkspaceTheme.DISABLED)
		_path_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		status_row.add_child(_path_label)

		_sync_view_mode_ui()

	# -------------------------------------------------------------------------
	# Single Clean Top Toolbar (No Permanent 2nd Row)
	# -------------------------------------------------------------------------

	func _build_toolbar(parent: Node) -> void:
		var strip := PanelContainer.new()
		strip.name = "BlendEditorToolbarStrip"
		strip.theme_type_variation = "ToolbarStrip"
		parent.add_child(strip)

		var bar := HBoxContainer.new()
		bar.name = "BlendEditorToolbar"
		bar.add_theme_constant_override("separation", 6)
		strip.add_child(bar)

		_save_btn = Button.new()
		_save_btn.name = "SaveBlendConfigButton"
		_save_btn.text = "保存"
		_save_btn.focus_mode = Control.FOCUS_NONE
		_save_btn.theme_type_variation = "TimelinePrimaryButton"
		_save_btn.tooltip_text = "保存当前动画融合配置表 (Ctrl+S)"
		_save_btn.pressed.connect(save_current)
		bar.add_child(_save_btn)

		var target_group := HBoxContainer.new()
		target_group.add_theme_constant_override("separation", 4)
		bar.add_child(target_group)

		_target_option = OptionButton.new()
		_target_option.name = "TargetSelector"
		_target_option.focus_mode = Control.FOCUS_NONE
		_target_option.clip_text = true
		_target_option.fit_to_longest_item = false
		_target_option.custom_minimum_size = Vector2(186, 26)
		_target_option.tooltip_text = "切换项目全局默认融合表、角色预制体融合表或独立 .tres 文件"
		_target_option.item_selected.connect(_on_target_selected)
		target_group.add_child(_target_option)

		_open_file_btn = Button.new()
		_open_file_btn.name = "OpenBlendConfigFileButton"
		_open_file_btn.icon = _get_folder_icon()
		_open_file_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_open_file_btn.custom_minimum_size = Vector2(28, 26)
		_open_file_btn.focus_mode = Control.FOCUS_NONE
		_open_file_btn.theme_type_variation = "ToolbarButton"
		_open_file_btn.tooltip_text = "打开独立 .tres 动画融合配置表..."
		_open_file_btn.pressed.connect(_prompt_open_config_file)
		target_group.add_child(_open_file_btn)

		bar.add_child(_make_vsep())

		var seg_panel := PanelContainer.new()
		seg_panel.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(2, 2)))
		bar.add_child(seg_panel)
		var seg_row := HBoxContainer.new()
		seg_row.add_theme_constant_override("separation", 2)
		seg_panel.add_child(seg_row)

		_list_mode_btn = Button.new()
		_list_mode_btn.name = "ViewModeListButton"
		_list_mode_btn.text = "规则列表"
		_list_mode_btn.toggle_mode = true
		_list_mode_btn.focus_mode = Control.FOCUS_NONE
		_list_mode_btn.custom_minimum_size = Vector2(68, 22)
		_list_mode_btn.pressed.connect(func() -> void: set_view_mode(VIEW_LIST))
		seg_row.add_child(_list_mode_btn)

		_matrix_mode_btn = Button.new()
		_matrix_mode_btn.name = "ViewModeMatrixButton"
		_matrix_mode_btn.text = "N×N 矩阵"
		_matrix_mode_btn.toggle_mode = true
		_matrix_mode_btn.focus_mode = Control.FOCUS_NONE
		_matrix_mode_btn.custom_minimum_size = Vector2(72, 22)
		_matrix_mode_btn.pressed.connect(func() -> void: set_view_mode(VIEW_MATRIX))
		seg_row.add_child(_matrix_mode_btn)

		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.add_child(spacer)

		_default_summary_btn = Button.new()
		_default_summary_btn.name = "DefaultFallbackSummaryButton"
		_default_summary_btn.text = "默认兜底: 0.10s · 平滑 ▾"
		_default_summary_btn.focus_mode = Control.FOCUS_NONE
		_default_summary_btn.tooltip_text = "点击编辑当前融合表的默认兜底时长、曲线及全局覆写设置"
		_default_summary_btn.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_default_summary_btn.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		_default_summary_btn.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
		_default_summary_btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		_default_summary_btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		_default_summary_btn.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		_default_summary_btn.pressed.connect(_open_default_popup)
		bar.add_child(_default_summary_btn)

		_reload_btn = Button.new()
		_reload_btn.name = "ReloadBlendConfigButton"
		_reload_btn.icon = IconLibrary.texture(&"refresh", 14)
		_reload_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_reload_btn.custom_minimum_size = Vector2(28, 26)
		_reload_btn.focus_mode = Control.FOCUS_NONE
		_reload_btn.theme_type_variation = "ToolbarButton"
		_reload_btn.tooltip_text = "重新加载当前融合表并刷新角色动画目录"
		_reload_btn.pressed.connect(_on_refresh_and_reload_pressed)
		bar.add_child(_reload_btn)

	func _build_unbound_banner(parent: Node) -> void:
		_unbound_banner = PanelContainer.new()
		_unbound_banner.name = "UnboundBlendConfigBanner"
		_unbound_banner.visible = false
		_unbound_banner.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(
			WorkspaceTheme.WARNING_SOFT,
			Color(WorkspaceTheme.WARNING.r, WorkspaceTheme.WARNING.g, WorkspaceTheme.WARNING.b, 0.40),
			Vector2(12, 7)
		))
		parent.add_child(_unbound_banner)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_unbound_banner.add_child(row)

		_unbound_label = Label.new()
		_unbound_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_unbound_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_unbound_label.add_theme_color_override("font_color", WorkspaceTheme.WARNING)
		_unbound_label.text = "当前角色尚未绑定专属动画融合表（运行时自动使用项目全局默认）。"
		row.add_child(_unbound_label)

		_create_bind_btn = Button.new()
		_create_bind_btn.name = "CreateAndBindBlendConfigButton"
		_create_bind_btn.text = "新建并绑定融合表"
		_create_bind_btn.focus_mode = Control.FOCUS_NONE
		_create_bind_btn.theme_type_variation = "TimelinePrimaryButton"
		_create_bind_btn.pressed.connect(_prompt_create_and_bind_config)
		row.add_child(_create_bind_btn)

		_bind_existing_btn = Button.new()
		_bind_existing_btn.name = "BindExistingBlendConfigButton"
		_bind_existing_btn.text = "绑定已有 .tres"
		_bind_existing_btn.focus_mode = Control.FOCUS_NONE
		_bind_existing_btn.theme_type_variation = "ToolbarButton"
		_bind_existing_btn.pressed.connect(_prompt_bind_existing_config)
		row.add_child(_bind_existing_btn)

	func _build_default_popup() -> void:
		_default_popup = PopupPanel.new()
		_default_popup.name = "BlendTableDefaultPopup"
		_default_popup.theme = WorkspaceTheme.workspace()
		_default_popup.add_theme_stylebox_override("panel", WorkspaceTheme.elevated_popup_surface(WorkspaceTheme.DRAWER_BG, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_MD, Vector2(12, 10)))
		add_child(_default_popup)

		_default_bar = VBoxContainer.new()
		_default_bar.name = "BlendTableDefaultBar"
		_default_bar.custom_minimum_size = Vector2(276, 0)
		_default_bar.add_theme_constant_override("separation", 8)
		_default_popup.add_child(_default_bar)

		var title := Label.new()
		title.text = "默认兜底融合设置"
		title.theme_type_variation = "SectionTitle"
		title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
		_default_bar.add_child(title)

		_default_override_check = CheckBox.new()
		_default_override_check.name = "DefaultOverrideCheck"
		_default_override_check.text = "覆写项目全局默认"
		_default_override_check.focus_mode = Control.FOCUS_NONE
		_default_override_check.tooltip_text = "勾选后，角色表未命中的动画对将使用此表默认值；未勾选则穿透至项目全局默认表。"
		_default_override_check.toggled.connect(_on_default_override_toggled)
		_default_bar.add_child(_default_override_check)

		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", WorkspaceTheme.recessed_list_surface(WorkspaceTheme.RADIUS_SM, Vector2(10, 8)))
		_default_bar.add_child(card)
		var card_box := VBoxContainer.new()
		card_box.add_theme_constant_override("separation", 8)
		card.add_child(card_box)

		var sec_row := HBoxContainer.new()
		sec_row.add_theme_constant_override("separation", 8)
		card_box.add_child(sec_row)
		var sec_lbl := Label.new()
		sec_lbl.text = "默认时长"
		sec_lbl.theme_type_variation = "TimelineMutedLabel"
		sec_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sec_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sec_row.add_child(sec_lbl)
		_default_seconds_spin = _make_seconds_spin("DefaultBlendSecondsSpin")
		_default_seconds_spin.value_changed.connect(_on_default_seconds_changed)
		sec_row.add_child(_default_seconds_spin)

		card_box.add_child(_make_hairline())

		var curve_row := HBoxContainer.new()
		curve_row.add_theme_constant_override("separation", 8)
		card_box.add_child(curve_row)
		var curve_lbl := Label.new()
		curve_lbl.text = "默认曲线"
		curve_lbl.theme_type_variation = "TimelineMutedLabel"
		curve_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		curve_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		curve_row.add_child(curve_lbl)
		_default_curve_option = _make_curve_option("DefaultBlendCurveOption")
		_default_curve_option.item_selected.connect(_on_default_curve_selected)
		curve_row.add_child(_default_curve_option)

		_default_custom_curve = _CustomCurveWidget.new()
		_default_custom_curve.name = "DefaultCustomCurveWidget"
		_default_custom_curve.visible = false
		_default_custom_curve.curve_modified.connect(_on_default_custom_curve_modified)
		_default_bar.add_child(_default_custom_curve)

		_default_hint_label = Label.new()
		_default_hint_label.theme_type_variation = "TimelineMutedLabel"
		_default_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_default_bar.add_child(_default_hint_label)

	func _open_default_popup() -> void:
		if not is_instance_valid(_default_popup) or not is_instance_valid(_default_summary_btn):
			return
		_sync_default_bar()
		var rect: Rect2 = _default_summary_btn.get_screen_rect()
		_default_popup.reset_size()
		var pop_w := maxi(296, int(_default_popup.get_contents_minimum_size().x) + 24)
		var pos := Vector2i(int(rect.end.x) - pop_w, int(rect.end.y) + 4)
		_default_popup.popup(Rect2i(pos, Vector2i(pop_w, 0)))

	# -------------------------------------------------------------------------
	# Left Pane (~55%): Search + "+ 新建规则 ▾" + Delete + Full-Height List/Matrix
	# -------------------------------------------------------------------------

	func _build_left_pane(parent: Node) -> void:
		var left_panel := PanelContainer.new()
		left_panel.name = "BlendEditorLeftPane"
		left_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		left_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
		left_panel.size_flags_stretch_ratio = 1.22
		left_panel.custom_minimum_size = Vector2(420, 260)
		var lp_style := WorkspaceTheme.flat_surface(WorkspaceTheme.BG)
		lp_style.border_color = WorkspaceTheme.BORDER_SUBTLE
		lp_style.border_width_right = 1
		left_panel.add_theme_stylebox_override("panel", lp_style)
		parent.add_child(left_panel)

		var left_vbox := VBoxContainer.new()
		left_vbox.add_theme_constant_override("separation", 0)
		left_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		left_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		left_panel.add_child(left_vbox)

		# Top action bar: Search + "+ 新建规则 ▾" + Quiet Delete Icon
		var top_bar := PanelContainer.new()
		top_bar.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 7)))
		left_vbox.add_child(top_bar)

		var action_row := HBoxContainer.new()
		action_row.add_theme_constant_override("separation", 6)
		top_bar.add_child(action_row)

		_search_edit = LineEdit.new()
		_search_edit.name = "BlendSearchEdit"
		_search_edit.placeholder_text = "搜索动画键或规则..."
		_search_edit.clear_button_enabled = true
		_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_search_edit.custom_minimum_size = Vector2(140, 26)
		_search_edit.text_changed.connect(_on_search_changed)
		action_row.add_child(_search_edit)

		_add_rule_menu_btn = MenuButton.new()
		_add_rule_menu_btn.name = "AddRuleMenuButton"
		_add_rule_menu_btn.text = "+ 新建规则 ▾"
		_add_rule_menu_btn.focus_mode = Control.FOCUS_NONE
		_add_rule_menu_btn.custom_minimum_size = Vector2(98, 26)
		_add_rule_menu_btn.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
		_add_rule_menu_btn.add_theme_color_override("font_hover_color", Color.WHITE)
		_add_rule_menu_btn.add_theme_color_override("font_pressed_color", Color.WHITE)
		_add_rule_menu_btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45), WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		_add_rule_menu_btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL, WorkspaceTheme.ACCENT, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		_add_rule_menu_btn.add_theme_stylebox_override("pressed", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL.darkened(0.1), WorkspaceTheme.ACCENT_GLOW, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		_add_rule_menu_btn.add_theme_stylebox_override("disabled", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(10, 4)))
		var add_popup := _add_rule_menu_btn.get_popup()
		add_popup.add_item("精确规则 (A→B)", 0)
		add_popup.add_item("任意进入 (*→B)", 1)
		add_popup.add_item("任意离开 (A→*)", 2)
		add_popup.id_pressed.connect(_on_add_rule_menu_id_pressed)
		action_row.add_child(_add_rule_menu_btn)

		_delete_rule_btn = Button.new()
		_delete_rule_btn.name = "DeleteRuleButton"
		_delete_rule_btn.icon = _get_trash_icon()
		_delete_rule_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_delete_rule_btn.custom_minimum_size = Vector2(28, 26)
		_delete_rule_btn.tooltip_text = "删除选中规则 (Delete)"
		_delete_rule_btn.focus_mode = Control.FOCUS_NONE
		_delete_rule_btn.add_theme_color_override("icon_normal_color", WorkspaceTheme.TEXT_SECONDARY)
		_delete_rule_btn.add_theme_color_override("icon_hover_color", WorkspaceTheme.DANGER)
		_delete_rule_btn.add_theme_color_override("icon_disabled_color", WorkspaceTheme.DISABLED)
		_delete_rule_btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(4, 4)))
		_delete_rule_btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.DANGER_SOFT, Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.55), WorkspaceTheme.RADIUS_SM, Vector2(4, 4)))
		_delete_rule_btn.add_theme_stylebox_override("disabled", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(4, 4)))
		_delete_rule_btn.pressed.connect(_delete_selected_rule)
		action_row.add_child(_delete_rule_btn)

		# Duplicate warning banner (only visible on conflict)
		_rule_duplicate_panel = PanelContainer.new()
		_rule_duplicate_panel.visible = false
		_rule_duplicate_panel.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(
			WorkspaceTheme.DANGER_SOFT,
			Color(WorkspaceTheme.DANGER.r, WorkspaceTheme.DANGER.g, WorkspaceTheme.DANGER.b, 0.45),
			Vector2(10, 5)
		))
		left_vbox.add_child(_rule_duplicate_panel)
		_rule_duplicate_label = Label.new()
		_rule_duplicate_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_rule_duplicate_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_rule_duplicate_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
		_rule_duplicate_panel.add_child(_rule_duplicate_label)

		_build_list_view(left_vbox)
		_build_matrix_view(left_vbox)

	func _build_list_view(parent: Node) -> void:
		_list_view_root = VBoxContainer.new()
		_list_view_root.name = "BlendRuleListView"
		_list_view_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list_view_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_list_view_root.add_theme_constant_override("separation", 0)
		parent.add_child(_list_view_root)

		_rule_tree = Tree.new()
		_rule_tree.name = "BlendRuleTree"
		_rule_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rule_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_rule_tree.hide_root = true
		_rule_tree.hide_folding = true
		_rule_tree.select_mode = Tree.SELECT_ROW
		_rule_tree.columns = 5
		_rule_tree.column_titles_visible = true
		_rule_tree.set_column_title(0, "源动画 (From)")
		_rule_tree.set_column_title(1, "目标动画 (To)")
		_rule_tree.set_column_title(2, "时长")
		_rule_tree.set_column_title(3, "曲线")
		_rule_tree.set_column_title(4, "类型")
		_rule_tree.set_column_title_alignment(0, HORIZONTAL_ALIGNMENT_LEFT)
		_rule_tree.set_column_title_alignment(1, HORIZONTAL_ALIGNMENT_LEFT)
		_rule_tree.set_column_title_alignment(2, HORIZONTAL_ALIGNMENT_LEFT)
		_rule_tree.set_column_title_alignment(3, HORIZONTAL_ALIGNMENT_LEFT)
		_rule_tree.set_column_title_alignment(4, HORIZONTAL_ALIGNMENT_RIGHT)
		_rule_tree.set_column_expand(0, true)
		_rule_tree.set_column_expand(1, true)
		_rule_tree.set_column_expand(2, false)
		_rule_tree.set_column_expand(3, false)
		_rule_tree.set_column_expand(4, false)
		_rule_tree.set_column_custom_minimum_width(2, 68)
		_rule_tree.set_column_custom_minimum_width(3, 66)
		_rule_tree.set_column_custom_minimum_width(4, 78)
		_rule_tree.add_theme_constant_override("v_separation", 8)
		_rule_tree.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.BG, Vector2(4, 2)))
		_rule_tree.item_selected.connect(_on_rule_tree_selected)
		_rule_tree.gui_input.connect(_on_rule_tree_gui_input)
		_list_view_root.add_child(_rule_tree)

	func _draw_rule_type_pill(item: TreeItem, rect: Rect2) -> void:
		if not is_instance_valid(_rule_tree) or item == null:
			return
		var label_text := String(item.get_metadata(4))
		var is_wildcard := bool(item.get_metadata(3))
		var bg_col := WorkspaceTheme.WARNING_SOFT if is_wildcard else WorkspaceTheme.ACCENT_BG
		var border_col := Color(WorkspaceTheme.AMBER.r, WorkspaceTheme.AMBER.g, WorkspaceTheme.AMBER.b, 0.35) if is_wildcard else Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.35)
		var text_col := WorkspaceTheme.AMBER if is_wildcard else WorkspaceTheme.ACCENT
		var font := _rule_tree.get_theme_font("font")
		if font == null:
			font = ThemeDB.fallback_font
		var font_sz := 11
		var ts := font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_sz)
		var pill_w := minf(rect.size.x - 6.0, ts.x + 14.0)
		var pill_h := 20.0
		var pill_rect := Rect2(
			Vector2(rect.end.x - pill_w - 4.0, rect.position.y + (rect.size.y - pill_h) * 0.5),
			Vector2(pill_w, pill_h)
		)
		var ci := _rule_tree.get_canvas_item()
		var pill_style := WorkspaceTheme.soft_pill_surface(bg_col, border_col, Vector2.ZERO)
		pill_style.set_corner_radius_all(9)
		pill_style.draw(ci, pill_rect)
		var tx := pill_rect.position.x + (pill_w - ts.x) * 0.5
		var ty := pill_rect.position.y + (pill_h - font.get_height(font_sz)) * 0.5 + font.get_ascent(font_sz)
		_rule_tree.draw_string(font, Vector2(tx, ty), label_text, HORIZONTAL_ALIGNMENT_LEFT, pill_w - 6.0, font_sz, text_col)

	func _build_matrix_view(parent: Node) -> void:
		_matrix_view_root = VBoxContainer.new()
		_matrix_view_root.name = "BlendMatrixView"
		_matrix_view_root.visible = false
		_matrix_view_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_matrix_view_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_matrix_view_root.add_theme_constant_override("separation", 4)
		parent.add_child(_matrix_view_root)

		var legend_wrap := MarginContainer.new()
		legend_wrap.add_theme_constant_override("margin_left", 10)
		legend_wrap.add_theme_constant_override("margin_right", 10)
		legend_wrap.add_theme_constant_override("margin_top", 6)
		_matrix_view_root.add_child(legend_wrap)
		var legend_lbl := Label.new()
		legend_lbl.text = "行 = 源动画 (From) · 列 = 目标动画 (To) · 蓝色格 = 显式规则 · 暗色格 = 继承/兜底"
		legend_lbl.theme_type_variation = "TimelineMutedLabel"
		legend_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		legend_wrap.add_child(legend_lbl)

		_matrix_scroll = ScrollContainer.new()
		_matrix_scroll.name = "BlendMatrixScroll"
		_matrix_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_matrix_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_matrix_view_root.add_child(_matrix_scroll)

		var grid_margin := MarginContainer.new()
		for side in ["left", "top", "right", "bottom"]:
			grid_margin.add_theme_constant_override("margin_" + side, 8)
		_matrix_scroll.add_child(grid_margin)

		_matrix_grid = GridContainer.new()
		_matrix_grid.name = "BlendMatrixGrid"
		_matrix_grid.add_theme_constant_override("h_separation", 4)
		_matrix_grid.add_theme_constant_override("v_separation", 4)
		grid_margin.add_child(_matrix_grid)

		_matrix_empty_label = Label.new()
		_matrix_empty_label.visible = false
		_matrix_empty_label.theme_type_variation = "TimelineMutedLabel"
		_matrix_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_matrix_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_matrix_empty_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_matrix_empty_label.text = "当前没有可显示的动画键。请切换到角色预制体，或先在规则列表中添加规则。"
		_matrix_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_matrix_view_root.add_child(_matrix_empty_label)

	# -------------------------------------------------------------------------
	# Right Pane (~45%): Inline [源 ▾]→[目标 ▾] Header + Spacious 3D Stage + 2-Row Controls
	# -------------------------------------------------------------------------

	func _make_key_pill(is_from: bool) -> PanelContainer:
		var pill := PanelContainer.new()
		pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pill.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(6, 2)))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 2)
		pill.add_child(row)

		var edit := LineEdit.new()
		edit.name = "RuleFromKeyEdit" if is_from else "RuleToKeyEdit"
		edit.flat = true
		edit.expand_to_text_length = true
		edit.custom_minimum_size = Vector2(48, 22)
		edit.placeholder_text = "*"
		edit.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
		edit.add_theme_color_override("font_color", WorkspaceTheme.TEXT if is_from else WorkspaceTheme.ACCENT)
		edit.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		edit.add_theme_stylebox_override("read_only", StyleBoxEmpty.new())
		edit.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		edit.text_submitted.connect(func(text: String) -> void: _on_rule_key_text_committed(is_from, text))
		edit.focus_exited.connect(func() -> void: _on_rule_key_text_committed(is_from, edit.text))
		row.add_child(edit)

		var menu_btn := MenuButton.new()
		menu_btn.name = "RuleFromKeyMenu" if is_from else "RuleToKeyMenu"
		menu_btn.text = "▾"
		menu_btn.focus_mode = Control.FOCUS_NONE
		menu_btn.custom_minimum_size = Vector2(18, 22)
		menu_btn.add_theme_font_size_override("font_size", 11)
		menu_btn.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		menu_btn.add_theme_color_override("font_hover_color", WorkspaceTheme.TEXT)
		menu_btn.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		menu_btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, Color.TRANSPARENT, 3, Vector2.ZERO, 0))
		menu_btn.get_popup().id_pressed.connect(func(idx: int) -> void: _on_rule_key_option_selected(is_from, idx))
		row.add_child(menu_btn)

		if is_from:
			_rule_from_edit = edit
			_rule_from_menu = menu_btn
		else:
			_rule_to_edit = edit
			_rule_to_menu = menu_btn
		return pill

	func _build_preview_pane(parent: Node) -> void:
		var preview_card := PanelContainer.new()
		preview_card.name = "BlendLivePreviewPane"
		preview_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview_card.size_flags_vertical = Control.SIZE_EXPAND_FILL
		preview_card.size_flags_stretch_ratio = 1.0
		preview_card.custom_minimum_size = Vector2(340, 260)
		preview_card.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.PREVIEW_BG))
		parent.add_child(preview_card)

		var vbox := VBoxContainer.new()
		vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		vbox.add_theme_constant_override("separation", 0)
		preview_card.add_child(vbox)

		# --- Preview Header Strip: [ 源 ▾ ] → [ 目标 ▾ ]  +  Type Pill ---
		var hdr_strip := PanelContainer.new()
		hdr_strip.name = "PreviewRuleHeader"
		hdr_strip.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 6)))
		vbox.add_child(hdr_strip)

		var hdr_row := HBoxContainer.new()
		hdr_row.add_theme_constant_override("separation", 6)
		hdr_strip.add_child(hdr_row)

		hdr_row.add_child(_make_key_pill(true))
		var arrow_lbl := Label.new()
		arrow_lbl.text = "→"
		arrow_lbl.theme_type_variation = "TimelineMutedLabel"
		arrow_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hdr_row.add_child(arrow_lbl)
		hdr_row.add_child(_make_key_pill(false))

		var hdr_spacer := Control.new()
		hdr_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hdr_row.add_child(hdr_spacer)

		_cell_create_btn = Button.new()
		_cell_create_btn.name = "CreateCellRuleButton"
		_cell_create_btn.text = "+ 创建精确规则"
		_cell_create_btn.visible = false
		_cell_create_btn.focus_mode = Control.FOCUS_NONE
		_cell_create_btn.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_cell_create_btn.theme_type_variation = "TimelinePrimaryButton"
		_cell_create_btn.pressed.connect(_on_cell_create_rule_pressed)
		hdr_row.add_child(_cell_create_btn)

		_cell_delete_btn = Button.new()
		_cell_delete_btn.name = "DeleteCellRuleButton"
		_cell_delete_btn.icon = _get_trash_icon()
		_cell_delete_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_cell_delete_btn.custom_minimum_size = Vector2(24, 24)
		_cell_delete_btn.visible = false
		_cell_delete_btn.focus_mode = Control.FOCUS_NONE
		_cell_delete_btn.tooltip_text = "移除当前矩阵单元格的专属规则（恢复继承/兜底）"
		_cell_delete_btn.theme_type_variation = "ToolbarButton"
		_cell_delete_btn.pressed.connect(_on_cell_delete_rule_pressed)
		hdr_row.add_child(_cell_delete_btn)

		_preview_type_badge = PanelContainer.new()
		_preview_type_badge.name = "PreviewRuleTypeBadge"
		_preview_type_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hdr_row.add_child(_preview_type_badge)
		_preview_type_label = Label.new()
		_preview_type_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_preview_type_label.text = "默认兜底"
		_preview_type_badge.add_child(_preview_type_label)
		_set_type_badge("默认兜底", WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.TEXT_SECONDARY)

		# Auto-hidden auxiliary row 1: Preview character selector (only shown for Global/File mode)
		_preview_char_row = HBoxContainer.new()
		_preview_char_row.name = "PreviewCharacterRow"
		_preview_char_row.add_theme_constant_override("separation", 6)
		_preview_char_row.visible = false
		var char_strip := PanelContainer.new()
		char_strip.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 4)))
		char_strip.add_child(_preview_char_row)
		vbox.add_child(char_strip)
		_preview_char_row.visibility_changed.connect(func() -> void: char_strip.visible = _preview_char_row.visible)
		char_strip.visible = false
		var pchar_lbl := Label.new()
		pchar_lbl.text = "预览角色"
		pchar_lbl.theme_type_variation = "TimelineMutedLabel"
		_preview_char_row.add_child(pchar_lbl)
		_preview_char_option = OptionButton.new()
		_preview_char_option.name = "PreviewCharacterSelector"
		_preview_char_option.clip_text = true
		_preview_char_option.focus_mode = Control.FOCUS_NONE
		_preview_char_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_char_option.item_selected.connect(_on_preview_character_selected)
		_preview_char_row.add_child(_preview_char_option)

		# Auto-hidden auxiliary row 2: Wildcard sample picker (only shown when previewing *)
		_preview_sample_row = HBoxContainer.new()
		_preview_sample_row.name = "PreviewWildcardSampleRow"
		_preview_sample_row.add_theme_constant_override("separation", 6)
		_preview_sample_row.visible = false
		var sample_strip := PanelContainer.new()
		sample_strip.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(10, 4)))
		sample_strip.add_child(_preview_sample_row)
		vbox.add_child(sample_strip)
		_preview_sample_row.visibility_changed.connect(func() -> void: sample_strip.visible = _preview_sample_row.visible)
		sample_strip.visible = false
		var sf_lbl := Label.new()
		sf_lbl.text = "通配示例"
		sf_lbl.theme_type_variation = "TimelineMutedLabel"
		_preview_sample_row.add_child(sf_lbl)
		_preview_sample_from_option = OptionButton.new()
		_preview_sample_from_option.name = "PreviewSampleFromOption"
		_preview_sample_from_option.clip_text = true
		_preview_sample_from_option.focus_mode = Control.FOCUS_NONE
		_preview_sample_from_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_sample_from_option.item_selected.connect(_on_preview_sample_changed)
		_preview_sample_row.add_child(_preview_sample_from_option)
		var st_lbl := Label.new()
		st_lbl.text = "→"
		st_lbl.theme_type_variation = "TimelineMutedLabel"
		_preview_sample_row.add_child(st_lbl)
		_preview_sample_to_option = OptionButton.new()
		_preview_sample_to_option.name = "PreviewSampleToOption"
		_preview_sample_to_option.clip_text = true
		_preview_sample_to_option.focus_mode = Control.FOCUS_NONE
		_preview_sample_to_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_sample_to_option.item_selected.connect(_on_preview_sample_changed)
		_preview_sample_row.add_child(_preview_sample_to_option)

		# --- Spacious 3D Transition Preview Stage (~75% height) ---
		_preview_viewport_host = PanelContainer.new()
		_preview_viewport_host.name = "PreviewViewportHost"
		_preview_viewport_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_viewport_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_preview_viewport_host.custom_minimum_size = Vector2(260, 220)
		_preview_viewport_host.add_theme_stylebox_override("panel", WorkspaceTheme.flat_surface(WorkspaceTheme.PREVIEW_BG))
		vbox.add_child(_preview_viewport_host)

		_preview_unavailable_label = Label.new()
		_preview_unavailable_label.name = "PreviewUnavailableLabel"
		_preview_unavailable_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_preview_unavailable_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_preview_unavailable_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview_unavailable_label.theme_type_variation = "TimelineMutedLabel"
		_preview_unavailable_label.text = "选择规则或矩阵单元格以预览 3D 实时融合效果"
		_preview_viewport_host.add_child(_preview_unavailable_label)

		# Auto-hidden 2D BlendSpace coordinate pads (only visible if source or target is a 2D BlendSpace)
		_preview_coord_row = HBoxContainer.new()
		_preview_coord_row.name = "PreviewBlendSpaceCoords"
		_preview_coord_row.visible = false
		_preview_coord_row.add_theme_constant_override("separation", 6)
		var coord_wrap := PanelContainer.new()
		coord_wrap.add_theme_stylebox_override("panel", WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(8, 5)))
		coord_wrap.add_child(_preview_coord_row)
		vbox.add_child(coord_wrap)
		_preview_coord_row.visibility_changed.connect(func() -> void: coord_wrap.visible = _preview_coord_row.visible)
		coord_wrap.visible = false
		_preview_source_canvas = _make_coord_pad(_preview_coord_row, "源 2D 坐标", true)
		_preview_target_canvas = _make_coord_pad(_preview_coord_row, "目标 2D 坐标", false)

		# --- Ultra-Compact 2-Row Bottom Controls ---
		var controls_panel := PanelContainer.new()
		controls_panel.name = "BlendPreviewBottomControls"
		var ctrl_style := WorkspaceTheme.toolbar_strip_surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, Vector2.ZERO)
		ctrl_style.border_width_top = 1
		ctrl_style.border_width_bottom = 0
		controls_panel.add_theme_stylebox_override("panel", ctrl_style)
		vbox.add_child(controls_panel)

		var ctrl_vbox := VBoxContainer.new()
		ctrl_vbox.add_theme_constant_override("separation", 0)
		controls_panel.add_child(ctrl_vbox)

		# Row 1: ONLY ONE playback slider + inline 切入帧
		var row1_margin := MarginContainer.new()
		row1_margin.add_theme_constant_override("margin_left", 10)
		row1_margin.add_theme_constant_override("margin_right", 10)
		row1_margin.add_theme_constant_override("margin_top", 7)
		row1_margin.add_theme_constant_override("margin_bottom", 7)
		ctrl_vbox.add_child(row1_margin)

		var play_row := HBoxContainer.new()
		play_row.add_theme_constant_override("separation", 6)
		row1_margin.add_child(play_row)

		_preview_play_btn = Button.new()
		_preview_play_btn.name = "BlendPreviewPlayButton"
		_preview_play_btn.text = "▶"
		_preview_play_btn.focus_mode = Control.FOCUS_NONE
		_preview_play_btn.theme_type_variation = "TimelinePrimaryButton"
		_preview_play_btn.custom_minimum_size = Vector2(28, 24)
		_preview_play_btn.tooltip_text = "播放 / 暂停融合预览"
		_preview_play_btn.pressed.connect(_toggle_preview_play)
		play_row.add_child(_preview_play_btn)

		_preview_loop_btn = Button.new()
		_preview_loop_btn.name = "BlendPreviewLoopCheck"
		_preview_loop_btn.text = "循环"
		_preview_loop_btn.toggle_mode = true
		_preview_loop_btn.button_pressed = true
		_preview_loop_btn.focus_mode = Control.FOCUS_NONE
		_preview_loop_btn.custom_minimum_size = Vector2(40, 24)
		_preview_loop_btn.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_preview_loop_btn.toggled.connect(func(v: bool) -> void:
			_preview_loop = v
			_style_loop_pill(v))
		_style_loop_pill(true)
		play_row.add_child(_preview_loop_btn)

		_preview_scrubber = HSlider.new()
		_preview_scrubber.name = "BlendPreviewScrubber"
		_preview_scrubber.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_scrubber.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_preview_scrubber.step = 0.001
		_preview_scrubber.value_changed.connect(func(val: float) -> void:
			_preview_playing = false
			_sync_preview_play_button()
			_seek_preview(val))
		play_row.add_child(_preview_scrubber)

		_preview_progress_label = Label.new()
		_preview_progress_label.name = "BlendPreviewTimeReadout"
		_preview_progress_label.add_theme_font_override("font", WorkspaceTheme.mono_font())
		_preview_progress_label.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_preview_progress_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
		_preview_progress_label.text = "0.00s / 0.12s"
		_preview_progress_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		play_row.add_child(_preview_progress_label)

		play_row.add_child(_make_vsep())

		var cut_lbl := Label.new()
		cut_lbl.text = "切入帧"
		cut_lbl.theme_type_variation = "TimelineMutedLabel"
		cut_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		play_row.add_child(cut_lbl)

		_preview_source_frame_spin = SpinBox.new()
		_preview_source_frame_spin.name = "SourceEntryFrameSpin"
		_preview_source_frame_spin.min_value = 0.0
		_preview_source_frame_spin.max_value = 30.0
		_preview_source_frame_spin.step = 1.0
		_preview_source_frame_spin.rounded = true
		_preview_source_frame_spin.custom_minimum_size = Vector2(56, 24)
		_preview_source_frame_spin.tooltip_text = "源动画开始融合时的切入帧"
		_preview_source_frame_spin.get_line_edit().add_theme_font_override("font", WorkspaceTheme.mono_font())
		_preview_source_frame_spin.get_line_edit().add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		_preview_source_frame_spin.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_preview_source_frame_spin.value_changed.connect(func(v: float) -> void:
			_preview_source_frame = v
			_preview_playing = false
			_sync_preview_play_button()
			_seed_preview_pose()
			_seek_preview(_preview_elapsed))
		play_row.add_child(_preview_source_frame_spin)

		ctrl_vbox.add_child(_make_hairline())

		# Row 2: Single Unified Blend Bar — 时长 + 4 Presets | 曲线 + 5 Tiny Curve Thumbnails
		var row2_margin := MarginContainer.new()
		row2_margin.add_theme_constant_override("margin_left", 10)
		row2_margin.add_theme_constant_override("margin_right", 10)
		row2_margin.add_theme_constant_override("margin_top", 7)
		row2_margin.add_theme_constant_override("margin_bottom", 7)
		ctrl_vbox.add_child(row2_margin)

		var blend_row := HBoxContainer.new()
		blend_row.add_theme_constant_override("separation", 6)
		row2_margin.add_child(blend_row)

		var dur_lbl := Label.new()
		dur_lbl.text = "时长"
		dur_lbl.theme_type_variation = "TimelineMutedLabel"
		dur_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		blend_row.add_child(dur_lbl)

		_rule_seconds_spin = _make_seconds_spin("RuleBlendSecondsSpin")
		_rule_seconds_spin.custom_minimum_size = Vector2(72, 24)
		_rule_seconds_spin.value_changed.connect(_on_rule_seconds_changed)
		blend_row.add_child(_rule_seconds_spin)

		_duration_preset_btns.clear()
		for preset_sec in DURATION_PRESETS:
			var pbtn := Button.new()
			pbtn.text = "%.2f" % preset_sec
			pbtn.focus_mode = Control.FOCUS_NONE
			pbtn.custom_minimum_size = Vector2(36, 22)
			pbtn.add_theme_font_override("font", WorkspaceTheme.mono_font())
			pbtn.add_theme_font_size_override("font_size", 10)
			pbtn.tooltip_text = "快速设置融合时长为 %.2fs" % preset_sec
			pbtn.pressed.connect(_on_duration_preset_pressed.bind(float(preset_sec)))
			_style_preset_chip(pbtn, false)
			blend_row.add_child(pbtn)
			_duration_preset_btns.append(pbtn)

		var r2_spacer := Control.new()
		r2_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		blend_row.add_child(r2_spacer)

		blend_row.add_child(_make_vsep())

		var curve_lbl := Label.new()
		curve_lbl.text = "曲线"
		curve_lbl.theme_type_variation = "TimelineMutedLabel"
		curve_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		blend_row.add_child(curve_lbl)

		var curve_strip := PanelContainer.new()
		curve_strip.name = "CurveThumbnailStrip"
		curve_strip.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.BG_DEEP, WorkspaceTheme.BORDER_SUBTLE, WorkspaceTheme.RADIUS_SM, Vector2(2, 2)))
		blend_row.add_child(curve_strip)

		var thumb_row := HBoxContainer.new()
		thumb_row.add_theme_constant_override("separation", 2)
		curve_strip.add_child(thumb_row)

		var thumb_defs := [
			[Rule.BlendCurve.LINEAR, "线性 (Linear) — 默认"],
			[Rule.BlendCurve.SMOOTH, "平滑 (Smooth)"],
			[Rule.BlendCurve.EASE_IN, "缓入 (Ease In)"],
			[Rule.BlendCurve.EASE_OUT, "缓出 (Ease Out)"],
			[Rule.BlendCurve.CUSTOM, "自定义曲线 (点击编辑)"],
		]
		_curve_thumb_btns.clear()
		for entry in thumb_defs:
			var mode_id: int = int(entry[0])
			var tbtn := _CurveThumbButton.new(mode_id, String(entry[1]))
			tbtn.name = "CurveThumb_%d" % mode_id
			tbtn.pressed.connect(_on_curve_thumb_pressed.bind(mode_id))
			thumb_row.add_child(tbtn)
			_curve_thumb_btns[mode_id] = tbtn

		# Compact PopupPanel for 5th Custom Curve thumbnail (NO big permanent curve box!)
		_custom_curve_popup = PopupPanel.new()
		_custom_curve_popup.name = "CustomCurvePopup"
		_custom_curve_popup.theme = WorkspaceTheme.workspace()
		_custom_curve_popup.add_theme_stylebox_override("panel", WorkspaceTheme.elevated_popup_surface(WorkspaceTheme.DRAWER_BG, WorkspaceTheme.BORDER_STRONG, WorkspaceTheme.RADIUS_MD, Vector2(12, 10)))
		add_child(_custom_curve_popup)

		var cpop_box := VBoxContainer.new()
		cpop_box.custom_minimum_size = Vector2(248, 0)
		cpop_box.add_theme_constant_override("separation", 8)
		_custom_curve_popup.add_child(cpop_box)
		var cpop_title := Label.new()
		cpop_title.text = "自定义融合曲线"
		cpop_title.theme_type_variation = "SectionTitle"
		cpop_title.add_theme_font_size_override("font_size", WorkspaceTheme.FONT_BODY)
		cpop_box.add_child(cpop_title)
		_rule_custom_curve = _CustomCurveWidget.new()
		_rule_custom_curve.name = "RuleCustomCurveWidget"
		_rule_custom_curve.curve_modified.connect(_on_rule_custom_curve_modified)
		cpop_box.add_child(_rule_custom_curve)

	func _style_loop_pill(active: bool) -> void:
		if not is_instance_valid(_preview_loop_btn):
			return
		if active:
			_preview_loop_btn.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
			_preview_loop_btn.add_theme_color_override("font_pressed_color", WorkspaceTheme.ACCENT_GLOW)
			_preview_loop_btn.add_theme_stylebox_override("normal", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.45), Vector2(7, 3)))
			_preview_loop_btn.add_theme_stylebox_override("pressed", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, Vector2(7, 3)))
			_preview_loop_btn.add_theme_stylebox_override("hover", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT_GLOW, Vector2(7, 3)))
			_preview_loop_btn.add_theme_stylebox_override("hover_pressed", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT_GLOW, Vector2(7, 3)))
		else:
			_preview_loop_btn.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
			_preview_loop_btn.add_theme_color_override("font_pressed_color", WorkspaceTheme.TEXT)
			_preview_loop_btn.add_theme_stylebox_override("normal", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, Vector2(7, 3)))
			_preview_loop_btn.add_theme_stylebox_override("hover", WorkspaceTheme.soft_pill_surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.BORDER_STRONG, Vector2(7, 3)))

	func _style_preset_chip(btn: Button, active: bool) -> void:
		if active:
			btn.add_theme_color_override("font_color", WorkspaceTheme.ACCENT_GLOW)
			btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT, 3, Vector2(4, 2)))
			btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_BG, WorkspaceTheme.ACCENT_GLOW, 3, Vector2(4, 2)))
		else:
			btn.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
			btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(WorkspaceTheme.INPUT_BG, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2(4, 2)))
			btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE_HOVER, WorkspaceTheme.BORDER_STRONG, 3, Vector2(4, 2)))
		btn.add_theme_stylebox_override("disabled", WorkspaceTheme.surface(WorkspaceTheme.BG, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2(4, 2)))

	func _set_type_badge(text: String, bg: Color, fg: Color) -> void:
		if is_instance_valid(_preview_type_label):
			_preview_type_label.text = text
			_preview_type_label.add_theme_color_override("font_color", fg)
		if is_instance_valid(_preview_type_badge):
			_preview_type_badge.add_theme_stylebox_override("panel", WorkspaceTheme.soft_pill_surface(bg, Color(fg.r, fg.g, fg.b, 0.30), Vector2(8, 2)))

	func _make_coord_pad(parent: Control, caption: String, is_source: bool) -> Control:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 2)
		parent.add_child(col)
		var lbl := Label.new()
		lbl.text = caption
		lbl.theme_type_variation = "TimelineMutedLabel"
		lbl.add_theme_font_size_override("font_size", 11)
		col.add_child(lbl)
		var pad := Canvas.new()
		pad.custom_minimum_size = Vector2(104, 104)
		col.add_child(pad)
		pad.preview_changed.connect(func(pos: Vector2) -> void:
			if is_source:
				_preview_source_pos = _clamp_space_pos(_preview_source_space, pos)
			else:
				_preview_target_pos = _clamp_space_pos(_preview_target_space, pos)
			_sync_preview_coords()
			_preview_playing = false
			_sync_preview_play_button()
			_seed_preview_pose()
			_seek_preview(_preview_elapsed))
		return pad

	func _make_vsep() -> VSeparator:
		var sep := VSeparator.new()
		sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sep.custom_minimum_size.y = 18
		return sep

	func _make_hairline() -> HSeparator:
		var sep := HSeparator.new()
		sep.add_theme_constant_override("separation", 1)
		var line := StyleBoxLine.new()
		line.color = WorkspaceTheme.BORDER_SUBTLE
		line.thickness = 1
		sep.add_theme_stylebox_override("separator", line)
		return sep

	func _make_seconds_spin(control_name: String) -> SpinBox:
		var spin := SpinBox.new()
		spin.name = control_name
		spin.min_value = 0.0
		spin.max_value = 10.0
		spin.step = 0.01
		spin.allow_greater = true
		spin.suffix = " s"
		spin.custom_minimum_size = Vector2(82, 24)
		spin.get_line_edit().add_theme_font_override("font", WorkspaceTheme.mono_font())
		spin.get_line_edit().add_theme_font_size_override("font_size", WorkspaceTheme.FONT_CAPTION)
		spin.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
		return spin

	func _make_curve_option(control_name: String) -> OptionButton:
		var opt := OptionButton.new()
		opt.name = control_name
		opt.focus_mode = Control.FOCUS_NONE
		opt.custom_minimum_size = Vector2(88, 24)
		opt.add_item("线性", Rule.BlendCurve.LINEAR)
		opt.add_item("平滑", Rule.BlendCurve.SMOOTH)
		opt.add_item("缓入", Rule.BlendCurve.EASE_IN)
		opt.add_item("缓出", Rule.BlendCurve.EASE_OUT)
		opt.add_item("自定义", Rule.BlendCurve.CUSTOM)
		return opt

	# -------------------------------------------------------------------------
	# Public API
	# -------------------------------------------------------------------------

	func current_config() -> Config:
		return _config

	func is_dirty() -> bool:
		return _dirty

	func set_view_mode(mode: StringName) -> void:
		_ensure_ui()
		var target_mode := VIEW_MATRIX if mode == VIEW_MATRIX else VIEW_LIST
		_view_mode = target_mode
		_sync_view_mode_ui()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
		else:
			_rebuild_rule_tree()
		_sync_rule_editor()

	func focus_context(
		visual_profile: VisualProfile = null,
		fsm: Definition = null,
		from_key: StringName = &"",
		to_key: StringName = &"",
		config_path: String = ""
	) -> void:
		_ensure_ui()
		refresh_targets(false)
		var target_idx := -1
		if not config_path.is_empty():
			var norm_path := config_path.strip_edges()
			if norm_path == Resolver.GLOBAL_CONFIG_PATH:
				target_idx = 0
			else:
				for i in range(_targets.size()):
					if String(_targets[i].get("config_path", "")) == norm_path:
						target_idx = i
						break
				if target_idx < 0 and ResourceLoader.exists(norm_path):
					_add_custom_file_target(norm_path, visual_profile, fsm)
					target_idx = _targets.size() - 1
		if target_idx < 0 and visual_profile != null:
			var vp_cfg_path := ""
			if visual_profile.animation_blend_config != null:
				vp_cfg_path = visual_profile.animation_blend_config.resource_path
			for i in range(_targets.size()):
				var entry := _targets[i]
				if entry.get("visual_profile") == visual_profile:
					target_idx = i
					break
				if not vp_cfg_path.is_empty() and String(entry.get("config_path", "")) == vp_cfg_path:
					target_idx = i
					break
				if visual_profile.visual_scene != null and entry.get("visual_profile") is VisualProfile \
						and (entry.get("visual_profile") as VisualProfile).visual_scene == visual_profile.visual_scene:
					target_idx = i
					break
			if target_idx < 0:
				var custom_entry := {
					"kind": &"prefab" if not vp_cfg_path.is_empty() else &"file",
					"label": "当前角色 (%s)" % (vp_cfg_path.get_file() if not vp_cfg_path.is_empty() else "未绑定融合表"),
					"scene_path": "",
					"node_path": NodePath("."),
					"config_path": vp_cfg_path,
					"visual_profile": visual_profile,
					"fsm": fsm,
					"display_name": "当前角色",
				}
				_targets.append(custom_entry)
				_rebuild_target_option()
				target_idx = _targets.size() - 1
		if target_idx < 0:
			target_idx = 0
		_select_target(target_idx)
		if fsm != null and _current_target.get("fsm") == null:
			_current_target["fsm"] = fsm
			_rebuild_animation_catalog()
			_rebuild_current_view()
		var norm_from := Rule.normalize_key(from_key)
		var norm_to := Rule.normalize_key(to_key)
		if not norm_from.is_empty() or not norm_to.is_empty():
			_selected_pair_from = norm_from
			_selected_pair_to = norm_to
			_selected_rule_index = _find_rule_index(norm_from, norm_to)
			if _selected_rule_index < 0 and _view_mode == VIEW_LIST:
				var resolved := _resolve_for_current(norm_from, norm_to)
				var mf := StringName(resolved.get("matched_from", &""))
				var mt := StringName(resolved.get("matched_to", &""))
				var src := StringName(resolved.get("source", &""))
				if src in [&"table_exact", &"table_any_to", &"table_from_any", &"table_any_any"] \
						or (_is_global_mode and src in [&"global_exact", &"global_any_to", &"global_from_any", &"global_any_any"]):
					_selected_rule_index = _find_rule_index(mf, mt)
			_rebuild_current_view()
			_refresh_preview(true)

	func save_current() -> bool:
		if _config == null:
			_set_status("当前角色尚未绑定融合表，请先点击「新建并绑定融合表」。", true)
			return false
		var errors := _config.validate()
		if not errors.is_empty():
			_set_status("校验失败，未保存：" + "; ".join(errors), true)
			return false
		var save_path := _config_path
		if _is_global_mode:
			save_path = Resolver.GLOBAL_CONFIG_PATH
		if save_path.is_empty() or (not save_path.begins_with("res://") and not save_path.begins_with("user://")) or save_path.contains("::"):
			_set_status("缺少有效的保存路径（.tres）。", true)
			return false
		var dir_path := save_path.get_base_dir()
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))
		var err := ResourceSaver.save(_config, save_path)
		if err != OK:
			_set_status("保存失败：" + error_string(err), true)
			return false
		_config.take_over_path(save_path)
		_config_path = save_path
		if _is_global_mode:
			Resolver.reload_global_config()
		else:
			var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
			if vp != null and vp.animation_blend_config != null and vp.animation_blend_config != _config:
				_copy_config_into(_config, vp.animation_blend_config)
			if save_path.begins_with("res://") and Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
				var ei: Object = Engine.get_singleton(&"EditorInterface")
				if ei != null and ei.has_method(&"get_resource_filesystem"):
					var rfs: Object = ei.call(&"get_resource_filesystem")
					if rfs != null and rfs.has_method(&"update_file"):
						rfs.call(&"update_file", save_path)
		_set_dirty(false)
		_set_status("已保存：%s" % save_path)
		config_saved.emit(save_path, _config)
		return true

	func reload_current() -> void:
		if _selected_target_index >= 0 and _selected_target_index < _targets.size():
			_select_target(_selected_target_index, true)
			_set_status("已重新加载：%s" % (_config_path if not _config_path.is_empty() else "全局默认"))

	func _on_refresh_and_reload_pressed() -> void:
		_rebuild_animation_catalog(true)
		reload_current()

	func refresh_targets(select_default: bool = false) -> void:
		_ensure_ui()
		var prev_scene := String(_current_target.get("scene_path", ""))
		var prev_config := _config_path
		var prev_kind := StringName(_current_target.get("kind", &"global"))

		_targets.clear()
		_preview_targets.clear()

		_targets.append({
			"kind": &"global",
			"label": "项目全局默认 (%s)" % Resolver.GLOBAL_CONFIG_PATH.get_file(),
			"scene_path": "",
			"node_path": NodePath("."),
			"config_path": Resolver.GLOBAL_CONFIG_PATH,
			"visual_profile": null,
			"fsm": null,
			"display_name": "项目全局默认",
		})

		var prefab_entries := _discover_prefab_targets()
		for entry in prefab_entries:
			_targets.append(entry)
			if entry.get("visual_profile") is VisualProfile and (entry.get("visual_profile") as VisualProfile).visual_scene != null:
				_preview_targets.append(entry)

		if prev_kind == &"file" and not prev_config.is_empty() and ResourceLoader.exists(prev_config):
			var already_present := false
			for e in _targets:
				if String(e.get("config_path", "")) == prev_config:
					already_present = true
					break
			if not already_present:
				_targets.append({
					"kind": &"file",
					"label": prev_config.get_file(),
					"scene_path": "",
					"node_path": NodePath("."),
					"config_path": prev_config,
					"visual_profile": null,
					"fsm": null,
					"display_name": prev_config.get_file(),
				})

		_rebuild_target_option()
		_rebuild_preview_char_option()

		if select_default:
			_select_target(0)
		else:
			var restored := 0
			for i in range(_targets.size()):
				var e := _targets[i]
				if not prev_scene.is_empty() and String(e.get("scene_path", "")) == prev_scene:
					restored = i
					break
				if not prev_config.is_empty() and String(e.get("config_path", "")) == prev_config:
					restored = i
					break
			_selected_target_index = clampi(restored, 0, _targets.size() - 1)
			_target_option.select(_selected_target_index)

	func create_and_bind_config(path: String) -> bool:
		if path.is_empty() or not path.begins_with("res://") or path.contains("::"):
			_set_status("请选择项目内的 .tres 文件路径。", true)
			return false
		if path.get_extension().to_lower() != "tres":
			path += ".tres"
		var new_cfg := Config.new()
		new_cfg.use_default_override = false
		new_cfg.default_blend_seconds = Resolver.FALLBACK_SECONDS
		new_cfg.default_blend_curve = Resolver.FALLBACK_CURVE
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
		var err := ResourceSaver.save(new_cfg, path)
		if err != OK:
			_set_status("创建融合表失败：" + error_string(err), true)
			return false
		new_cfg.take_over_path(path)
		return bind_existing_config(path)

	func bind_existing_config(path: String) -> bool:
		if path.is_empty() or not ResourceLoader.exists(path):
			_set_status("融合表文件不存在：" + path, true)
			return false
		var loaded := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		if not loaded is Config:
			_set_status("所选文件不是有效的 PXAnimationBlendConfig 资源：" + path, true)
			return false
		var cfg := loaded as Config
		var scene_path := String(_current_target.get("scene_path", ""))
		var node_path: NodePath = _current_target.get("node_path", NodePath("."))
		if not scene_path.is_empty():
			var bind_err := _bind_config_to_prefab_scene(scene_path, node_path, cfg)
			if not bind_err.is_empty():
				_set_status(bind_err, true)
				return false
		else:
			var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
			if vp != null:
				vp.animation_blend_config = cfg
		_current_target["config_path"] = path
		_current_target["label"] = path.get_file()
		if _selected_target_index >= 0 and _selected_target_index < _targets.size():
			_targets[_selected_target_index] = _current_target
		_rebuild_target_option()
		_select_target(_selected_target_index, true)
		_set_status("已绑定融合表并保存预制体：%s" % path)
		return true

	func _is_text_input_focused() -> bool:
		var vp := get_viewport()
		if vp == null:
			return false
		var focus := vp.gui_get_focus_owner()
		if not is_instance_valid(focus):
			return false
		if focus is LineEdit or focus is TextEdit or focus is CodeEdit or focus is SpinBox:
			return true
		var parent := focus.get_parent()
		while parent != null:
			if parent is SpinBox or parent is LineEdit or parent is TextEdit or parent is CodeEdit:
				return true
			parent = parent.get_parent()
		return false

	func _is_delete_rule_key_event(event: InputEventKey) -> bool:
		if event == null or not event.pressed or event.echo:
			return false
		if event.ctrl_pressed or event.alt_pressed or event.meta_pressed or event.is_command_or_control_pressed():
			return false
		return event.keycode == KEY_DELETE or (event.keycode == KEY_NONE and event.physical_keycode == KEY_DELETE)

	func _try_delete_selected_rule_from_key(event: InputEventKey) -> bool:
		if not _is_delete_rule_key_event(event):
			return false
		if _view_mode != VIEW_LIST or _config == null:
			return false
		if _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return false
		if _is_text_input_focused():
			return false
		_delete_selected_rule()
		return true

	func _on_rule_tree_gui_input(event: InputEvent) -> void:
		if not (event is InputEventKey):
			return
		var key_event := event as InputEventKey
		if _try_delete_selected_rule_from_key(key_event):
			_last_handled_event_id = key_event.get_instance_id()
			_rule_tree.accept_event()

	func handle_shortcut(event: InputEventKey) -> bool:
		if event == null or not event.pressed or event.echo:
			return false
		if event.is_command_or_control_pressed():
			if event.keycode == KEY_S:
				_last_handled_event_id = event.get_instance_id()
				save_current()
				return true
			return false
		if _try_delete_selected_rule_from_key(event):
			_last_handled_event_id = event.get_instance_id()
			return true
		return false

	func _shortcut_input(event: InputEvent) -> void:
		if external_shortcut_routing or not is_visible_in_tree():
			return
		if not event is InputEventKey:
			return
		if event.get_instance_id() == _last_handled_event_id:
			return
		if handle_shortcut(event as InputEventKey):
			get_viewport().set_input_as_handled()

	func _unhandled_key_input(event: InputEvent) -> void:
		if external_shortcut_routing or not is_visible_in_tree():
			return
		if not event is InputEventKey:
			return
		if event.get_instance_id() == _last_handled_event_id:
			return
		if handle_shortcut(event as InputEventKey):
			get_viewport().set_input_as_handled()

	func suspend_preview(remember_playback: bool = true) -> void:
		_was_playing_before_suspend = _preview_playing if remember_playback else false
		_preview_playing = false
		_sync_preview_play_button()
		if is_instance_valid(_preview_viewer) and _preview_viewer.has_method("release_camera"):
			_preview_viewer.release_camera()

	func resume_preview() -> void:
		if _was_playing_before_suspend and _preview_available and is_visible_in_tree():
			_preview_playing = true
			_sync_preview_play_button()
		_was_playing_before_suspend = false

	func prepare_for_reparent() -> void:
		for opt in [_target_option, _default_curve_option, _rule_curve_option, _preview_char_option,
				_preview_sample_from_option, _preview_sample_to_option]:
			if is_instance_valid(opt):
				opt.get_popup().hide()
		for mbtn in [_add_rule_menu_btn, _rule_from_menu, _rule_to_menu]:
			if is_instance_valid(mbtn):
				mbtn.get_popup().hide()
		if is_instance_valid(_default_popup):
			_default_popup.hide()
		if is_instance_valid(_custom_curve_popup):
			_custom_curve_popup.hide()
		_reclaim_dialogs()
		if is_instance_valid(_main_split):
			_saved_split_offset = _main_split.split_offset
			_has_reparent_state = true
		suspend_preview(true)

	func after_reparent() -> void:
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		if _has_reparent_state:
			_has_reparent_state = false
			if is_instance_valid(_main_split):
				_main_split.split_offset = _saved_split_offset
		resume_preview()

	func dispose() -> void:
		if _disposed:
			return
		_disposed = true
		suspend_preview(false)
		for dlg in [_open_config_dialog, _create_config_dialog, _bind_config_dialog]:
			if is_instance_valid(dlg):
				dlg.hide()
				if dlg.get_parent() != self:
					dlg.queue_free()

	# -------------------------------------------------------------------------
	# Target Discovery & Loading
	# -------------------------------------------------------------------------

	func _discover_prefab_targets() -> Array[Dictionary]:
		var results: Array[Dictionary] = []
		var paths := PackedStringArray()
		var scan_root := "res://Assets" if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://Assets")) else "res://"
		_scan_tscn_paths(scan_root, paths)
		paths.sort()
		var edited_root: Node = null
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			var ei: Object = Engine.get_singleton(&"EditorInterface")
			if ei != null and ei.has_method(&"get_edited_scene_root"):
				edited_root = ei.call(&"get_edited_scene_root") as Node
		for scene_path in paths:
			var text := FileAccess.get_file_as_string(scene_path)
			if not text.contains("entity_prefab.gd"):
				continue
			var profile: Profile = null
			var node_path := NodePath(".")
			if is_instance_valid(edited_root) and edited_root.scene_file_path == scene_path:
				var found := _find_live_prefab_node(edited_root)
				if found != null:
					node_path = edited_root.get_path_to(found)
					profile = found.get_entity_profile() as Profile
			if profile == null:
				var scene := ResourceLoader.load(scene_path, "PackedScene") as PackedScene
				if scene == null:
					continue
				var packed_info := _extract_packed_prefab_profile(scene)
				if packed_info.is_empty():
					continue
				profile = packed_info.get("profile") as Profile
				node_path = packed_info.get("node_path", NodePath("."))
			if profile == null:
				continue
			var char_name := profile.display_name if not profile.display_name.is_empty() else scene_path.get_file().get_basename()
			var vp: VisualProfile = profile.visual_profile
			var cfg_path := ""
			if vp != null and vp.animation_blend_config != null:
				cfg_path = vp.animation_blend_config.resource_path
			var disp_label := cfg_path.get_file() if not cfg_path.is_empty() else ("%s (未绑定)" % char_name)
			results.append({
				"kind": &"prefab",
				"label": disp_label,
				"scene_path": scene_path,
				"node_path": node_path,
				"config_path": cfg_path,
				"visual_profile": vp,
				"fsm": profile.fsm,
				"display_name": char_name,
			})
		return results

	static func _scan_tscn_paths(dir_path: String, out: PackedStringArray) -> void:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			return
		dir.list_dir_begin()
		var item := dir.get_next()
		while not item.is_empty():
			if item.begins_with("."):
				item = dir.get_next()
				continue
			var full := dir_path.path_join(item)
			if dir.current_is_dir():
				if item not in ["addons", ".godot", "tests", ".git"]:
					_scan_tscn_paths(full, out)
			elif item.get_extension().to_lower() == "tscn":
				out.append(full)
			item = dir.get_next()
		dir.list_dir_end()

	static func _find_live_prefab_node(node: Node) -> Node:
		if node == null:
			return null
		if node.has_method("get_entity_profile") and node.has_method("apply_entity_profile"):
			return node
		for child in node.get_children():
			var found := _find_live_prefab_node(child)
			if found != null:
				return found
		return null

	static func _extract_packed_prefab_profile(scene: PackedScene) -> Dictionary:
		var state := scene.get_state()
		if state == null:
			return {}
		for i in range(state.get_node_count()):
			for p in range(state.get_node_property_count(i)):
				if state.get_node_property_name(i, p) == &"entity_profile":
					var val: Variant = state.get_node_property_value(i, p)
					if val is Profile:
						return {"profile": val, "node_path": state.get_node_path(i)}
		return {}

	func _add_custom_file_target(path: String, visual_profile: VisualProfile = null, fsm: Definition = null) -> void:
		_targets.append({
			"kind": &"file",
			"label": path.get_file(),
			"scene_path": "",
			"node_path": NodePath("."),
			"config_path": path,
			"visual_profile": visual_profile,
			"fsm": fsm,
			"display_name": path.get_file(),
		})
		_rebuild_target_option()

	func _rebuild_target_option() -> void:
		if not is_instance_valid(_target_option):
			return
		_syncing_ui = true
		_target_option.clear()
		for i in range(_targets.size()):
			_target_option.add_item(String(_targets[i].get("label", "未命名")), i)
			var cfg_path := String(_targets[i].get("config_path", ""))
			var scene_path := String(_targets[i].get("scene_path", ""))
			var tip := cfg_path if not cfg_path.is_empty() else "未绑定融合表"
			if not scene_path.is_empty():
				tip = "角色：%s\n场景：%s\n融合表：%s" % [String(_targets[i].get("display_name", "")), scene_path, tip]
			_target_option.set_item_tooltip(i, tip)
		if _selected_target_index >= 0 and _selected_target_index < _targets.size():
			_target_option.select(_selected_target_index)
		_syncing_ui = false

	func _rebuild_preview_char_option() -> void:
		if not is_instance_valid(_preview_char_option):
			return
		_syncing_ui = true
		var prev_scene := ""
		if _preview_char_option.selected >= 0 and _preview_char_option.selected < _preview_targets.size():
			prev_scene = String(_preview_targets[_preview_char_option.selected].get("scene_path", ""))
		_preview_char_option.clear()
		var restore_idx := 0
		for i in range(_preview_targets.size()):
			var entry := _preview_targets[i]
			_preview_char_option.add_item(String(entry.get("display_name", "角色")), i)
			if not prev_scene.is_empty() and String(entry.get("scene_path", "")) == prev_scene:
				restore_idx = i
		if not _preview_targets.is_empty():
			_preview_char_option.select(restore_idx)
		_syncing_ui = false

	func _on_target_selected(index: int) -> void:
		if _syncing_ui:
			return
		_select_target(index)

	func _select_target(index: int, force_disk_reload: bool = false) -> void:
		if index < 0 or index >= _targets.size():
			return
		_selected_target_index = index
		_current_target = _targets[index]
		_syncing_ui = true
		_target_option.select(index)
		_syncing_ui = false

		var kind := StringName(_current_target.get("kind", &"global"))
		_is_global_mode = (kind == &"global")
		_config_path = String(_current_target.get("config_path", ""))
		_config = null
		_selected_rule_index = -1
		_selected_pair_from = &""
		_selected_pair_to = &""

		if _is_global_mode:
			_config_path = Resolver.GLOBAL_CONFIG_PATH
			var loaded := Resolver.global_config(force_disk_reload)
			if loaded != null:
				_config = loaded
			else:
				_config = Config.new()
				_config.use_default_override = true
				_config.default_blend_seconds = Resolver.FALLBACK_SECONDS
				_config.default_blend_curve = Resolver.FALLBACK_CURVE
		elif not _config_path.is_empty() and ResourceLoader.exists(_config_path):
			var mode := ResourceLoader.CACHE_MODE_REPLACE if force_disk_reload else ResourceLoader.CACHE_MODE_REUSE
			var loaded := ResourceLoader.load(_config_path, "", mode)
			if loaded is Config:
				_config = loaded as Config
		else:
			var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
			if vp != null and vp.animation_blend_config != null:
				_config = vp.animation_blend_config
				_config_path = _config.resource_path

		# Auto-select first rule when available for immediate live preview
		if _config != null and not _config.rules.is_empty() and _config.rules[0] != null:
			_selected_rule_index = 0
			_selected_pair_from = _config.rules[0].normalized_from_key()
			_selected_pair_to = _config.rules[0].normalized_to_key()

		_set_dirty(false)
		_sync_unbound_banner()
		_rebuild_animation_catalog()
		_sync_default_bar()
		_rebuild_current_view()
		_sync_preview_context()
		_refresh_preview(true)
		_sync_footer_summary()

	func _sync_unbound_banner() -> void:
		var is_unbound := (not _is_global_mode) and (_config == null)
		_unbound_banner.visible = is_unbound
		if is_unbound:
			_unbound_label.text = "角色「%s」尚未绑定专属动画融合表（当前使用全局默认）。可新建并绑定 .tres 或绑定已有配置。" % String(_current_target.get("display_name", ""))
		_save_btn.disabled = (_config == null)
		if is_instance_valid(_add_rule_menu_btn):
			_add_rule_menu_btn.disabled = (_config == null)

	func _sync_footer_summary() -> void:
		if is_instance_valid(_path_label):
			_path_label.text = _config_path if not _config_path.is_empty() else "未绑定融合表"
		if _config == null:
			_set_status("当前角色「%s」尚未绑定融合表，运行时使用项目全局默认。" % String(_current_target.get("display_name", "")), false)
			return
		var errs := _config.validate()
		if errs.is_empty():
			_set_status("共 %d 条融合规则 · 无重复冲突" % _config.rules.size(), false, true)
		else:
			_set_status("存在 %d 项配置异常：%s" % [errs.size(), errs[0]], true)

	# -------------------------------------------------------------------------
	# Animation Catalog & FSM BlendSpace Key Collection
	# -------------------------------------------------------------------------

	func _rebuild_animation_catalog(force_catalog: bool = false) -> void:
		_character_animations = PackedStringArray()
		_blend_spaces_by_key.clear()
		var unique_keys := {}

		var vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
		var fsm: Definition = _current_target.get("fsm") as Definition
		if vp != null:
			var wrapper := Profile.new()
			wrapper.visual_profile = vp
			var snap := Catalog.snapshot(wrapper, force_catalog, force_catalog)
			_character_animations = PackedStringArray(snap.get("names", []))
			for anim_name in _character_animations:
				unique_keys[String(anim_name)] = true

		if fsm != null:
			for st in fsm.states:
				if st == null:
					continue
				if st.kind == State.Kind.BLEND_2D and st.blend_space != null:
					var bkey := Rule.normalize_key(st.blend_space.blend_key)
					if not bkey.is_empty():
						unique_keys[String(bkey)] = true
						_blend_spaces_by_key[bkey] = {"blend_space": st.blend_space, "clip": st.action}

		if _config != null:
			for k in _config.collect_keys():
				if not k.is_empty():
					unique_keys[k] = true

		_all_keys = PackedStringArray()
		for k in unique_keys:
			_all_keys.append(String(k))
		_all_keys.sort()

	# -------------------------------------------------------------------------
	# Fallback Default Summary Button + On-Demand Popup
	# -------------------------------------------------------------------------

	func _sync_default_bar() -> void:
		_syncing_ui = true
		var has_cfg := _config != null
		_default_override_check.visible = not _is_global_mode
		_default_override_check.disabled = not has_cfg
		var edit_defaults := has_cfg and (_is_global_mode or _config.use_default_override)

		var eff_sec := Resolver.FALLBACK_SECONDS
		var eff_curve := int(Resolver.FALLBACK_CURVE)
		if has_cfg:
			_default_override_check.set_pressed_no_signal(_config.use_default_override)
			_default_seconds_spin.set_value_no_signal(_config.default_blend_seconds)
			var cidx := _default_curve_option.get_item_index(int(_config.default_blend_curve))
			_default_curve_option.select(cidx if cidx >= 0 else 0)
			_default_custom_curve.set_curve(_config.default_custom_curve)
			_default_custom_curve.visible = (int(_config.default_blend_curve) == Rule.BlendCurve.CUSTOM)
			if edit_defaults:
				eff_sec = _config.default_blend_seconds
				eff_curve = int(_config.default_blend_curve)
			else:
				var g := Resolver.global_config()
				if g != null:
					eff_sec = g.default_blend_seconds
					eff_curve = int(g.default_blend_curve)
		else:
			var g := Resolver.global_config()
			if g != null:
				eff_sec = g.default_blend_seconds
				eff_curve = int(g.default_blend_curve)
			_default_override_check.set_pressed_no_signal(false)
			_default_seconds_spin.set_value_no_signal(eff_sec)
			var gcidx := _default_curve_option.get_item_index(eff_curve)
			_default_curve_option.select(gcidx if gcidx >= 0 else 0)
			_default_custom_curve.visible = false

		_default_seconds_spin.editable = edit_defaults
		_default_curve_option.disabled = not edit_defaults
		_default_custom_curve.set_editable(edit_defaults)

		if not has_cfg:
			_default_hint_label.text = "未绑定角色表：运行时自动穿透至项目全局默认。"
		elif _is_global_mode:
			_default_hint_label.text = "项目全局兜底默认值，所有未命中显式/通配规则的过渡均采用此值。"
		elif _config.use_default_override:
			_default_hint_label.text = "已启用表覆写：未命中规则时使用此默认，不再穿透全局。"
		else:
			_default_hint_label.text = "未覆写：未命中规则时穿透至全局默认（%.2fs · %s）。" % [eff_sec, Rule.curve_name(eff_curve)]

		if is_instance_valid(_default_summary_btn):
			_default_summary_btn.text = "默认兜底: %.2fs · %s ▾" % [eff_sec, Rule.curve_name(eff_curve)]
		_syncing_ui = false

	func _on_default_override_toggled(pressed: bool) -> void:
		if _syncing_ui or _config == null or _is_global_mode:
			return
		_config.use_default_override = pressed
		_mark_config_modified()
		_sync_default_bar()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
		_sync_rule_editor()
		_refresh_preview(false)

	func _on_default_seconds_changed(value: float) -> void:
		if _syncing_ui or _config == null:
			return
		_config.default_blend_seconds = maxf(0.0, value)
		_mark_config_modified()
		_sync_default_bar()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
		_sync_rule_editor()
		_refresh_preview(false)

	func _on_default_curve_selected(index: int) -> void:
		if _syncing_ui or _config == null:
			return
		var curve_id := _default_curve_option.get_item_id(index)
		_config.default_blend_curve = curve_id as Rule.BlendCurve
		if curve_id == Rule.BlendCurve.CUSTOM and _config.default_custom_curve == null:
			_config.default_custom_curve = _CustomCurveWidget.make_default_curve()
		_mark_config_modified()
		_sync_default_bar()
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
		_sync_rule_editor()
		_refresh_preview(false)

	func _on_default_custom_curve_modified(curve: Curve) -> void:
		if _syncing_ui or _config == null:
			return
		_config.default_custom_curve = curve
		_mark_config_modified()
		_refresh_preview(false)

	# -------------------------------------------------------------------------
	# View Mode & Search
	# -------------------------------------------------------------------------

	func _sync_view_mode_ui() -> void:
		var is_list := (_view_mode == VIEW_LIST)
		_list_mode_btn.set_pressed_no_signal(is_list)
		_matrix_mode_btn.set_pressed_no_signal(not is_list)
		_list_mode_btn.theme_type_variation = "TimelinePrimaryButton" if is_list else "ToolbarButton"
		_matrix_mode_btn.theme_type_variation = "TimelinePrimaryButton" if not is_list else "ToolbarButton"
		_list_view_root.visible = is_list
		_matrix_view_root.visible = not is_list

	func _on_search_changed(text: String) -> void:
		_search_text = text.strip_edges().to_lower()
		_rebuild_current_view()

	func _rebuild_current_view() -> void:
		if _view_mode == VIEW_MATRIX:
			_rebuild_matrix()
		else:
			_rebuild_rule_tree()
		_sync_rule_editor()

	# -------------------------------------------------------------------------
	# View 1: Full-Height Rule List
	# -------------------------------------------------------------------------

	func _rule_type_label(rule: Rule) -> String:
		var wf := rule.is_wildcard_from()
		var wt := rule.is_wildcard_to()
		if not wf and not wt:
			return "精确"
		if wf and not wt:
			return "任意进入"
		if not wf and wt:
			return "任意离开"
		return "全局通配"

	func _key_display(key: StringName) -> String:
		var n := Rule.normalize_key(key)
		return "*" if n.is_empty() else String(n)

	func _rebuild_rule_tree(fallback_visible_row: int = -1) -> void:
		_rule_tree.clear()
		var root := _rule_tree.create_item()
		if _config == null:
			_delete_rule_btn.disabled = true
			return
		var visible_items: Array[TreeItem] = []
		var selected_item: TreeItem = null
		for i in range(_config.rules.size()):
			var rule := _config.rules[i]
			if rule == null:
				continue
			var from_disp := _short_key_name(rule.normalized_from_key())
			var to_disp := _short_key_name(rule.normalized_to_key())
			var type_lbl := _rule_type_label(rule)
			if not _search_text.is_empty():
				var hay := ("%s %s %s %s %s" % [String(rule.from_key), String(rule.to_key), from_disp, to_disp, type_lbl]).to_lower()
				if not hay.contains(_search_text):
					continue
			var item := _rule_tree.create_item(root)
			item.set_text(0, from_disp)
			item.set_text(1, to_disp)
			item.set_text(2, "%.2fs" % rule.blend_seconds)
			item.set_text(3, Rule.curve_name(int(rule.blend_curve)))
			item.set_cell_mode(4, TreeItem.CELL_MODE_CUSTOM)
			item.set_custom_draw_callback(4, _draw_rule_type_pill)
			item.set_metadata(0, i)
			item.set_metadata(3, rule.is_wildcard_from() or rule.is_wildcard_to())
			item.set_metadata(4, type_lbl)
			item.set_tooltip_text(0, String(rule.from_key) if not rule.is_wildcard_from() else "* (任意源动画)")
			item.set_tooltip_text(1, String(rule.to_key) if not rule.is_wildcard_to() else "* (任意目标动画)")
			item.set_custom_font(2, WorkspaceTheme.mono_font())
			item.set_custom_font_size(2, WorkspaceTheme.FONT_CAPTION)
			item.set_custom_color(2, WorkspaceTheme.TEXT if i == _selected_rule_index else WorkspaceTheme.TEXT_SECONDARY)
			item.set_custom_color(3, WorkspaceTheme.TEXT if i == _selected_rule_index else WorkspaceTheme.TEXT_SECONDARY)
			if rule.is_wildcard_from():
				item.set_custom_color(0, WorkspaceTheme.AMBER)
			if rule.is_wildcard_to():
				item.set_custom_color(1, WorkspaceTheme.AMBER)
			elif i == _selected_rule_index:
				item.set_custom_color(1, WorkspaceTheme.ACCENT)
			visible_items.append(item)
			if i == _selected_rule_index:
				selected_item = item
		if selected_item == null and fallback_visible_row >= 0:
			if not visible_items.is_empty():
				var row_idx := clampi(fallback_visible_row, 0, visible_items.size() - 1)
				selected_item = visible_items[row_idx]
				_selected_rule_index = int(selected_item.get_metadata(0))
			else:
				_selected_rule_index = -1
		if selected_item != null:
			_syncing_ui = true
			selected_item.select(0)
			_rule_tree.ensure_cursor_is_visible()
			_syncing_ui = false
		_delete_rule_btn.disabled = (_selected_rule_index < 0 or _selected_rule_index >= _config.rules.size())

	func _on_rule_tree_selected() -> void:
		if _syncing_ui or _config == null:
			return
		var item := _rule_tree.get_selected()
		if item == null:
			_selected_rule_index = -1
		else:
			_selected_rule_index = int(item.get_metadata(0))
			if _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size():
				var rule := _config.rules[_selected_rule_index]
				if rule != null:
					_selected_pair_from = rule.normalized_from_key()
					_selected_pair_to = rule.normalized_to_key()
		_delete_rule_btn.disabled = (_selected_rule_index < 0 or _selected_rule_index >= _config.rules.size())
		_sync_rule_editor()
		_refresh_preview(true)

	# -------------------------------------------------------------------------
	# Unified Right Workbench Sync (drives both List & Matrix!)
	# -------------------------------------------------------------------------

	func _active_explicit_rule() -> Rule:
		if _config == null:
			return null
		if _view_mode == VIEW_LIST:
			if _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size():
				return _config.rules[_selected_rule_index]
			return null
		return _config.find_rule(_selected_pair_from, _selected_pair_to)

	func _sync_rule_editor() -> void:
		_syncing_ui = true
		_populate_rule_key_menus()
		var has_cfg := (_config != null)
		var explicit := _active_explicit_rule()
		var is_list := (_view_mode == VIEW_LIST)
		var can_edit_keys := has_cfg and is_list and (explicit != null)
		var can_edit_params := has_cfg and (explicit != null or not is_list)

		_rule_from_edit.editable = can_edit_keys
		_rule_to_edit.editable = can_edit_keys
		_rule_from_menu.disabled = not can_edit_keys
		_rule_to_menu.disabled = not can_edit_keys
		_rule_seconds_spin.editable = can_edit_params
		_rule_curve_option.disabled = not can_edit_params
		for pbtn in _duration_preset_btns:
			pbtn.disabled = not can_edit_params
		for mode_id in _curve_thumb_btns:
			var tbtn: _CurveThumbButton = _curve_thumb_btns[mode_id]
			tbtn.disabled = not can_edit_params
		_rule_custom_curve.set_editable(can_edit_params)

		var disp_from := _selected_pair_from
		var disp_to := _selected_pair_to
		var resolved := _resolve_for_current(disp_from, disp_to)
		var sec := float(resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		var curve_mode := int(resolved.get("blend_curve", Resolver.FALLBACK_CURVE))
		var custom_c: Curve = resolved.get("custom_curve", null) as Curve

		if explicit != null:
			disp_from = explicit.normalized_from_key()
			disp_to = explicit.normalized_to_key()
			sec = explicit.blend_seconds
			curve_mode = int(explicit.blend_curve)
			custom_c = explicit.custom_curve

		_rule_from_edit.text = "*" if disp_from.is_empty() else String(disp_from)
		_rule_to_edit.text = "*" if disp_to.is_empty() else String(disp_to)
		_rule_seconds_spin.set_value_no_signal(sec)
		var cidx := _rule_curve_option.get_item_index(curve_mode)
		_rule_curve_option.select(cidx if cidx >= 0 else 0)
		_rule_custom_curve.set_curve(custom_c)

		for i in range(DURATION_PRESETS.size()):
			if i < _duration_preset_btns.size():
				_style_preset_chip(_duration_preset_btns[i], can_edit_params and absf(sec - float(DURATION_PRESETS[i])) < 0.002)

		for mode_id in _curve_thumb_btns:
			var tbtn: _CurveThumbButton = _curve_thumb_btns[mode_id]
			if mode_id == Rule.BlendCurve.CUSTOM:
				tbtn.custom_curve = custom_c
			tbtn.is_active = can_edit_params and (mode_id == curve_mode)
			tbtn.queue_redraw()

		# Header rule type badge + quick matrix cell create/remove actions
		_cell_create_btn.visible = (not is_list) and has_cfg and (explicit == null)
		_cell_delete_btn.visible = (not is_list) and has_cfg and (explicit != null)
		if explicit != null:
			if explicit.is_wildcard_from() or explicit.is_wildcard_to():
				_set_type_badge(_rule_type_label(explicit), WorkspaceTheme.WARNING_SOFT, WorkspaceTheme.AMBER)
			else:
				_set_type_badge("精确规则", WorkspaceTheme.SUCCESS_SOFT, WorkspaceTheme.SUCCESS)
		else:
			var src_tag := _short_source_tag(StringName(resolved.get("source", &"")))
			if src_tag.is_empty():
				src_tag = "默认兜底"
			elif src_tag in ["表默认", "全局", "内置"]:
				src_tag = "默认兜底"
			else:
				src_tag = "继承 · " + src_tag
			_set_type_badge(src_tag, WorkspaceTheme.SURFACE_ELEVATED, WorkspaceTheme.TEXT_SECONDARY)

		_sync_duplicate_warning()
		_syncing_ui = false

	func _populate_rule_key_menus() -> void:
		_rule_editor_keys.clear()
		_rule_editor_keys.append(&"")
		for k in _all_keys:
			_rule_editor_keys.append(StringName(k))
		for mbtn: MenuButton in [_rule_from_menu, _rule_to_menu]:
			if not is_instance_valid(mbtn):
				continue
			var pop: PopupMenu = mbtn.get_popup()
			pop.clear()
			pop.add_item("* (任意)", 0)
			for i in range(1, _rule_editor_keys.size()):
				var key := _rule_editor_keys[i]
				var suffix := " [2D混合]" if _blend_spaces_by_key.has(key) else ""
				pop.add_item(String(key) + suffix, i)

	func _sync_duplicate_warning() -> void:
		if _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			_rule_duplicate_panel.visible = false
			return
		var current := _config.rules[_selected_rule_index]
		if current == null:
			_rule_duplicate_panel.visible = false
			return
		var fn := current.normalized_from_key()
		var tn := current.normalized_to_key()
		var count := 0
		for r in _config.rules:
			if r != null and r.normalized_from_key() == fn and r.normalized_to_key() == tn:
				count += 1
		if count > 1:
			_rule_duplicate_label.text = "警告：存在 %d 条重复规则「%s → %s」，保存前请删除或修改重复项。" % [count, _key_display(fn), _key_display(tn)]
			_rule_duplicate_panel.visible = true
		else:
			_rule_duplicate_panel.visible = false

	func _on_add_rule_menu_id_pressed(id: int) -> void:
		match id:
			0: _add_new_rule(&"exact")
			1: _add_new_rule(&"any_to")
			2: _add_new_rule(&"from_any")

	func _add_new_rule(mode: StringName) -> void:
		if _config == null:
			return
		var rule := Rule.new()
		var first_key := StringName(_all_keys[0]) if not _all_keys.is_empty() else &""
		var second_key := StringName(_all_keys[1]) if _all_keys.size() > 1 else first_key
		match mode:
			&"exact":
				rule.from_key = first_key
				rule.to_key = second_key
			&"any_to":
				rule.from_key = &""
				rule.to_key = first_key
			&"from_any":
				rule.from_key = first_key
				rule.to_key = &""
		rule.blend_seconds = 0.12
		rule.blend_curve = Rule.BlendCurve.LINEAR
		_config.rules.append(rule)
		_selected_rule_index = _config.rules.size() - 1
		_selected_pair_from = rule.normalized_from_key()
		_selected_pair_to = rule.normalized_to_key()
		_mark_config_modified()
		_rebuild_animation_catalog()
		_rebuild_current_view()
		_refresh_preview(true)
		_sync_footer_summary()

	func _visible_row_index_for_rule(rule_index: int) -> int:
		var root := _rule_tree.get_root()
		if root == null:
			return -1
		var row := 0
		var child := root.get_first_child()
		while child != null:
			if int(child.get_metadata(0)) == rule_index:
				return row
			row += 1
			child = child.get_next()
		return -1

	func _delete_selected_rule() -> void:
		if _config == null:
			return
		if _view_mode == VIEW_MATRIX:
			_on_cell_delete_rule_pressed()
			return
		if _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		var prev_visible_row := _visible_row_index_for_rule(_selected_rule_index)
		_config.rules.remove_at(_selected_rule_index)
		_selected_rule_index = mini(_selected_rule_index, _config.rules.size() - 1)
		_mark_config_modified()
		_rebuild_rule_tree(prev_visible_row if prev_visible_row >= 0 else _selected_rule_index)
		if _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size() and _config.rules[_selected_rule_index] != null:
			_selected_pair_from = _config.rules[_selected_rule_index].normalized_from_key()
			_selected_pair_to = _config.rules[_selected_rule_index].normalized_to_key()
		else:
			_selected_pair_from = &""
			_selected_pair_to = &""
		_sync_rule_editor()
		_refresh_preview(true)
		_sync_footer_summary()

	func _on_rule_key_option_selected(is_from: bool, index: int) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		if index < 0 or index >= _rule_editor_keys.size():
			return
		_apply_rule_key(is_from, _rule_editor_keys[index])

	func _on_rule_key_text_committed(is_from: bool, text: String) -> void:
		if _syncing_ui or _config == null or _selected_rule_index < 0 or _selected_rule_index >= _config.rules.size():
			return
		_apply_rule_key(is_from, Rule.normalize_key(StringName(text)))

	func _apply_rule_key(is_from: bool, key: StringName) -> void:
		var rule := _config.rules[_selected_rule_index]
		if rule == null:
			return
		if is_from:
			if rule.normalized_from_key() == key:
				return
			rule.from_key = key
			_selected_pair_from = key
		else:
			if rule.normalized_to_key() == key:
				return
			rule.to_key = key
			_selected_pair_to = key
		_mark_config_modified()
		_rebuild_animation_catalog()
		_rebuild_current_view()
		_refresh_preview(true)
		_sync_footer_summary()

	func _editable_rule_for_bottom_bar() -> Rule:
		if _config == null:
			return null
		if _view_mode == VIEW_MATRIX:
			return _ensure_cell_explicit_rule()
		if _selected_rule_index >= 0 and _selected_rule_index < _config.rules.size():
			return _config.rules[_selected_rule_index]
		return null

	func _on_duration_preset_pressed(seconds: float) -> void:
		if _config == null:
			return
		_rule_seconds_spin.set_value_no_signal(seconds)
		_on_rule_seconds_changed(seconds)

	func _on_rule_seconds_changed(value: float) -> void:
		if _syncing_ui or _config == null:
			return
		var rule := _editable_rule_for_bottom_bar()
		if rule == null:
			return
		rule.blend_seconds = maxf(0.0, value)
		_mark_config_modified()
		if _view_mode == VIEW_MATRIX:
			_refresh_matrix_styles()
		else:
			_rebuild_rule_tree()
		_sync_rule_editor()
		_refresh_preview(false)

	func _on_curve_thumb_pressed(curve_id: int) -> void:
		if _config == null:
			return
		var idx := _rule_curve_option.get_item_index(curve_id)
		if idx >= 0:
			_on_rule_curve_selected(idx)
		if curve_id == Rule.BlendCurve.CUSTOM:
			_open_custom_curve_popup()

	func _open_custom_curve_popup() -> void:
		if not is_instance_valid(_custom_curve_popup) or not _curve_thumb_btns.has(Rule.BlendCurve.CUSTOM):
			return
		var btn: Button = _curve_thumb_btns[Rule.BlendCurve.CUSTOM]
		if not is_instance_valid(btn) or not btn.is_visible_in_tree():
			return
		var rect: Rect2 = btn.get_screen_rect()
		_custom_curve_popup.reset_size()
		var min_sz := _custom_curve_popup.get_contents_minimum_size()
		var pop_w := maxi(272, int(min_sz.x) + 24)
		var pop_h := maxi(136, int(min_sz.y) + 20)
		var pos := Vector2i(int(rect.end.x) - pop_w, int(rect.position.y) - pop_h - 6)
		_custom_curve_popup.popup(Rect2i(pos, Vector2i(pop_w, pop_h)))

	func _on_rule_curve_selected(index: int) -> void:
		if _syncing_ui or _config == null:
			return
		var rule := _editable_rule_for_bottom_bar()
		if rule == null:
			return
		var curve_id := _rule_curve_option.get_item_id(index)
		rule.blend_curve = curve_id as Rule.BlendCurve
		if curve_id == Rule.BlendCurve.CUSTOM and rule.custom_curve == null:
			rule.custom_curve = _CustomCurveWidget.make_default_curve()
		_mark_config_modified()
		if _view_mode == VIEW_MATRIX:
			_refresh_matrix_styles()
		else:
			_rebuild_rule_tree()
		_sync_rule_editor()
		_refresh_preview(false)

	func _on_rule_custom_curve_modified(curve: Curve) -> void:
		if _syncing_ui or _config == null:
			return
		var rule := _editable_rule_for_bottom_bar()
		if rule == null:
			return
		rule.custom_curve = curve
		_mark_config_modified()
		if _curve_thumb_btns.has(Rule.BlendCurve.CUSTOM):
			var tbtn: _CurveThumbButton = _curve_thumb_btns[Rule.BlendCurve.CUSTOM]
			tbtn.custom_curve = curve
			tbtn.queue_redraw()
		_refresh_preview(false)

	# -------------------------------------------------------------------------
	# View 2: Full-Height N×N Matrix (drives unified right workbench)
	# -------------------------------------------------------------------------

	func _short_source_tag(source: StringName) -> String:
		match source:
			&"table_exact": return "精确"
			&"table_any_to": return "*→B"
			&"table_from_any": return "A→*"
			&"table_any_any": return "*→*"
			&"table_default": return "表默认"
			&"global_exact": return "全局精确"
			&"global_any_to": return "全局*→B"
			&"global_from_any": return "全局A→*"
			&"global_any_any": return "全局*→*"
			&"global_default": return "全局"
			&"builtin_default": return "内置"
		return ""

	func _short_key_name(key: StringName) -> String:
		if key.is_empty():
			return "*"
		var s := String(key)
		var slash := s.rfind("/")
		if slash >= 0 and slash < s.length() - 1:
			var left := s.left(slash)
			var right := s.substr(slash + 1)
			if left == right:
				return right
		return s

	func _matrix_keys() -> Array[StringName]:
		var keys: Array[StringName] = [&""]
		for k in _all_keys:
			if _search_text.is_empty() or k.to_lower().contains(_search_text):
				keys.append(StringName(k))
		return keys

	func _rebuild_matrix() -> void:
		for child in _matrix_grid.get_children():
			_matrix_grid.remove_child(child)
			child.queue_free()
		_matrix_cells.clear()

		var keys := _matrix_keys()
		var has_keys := keys.size() > 1 or (_config != null and not _config.rules.is_empty())
		_matrix_scroll.visible = has_keys
		_matrix_empty_label.visible = not has_keys
		if not has_keys:
			return

		_matrix_grid.columns = keys.size() + 1

		var corner := Label.new()
		corner.text = "From ↓ \\ To →"
		corner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		corner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		corner.theme_type_variation = "TimelineMutedLabel"
		corner.custom_minimum_size = Vector2(112, 32)
		_matrix_grid.add_child(corner)

		for to_key in keys:
			var col_hdr := PanelContainer.new()
			col_hdr.custom_minimum_size = Vector2(84, 32)
			col_hdr.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2(4, 3)))
			var lbl := Label.new()
			lbl.text = "* (任意)" if to_key.is_empty() else _short_key_name(to_key)
			lbl.tooltip_text = "目标 (To): %s" % _key_display(to_key)
			lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			lbl.add_theme_font_size_override("font_size", 11)
			col_hdr.add_child(lbl)
			_matrix_grid.add_child(col_hdr)

		for from_key in keys:
			var row_hdr := PanelContainer.new()
			row_hdr.custom_minimum_size = Vector2(112, 40)
			row_hdr.add_theme_stylebox_override("panel", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_SUBTLE, 3, Vector2(6, 3)))
			var rlbl := Label.new()
			rlbl.text = "* (任意)" if from_key.is_empty() else _short_key_name(from_key)
			rlbl.tooltip_text = "源 (From): %s" % _key_display(from_key)
			rlbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			rlbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			rlbl.add_theme_font_size_override("font_size", 11)
			row_hdr.add_child(rlbl)
			_matrix_grid.add_child(row_hdr)

			for to_key in keys:
				var cell_btn := Button.new()
				cell_btn.custom_minimum_size = Vector2(84, 40)
				cell_btn.focus_mode = Control.FOCUS_NONE
				cell_btn.add_theme_font_size_override("font_size", 11)
				_style_matrix_cell(cell_btn, from_key, to_key)
				cell_btn.pressed.connect(_on_matrix_cell_clicked.bind(from_key, to_key))
				_matrix_grid.add_child(cell_btn)
				_matrix_cells[_pair_key(from_key, to_key)] = cell_btn

	func _style_matrix_cell(btn: Button, from_key: StringName, to_key: StringName) -> void:
		var explicit: Rule = _config.find_rule(from_key, to_key) if _config != null else null
		var resolved := _resolve_for_current(from_key, to_key)
		var is_selected := (from_key == _selected_pair_from and to_key == _selected_pair_to)
		var sec := float(resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		var curve_mode := int(resolved.get("blend_curve", Resolver.FALLBACK_CURVE))
		var curve_lbl := Rule.curve_name(curve_mode)
		var src_label := String(resolved.get("source_label", ""))
		var src_tag := _short_source_tag(StringName(resolved.get("source", &"")))

		if explicit != null:
			btn.text = "%.2fs\n%s" % [explicit.blend_seconds, Rule.curve_name(int(explicit.blend_curve))]
			var bg := WorkspaceTheme.ACCENT_FILL if is_selected else WorkspaceTheme.ACCENT_BG
			var border := WorkspaceTheme.ACCENT_GLOW if is_selected else Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.55)
			btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(bg, border, 4, Vector2(4, 2), 2 if is_selected else 1))
			btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.ACCENT_FILL, WorkspaceTheme.ACCENT_GLOW, 4, Vector2(4, 2)))
			btn.add_theme_color_override("font_color", Color.WHITE if is_selected else WorkspaceTheme.TEXT)
		else:
			btn.text = "%.2fs\n%s" % [sec, src_tag]
			var bg := WorkspaceTheme.SURFACE_ELEVATED if is_selected else WorkspaceTheme.INPUT_BG
			var border := WorkspaceTheme.ACCENT if is_selected else WorkspaceTheme.BORDER_SUBTLE
			btn.add_theme_stylebox_override("normal", WorkspaceTheme.surface(bg, border, 4, Vector2(4, 2), 2 if is_selected else 1))
			btn.add_theme_stylebox_override("hover", WorkspaceTheme.surface(WorkspaceTheme.SURFACE, WorkspaceTheme.BORDER_STRONG, 4, Vector2(4, 2)))
			btn.add_theme_color_override("font_color", WorkspaceTheme.TEXT if is_selected else WorkspaceTheme.MUTED)

		btn.tooltip_text = "%s → %s\n生效：%.3fs · %s\n来源：%s%s" % [
			_key_display(from_key),
			_key_display(to_key),
			sec,
			curve_lbl,
			src_label,
			"\n（已配置专属显式规则）" if explicit != null else "\n（继承值；点击右侧可调整或创建专属规则）",
		]

	func _on_matrix_cell_clicked(from_key: StringName, to_key: StringName) -> void:
		var prev_pair := _pair_key(_selected_pair_from, _selected_pair_to)
		_selected_pair_from = from_key
		_selected_pair_to = to_key
		_selected_rule_index = _find_rule_index(from_key, to_key)
		if _matrix_cells.has(prev_pair) and is_instance_valid(_matrix_cells[prev_pair]):
			var parts := prev_pair.split("||")
			if parts.size() == 2:
				_style_matrix_cell(_matrix_cells[prev_pair], StringName(parts[0]), StringName(parts[1]))
		var next_pair := _pair_key(from_key, to_key)
		if _matrix_cells.has(next_pair) and is_instance_valid(_matrix_cells[next_pair]):
			_style_matrix_cell(_matrix_cells[next_pair], from_key, to_key)
		_sync_rule_editor()
		_refresh_preview(true)

	func _ensure_cell_explicit_rule() -> Rule:
		if _config == null:
			return null
		var existing := _config.find_rule(_selected_pair_from, _selected_pair_to)
		if existing != null:
			return existing
		var resolved := _resolve_for_current(_selected_pair_from, _selected_pair_to)
		var created := _config.set_rule(
			_selected_pair_from,
			_selected_pair_to,
			float(resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS)),
			int(resolved.get("blend_curve", Resolver.FALLBACK_CURVE)),
			resolved.get("custom_curve", null) as Curve
		)
		_selected_rule_index = _find_rule_index(_selected_pair_from, _selected_pair_to)
		return created

	func _on_cell_create_rule_pressed() -> void:
		if _config == null:
			return
		_ensure_cell_explicit_rule()
		_mark_config_modified()
		_refresh_matrix_styles()
		_sync_rule_editor()
		_refresh_preview(false)
		_sync_footer_summary()

	func _on_cell_delete_rule_pressed() -> void:
		if _config == null:
			return
		if _config.remove_rule(_selected_pair_from, _selected_pair_to):
			_selected_rule_index = -1
			_mark_config_modified()
			_refresh_matrix_styles()
			_sync_rule_editor()
			_refresh_preview(false)
			_sync_footer_summary()

	func _refresh_matrix_styles() -> void:
		for pkey in _matrix_cells:
			var btn: Button = _matrix_cells[pkey]
			if not is_instance_valid(btn):
				continue
			var parts := String(pkey).split("||")
			if parts.size() == 2:
				_style_matrix_cell(btn, StringName(parts[0]), StringName(parts[1]))

	# -------------------------------------------------------------------------
	# Right Pane: 3D Live Blend Preview Engine
	# -------------------------------------------------------------------------

	func _sync_preview_context() -> void:
		var target_vp: VisualProfile = _current_target.get("visual_profile") as VisualProfile
		var target_fsm: Definition = _current_target.get("fsm") as Definition
		if target_vp != null and target_vp.visual_scene != null:
			_preview_char_row.visible = false
			_preview_visual = target_vp
			_preview_fsm = target_fsm
		else:
			_preview_char_row.visible = not _preview_targets.is_empty()
			if not _preview_targets.is_empty():
				var idx := clampi(_preview_char_option.selected, 0, _preview_targets.size() - 1)
				_preview_visual = _preview_targets[idx].get("visual_profile") as VisualProfile
				_preview_fsm = _preview_targets[idx].get("fsm") as Definition
			else:
				_preview_visual = null
				_preview_fsm = null
		_rebuild_preview_sample_options()

	func _on_preview_character_selected(index: int) -> void:
		if _syncing_ui or index < 0 or index >= _preview_targets.size():
			return
		_preview_visual = _preview_targets[index].get("visual_profile") as VisualProfile
		_preview_fsm = _preview_targets[index].get("fsm") as Definition
		_rebuild_preview_sample_options()
		_refresh_preview(true)

	func _rebuild_preview_sample_options() -> void:
		_preview_sample_keys.clear()
		var unique := {}
		if _preview_visual != null:
			var wrapper := Profile.new()
			wrapper.visual_profile = _preview_visual
			var snap := Catalog.snapshot(wrapper)
			for n in snap.get("names", []):
				unique[String(n)] = true
		if _preview_fsm != null:
			for st in _preview_fsm.states:
				if st != null and st.kind == State.Kind.BLEND_2D and st.blend_space != null:
					var bk := Rule.normalize_key(st.blend_space.blend_key)
					if not bk.is_empty():
						unique[String(bk)] = true
		var sorted := PackedStringArray()
		for k in unique:
			sorted.append(String(k))
		sorted.sort()
		for k in sorted:
			_preview_sample_keys.append(StringName(k))

		_syncing_ui = true
		_preview_sample_from_option.clear()
		_preview_sample_to_option.clear()
		for i in range(_preview_sample_keys.size()):
			var k := _preview_sample_keys[i]
			_preview_sample_from_option.add_item(_short_key_name(k), i)
			_preview_sample_to_option.add_item(_short_key_name(k), i)
		if not _preview_sample_keys.is_empty():
			if _preview_sample_from.is_empty() or not _preview_sample_keys.has(_preview_sample_from):
				_preview_sample_from = _preview_sample_keys[0]
			if _preview_sample_to.is_empty() or not _preview_sample_keys.has(_preview_sample_to):
				_preview_sample_to = _preview_sample_keys[mini(1, _preview_sample_keys.size() - 1)]
			_preview_sample_from_option.select(_preview_sample_keys.find(_preview_sample_from))
			_preview_sample_to_option.select(_preview_sample_keys.find(_preview_sample_to))
		_syncing_ui = false

	func _on_preview_sample_changed(_index: int) -> void:
		if _syncing_ui:
			return
		var fi := _preview_sample_from_option.selected
		var ti := _preview_sample_to_option.selected
		if fi >= 0 and fi < _preview_sample_keys.size():
			_preview_sample_from = _preview_sample_keys[fi]
		if ti >= 0 and ti < _preview_sample_keys.size():
			_preview_sample_to = _preview_sample_keys[ti]
		_refresh_preview(true)

	func _ensure_preview_viewer() -> void:
		if is_instance_valid(_preview_viewer):
			return
		_preview_viewer = Preview.new()
		_preview_viewer.minimum_view_size = Vector2(220, 200)
		_preview_viewer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_preview_viewer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_preview_viewport_host.add_child(_preview_viewer)
		if _preview_viewer.has_method("set_compact_mode"):
			_preview_viewer.set_compact_mode(true)
		if is_instance_valid(_preview_viewer._label):
			_preview_viewer._label.hide()
		if is_instance_valid(_preview_viewer._play_button):
			_preview_viewer._play_button.hide()

	func _find_preview_blend_space(key: StringName) -> Dictionary:
		if _preview_fsm == null or key.is_empty():
			return {}
		for st in _preview_fsm.states:
			if st != null and st.kind == State.Kind.BLEND_2D and st.blend_space != null:
				if Rule.normalize_key(st.blend_space.blend_key) == key:
					return {"blend_space": st.blend_space, "clip": st.action}
		return {}

	func _make_preview_clip(key: StringName, player: AnimationPlayer) -> Dictionary:
		var bs_info := _find_preview_blend_space(key)
		if not bs_info.is_empty():
			var bs: BlendSpace = bs_info.get("blend_space") as BlendSpace
			var existing_clip: Clip = bs_info.get("clip") as Clip
			if existing_clip != null and existing_clip.total_frames > 0 and existing_clip.frames_per_second > 0.0:
				return {"clip": existing_clip, "blend_space": bs}
			var synth := Clip.new()
			synth.id = StringName("_preview_bs_" + String(key))
			var synth_fps := Clip.default_frames_per_second()
			synth.frames_per_second = synth_fps
			var anim_len := 1.0
			if bs != null and not bs.points.is_empty() and bs.points[0] != null and player.has_animation(bs.points[0].animation_name):
				anim_len = maxf(player.get_animation(bs.points[0].animation_name).length, 0.25)
			synth.total_frames = maxi(1, roundi(anim_len * synth_fps))
			synth.looping = true
			return {"clip": synth, "blend_space": bs}
		if key.is_empty() or player == null or not player.has_animation(key):
			return {}
		var anim := player.get_animation(key)
		var clip_fps := Clip.default_frames_per_second()
		var clip := Clip.new()
		clip.id = StringName("_preview_" + String(key))
		clip.animation_name = key
		clip.frames_per_second = clip_fps
		clip.total_frames = maxi(1, roundi(maxf(anim.length, 0.1) * clip_fps))
		clip.looping = true
		clip.speed = 1.0
		return {"clip": clip, "blend_space": null}

	func _refresh_preview(reset_playhead: bool = false) -> void:
		var effective_from := _selected_pair_from
		var effective_to := _selected_pair_to
		var needs_sample := effective_from.is_empty() or effective_to.is_empty()
		_preview_sample_row.visible = needs_sample and not _preview_sample_keys.is_empty()
		if effective_from.is_empty():
			effective_from = _preview_sample_from
		if effective_to.is_empty():
			effective_to = _preview_sample_to

		_preview_resolved = _resolve_for_current(effective_from, effective_to)
		var sec := float(_preview_resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))

		if _preview_visual == null or _preview_visual.visual_scene == null:
			_set_preview_unavailable("未找到带 3D 模型的预览角色。")
			return
		if effective_from.is_empty() or effective_to.is_empty():
			_set_preview_unavailable("请选择具体的源动画与目标动画以预览融合。")
			return

		_ensure_preview_viewer()
		if _preview_profile_wrapper == null or _preview_profile_wrapper.visual_profile != _preview_visual:
			_preview_profile_wrapper = Profile.new()
			_preview_profile_wrapper.visual_profile = _preview_visual
			_preview_viewer.set_entity_profile(_preview_profile_wrapper)
		if not _preview_viewer.ensure_rig_for_clip(null):
			_set_preview_unavailable("预览骨架初始化失败，请检查角色模型与动画源。")
			return
		var rig: Node3D = _preview_viewer.rig
		if not is_instance_valid(rig) or not is_instance_valid(rig.adapter) or not is_instance_valid(rig.player):
			_set_preview_unavailable("当前角色缺少 Skeleton3D 或 AnimationPlayer。")
			return

		var src_pack := _make_preview_clip(effective_from, rig.player)
		var dst_pack := _make_preview_clip(effective_to, rig.player)
		if src_pack.is_empty() or dst_pack.is_empty():
			_set_preview_unavailable("预览角色中未找到动画「%s」或「%s」。" % [String(effective_from), String(effective_to)])
			return

		_preview_source_clip = src_pack.get("clip") as Clip
		_preview_source_space = src_pack.get("blend_space") as BlendSpace
		_preview_target_clip = dst_pack.get("clip") as Clip
		_preview_target_space = dst_pack.get("blend_space") as BlendSpace

		var val_errs: PackedStringArray = rig.adapter.validate_clip(_preview_source_clip, _preview_source_space)
		val_errs.append_array(rig.adapter.validate_clip(_preview_target_clip, _preview_target_space))
		if not val_errs.is_empty():
			_set_preview_unavailable("预览动画校验失败：\n" + "\n".join(val_errs))
			return

		_preview_available = true
		_preview_unavailable_label.visible = false
		_preview_viewer.visible = true
		_preview_play_btn.disabled = false
		_preview_scrubber.editable = true
		_preview_source_frame_spin.editable = true
		_preview_source_frame_spin.max_value = float(maxi(1, _preview_source_clip.total_frames))
		_preview_source_frame = clampf(_preview_source_frame, 0.0, float(_preview_source_clip.total_frames))
		_preview_source_frame_spin.set_value_no_signal(_preview_source_frame)

		_preview_duration = maxf(_preview_target_clip.duration_seconds(), maxf(sec, 0.1))
		_preview_scrubber.max_value = _preview_duration
		_sync_preview_coords()
		_seed_preview_pose()
		if reset_playhead:
			_preview_elapsed = 0.0
		_seek_preview(_preview_elapsed)

	func _set_preview_unavailable(message: String) -> void:
		_preview_available = false
		_preview_playing = false
		_sync_preview_play_button()
		_preview_unavailable_label.text = message
		_preview_unavailable_label.visible = true
		if is_instance_valid(_preview_viewer):
			_preview_viewer.visible = false
		_preview_coord_row.visible = false
		_preview_play_btn.disabled = true
		_preview_scrubber.editable = false
		_preview_source_frame_spin.editable = false
		var sec := float(_preview_resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		_preview_progress_label.text = "0.00s / %.2fs" % sec

	func _sync_preview_coords() -> void:
		_preview_source_pos = _clamp_space_pos(_preview_source_space, _preview_source_pos)
		_preview_target_pos = _clamp_space_pos(_preview_target_space, _preview_target_pos)
		_preview_coord_row.visible = (_preview_source_space != null or _preview_target_space != null)
		for pair in [
			[_preview_source_canvas, _preview_source_space, _preview_source_pos],
			[_preview_target_canvas, _preview_target_space, _preview_target_pos],
		]:
			var pad: Control = pair[0]
			var sp: BlendSpace = pair[1]
			pad.get_parent().visible = (sp != null)
			pad.blend_space = sp
			pad.preview_position = pair[2]
			pad.queue_redraw()

	func _clamp_space_pos(space: BlendSpace, pos: Vector2) -> Vector2:
		if space == null:
			return pos
		var actual: Variant = space.read_position({space.x_parameter: pos.x, space.y_parameter: pos.y})
		return actual if actual is Vector2 else Vector2.ZERO

	func _space_params(space: BlendSpace, pos: Vector2) -> Dictionary:
		return {space.x_parameter: pos.x, space.y_parameter: pos.y} if space != null else {}

	func _seed_preview_pose() -> void:
		if not _preview_available or not is_instance_valid(_preview_viewer) or not is_instance_valid(_preview_viewer.rig):
			return
		var adapter: Node = _preview_viewer.rig.adapter
		if not is_instance_valid(adapter):
			return
		var src_params := _space_params(_preview_source_space, _preview_source_pos)
		var dst_params := _space_params(_preview_target_space, _preview_target_pos)
		adapter.begin_action(_preview_source_clip, _preview_source_space, src_params, {}, false)
		adapter.sample(_preview_source_frame, _preview_source_frame / _preview_source_clip.frames_per_second, src_params)
		var override := {
			"blend_seconds": float(_preview_resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS)),
			"blend_curve": int(_preview_resolved.get("blend_curve", Resolver.FALLBACK_CURVE)),
			"custom_curve": _preview_resolved.get("custom_curve", null),
		}
		adapter.begin_action(_preview_target_clip, _preview_target_space, dst_params, override, true)

	func _seek_preview(seconds: float) -> void:
		if not _preview_available or not is_instance_valid(_preview_viewer) or not is_instance_valid(_preview_viewer.rig):
			return
		_preview_elapsed = clampf(seconds, 0.0, _preview_duration)
		var dst_params := _space_params(_preview_target_space, _preview_target_pos)
		var target_dur := maxf(_preview_target_clip.duration_seconds(), 0.001)
		var sample_time := fposmod(_preview_elapsed, target_dur) if _preview_target_clip.looping else minf(_preview_elapsed, target_dur)
		_preview_viewer.rig.adapter.sample(sample_time * _preview_target_clip.frames_per_second, _preview_elapsed, dst_params)
		_preview_viewer.rig.update_visuals()
		_preview_scrubber.set_value_no_signal(_preview_elapsed)
		var blend_sec := float(_preview_resolved.get("blend_seconds", Resolver.FALLBACK_SECONDS))
		var shown_total := blend_sec if blend_sec > 0.001 else _preview_duration
		_preview_progress_label.text = "%.2fs / %.2fs" % [_preview_elapsed, shown_total]

	func _toggle_preview_play() -> void:
		if not _preview_available:
			return
		if _preview_elapsed >= _preview_duration:
			_seed_preview_pose()
			_seek_preview(0.0)
		_preview_playing = not _preview_playing
		_sync_preview_play_button()

	func _sync_preview_play_button() -> void:
		if is_instance_valid(_preview_play_btn):
			_preview_play_btn.text = "||" if _preview_playing else "▶"

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			if _preview_playing:
				_preview_playing = false
				_sync_preview_play_button()
			return
		if not _preview_available or not _preview_playing:
			return
		var next_t := _preview_elapsed + delta
		if next_t >= _preview_duration:
			if _preview_loop:
				_seed_preview_pose()
				_seek_preview(0.0)
			else:
				_seek_preview(_preview_duration)
				_preview_playing = false
				_sync_preview_play_button()
		else:
			_seek_preview(next_t)

	# -------------------------------------------------------------------------
	# File Dialogs & Prefab Scene Binding
	# -------------------------------------------------------------------------

	func _ensure_file_dialog(existing: FileDialog, mode: FileDialog.FileMode, dlg_title: String, callback: Callable) -> FileDialog:
		if is_instance_valid(existing):
			return existing
		var dlg: FileDialog
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			dlg = EditorFileDialog.new()
			dlg.access = EditorFileDialog.ACCESS_RESOURCES
		else:
			dlg = FileDialog.new()
			dlg.access = FileDialog.ACCESS_RESOURCES
		dlg.file_mode = mode
		dlg.title = dlg_title
		dlg.filters = PackedStringArray(["*.tres ; 动画融合配置表"])
		dlg.file_selected.connect(func(path: String) -> void:
			_reclaim_dialog(dlg)
			callback.call(path))
		dlg.canceled.connect(func() -> void: _reclaim_dialog(dlg))
		add_child(dlg)
		return dlg

	func _popup_dialog(dlg: FileDialog, default_path: String = "") -> void:
		if not is_instance_valid(dlg):
			return
		var host := get_window()
		if is_instance_valid(host) and dlg.get_parent() != host:
			if dlg.get_parent() != null:
				dlg.reparent(host, false)
			else:
				host.add_child(dlg)
		if not default_path.is_empty():
			dlg.current_dir = default_path.get_base_dir()
			dlg.current_file = default_path.get_file()
		dlg.popup_centered_ratio(0.55)

	func _reclaim_dialog(dlg: FileDialog) -> void:
		if not is_instance_valid(dlg) or dlg.is_queued_for_deletion():
			return
		dlg.hide()
		if _disposed or is_queued_for_deletion():
			return
		if dlg.get_parent() != self:
			if dlg.get_parent() != null:
				dlg.reparent(self, false)
			else:
				add_child(dlg)

	func _reclaim_dialogs() -> void:
		for dlg in [_open_config_dialog, _create_config_dialog, _bind_config_dialog]:
			_reclaim_dialog(dlg)

	func _prompt_open_config_file() -> void:
		_open_config_dialog = _ensure_file_dialog(_open_config_dialog, FileDialog.FILE_MODE_OPEN_FILE, "打开动画融合配置 (.tres)", func(path: String) -> void:
			focus_context(null, null, &"", &"", path))
		_popup_dialog(_open_config_dialog, _config_path if not _config_path.is_empty() else "res://data/")

	func _suggested_new_config_path() -> String:
		var char_name := String(_current_target.get("display_name", "Character")).strip_edges()
		if char_name.is_empty():
			char_name = "Character"
		var fsm: Definition = _current_target.get("fsm") as Definition
		if fsm != null and not fsm.resource_path.is_empty() and not fsm.resource_path.contains("::"):
			return fsm.resource_path.get_base_dir().path_join("%s_blend_config.tres" % char_name)
		var scene_path := String(_current_target.get("scene_path", ""))
		if not scene_path.is_empty():
			return scene_path.get_base_dir().path_join("%s_blend_config.tres" % char_name)
		return "res://data/%s_blend_config.tres" % char_name

	func _prompt_create_and_bind_config() -> void:
		_create_config_dialog = _ensure_file_dialog(_create_config_dialog, FileDialog.FILE_MODE_SAVE_FILE, "新建并绑定动画融合表 (.tres)", create_and_bind_config)
		_popup_dialog(_create_config_dialog, _suggested_new_config_path())

	func _prompt_bind_existing_config() -> void:
		_bind_config_dialog = _ensure_file_dialog(_bind_config_dialog, FileDialog.FILE_MODE_OPEN_FILE, "选择已有动画融合表 (.tres)", bind_existing_config)
		_popup_dialog(_bind_config_dialog, _suggested_new_config_path().get_base_dir().path_join(""))

	func _bind_config_to_prefab_scene(scene_path: String, node_path: NodePath, cfg: Config) -> String:
		var edited_root: Node = null
		var open_scenes := PackedStringArray()
		var ei: Object = null
		if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
			ei = Engine.get_singleton(&"EditorInterface")
			if ei != null:
				if ei.has_method(&"get_edited_scene_root"):
					edited_root = ei.call(&"get_edited_scene_root") as Node
				if ei.has_method(&"get_open_scenes"):
					open_scenes = ei.call(&"get_open_scenes")
		if is_instance_valid(edited_root) and edited_root.scene_file_path == scene_path:
			var target_node := edited_root.get_node_or_null(node_path)
			if target_node == null:
				target_node = _find_live_prefab_node(edited_root)
			if target_node == null or not target_node.has_method("get_entity_profile"):
				return "当前场景中未找到对象预制体节点。"
			var live_profile: Profile = target_node.get_entity_profile() as Profile
			if live_profile == null:
				return "对象预制体缺少 EntityProfile。"
			if live_profile.visual_profile == null:
				live_profile.visual_profile = VisualProfile.new()
				live_profile.visual_profile.resource_local_to_scene = true
			live_profile.visual_profile.animation_blend_config = cfg
			if "animation_blend_config" in target_node:
				target_node.set("animation_blend_config", cfg)
			if ei != null and ei.has_method(&"save_scene"):
				var err: int = ei.call(&"save_scene")
				if err != OK:
					return "保存预制体场景失败：" + error_string(err)
			return ""
		if scene_path in open_scenes:
			return "预制体场景「%s」正在后台标签页打开，请先切换并保存该场景后再绑定。" % scene_path.get_file()
		var scene := ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
		if scene == null:
			return "无法加载预制体场景：" + scene_path
		var packed_profile := PrefabBinding.packed_profile(scene, node_path) as Profile
		if packed_profile == null:
			var extracted := _extract_packed_prefab_profile(scene)
			packed_profile = extracted.get("profile") as Profile
		if packed_profile == null:
			return "预制体场景中未找到 entity_profile。"
		if packed_profile.visual_profile == null:
			packed_profile.visual_profile = VisualProfile.new()
			packed_profile.visual_profile.resource_local_to_scene = true
		packed_profile.visual_profile.animation_blend_config = cfg
		var save_err := ResourceSaver.save(scene, scene_path)
		if save_err != OK:
			return "写回预制体场景失败：" + error_string(save_err)
		if ei != null and ei.has_method(&"get_resource_filesystem"):
			var rfs: Object = ei.call(&"get_resource_filesystem")
			if rfs != null and rfs.has_method(&"update_file"):
				rfs.call(&"update_file", scene_path)
		return ""

	# -------------------------------------------------------------------------
	# Helpers
	# -------------------------------------------------------------------------

	func _resolve_for_current(from_key: StringName, to_key: StringName) -> Dictionary:
		if _is_global_mode:
			return Resolver.resolve(from_key, to_key, null, {}, _config)
		return Resolver.resolve(from_key, to_key, _config)

	func _find_rule_index(from_key: StringName, to_key: StringName) -> int:
		if _config == null:
			return -1
		var fn := Rule.normalize_key(from_key)
		var tn := Rule.normalize_key(to_key)
		for i in range(_config.rules.size()):
			var r := _config.rules[i]
			if r != null and r.normalized_from_key() == fn and r.normalized_to_key() == tn:
				return i
		return -1

	static func _pair_key(from_key: StringName, to_key: StringName) -> String:
		return "%s||%s" % [String(Rule.normalize_key(from_key)), String(Rule.normalize_key(to_key))]

	static func _copy_config_into(src: Config, dst: Config) -> void:
		dst.use_default_override = src.use_default_override
		dst.default_blend_seconds = src.default_blend_seconds
		dst.default_blend_curve = src.default_blend_curve
		dst.default_custom_curve = src.default_custom_curve
		dst.rules = src.rules.duplicate()
		dst.emit_changed()

	func _mark_config_modified() -> void:
		if _config != null:
			_config.emit_changed()
		_set_dirty(true)
		if _config != null:
			config_modified.emit(_config_path, _is_global_mode, _config)

	func _set_dirty(value: bool) -> void:
		_dirty = value
		if is_instance_valid(_save_btn):
			_save_btn.text = "保存 *" if _dirty else "保存"
		dirty_changed.emit(_dirty)

	func _set_status(message: String, is_error: bool = false, is_ok: bool = false) -> void:
		if is_instance_valid(_status_label):
			_status_label.text = message
			if is_error:
				_status_label.add_theme_color_override("font_color", WorkspaceTheme.DANGER)
			elif is_ok:
				_status_label.add_theme_color_override("font_color", WorkspaceTheme.TEXT_SECONDARY)
			else:
				_status_label.add_theme_color_override("font_color", WorkspaceTheme.MUTED)
		if is_instance_valid(_status_dot):
			_status_dot.add_theme_color_override("font_color", WorkspaceTheme.DANGER if is_error else (WorkspaceTheme.SUCCESS if is_ok else WorkspaceTheme.MUTED))


# =============================================================================
# Outer Window Wrapper API
# =============================================================================

func _ready() -> void:
	title = "动画融合配置"
	min_size = Vector2i(820, 520)
	if size.x < 820 or size.y < 520:
		size = Vector2i(1120, 680)
	if not close_requested.is_connected(hide):
		close_requested.connect(hide)
	if not window_input.is_connected(_on_window_input):
		window_input.connect(_on_window_input)
	_ensure_panel()


func _ensure_panel() -> void:
	if is_instance_valid(panel):
		return
	panel = AnimationBlendEditorPanel.new()
	panel.external_shortcut_routing = true
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.config_saved.connect(func(p: String, c: Config) -> void: config_saved.emit(p, c))
	panel.config_modified.connect(func(p: String, g: bool, c: Config) -> void: config_modified.emit(p, g, c))
	panel.dirty_changed.connect(func(d: bool) -> void:
		title = "动画融合配置 *" if d else "动画融合配置"
		dirty_changed.emit(d))
	add_child(panel)


func focus_context(
	visual_profile: VisualProfile = null,
	fsm: Definition = null,
	from_key: StringName = &"",
	to_key: StringName = &"",
	config_path: String = ""
) -> void:
	_ensure_panel()
	panel.focus_context(visual_profile, fsm, from_key, to_key, config_path)


func save_current() -> bool:
	_ensure_panel()
	return panel.save_current()


func is_dirty() -> bool:
	_ensure_panel()
	return panel.is_dirty()


func set_view_mode(mode: StringName) -> void:
	_ensure_panel()
	panel.set_view_mode(mode)


func current_config() -> Config:
	_ensure_panel()
	return panel.current_config()


func handle_shortcut(event: InputEventKey) -> bool:
	_ensure_panel()
	return panel.handle_shortcut(event)


func _on_window_input(event: InputEvent) -> void:
	if event is InputEventKey and is_instance_valid(panel) and panel.handle_shortcut(event as InputEventKey):
		set_input_as_handled()
