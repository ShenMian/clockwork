shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

uniform vec3 glass_color : source_color = vec3(0.055, 0.075, 0.088);
uniform vec3 edge_tint : source_color = vec3(0.14, 0.18, 0.21);
uniform vec3 emission_core : source_color = vec3(0.16, 0.94, 0.66);
uniform vec3 emission_outer : source_color = vec3(0.05, 0.56, 0.39);
uniform float emission_strength : hint_range(0.0, 6.0) = 0.0;
uniform float base_alpha : hint_range(0.0, 1.0) = 0.54;
uniform float fresnel_alpha : hint_range(0.0, 1.0) = 0.40;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.055;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.10;

void fragment() {
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float edge = 1.0 - ndv;
	float fresnel = pow(edge, 2.4);

	// Normalized UV from geometry: x in [0, 1] along lamp length,
	// y in [0, 1] across flat face width (0.0 on chamfered bevel rims).
	float center_dist = abs(UV.y - 0.5) * 2.0; // 0 at centerline, 1 at edges/bevels
	float core_profile = pow(clamp(1.0 - center_dist, 0.0, 1.0), 0.85);
	float end_dist = min(UV.x, 1.0 - UV.x) * 2.0; // 0 at brass collars, 1 at center
	float axial_falloff = smoothstep(0.0, 0.22, end_dist);
	// Slight soft rim vignette inside glass thickness
	float body_glow = mix(0.32, 1.0, core_profile) * mix(0.68, 1.0, axial_falloff);

	// Subtle horizontal frost/glass depth line near centerline when unlit
	float inner_sheen = (1.0 - center_dist) * 0.06;

	vec3 col = mix(glass_color, edge_tint, fresnel * 0.85 + (1.0 - core_profile) * 0.25);
	ALBEDO = col + vec3(inner_sheen * 0.5);
	METALLIC = metallic_val;
	ROUGHNESS = roughness_val;
	SPECULAR = 1.0;
	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.03;

	if (emission_strength > 0.001) {
		vec3 emit_col = mix(emission_outer, emission_core, core_profile * axial_falloff);
		// Keep a crisp thin rim highlight slightly lighter without blowing to white
		emit_col += vec3(0.08, 0.16, 0.12) * fresnel * 0.65;
		EMISSION = emit_col * emission_strength * body_glow;
		ALPHA = clamp(mix(base_alpha, 0.96, body_glow * 0.65 + fresnel * 0.35), 0.0, 1.0);
	} else {
		// Dark smoky glass when OFF: low transparency for clear frame silhouette, crisp specular edges
		float off_rim = smoothstep(0.65, 1.0, center_dist) * 0.10;
		float end_shadow = mix(0.78, 1.0, smoothstep(0.0, 0.10, end_dist));
		ALBEDO *= end_shadow;
		ALPHA = clamp(base_alpha + fresnel_alpha * fresnel + off_rim, 0.0, 1.0);
	}
}
