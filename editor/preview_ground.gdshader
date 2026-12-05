shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec3 checker_light : source_color = vec3(0.65, 0.68, 0.71);
uniform vec3 checker_dark : source_color = vec3(0.56, 0.59, 0.63);
uniform vec3 grid_minor_color : source_color = vec3(0.43, 0.47, 0.52);
uniform vec3 grid_major_color : source_color = vec3(0.32, 0.37, 0.43);
uniform vec3 border_color : source_color = vec3(0.42, 0.46, 0.51);
uniform vec3 side_top_color : source_color = vec3(0.44, 0.48, 0.53);
uniform vec3 side_bottom_color : source_color = vec3(0.34, 0.38, 0.43);
uniform vec3 bottom_color : source_color = vec3(0.32, 0.36, 0.41);
uniform vec3 marker_accent : source_color = vec3(0.18, 0.50, 0.88);
uniform float platform_half_size = 10.0;
uniform float platform_half_height = 0.2;
uniform float border_width = 0.16;

varying vec3 v_world_pos;
varying vec3 v_local_pos;
varying vec3 v_local_normal;

float filtered_checker(vec2 p, vec2 w) {
	vec2 i = 2.0 * (
		abs(fract((p - 0.5 * w) * 0.5) - 0.5) -
		abs(fract((p + 0.5 * w) * 0.5) - 0.5)
	) / w;
	return 0.5 - 0.5 * i.x * i.y;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_local_pos = VERTEX;
	v_local_normal = NORMAL;
}

void fragment() {
	vec2 p = v_world_pos.xz;
	vec2 w = max(fwidth(p), vec2(0.0005));
	float aa = max(length(w) * 0.75, 0.002);

	if (v_local_normal.y > 0.5) {
		float checker = filtered_checker(p, w);
		vec3 col = mix(checker_dark, checker_light, checker);

		// 1m minor grid lines and 5m major grid lines
		vec2 g1 = abs(fract(p - 0.5) - 0.5) / w;
		float line1 = 1.0 - min(min(g1.x, g1.y), 1.0);
		col = mix(col, grid_minor_color, line1 * 0.22);

		vec2 g5 = abs(fract(p * 0.2 - 0.5) - 0.5) / (w * 0.2);
		float line5 = 1.0 - min(min(g5.x, g5.y), 1.0);
		col = mix(col, grid_major_color, line5 * 0.34);

		// Crisp platform outer rim
		float edge_dist = platform_half_size - max(abs(v_local_pos.x), abs(v_local_pos.z));
		float border_mask = 1.0 - smoothstep(border_width - aa, border_width + aa, edge_dist);
		col = mix(col, border_color, border_mask);
		float inner_rim = 1.0 - smoothstep(0.015 - aa, 0.015 + aa, abs(edge_dist - border_width));
		col = mix(col, grid_major_color, inner_rim * 0.55);

		// Center origin ring, crosshair, and forward (-Z) directional arrow
		float r = length(p);
		float ring = 1.0 - smoothstep(0.022 - aa, 0.022 + aa, abs(r - 0.55));
		float center_dot = 1.0 - smoothstep(0.045 - aa, 0.045 + aa, r);

		float cross_x = (1.0 - smoothstep(0.012 - aa, 0.012 + aa, abs(p.y))) *
			(1.0 - smoothstep(0.72 - aa, 0.72 + aa, abs(p.x)));
		float cross_z = (1.0 - smoothstep(0.012 - aa, 0.012 + aa, abs(p.x))) *
			(1.0 - smoothstep(0.72 - aa, 0.72 + aa, abs(p.y)));
		float crosshair = max(cross_x, cross_z);

		// Isosceles triangle arrow pointing toward -Z: tip at (0, -1.08), base at z = -0.68, half-width = 0.20
		float tip_z = -1.08;
		float base_z = -0.68;
		float slope_half_w = 0.20 / (base_z - tip_z);
		float d_base = p.y - base_z;
		float d_tip = tip_z - p.y;
		float d_sides = (abs(p.x) - slope_half_w * (p.y - tip_z)) / sqrt(1.0 + slope_half_w * slope_half_w);
		float d_arrow = max(max(d_base, d_tip), d_sides);
		float arrow = 1.0 - smoothstep(-aa, aa, d_arrow);

		col = mix(col, marker_accent, crosshair * 0.42);
		col = mix(col, marker_accent, max(ring, center_dot) * 0.78);
		col = mix(col, marker_accent, arrow * 0.88);

		ALBEDO = col;
		ROUGHNESS = 0.86;
		METALLIC = 0.0;
		SPECULAR = 0.22;
	} else if (v_local_normal.y < -0.5) {
		float checker = filtered_checker(p, w);
		ALBEDO = mix(bottom_color * 0.94, bottom_color * 1.04, checker);
		ROUGHNESS = 0.92;
		METALLIC = 0.0;
		SPECULAR = 0.15;
	} else {
		float t = clamp((v_local_pos.y + platform_half_height) / max(platform_half_height * 2.0, 0.001), 0.0, 1.0);
		ALBEDO = mix(side_bottom_color, side_top_color, t);
		ROUGHNESS = 0.88;
		METALLIC = 0.0;
		SPECULAR = 0.20;
	}
}
