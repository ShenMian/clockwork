shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back;

uniform vec3 path_color : source_color = vec3(0.24, 0.86, 0.78);
uniform vec3 core_color : source_color = vec3(0.76, 1.0, 0.96);
uniform vec3 casing_color : source_color = vec3(0.03, 0.06, 0.07);
uniform float path_length = 1.0;
uniform float reveal_progress : hint_range(0.0, 1.0) = 1.0;
uniform float opacity = 0.96;
uniform float flow_speed = 1.15;
uniform float chevron_period = 0.36;
uniform float is_mutating = 0.0;

void fragment() {
	// UV.x: 0 (left) -> 1 (right), UV.y: arc length in world meters (start -> dest).
	float len = max(path_length, 0.001);
	float s = UV.y;
	float across = abs(UV.x - 0.5) * 2.0; // 0 at center, 1 at outer edge
	float aa_x = max(fwidth(across), 0.02);

	// Draw-on reveal wipe from start -> destination with a bright leading head.
	float reveal_pos = reveal_progress * len;
	float reveal_feather = 0.14;
	float reveal_mask = 1.0 - smoothstep(reveal_pos - reveal_feather, reveal_pos + 0.015, s);
	if (reveal_progress < 0.999 && reveal_mask <= 0.002) {
		discard;
	}
	float reveal_tip = (reveal_progress < 0.999)
		? exp(-pow((s - reveal_pos + 0.04) / 0.10, 2.0)) * smoothstep(0.0, 0.05, reveal_progress)
		: 0.0;

	// Taper softly at the start (emerging from crate base) and tuck cleanly into the pad rim.
	float start_fade = smoothstep(0.0, min(0.16, len * 0.30), s);
	float end_fade = 1.0 - smoothstep(len - min(0.06, len * 0.14), len, s);

	// Dark outer drop-casing for crisp contrast against stone, wood, and steel.
	float outer_mask = 1.0 - smoothstep(1.0 - aa_x * 1.4, 1.0, across);
	float channel_mask = 1.0 - smoothstep(0.74 - aa_x, 0.74 + aa_x, across);

	// Twin machined guide rails framing the inner energy lane.
	float rail_center = mix(0.62, 0.63, is_mutating);
	float rail_half_w = mix(0.055, 0.068, is_mutating);
	float rail = 1.0 - smoothstep(rail_half_w - aa_x, rail_half_w + aa_x, abs(across - rail_center));

	// Animated directional chevrons pointing toward destination (+s).
	float slant = 0.18;
	float chev_s = s + across * slant;
	float period = max(chevron_period, 0.12);
	float phase = fract((chev_s - TIME * flow_speed * period) / period);
	float chev_dist = abs(phase - 0.5) * 2.0;
	// Account for wraparound AA in derivative space using chev_s instead of fract().
	float aa_s = max(fwidth(chev_s) / period * 2.0, 0.05);
	float chev_width = mix(0.40, 0.46, is_mutating);
	float chev_shape = 1.0 - smoothstep(chev_width - aa_s, chev_width + aa_s, chev_dist);
	float chev_core = 1.0 - smoothstep(0.12, 0.28 + aa_s * 0.5, chev_dist);
	float lane_clip = 1.0 - smoothstep(0.46 - aa_x, 0.54 + aa_x, across);
	float chevron = chev_shape * lane_clip;

	// Broad travelling energy surge sweeping calmly along the path.
	float wave_period = max(len, 1.6);
	float wave_pos = mod(TIME * (flow_speed * 0.85), wave_period + 0.8) - 0.4;
	float surge = exp(-pow((s - wave_pos) / 0.42, 2.0));
	float gentle_pulse = 0.90 + 0.10 * sin(TIME * mix(2.4, 3.4, is_mutating));

	// Compose casing, lane tint, rails, and chevrons.
	float casing_a = outer_mask * 0.66;
	float lane_a = channel_mask * (0.28 + 0.10 * surge);
	float rail_a = rail * (0.84 + 0.14 * surge);
	float chev_a = chevron * (0.84 + 0.16 * surge);

	float alpha = max(max(casing_a, lane_a), max(rail_a, chev_a));
	alpha *= opacity * start_fade * end_fade * reveal_mask;

	// Color layering: dark casing -> tinted lane -> luminous rails & chevrons -> bright crests.
	vec3 col = casing_color;
	col = mix(col, path_color * 0.72, channel_mask * 0.72);
	col = mix(col, path_color * (1.12 + 0.28 * surge), clamp(rail * 0.92, 0.0, 1.0));
	float chev_mix = clamp(chevron * (0.95 + 0.05 * surge), 0.0, 1.0);
	vec3 chev_rgb = mix(path_color * 1.18, core_color * 1.48, clamp(chev_core * 0.72 + surge * 0.48, 0.0, 1.0));
	col = mix(col, chev_rgb, chev_mix);

	// Highlighted reveal leading spark.
	col = mix(col, core_color * 1.75, clamp(reveal_tip * channel_mask * 0.85, 0.0, 1.0));

	ALBEDO = col * gentle_pulse;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
