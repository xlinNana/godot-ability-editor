@tool
extends Control
## XY inspection, Delaunay triangulation, active triangle highlight, and one undoable edit per sample drag.

const WorkspaceTheme = preload("res://addons/ability_editor/editor/timeline_theme.gd")

signal preview_changed(value: Vector2)
signal point_selected(index: int)
signal point_moved(index: int, value: Vector2)
var blend_space: Resource
var preview_position := Vector2.ZERO
var selected_point := -1
var edit_points := false
var show_weight_pill := true
var _drag_point := -1
var _drag_position := Vector2.ZERO
var _preview_drag := false
var _pill_style: StyleBoxFlat


func _init() -> void:
	custom_minimum_size = Vector2(240, 240)


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	tooltip_text = "拖动绿色预览点查看融合权重；方向键微调，Shift 加速。开启「编辑采样点位置」后可拖动圆点修改坐标。"
	clip_contents = true
	resized.connect(queue_redraw)


func _is_compact_pad() -> bool:
	return size.x < 220.0 or size.y < 200.0


func plot_rect() -> Rect2:
	var compact := _is_compact_pad()
	var margin_x := 20.0 if compact else 56.0
	var margin_top := 18.0 if compact else 44.0
	var margin_bottom := 18.0 if compact else 64.0
	var avail_w := maxf(1.0, size.x - margin_x * 2.0)
	var avail_h := maxf(1.0, size.y - margin_top - margin_bottom)
	var edge := maxf(1.0, minf(avail_w, avail_h))
	var x := (size.x - edge) * 0.5
	var y := margin_top + (avail_h - edge) * 0.5
	return Rect2(Vector2(x, y), Vector2.ONE * edge)


func to_screen(value: Vector2) -> Vector2:
	var rect := plot_rect()
	var span: Vector2 = blend_space.max_position - blend_space.min_position
	var ratio := Vector2(
		(value.x - blend_space.min_position.x) / span.x,
		(value.y - blend_space.min_position.y) / span.y
	)
	return rect.position + ratio * rect.size


func from_screen(value: Vector2) -> Vector2:
	var rect := plot_rect()
	var ratio: Vector2 = ((value - rect.position) / rect.size).clamp(Vector2.ZERO, Vector2.ONE)
	return blend_space.min_position + ratio * (blend_space.max_position - blend_space.min_position)


func _valid_bounds() -> bool:
	return blend_space != null and blend_space.min_position.is_finite() and blend_space.max_position.is_finite() and blend_space.max_position.x > blend_space.min_position.x and blend_space.max_position.y > blend_space.min_position.y


static func short_animation_name(anim_name: StringName) -> String:
	var s := String(anim_name).trim_suffix("/Take 001")
	var slash := s.rfind("/")
	if slash >= 0 and slash < s.length() - 1:
		var left := s.left(slash)
		var right := s.substr(slash + 1)
		if left == right:
			return right
	return s


static func _barycentric(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> Vector3:
	var v0 := b - a
	var v1 := c - a
	var v2 := p - a
	var denom := v0.x * v1.y - v1.x * v0.y
	if absf(denom) < 1e-6:
		return Vector3(-1.0, -1.0, -1.0)
	var inv := 1.0 / denom
	var v := (v2.x * v1.y - v1.x * v2.y) * inv
	var w := (v0.x * v2.y - v2.x * v0.y) * inv
	var u := 1.0 - v - w
	return Vector3(u, v, w)


static func _closest_point_on_segment(p: Vector2, a: Vector2, b: Vector2) -> Dictionary:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 1e-8:
		return {"point": a, "t": 0.0, "dist_sq": p.distance_squared_to(a)}
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	var proj := a + ab * t
	return {"point": proj, "t": t, "dist_sq": p.distance_squared_to(proj)}


func compute_blend_state() -> Dictionary:
	var positions := PackedVector2Array()
	var orig_indices := PackedInt32Array()
	if not _valid_bounds():
		return {
			"positions": positions,
			"orig_indices": orig_indices,
			"triangles": PackedInt32Array(),
			"active_tri": PackedInt32Array(),
			"weights": [],
		}
	for index in range(blend_space.points.size()):
		var point: Resource = blend_space.points[index]
		if point == null or not point.position.is_finite():
			continue
		positions.append(_drag_position if index == _drag_point else point.position)
		orig_indices.append(index)

	var triangles := Geometry2D.triangulate_delaunay(positions) if positions.size() >= 3 else PackedInt32Array()
	var p := preview_position.clamp(blend_space.min_position, blend_space.max_position)
	var active_tri := PackedInt32Array()
	var weight_map := {} # orig_index -> float

	if triangles.size() >= 3:
		var found_inside := false
		for i in range(0, triangles.size(), 3):
			var ia := triangles[i]
			var ib := triangles[i + 1]
			var ic := triangles[i + 2]
			var bary := _barycentric(p, positions[ia], positions[ib], positions[ic])
			if bary.x >= -1e-4 and bary.y >= -1e-4 and bary.z >= -1e-4:
				var u := maxf(0.0, bary.x)
				var v := maxf(0.0, bary.y)
				var w := maxf(0.0, bary.z)
				var sum := u + v + w
				if sum > 1e-6:
					u /= sum
					v /= sum
					w /= sum
					active_tri = PackedInt32Array([ia, ib, ic])
					weight_map[orig_indices[ia]] = u
					weight_map[orig_indices[ib]] = v
					weight_map[orig_indices[ic]] = w
					found_inside = true
					break
		if not found_inside:
			# Outside convex hull: project onto nearest triangle edge
			var best_dist := INF
			var best_tri := PackedInt32Array()
			var best_weights := {}
			for i in range(0, triangles.size(), 3):
				var verts := [triangles[i], triangles[i + 1], triangles[i + 2]]
				for e in range(3):
					var v0: int = verts[e]
					var v1: int = verts[(e + 1) % 3]
					var seg := _closest_point_on_segment(p, positions[v0], positions[v1])
					var d: float = seg.dist_sq
					if d < best_dist:
						best_dist = d
						best_tri = PackedInt32Array([verts[0], verts[1], verts[2]])
						var t: float = seg.t
						best_weights = {
							orig_indices[v0]: 1.0 - t,
							orig_indices[v1]: t,
						}
			active_tri = best_tri
			weight_map = best_weights
	elif positions.size() == 2:
		var seg := _closest_point_on_segment(p, positions[0], positions[1])
		var t: float = seg.t
		weight_map[orig_indices[0]] = 1.0 - t
		weight_map[orig_indices[1]] = t
	elif positions.size() == 1:
		weight_map[orig_indices[0]] = 1.0

	var weights: Array[Dictionary] = []
	for orig_idx in weight_map:
		var w_val := float(weight_map[orig_idx])
		if w_val <= 0.001:
			continue
		var pt: Resource = blend_space.points[orig_idx]
		var full_name := String(pt.animation_name) if pt != null else ""
		var disp := short_animation_name(pt.animation_name) if pt != null else ""
		if disp.is_empty():
			disp = "采样点 %d" % orig_idx
		weights.append({
			"index": orig_idx,
			"name": disp,
			"full_name": full_name,
			"weight": w_val,
		})
	weights.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.weight) > float(b.weight))

	return {
		"positions": positions,
		"orig_indices": orig_indices,
		"triangles": triangles,
		"active_tri": active_tri,
		"weights": weights,
	}


func compute_weights() -> Array[Dictionary]:
	return compute_blend_state().get("weights", [])


func _draw() -> void:
	var full_rect := Rect2(Vector2.ZERO, size)
	draw_rect(full_rect, WorkspaceTheme.BG_DEEP)

	# Full-bleed subtle engineering grid
	var compact := _is_compact_pad()
	var minor_step := 18.0 if compact else 24.0
	var major_every := 4
	var xi := 0
	var gx := 0.0
	while gx <= size.x:
		var col := WorkspaceTheme.GRID if (xi % major_every == 0) else WorkspaceTheme.GRID_MINOR
		draw_line(Vector2(gx, 0.0), Vector2(gx, size.y), col, 1.0)
		gx += minor_step
		xi += 1
	var yi := 0
	var gy := 0.0
	while gy <= size.y:
		var col := WorkspaceTheme.GRID if (yi % major_every == 0) else WorkspaceTheme.GRID_MINOR
		draw_line(Vector2(0.0, gy), Vector2(size.x, gy), col, 1.0)
		gy += minor_step
		yi += 1

	if not _valid_bounds():
		return

	var rect := plot_rect()
	var min_pos: Vector2 = blend_space.min_position
	var max_pos: Vector2 = blend_space.max_position
	var span: Vector2 = max_pos - min_pos

	# Plot bounds frame & origin crosshairs
	draw_rect(rect, Color(WorkspaceTheme.BORDER_SUBTLE.r, WorkspaceTheme.BORDER_SUBTLE.g, WorkspaceTheme.BORDER_SUBTLE.b, 0.75), false, 1.0)
	var axis_col := Color(WorkspaceTheme.BORDER_STRONG.r, WorkspaceTheme.BORDER_STRONG.g, WorkspaceTheme.BORDER_STRONG.b, 0.65)
	if min_pos.x <= 0.0 and max_pos.x >= 0.0:
		var zero_x: float = rect.position.x + (-min_pos.x / span.x) * rect.size.x
		draw_line(Vector2(zero_x, rect.position.y), Vector2(zero_x, rect.end.y), axis_col, 1.0)
	if min_pos.y <= 0.0 and max_pos.y >= 0.0:
		var zero_y: float = rect.position.y + (-min_pos.y / span.y) * rect.size.y
		draw_line(Vector2(rect.position.x, zero_y), Vector2(rect.end.x, zero_y), axis_col, 1.0)

	var state := compute_blend_state()
	var positions: PackedVector2Array = state.positions
	var orig_indices: PackedInt32Array = state.orig_indices
	var triangles: PackedInt32Array = state.triangles
	var active_tri: PackedInt32Array = state.active_tri
	var weights: Array[Dictionary] = state.weights

	# Delaunay triangulation mesh (subtle calm neutral lines)
	var mesh_edge := Color(WorkspaceTheme.TEXT_SECONDARY.r, WorkspaceTheme.TEXT_SECONDARY.g, WorkspaceTheme.TEXT_SECONDARY.b, 0.22)
	for i in range(0, triangles.size(), 3):
		var a := to_screen(positions[triangles[i]])
		var b := to_screen(positions[triangles[i + 1]])
		var c := to_screen(positions[triangles[i + 2]])
		draw_line(a, b, mesh_edge, 1.1, true)
		draw_line(b, c, mesh_edge, 1.1, true)
		draw_line(c, a, mesh_edge, 1.1, true)

	# Active triangle highlight (calm soft-teal)
	var active_vert_set := {}
	if active_tri.size() == 3:
		var ta := to_screen(positions[active_tri[0]])
		var tb := to_screen(positions[active_tri[1]])
		var tc := to_screen(positions[active_tri[2]])
		var teal := WorkspaceTheme.FSM_BLEND
		draw_colored_polygon(PackedVector2Array([ta, tb, tc]), Color(teal.r, teal.g, teal.b, 0.16))
		draw_line(ta, tb, teal, 1.6, true)
		draw_line(tb, tc, teal, 1.6, true)
		draw_line(tc, ta, teal, 1.6, true)
		active_vert_set[active_tri[0]] = true
		active_vert_set[active_tri[1]] = true
		active_vert_set[active_tri[2]] = true

	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font
	var mono := WorkspaceTheme.mono_font()

	# Axis direction hints matching project coordinate convention (-1.0 前 top / +1.0 后 bottom)
	if not compact:
		var symmetric_y := min_pos.y < 0.0 and max_pos.y > 0.0
		var top_text := "%.1f (前)" % min_pos.y if symmetric_y else "%.1f" % min_pos.y
		var bottom_text := "+%.1f (后)" % max_pos.y if symmetric_y else "%.1f" % max_pos.y
		var left_text := "%.1f" % min_pos.x
		var right_text := ("+%.1f" % max_pos.x) if max_pos.x > 0.0 else ("%.1f" % max_pos.x)
		var center_x := rect.position.x + rect.size.x * 0.5
		var center_y := rect.position.y + rect.size.y * 0.5
		var top_w := font.get_string_size(top_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		var bot_w := font.get_string_size(bottom_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		var left_w := mono.get_string_size(left_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
		draw_string(font, Vector2(center_x - top_w * 0.5, rect.position.y - 12.0), top_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, WorkspaceTheme.MUTED)
		draw_string(font, Vector2(center_x - bot_w * 0.5, rect.end.y + 20.0), bottom_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, WorkspaceTheme.MUTED)
		draw_string(mono, Vector2(rect.position.x - left_w - 10.0, center_y + 4.0), left_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, WorkspaceTheme.MUTED)
		draw_string(mono, Vector2(rect.end.x + 10.0, center_y + 4.0), right_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, WorkspaceTheme.MUTED)

	# Sample point nodes & clean borderless labels
	for pi in range(positions.size()):
		var orig_idx: int = orig_indices[pi]
		var point: Resource = blend_space.points[orig_idx]
		var at := to_screen(positions[pi])
		var is_selected: bool = (orig_idx == selected_point)
		var is_active_vert: bool = active_vert_set.has(pi)
		var dot_r := 4.5 if (is_selected or is_active_vert) else 3.8
		if is_selected:
			draw_circle(at, 10.5, Color(WorkspaceTheme.ACCENT.r, WorkspaceTheme.ACCENT.g, WorkspaceTheme.ACCENT.b, 0.22))
			draw_arc(at, 9.5, 0.0, TAU, 28, WorkspaceTheme.ACCENT, 2.0, true)
			draw_circle(at, dot_r, WorkspaceTheme.ACCENT_GLOW)
		elif is_active_vert:
			draw_circle(at, dot_r, WorkspaceTheme.FSM_BLEND)
		else:
			draw_circle(at, dot_r, WorkspaceTheme.TEXT_SECONDARY)

		if not compact:
			var label_text := short_animation_name(point.animation_name)
			if not label_text.is_empty():
				var ts := font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_LEFT, 150, 11)
				var lbl_pos := at + Vector2(9.0, -9.0)
				# Keep labels neatly placed relative to plot edges
				if positions[pi].y >= max_pos.y - span.y * 0.15:
					lbl_pos = at + Vector2(-ts.x * 0.5, 19.0)
				elif positions[pi].y <= min_pos.y + span.y * 0.15:
					if absf(positions[pi].x) < span.x * 0.15:
						lbl_pos = at + Vector2(12.0, -6.0)
					else:
						lbl_pos = at + Vector2(-ts.x * 0.5, -11.0)
				elif absf(positions[pi].x) < span.x * 0.15 and absf(positions[pi].y) < span.y * 0.15:
					lbl_pos = at + Vector2(-ts.x - 10.0, 16.0)
				elif positions[pi].x <= min_pos.x + span.x * 0.15:
					lbl_pos = at + Vector2(-ts.x - 8.0, -8.0)
				else:
					lbl_pos = at + Vector2(10.0, -8.0)
				lbl_pos.x = clampf(lbl_pos.x, 8.0, maxf(8.0, size.x - ts.x - 8.0))
				lbl_pos.y = clampf(lbl_pos.y, 14.0, maxf(14.0, size.y - 42.0))
				var text_col := WorkspaceTheme.TEXT if (is_selected or is_active_vert) else WorkspaceTheme.TEXT_SECONDARY
				draw_string(font, lbl_pos, label_text, HORIZONTAL_ALIGNMENT_LEFT, 150, 11, text_col)

	# Green preview crosshair reticle
	var cursor := to_screen(preview_position.clamp(min_pos, max_pos))
	var green := WorkspaceTheme.SUCCESS
	draw_circle(cursor, 11.0, Color(green.r, green.g, green.b, 0.14))
	draw_line(cursor - Vector2(10.0, 0.0), cursor - Vector2(3.5, 0.0), green, 1.7, true)
	draw_line(cursor + Vector2(3.5, 0.0), cursor + Vector2(10.0, 0.0), green, 1.7, true)
	draw_line(cursor - Vector2(0.0, 10.0), cursor - Vector2(0.0, 3.5), green, 1.7, true)
	draw_line(cursor + Vector2(0.0, 3.5), cursor + Vector2(0.0, 10.0), green, 1.7, true)
	draw_arc(cursor, 6.0, 0.0, TAU, 28, green, 1.6, true)
	draw_circle(cursor, 2.0, green)

	# Compact bottom live weight pill
	if show_weight_pill and not compact and not weights.is_empty():
		var parts := PackedStringArray()
		var max_items := mini(3, weights.size())
		for i in range(max_items):
			var w_entry: Dictionary = weights[i]
			parts.append("%s %d%%" % [String(w_entry.name), roundi(float(w_entry.weight) * 100.0)])
		var summary := "  ·  ".join(parts)
		var ts := font.get_string_size(summary, HORIZONTAL_ALIGNMENT_LEFT, size.x - 48.0, 11)
		var pill_w := minf(size.x - 24.0, ts.x + 34.0)
		var pill_h := 24.0
		var pill_rect := Rect2(Vector2((size.x - pill_w) * 0.5, size.y - pill_h - 10.0), Vector2(pill_w, pill_h))
		draw_style_box(_weight_pill_style(), pill_rect)
		draw_circle(Vector2(pill_rect.position.x + 12.0, pill_rect.position.y + pill_h * 0.5), 3.2, green)
		draw_string(font, Vector2(pill_rect.position.x + 21.0, pill_rect.position.y + 16.0), summary, HORIZONTAL_ALIGNMENT_LEFT, pill_w - 28.0, 11, WorkspaceTheme.TEXT)


func _weight_pill_style() -> StyleBoxFlat:
	if _pill_style == null:
		_pill_style = WorkspaceTheme.surface(
			Color(WorkspaceTheme.SURFACE.r, WorkspaceTheme.SURFACE.g, WorkspaceTheme.SURFACE.b, 0.94),
			WorkspaceTheme.BORDER_SUBTLE,
			WorkspaceTheme.RADIUS_MD,
			Vector2(10, 4)
		)
	return _pill_style


func _gui_input(event: InputEvent) -> void:
	if not _valid_bounds(): return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			grab_focus()
			_drag_point = -1
			if edit_points:
				for index in blend_space.points.size():
					var point: Resource = blend_space.points[index]
					if point != null and point.position.is_finite() and to_screen(point.position).distance_to(event.position) <= 14.0:
						_drag_point = index
						_drag_position = point.position
						selected_point = index
						point_selected.emit(index)
						break
			_preview_drag = not edit_points
			if _preview_drag: _set_preview(from_screen(event.position))
		elif _drag_point >= 0:
			var index := _drag_point
			_drag_point = -1
			point_moved.emit(index, _drag_position)
			queue_redraw()
		else:
			_preview_drag = false
		accept_event()
	elif event is InputEventMouseMotion:
		if _drag_point >= 0:
			_drag_position = from_screen(event.position)
			queue_redraw()
		elif _preview_drag:
			_set_preview(from_screen(event.position))
		else: return
		accept_event()
	elif event is InputEventKey and event.pressed:
		var direction := Vector2.ZERO
		match event.keycode:
			KEY_LEFT: direction.x = -1.0
			KEY_RIGHT: direction.x = 1.0
			KEY_UP: direction.y = -1.0
			KEY_DOWN: direction.y = 1.0
		if direction.is_zero_approx(): return
		_set_preview(preview_position + direction * (blend_space.max_position - blend_space.min_position) * (0.05 if event.shift_pressed else 0.01))
		accept_event()


func _set_preview(value: Vector2) -> void:
	preview_position = value.clamp(blend_space.min_position, blend_space.max_position)
	preview_changed.emit(preview_position)
	queue_redraw()
