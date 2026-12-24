@tool
extends RefCounted
## ProjectX "Neutral Charcoal Refined + Godot-Native Blue" workspace theme (PALETTE_REVISION = 7).
## Matte neutral charcoal elevation hierarchy with crisp hairline borders and Godot-native blue
## interactive accents, usable in both the Godot editor and headless/standalone previews.

const PALETTE_REVISION := 7

# Elevation surfaces (deepest -> highest)
const BG_DEEP := Color("141517")
const BG := Color("1a1b1e")
const PREVIEW_BG := Color("141517")
const INPUT_BG := Color("16171a")
const SURFACE := Color("1e2024")
const DRAWER_BG := Color("24262b")
const SURFACE_ELEVATED := Color("24262b")
const SURFACE_HOVER := Color("2a2d34")
const HEADER_FILL := Color("24262b")
const HEADER_DIVIDER := Color("2c2f36")
const INNER_HIGHLIGHT := Color(1.0, 1.0, 1.0, 0.05)

# Borders & hairlines
const BORDER_SUBTLE := Color("2c2f36")
const LINE := Color("2c2f36")
const BORDER_STRONG := Color("3b3f48")
const NODE_EDGE := Color("121316")
const CASING := Color("111214")
const WINDOW_RIM := Color("3b3f48")
const WINDOW_RIM_FOCUS := Color("3a76a8")

# Typography scale
const FONT_CAPTION := 11
const FONT_BODY := 12
const FONT_HEADING := 13
const FONT_TITLE := 14

# Typography
const TEXT := Color("ecedf0")
const TEXT_SECONDARY := Color("9ba1ae")
const MUTED := Color("8d95a5")
const DISABLED := Color("5c6270")

# Brand & semantic accents (Godot-Native Blue)
const ACCENT := Color("5ea8e5")
const ACCENT_GLOW := Color("76b8ee")
const ACCENT_FILL := Color("3a76a8")
const ACCENT_FILL_HOVER := Color("4886b9")
const ACCENT_BG := Color("192a3b")
const ACCENT_SOFT := Color(0.369, 0.659, 0.898, 0.20)
const SUCCESS := Color("34d399")
const SUCCESS_SOFT := Color("142b24")
const WARNING := Color("fbbf24")
const WARNING_SOFT := Color("2d2414")
const AMBER := Color("fbbf24")
const DANGER := Color("f87171")
const DANGER_SOFT := Color("331b1e")
const CLOSE_HOVER := Color("c42b1c")
const PURPLE := Color("9b8afb")
const SAGE := Color("34d399")
const TAG := Color("94a3b8")

# FSM node types & header tints
const FSM_STATE := Color("5b9bd5")
const FSM_STATE_HDR := Color("1b2734")
const FSM_BLEND := Color("2ec4a6")
const FSM_BLEND_HDR := Color("162926")
const FSM_ALIAS := Color("e5a93b")
const FSM_ALIAS_HDR := Color("2a2316")
const FSM_CONDUIT := Color("9b8afb")
const FSM_CONDUIT_HDR := Color("221f35")

# Blueprint node categories (calm studio midpoint) & header tints
const BP_EVENT := Color("d96b75")
const BP_EVENT_HDR := Color("3a2227")
const BP_CONTROL := Color("5ea8e5")
const BP_CONTROL_HDR := Color("1e3245")
const BP_VARIABLE := Color("9b8afb")
const BP_VARIABLE_HDR := Color("221f35")
const BP_DATA := Color("38b89e")
const BP_DATA_HDR := Color("1a332f")
const BP_BUSINESS := Color("d99e38")
const BP_BUSINESS_HDR := Color("362b1a")

# Blueprint pin types (crisp softened solid)
const PIN_EXEC := Color("ecedf0")
const PIN_BOOL := Color("e86e75")
const PIN_INT := Color("3bc4a8")
const PIN_FLOAT := Color("4cd696")
const PIN_STRING := Color("d97ce8")
const PIN_VECTOR2 := Color("e8b848")
const PIN_VECTOR3 := Color("eb9648")
const PIN_UNRESOLVED := Color("6b7280")

# Timeline track categories
const TRACK_STATE := Color("34d399")
const TRACK_BEHAVIOR := Color("e5a93b")
const TRACK_TAG := Color("94a3b8")
const TRACK_BLUEPRINT := Color("9b8afb")

# Wires & cards
const WIRE := Color("525866")
const WIRE_HOVER := Color("9ba1ae")
const CARD_BG := Color("1e2024")

# Rows, headers, grids & timeline T2 soft-pill fills
const ROW := Color("17181b")
const ROW_ALT := Color("1a1c20")
const ROW_ACTIVE := Color("1d242e")
const HEADER := Color("1e2024")
const HEADER_ALT := Color("222429")
const HEADER_ACTIVE := Color("1d242e")
const HEADER_HOVER := Color("2a2d34")
const GRID := Color("22242a")
const GRID_MINOR := Color("1a1c20")
const STATE_FILL := Color("1e362b")
const BEHAVIOR_FILL := Color("382b19")
const TAG_FILL := Color("262a33")
const BLUEPRINT_FILL := Color("2d2542")
const ANIM_CLIP_FILL := Color("232934")
const OUT_OF_RANGE_BG := Color("111214")
const CONFLICT := Color("f87171")

# Corner radii
const RADIUS_SM := 4
const RADIUS_MD := 5
const RADIUS_LG := 6
const NODE_RADIUS := 5

static var _shared: Theme
static var _mono_font: Font
static var _semibold_cache: Dictionary = {}
static var _vignette_tex: Texture2D
static var _toggle_icons: Dictionary = {}


static func pin_color(type: int) -> Color:
	match type:
		TYPE_BOOL: return PIN_BOOL
		TYPE_INT: return PIN_INT
		TYPE_FLOAT: return PIN_FLOAT
		TYPE_STRING: return PIN_STRING
		TYPE_VECTOR2: return PIN_VECTOR2
		TYPE_VECTOR3: return PIN_VECTOR3
	return PIN_UNRESOLVED


static func fsm_color(category: String) -> Color:
	match category:
		"state": return FSM_STATE
		"blend": return FSM_BLEND
		"alias": return FSM_ALIAS
		"conduit": return FSM_CONDUIT
	return FSM_STATE


static func bp_color(category: String) -> Color:
	match category:
		"event": return BP_EVENT
		"control": return BP_CONTROL
		"variable": return BP_VARIABLE
		"data": return BP_DATA
		"business": return BP_BUSINESS
	return BP_DATA


static func header_tint_for_category(category: String) -> Color:
	match category.to_lower():
		"state", "fsm_state": return FSM_STATE_HDR
		"blend", "fsm_blend": return FSM_BLEND_HDR
		"alias", "fsm_alias": return FSM_ALIAS_HDR
		"conduit", "fsm_conduit": return FSM_CONDUIT_HDR
		"event", "bp_event": return BP_EVENT_HDR
		"control", "bp_control": return BP_CONTROL_HDR
		"variable", "bp_variable": return BP_VARIABLE_HDR
		"data", "bp_data": return BP_DATA_HDR
		"business", "bp_business": return BP_BUSINESS_HDR
	return HEADER_FILL


static func _editor_theme() -> Theme:
	if Engine.is_editor_hint() and Engine.has_singleton(&"EditorInterface"):
		var iface: Object = Engine.get_singleton(&"EditorInterface")
		if iface != null and iface.has_method(&"get_editor_theme"):
			return iface.call(&"get_editor_theme") as Theme
	return null


static func _editor_theme_font(candidates: Array[StringName]) -> Font:
	var editor_theme := _editor_theme()
	if editor_theme == null:
		return null
	var available := PackedStringArray(editor_theme.get_font_list(&"EditorFonts"))
	for font_name in candidates:
		if String(font_name) in available:
			var font := editor_theme.get_font(font_name, &"EditorFonts")
			if font != null:
				return font
	return null


static func ui_font() -> Font:
	var font := _editor_theme_font([&"main"])
	return font if font != null else ThemeDB.fallback_font


static func ui_bold_font() -> Font:
	var font := _editor_theme_font([&"bold", &"title"])
	if font != null:
		return font
	return _synthetic_semibold(ui_font())


static func mono_font() -> Font:
	var font := _editor_theme_font([&"source", &"output_source"])
	if font != null:
		return font
	if _mono_font == null:
		var sys := SystemFont.new()
		sys.font_names = PackedStringArray(["Cascadia Code", "JetBrains Mono", "Consolas", "Courier New", "monospace"])
		_mono_font = sys
	return _mono_font


static func semibold_font(base: Font = null) -> Font:
	var font := _editor_theme_font([&"bold", &"title"])
	if font != null:
		return font
	var source: Font = base if base != null else ui_font()
	return _synthetic_semibold(source)


static func _synthetic_semibold(source: Font) -> Font:
	var key := source.get_instance_id() if source != null else 0
	if _semibold_cache.has(key):
		return _semibold_cache[key]
	var variation := FontVariation.new()
	variation.base_font = source
	variation.variation_embolden = 0.3
	_semibold_cache[key] = variation
	return variation


static func vignette_texture() -> Texture2D:
	if _vignette_tex == null:
		var grad := Gradient.new()
		grad.offsets = PackedFloat32Array([0.0, 0.56, 1.0])
		grad.colors = PackedColorArray([Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.35)])
		var tex := GradientTexture2D.new()
		tex.gradient = grad
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(1.0, 1.0)
		tex.width = 256
		tex.height = 256
		_vignette_tex = tex
	return _vignette_tex


static func workspace() -> Theme:
	if _shared != null and _shared.get_meta(&"timeline_palette_revision", 0) == PALETTE_REVISION:
		return _shared
	# Reconfigure the same Theme after script reload so existing Controls update.
	var result := _shared if _shared != null else Theme.new()
	result.default_font = ui_font()
	result.default_font_size = FONT_BODY

	var title_font := ui_bold_font()

	# --- Labels & Typography Variations ---
	result.set_color("font_color", "Label", TEXT)
	result.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0))

	result.set_type_variation("TimelineTitle", "Label")
	result.set_font("font", "TimelineTitle", title_font)
	result.set_font_size("font_size", "TimelineTitle", FONT_TITLE)
	result.set_color("font_color", "TimelineTitle", TEXT)

	result.set_type_variation("TimelineMutedLabel", "Label")
	result.set_font_size("font_size", "TimelineMutedLabel", FONT_CAPTION)
	result.set_color("font_color", "TimelineMutedLabel", MUTED)

	result.set_type_variation("SectionTitle", "Label")
	result.set_font("font", "SectionTitle", title_font)
	result.set_font_size("font_size", "SectionTitle", FONT_HEADING)
	result.set_color("font_color", "SectionTitle", TEXT)

	result.set_type_variation("PanelHeading", "Label")
	result.set_font("font", "PanelHeading", title_font)
	result.set_font_size("font_size", "PanelHeading", FONT_HEADING)
	result.set_color("font_color", "PanelHeading", TEXT)

	# --- Buttons & Variations ---
	result.set_color("font_color", "Button", TEXT)
	result.set_color("font_hover_color", "Button", Color("ffffff"))
	result.set_color("font_hover_pressed_color", "Button", Color("ffffff"))
	result.set_color("font_pressed_color", "Button", ACCENT_GLOW)
	result.set_color("font_focus_color", "Button", TEXT)
	result.set_color("font_disabled_color", "Button", DISABLED)
	result.set_constant("h_separation", "Button", 6)
	result.set_stylebox("normal", "Button", surface(SURFACE_ELEVATED, BORDER_STRONG, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("hover", "Button", surface(SURFACE_HOVER, BORDER_STRONG, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("pressed", "Button", surface(ACCENT_BG, ACCENT, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("disabled", "Button", surface(SURFACE, BORDER_SUBTLE, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("focus", "Button", surface(Color(0, 0, 0, 0), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.7), RADIUS_SM, Vector2.ZERO))

	result.set_type_variation("TimelinePrimaryButton", "Button")
	result.set_color("font_color", "TimelinePrimaryButton", Color("ffffff"))
	result.set_color("font_hover_color", "TimelinePrimaryButton", Color("ffffff"))
	result.set_color("font_pressed_color", "TimelinePrimaryButton", Color("ffffff"))
	result.set_color("font_hover_pressed_color", "TimelinePrimaryButton", Color("ffffff"))
	result.set_color("font_focus_color", "TimelinePrimaryButton", Color("ffffff"))
	result.set_color("font_disabled_color", "TimelinePrimaryButton", DISABLED)
	result.set_stylebox("normal", "TimelinePrimaryButton", surface(ACCENT_FILL, ACCENT_FILL, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("hover", "TimelinePrimaryButton", surface(ACCENT_FILL_HOVER, ACCENT, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("pressed", "TimelinePrimaryButton", surface(ACCENT_FILL.darkened(0.12), ACCENT, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("disabled", "TimelinePrimaryButton", surface(SURFACE, BORDER_SUBTLE, RADIUS_SM, Vector2(10, 4)))

	result.set_type_variation("TimelineQuietButton", "Button")
	result.set_color("font_color", "TimelineQuietButton", TEXT_SECONDARY)
	result.set_color("font_hover_color", "TimelineQuietButton", TEXT)
	result.set_color("font_pressed_color", "TimelineQuietButton", ACCENT_GLOW)
	result.set_color("font_disabled_color", "TimelineQuietButton", DISABLED)
	result.set_stylebox("normal", "TimelineQuietButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(9, 4)))
	result.set_stylebox("hover", "TimelineQuietButton", surface(SURFACE_HOVER, BORDER_SUBTLE, RADIUS_SM, Vector2(9, 4)))
	result.set_stylebox("pressed", "TimelineQuietButton", surface(ACCENT_BG, ACCENT, RADIUS_SM, Vector2(9, 4)))
	result.set_stylebox("disabled", "TimelineQuietButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(9, 4)))

	result.set_type_variation("ToolbarButton", "Button")
	result.set_color("font_color", "ToolbarButton", TEXT_SECONDARY)
	result.set_color("font_hover_color", "ToolbarButton", TEXT)
	result.set_color("font_pressed_color", "ToolbarButton", ACCENT_GLOW)
	result.set_color("font_disabled_color", "ToolbarButton", DISABLED)
	result.set_stylebox("normal", "ToolbarButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("hover", "ToolbarButton", surface(SURFACE_HOVER, BORDER_SUBTLE, RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("pressed", "ToolbarButton", surface(ACCENT_BG, ACCENT, RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("disabled", "ToolbarButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(8, 4)))

	result.set_type_variation("DangerButton", "Button")
	result.set_color("font_color", "DangerButton", DANGER)
	result.set_color("font_hover_color", "DangerButton", Color("ffffff"))
	result.set_color("font_pressed_color", "DangerButton", Color("ffffff"))
	result.set_color("font_disabled_color", "DangerButton", DISABLED)
	result.set_stylebox("normal", "DangerButton", surface(DANGER_SOFT, Color(DANGER.r, DANGER.g, DANGER.b, 0.42), RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("hover", "DangerButton", surface(Color("4c2024"), DANGER, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("pressed", "DangerButton", surface(Color("66262b"), DANGER, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("disabled", "DangerButton", surface(SURFACE, BORDER_SUBTLE, RADIUS_SM, Vector2(10, 4)))

	# --- MenuButton & OptionButton ---
	result.set_color("font_color", "MenuButton", TEXT_SECONDARY)
	result.set_color("font_hover_color", "MenuButton", TEXT)
	result.set_color("font_pressed_color", "MenuButton", ACCENT_GLOW)
	result.set_color("font_disabled_color", "MenuButton", DISABLED)
	result.set_stylebox("normal", "MenuButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("hover", "MenuButton", surface(SURFACE_HOVER, BORDER_SUBTLE, RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("pressed", "MenuButton", surface(ACCENT_BG, ACCENT, RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("disabled", "MenuButton", surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("focus", "MenuButton", surface(Color(0, 0, 0, 0), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.65), RADIUS_SM, Vector2.ZERO))

	result.set_color("font_color", "OptionButton", TEXT)
	result.set_color("font_hover_color", "OptionButton", Color("ffffff"))
	result.set_color("font_pressed_color", "OptionButton", ACCENT_GLOW)
	result.set_color("font_disabled_color", "OptionButton", MUTED)
	result.set_constant("arrow_margin", "OptionButton", 8)
	result.set_stylebox("normal", "OptionButton", surface(INPUT_BG, BORDER_SUBTLE, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("hover", "OptionButton", surface(SURFACE_ELEVATED, BORDER_STRONG, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("pressed", "OptionButton", surface(ACCENT_BG, ACCENT, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("disabled", "OptionButton", surface(BG, BORDER_SUBTLE, RADIUS_SM, Vector2(10, 4)))
	result.set_stylebox("focus", "OptionButton", surface(Color(0, 0, 0, 0), ACCENT, RADIUS_SM, Vector2.ZERO))

	# --- CheckBox & CheckButton ---
	for toggle_type in ["CheckBox", "CheckButton"]:
		result.set_color("font_color", toggle_type, TEXT_SECONDARY)
		result.set_color("font_hover_color", toggle_type, TEXT)
		result.set_color("font_pressed_color", toggle_type, TEXT)
		result.set_color("font_hover_pressed_color", toggle_type, Color("ffffff"))
		result.set_color("font_disabled_color", toggle_type, DISABLED)
		result.set_constant("h_separation", toggle_type, 6)
		result.set_stylebox("normal", toggle_type, surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(4, 3)))
		result.set_stylebox("hover", toggle_type, surface(Color(1, 1, 1, 0.04), Color(0, 0, 0, 0), RADIUS_SM, Vector2(4, 3)))
		result.set_stylebox("pressed", toggle_type, surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(4, 3)))
		result.set_stylebox("hover_pressed", toggle_type, surface(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), RADIUS_SM, Vector2(4, 3)))
		result.set_stylebox("disabled", toggle_type, surface(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_SM, Vector2(4, 3)))
		result.set_stylebox("focus", toggle_type, surface(Color(0, 0, 0, 0), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.55), RADIUS_SM, Vector2.ZERO))

	var toggle_on := _toggle_switch_icon(true, false)
	var toggle_off := _toggle_switch_icon(false, false)
	var toggle_on_dis := _toggle_switch_icon(true, true)
	var toggle_off_dis := _toggle_switch_icon(false, true)
	result.set_icon("checked", "CheckButton", toggle_on)
	result.set_icon("unchecked", "CheckButton", toggle_off)
	result.set_icon("checked_disabled", "CheckButton", toggle_on_dis)
	result.set_icon("unchecked_disabled", "CheckButton", toggle_off_dis)
	result.set_icon("checked_mirrored", "CheckButton", toggle_on)
	result.set_icon("unchecked_mirrored", "CheckButton", toggle_off)
	result.set_icon("checked_disabled_mirrored", "CheckButton", toggle_on_dis)
	result.set_icon("unchecked_disabled_mirrored", "CheckButton", toggle_off_dis)

	# --- Text Inputs: LineEdit, TextEdit, SpinBox ---
	var input_normal := input_surface(false)
	var input_focus := input_surface(true)
	var input_readonly := surface(BG, BORDER_SUBTLE, RADIUS_SM, Vector2(10, 4))
	var selection_tint := Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.30)

	for text_type in ["LineEdit", "TextEdit"]:
		result.set_color("font_color", text_type, TEXT)
		result.set_color("font_placeholder_color", text_type, MUTED)
		result.set_color("font_readonly_color", text_type, TEXT_SECONDARY)
		result.set_color("caret_color", text_type, ACCENT_GLOW)
		result.set_color("selection_color", text_type, selection_tint)
		result.set_stylebox("normal", text_type, input_normal)
		result.set_stylebox("focus", text_type, input_focus)
		result.set_stylebox("read_only", text_type, input_readonly)

	result.set_stylebox("up_background", "SpinBox", surface(SURFACE, Color.TRANSPARENT, 3, Vector2(3, 1)))
	result.set_stylebox("up_background_hovered", "SpinBox", surface(SURFACE_HOVER, Color.TRANSPARENT, 3, Vector2(3, 1)))
	result.set_stylebox("up_background_pressed", "SpinBox", surface(SURFACE_HOVER, ACCENT, 3, Vector2(3, 1)))
	result.set_stylebox("down_background", "SpinBox", surface(SURFACE, Color.TRANSPARENT, 3, Vector2(3, 1)))
	result.set_stylebox("down_background_hovered", "SpinBox", surface(SURFACE_HOVER, Color.TRANSPARENT, 3, Vector2(3, 1)))
	result.set_stylebox("down_background_pressed", "SpinBox", surface(SURFACE_HOVER, ACCENT, 3, Vector2(3, 1)))

	# --- PanelContainer & Card/Toolbar Variations ---
	result.set_stylebox("panel", "PanelContainer", StyleBoxEmpty.new())

	result.set_type_variation("SurfaceCard", "PanelContainer")
	result.set_stylebox("panel", "SurfaceCard", card_surface())

	result.set_type_variation("ToolbarStrip", "PanelContainer")
	result.set_stylebox("panel", "ToolbarStrip", toolbar_strip_surface(SURFACE, BORDER_SUBTLE, Vector2(8, 4)))

	# --- PopupMenu ---
	result.set_color("font_color", "PopupMenu", TEXT)
	result.set_color("font_hover_color", "PopupMenu", Color("ffffff"))
	result.set_color("font_disabled_color", "PopupMenu", DISABLED)
	result.set_color("font_accelerator_color", "PopupMenu", MUTED)
	result.set_color("font_separator_color", "PopupMenu", MUTED)
	result.set_constant("v_separation", "PopupMenu", 6)
	result.set_constant("h_separation", "PopupMenu", 8)
	result.set_constant("item_start_padding", "PopupMenu", 8)
	result.set_constant("item_end_padding", "PopupMenu", 10)
	result.set_stylebox("panel", "PopupMenu", elevated_popup_surface(SURFACE_ELEVATED, BORDER_STRONG, RADIUS_MD, Vector2(6, 6)))
	result.set_stylebox("hover", "PopupMenu", surface(ACCENT_BG, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45), RADIUS_SM, Vector2(6, 4)))
	var popup_sep := StyleBoxLine.new()
	popup_sep.color = BORDER_SUBTLE
	popup_sep.thickness = 1
	popup_sep.grow_begin = -4.0
	popup_sep.grow_end = -4.0
	result.set_stylebox("separator", "PopupMenu", popup_sep)
	result.set_stylebox("labeled_separator_left", "PopupMenu", popup_sep)
	result.set_stylebox("labeled_separator_right", "PopupMenu", popup_sep)

	# --- TooltipPanel & TooltipLabel ---
	result.set_stylebox("panel", "TooltipPanel", elevated_popup_surface(SURFACE_ELEVATED, BORDER_STRONG, RADIUS_MD, Vector2(10, 6)))
	result.set_color("font_color", "TooltipLabel", TEXT)
	result.set_color("font_shadow_color", "TooltipLabel", Color(0, 0, 0, 0))
	result.set_font_size("font_size", "TooltipLabel", 12)

	# --- GraphEdit ---
	result.set_stylebox("panel", "GraphEdit", flat_surface(BG_DEEP))
	result.set_stylebox("panel_focus", "GraphEdit", flat_surface(BG_DEEP))
	result.set_color("grid_major", "GraphEdit", GRID)
	result.set_color("grid_minor", "GraphEdit", GRID_MINOR)
	result.set_color("selection_fill", "GraphEdit", ACCENT_SOFT)
	result.set_color("selection_stroke", "GraphEdit", ACCENT)
	result.set_color("activity", "GraphEdit", SUCCESS)
	result.set_color("connection_rim_color", "GraphEdit", CASING)
	result.set_color("connection_hover_tint_color", "GraphEdit", ACCENT_GLOW)
	result.set_color("connection_valid_target_tint_color", "GraphEdit", ACCENT)
	result.set_stylebox("menu_panel", "GraphEdit", elevated_popup_surface(SURFACE, BORDER_SUBTLE, RADIUS_MD, Vector2(8, 4)))

	# --- TabContainer & TabBar (inner panels such as EntityMonitor) ---
	var inner_tab_selected := StyleBoxFlat.new()
	inner_tab_selected.bg_color = SURFACE
	inner_tab_selected.border_color = ACCENT_FILL
	inner_tab_selected.border_width_top = 2
	inner_tab_selected.border_width_left = 0
	inner_tab_selected.border_width_right = 0
	inner_tab_selected.border_width_bottom = 0
	inner_tab_selected.corner_radius_top_left = RADIUS_SM
	inner_tab_selected.corner_radius_top_right = RADIUS_SM
	inner_tab_selected.content_margin_left = 12
	inner_tab_selected.content_margin_right = 12
	inner_tab_selected.content_margin_top = 5
	inner_tab_selected.content_margin_bottom = 5

	var inner_tab_unselected := surface(Color.TRANSPARENT, Color.TRANSPARENT, RADIUS_SM, Vector2(12, 5))
	var inner_tab_hovered := surface(Color(1.0, 1.0, 1.0, 0.04), Color.TRANSPARENT, RADIUS_SM, Vector2(12, 5))

	var inner_tabbar_bg := StyleBoxFlat.new()
	inner_tabbar_bg.bg_color = BG_DEEP
	inner_tabbar_bg.border_color = BORDER_SUBTLE
	inner_tabbar_bg.border_width_bottom = 1
	inner_tabbar_bg.content_margin_left = 4
	inner_tabbar_bg.content_margin_right = 4
	inner_tabbar_bg.content_margin_top = 3

	for tab_type in ["TabContainer", "TabBar"]:
		result.set_color("font_selected_color", tab_type, TEXT)
		result.set_color("font_unselected_color", tab_type, MUTED)
		result.set_color("font_hovered_color", tab_type, TEXT_SECONDARY)
		result.set_color("font_disabled_color", tab_type, DISABLED)
		result.set_stylebox("tab_selected", tab_type, inner_tab_selected)
		result.set_stylebox("tab_unselected", tab_type, inner_tab_unselected)
		result.set_stylebox("tab_hovered", tab_type, inner_tab_hovered)
		result.set_stylebox("tab_focus", tab_type, StyleBoxEmpty.new())
	result.set_stylebox("panel", "TabContainer", flat_surface(SURFACE))
	result.set_stylebox("tabbar_background", "TabContainer", inner_tabbar_bg)

	# --- Tree ---
	result.set_color("font_color", "Tree", TEXT)
	result.set_color("font_selected_color", "Tree", Color("ffffff"))
	result.set_color("title_button_color", "Tree", TEXT_SECONDARY)
	result.set_color("guide_color", "Tree", Color(BORDER_SUBTLE.r, BORDER_SUBTLE.g, BORDER_SUBTLE.b, 0.55))
	result.set_color("relationship_line_color", "Tree", BORDER_SUBTLE)
	result.set_color("parent_hl_line_color", "Tree", BORDER_STRONG)
	result.set_color("children_hl_line_color", "Tree", BORDER_SUBTLE)
	result.set_color("drop_position_color", "Tree", ACCENT)
	result.set_constant("v_separation", "Tree", 5)
	result.set_constant("h_separation", "Tree", 6)
	result.set_constant("item_margin", "Tree", 12)
	result.set_stylebox("panel", "Tree", surface(BG, BORDER_SUBTLE, RADIUS_SM, Vector2(4, 4)))
	result.set_stylebox("focus", "Tree", surface(Color(0, 0, 0, 0), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45), RADIUS_SM, Vector2.ZERO))
	result.set_stylebox("selected", "Tree", surface(ACCENT_SOFT, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45), RADIUS_SM, Vector2(4, 2)))
	result.set_stylebox("selected_focus", "Tree", surface(ACCENT_SOFT, ACCENT, RADIUS_SM, Vector2(4, 2)))
	result.set_stylebox("hovered", "Tree", surface(Color(1.0, 1.0, 1.0, 0.04), Color.TRANSPARENT, RADIUS_SM, Vector2(4, 2)))
	result.set_stylebox("title_button_normal", "Tree", surface(SURFACE, BORDER_SUBTLE, 0, Vector2(8, 5)))
	result.set_stylebox("title_button_hover", "Tree", surface(SURFACE_ELEVATED, BORDER_SUBTLE, 0, Vector2(8, 5)))
	result.set_stylebox("title_button_pressed", "Tree", surface(SURFACE_HOVER, BORDER_STRONG, 0, Vector2(8, 5)))

	# --- ItemList ---
	result.set_color("font_color", "ItemList", TEXT)
	result.set_color("font_hovered_color", "ItemList", Color("ffffff"))
	result.set_color("font_selected_color", "ItemList", Color("ffffff"))
	result.set_color("guide_color", "ItemList", Color(BORDER_SUBTLE.r, BORDER_SUBTLE.g, BORDER_SUBTLE.b, 0.35))
	result.set_constant("v_separation", "ItemList", 6)
	result.set_constant("h_separation", "ItemList", 8)
	result.set_stylebox("panel", "ItemList", surface(BG, BORDER_SUBTLE, RADIUS_SM, Vector2(6, 6)))
	result.set_stylebox("focus", "ItemList", surface(Color(0, 0, 0, 0), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45), RADIUS_SM, Vector2.ZERO))
	result.set_stylebox("selected", "ItemList", surface(ACCENT_SOFT, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45), RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("selected_focus", "ItemList", surface(ACCENT_SOFT, ACCENT, RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("hovered", "ItemList", surface(Color(1.0, 1.0, 1.0, 0.04), Color.TRANSPARENT, RADIUS_SM, Vector2(8, 4)))
	result.set_stylebox("cursor", "ItemList", StyleBoxEmpty.new())
	result.set_stylebox("cursor_unfocused", "ItemList", StyleBoxEmpty.new())

	# --- ProgressBar ---
	result.set_color("font_color", "ProgressBar", TEXT)
	result.set_stylebox("background", "ProgressBar", surface(INPUT_BG, BORDER_SUBTLE, RADIUS_SM, Vector2.ZERO))
	result.set_stylebox("fill", "ProgressBar", surface(ACCENT, Color.TRANSPARENT, RADIUS_SM, Vector2.ZERO))

	# --- ScrollContainer & Slim Modern ScrollBars ---
	result.set_stylebox("panel", "ScrollContainer", surface(BG, Color.TRANSPARENT, 0, Vector2.ZERO))
	for bar_type in ["HScrollBar", "VScrollBar"]:
		var track := surface(Color(0, 0, 0, 0), Color.TRANSPARENT, RADIUS_SM, Vector2(3, 3))
		result.set_stylebox("scroll", bar_type, track)
		result.set_stylebox("scroll_focus", bar_type, track)
		result.set_stylebox("grabber", bar_type, surface(Color("343840"), Color.TRANSPARENT, RADIUS_SM, Vector2(3, 3)))
		result.set_stylebox("grabber_highlight", bar_type, surface(Color("464b56"), Color.TRANSPARENT, RADIUS_SM, Vector2(3, 3)))
		result.set_stylebox("grabber_pressed", bar_type, surface(ACCENT_FILL, Color.TRANSPARENT, RADIUS_SM, Vector2(3, 3)))

	# --- Separators ---
	var v_sep := StyleBoxLine.new()
	v_sep.color = BORDER_SUBTLE
	v_sep.thickness = 1
	v_sep.vertical = true
	result.set_stylebox("separator", "VSeparator", v_sep)
	result.set_constant("separation", "VSeparator", 8)

	var h_sep := StyleBoxLine.new()
	h_sep.color = BORDER_SUBTLE
	h_sep.thickness = 1
	h_sep.vertical = false
	result.set_stylebox("separator", "HSeparator", h_sep)
	result.set_constant("separation", "HSeparator", 6)

	# --- SplitContainers (slim gutters) ---
	var split_bg := flat_surface(BG_DEEP)
	result.set_constant("separation", "HSplitContainer", 1)
	result.set_constant("separation", "VSplitContainer", 1)
	result.set_stylebox("split_bar_background", "HSplitContainer", split_bg)
	result.set_stylebox("split_bar_background", "VSplitContainer", split_bg)
	result.set_icon("grabber", "HSplitContainer", _h_divider_icon())
	result.set_icon("grabber", "VSplitContainer", _v_divider_icon())

	result.set_meta(&"timeline_palette_revision", PALETTE_REVISION)
	_shared = result
	return result


static func surface(background: Color, border: Color, radius: int = RADIUS_MD, padding: Vector2 = Vector2.ZERO, border_width: int = 1, shadow_size: int = 0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(border_width if border.a > 0.0 else 0)
	style.set_corner_radius_all(radius)
	style.content_margin_left = padding.x
	style.content_margin_right = padding.x
	style.content_margin_top = padding.y
	style.content_margin_bottom = padding.y
	if shadow_size > 0:
		style.shadow_size = shadow_size
		style.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
		style.shadow_offset = Vector2(0, 4)
	return style


static func card_surface(background: Color = SURFACE, border: Color = BORDER_SUBTLE, padding: Vector2 = Vector2(12, 10)) -> StyleBoxFlat:
	return surface(background, border, RADIUS_MD, padding)


static func toolbar_strip_surface(background: Color = SURFACE, border_bottom: Color = BORDER_SUBTLE, padding: Vector2 = Vector2(8, 4)) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border_bottom
	style.border_width_left = 0
	style.border_width_right = 0
	style.border_width_top = 0
	style.border_width_bottom = 1 if border_bottom.a > 0.0 else 0
	style.set_corner_radius_all(0)
	style.content_margin_left = padding.x
	style.content_margin_right = padding.x
	style.content_margin_top = padding.y
	style.content_margin_bottom = padding.y
	return style


static func pill_surface(background: Color = SURFACE_ELEVATED, border: Color = BORDER_SUBTLE, padding: Vector2 = Vector2(10, 4)) -> StyleBoxFlat:
	return surface(background, border, RADIUS_LG, padding)


static func input_surface(focused: bool = false, padding: Vector2 = Vector2(10, 4)) -> StyleBoxFlat:
	if focused:
		return surface(INPUT_BG, ACCENT, RADIUS_SM, padding)
	return surface(INPUT_BG, BORDER_SUBTLE, RADIUS_SM, padding)


static func flat_surface(background: Color = BG, padding: Vector2 = Vector2.ZERO) -> StyleBoxFlat:
	return surface(background, Color.TRANSPARENT, 0, padding)


static func elevated_popup_surface(background: Color = SURFACE_ELEVATED, border: Color = BORDER_STRONG, radius: int = RADIUS_MD, padding: Vector2 = Vector2(6, 6)) -> StyleBoxFlat:
	return surface(background, border, radius, padding, 1, 12)


static func recessed_list_surface(radius: int = RADIUS_MD, pad: Vector2 = Vector2.ZERO) -> StyleBoxFlat:
	return surface(INPUT_BG, BORDER_SUBTLE, radius, pad, 1)


static func tonal_footer_surface(pad: Vector2 = Vector2(12, 10)) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color("1b1d21")
	style.border_color = BORDER_SUBTLE
	style.border_width_top = 1
	style.border_width_left = 0
	style.border_width_right = 0
	style.border_width_bottom = 0
	style.corner_radius_top_left = 0
	style.corner_radius_top_right = 0
	style.corner_radius_bottom_left = RADIUS_MD
	style.corner_radius_bottom_right = RADIUS_MD
	style.content_margin_left = pad.x
	style.content_margin_right = pad.x
	style.content_margin_top = pad.y
	style.content_margin_bottom = pad.y
	return style


static func soft_pill_surface(bg: Color, border: Color = Color.TRANSPARENT, pad: Vector2 = Vector2(8, 2)) -> StyleBoxFlat:
	return surface(bg, border, RADIUS_SM, pad, 1)


static func keycap_surface(conflict: bool = false) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = WARNING_SOFT if conflict else SURFACE_ELEVATED
	style.border_color = WARNING if conflict else BORDER_STRONG
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 2
	style.set_corner_radius_all(RADIUS_SM)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	return style


static func _toggle_switch_icon(checked: bool, disabled: bool) -> Texture2D:
	var key := "%s_%s" % [str(checked), str(disabled)]
	if _toggle_icons.has(key):
		return _toggle_icons[key]
	var w := 30
	var h := 16
	var image := Image.create(w, h, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var track_bg := ACCENT_FILL if checked else Color("2c2f36")
	var track_border := ACCENT if checked else Color("3b3f48")
	var thumb_col := Color("ecedf0") if checked else Color("9ba1ae")
	if disabled:
		track_bg = Color("24262b")
		track_border = Color("2c2f36")
		thumb_col = Color("5c6270")
	var r := 7.0
	var cy := 7.5
	var left_cx := 7.5
	var right_cx := float(w) - 8.5
	var thumb_cx := right_cx if checked else left_cx
	var thumb_r := 5.0
	for y in range(h):
		for x in range(w):
			var px := float(x) + 0.5
			var py := float(y) + 0.5
			var clamped_x := clampf(px, left_cx, right_cx)
			var dist_track := Vector2(px - clamped_x, py - cy).length()
			var dist_thumb := Vector2(px - thumb_cx, py - cy).length()
			if dist_thumb <= thumb_r:
				var alpha := clampf((thumb_r - dist_thumb) * 1.6, 0.0, 1.0)
				var base := track_bg.lerp(thumb_col, alpha)
				image.set_pixel(x, y, base)
			elif dist_track <= r:
				var edge_a := clampf((r - dist_track) * 1.5, 0.0, 1.0)
				var col := track_border if dist_track > r - 1.1 else track_bg
				col.a *= edge_a
				image.set_pixel(x, y, col)
	var tex := ImageTexture.create_from_image(image)
	_toggle_icons[key] = tex
	return tex


static func _v_divider_icon() -> Texture2D:
	var image := Image.create(32, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var pill := BORDER_STRONG
	for x in range(6, 26):
		image.set_pixel(x, 1, pill)
		image.set_pixel(x, 2, pill)
	return ImageTexture.create_from_image(image)


static func _h_divider_icon() -> Texture2D:
	var image := Image.create(4, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	var pill := BORDER_STRONG
	for y in range(6, 26):
		image.set_pixel(1, y, pill)
		image.set_pixel(2, y, pill)
	return ImageTexture.create_from_image(image)
