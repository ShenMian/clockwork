shader_type spatial;

uniform sampler2D enamel : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D inlay : filter_linear_mipmap, repeat_disable;
uniform sampler2D roughness_map : filter_linear_mipmap;
uniform vec2 layer_depth = vec2(0.115, 0.25);

varying flat vec2 rot_cs;
varying flat vec2 flip_scale;
varying flat vec2 cell_offset;
varying flat vec2 cloud_shift;
varying flat vec2 layer_gains; // x: front wheel gain, y: rear movement gain

void vertex() {
	// Deterministic per-cell + per-face seed so neighboring tiles and adjacent
	// cube faces each reveal a distinct angle and balance of the internal movement.
	vec3 cell = MODEL_MATRIX[3].xyz;
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 key = cell + wn * 0.37;
	vec3 h1 = fract(vec3(
		dot(key, vec3(0.37, 0.71, 0.23)),
		dot(key, vec3(0.59, 0.17, 0.67)),
		dot(key, vec3(0.29, 0.43, 0.61))
	) + 0.5);
	vec2 h2 = fract(vec2(
		dot(key, vec3(0.83, 0.41, 0.19)),
		dot(key, vec3(0.17, 0.89, 0.53))
	) + 0.31);

	float angle = h1.x * 6.2831853;
	rot_cs = vec2(cos(angle), sin(angle));
	float flip_x = h2.x > 0.5 ? -1.0 : 1.0;
	float sc = mix(0.88, 1.26, h1.z);
	flip_scale = vec2(flip_x * sc, sc);
	cell_offset = (vec2(h1.y, h2.y) - 0.5) * 0.14;
	cloud_shift = (vec2(h1.z, h1.x) - 0.5) * 0.14;
	// Vary front vs rear prominence while keeping mechanical details recognizable.
	layer_gains = vec2(
		mix(0.58, 1.06, h2.y),
		mix(0.72, 1.12, 1.0 - h2.y * 0.48)
	);
}

vec2 to_gear_uv(vec2 uv) {
	vec2 p = (uv - 0.5 + cell_offset) * flip_scale;
	return vec2(
		p.x * rot_cs.x - p.y * rot_cs.y,
		p.x * rot_cs.y + p.y * rot_cs.x
	) + 0.5;
}

void fragment() {
	// Refracted tangent-space view ray through jadeite (IOR ~1.54 -> 1.54^2 - 1 = 1.37).
	float facing = max(dot(VIEW, NORMAL), 0.0);
	vec2 ray = vec2(dot(VIEW, TANGENT), -dot(VIEW, BINORMAL)) * inversesqrt(1.37 + facing * facing);
	vec2 near_offset = ray * layer_depth.x;
	vec2 far_offset = ray * layer_depth.y;

	// Surface gold inlay stays strictly fixed to the mesh UV.
	float wire = texture(inlay, UV).r;

	// Transform refracted sample points into the cell's rotated gear frame.
	vec2 near_uv = to_gear_uv(UV - near_offset);
	vec2 far_uv = to_gear_uv(UV - far_offset);

	// Optical scatter through thick translucent jade:
	// front wheel stays recognizable beneath the glaze; rear train softens deeper.
	float wheel = textureLod(inlay, near_uv, 0.75).g;
	vec2 back = textureLod(inlay, far_uv, 1.75).ba;

	// Keep the internal chamber softly tucked inside the gold inlay frame.
	vec2 q = abs(UV - 0.5) - vec2(0.34);
	float window = (1.0 - smoothstep(0.04, 0.11, length(max(q, vec2(0.0))))) * (1.0 - wire);

	// Gentle ray-shifted interior cavity wall shading without heavy dark moats.
	vec2 far_wall = abs(UV - far_offset * 0.80 - 0.5);
	float wall_ao = smoothstep(0.34, 0.51, max(far_wall.x, far_wall.y));
	vec2 near_wall = abs(UV - near_offset * 0.50 - 0.5);
	float rim_depth = smoothstep(0.37, 0.50, max(near_wall.x, near_wall.y));

	vec3 surface_tex = texture(enamel, UV).rgb;
	vec3 jade_tint = vec3(0.90, 0.92, 0.89);
	vec3 jade_base = surface_tex * jade_tint;
	// Gentle drifting subsurface jade veil right beneath the glossy outer glaze.
	vec2 cloud_uv = clamp(UV - ray * 0.045 + cloud_shift, vec2(0.09), vec2(0.91));
	vec3 deep_cloud = textureLod(enamel, cloud_uv, 2.4).rgb * jade_tint;

	// Beer-Lambert-inspired viewing angle clarity: straight-on reveals muted antique
	// clockwork inside thick jade; oblique angles cross thicker jade and veil softly.
	float clarity = mix(0.42, 1.0, pow(facing, 0.72));
	float interior_atten = 0.85 - 0.19 * back.y - 0.13 * wall_ao - 0.03 * rim_depth;
	vec3 interior = mix(jade_base, deep_cloud, 0.24) * interior_atten;
	// Subtle warm-emerald inner bounce deep in the chamber center.
	interior += vec3(0.007, 0.019, 0.010) * (1.0 - wall_ao) * (1.0 - back.y) * (0.40 + 0.60 * facing);

	// Distinct front vs rear warm antique gold attenuated by translucent jade.
	float rear_veil = mix(1.0, 0.56, wall_ao);
	vec3 brass = back.x * (1.0 - wheel * 0.82) * rear_veil * layer_gains.y * vec3(0.056, 0.041, 0.012);
	brass += wheel * mix(1.0, 0.74, rim_depth) * layer_gains.x * vec3(0.118, 0.082, 0.020);
	interior += brass * clarity;

	// Crisp, warm metallic gold inlay frame standing cleanly apart from the jade glaze.
	vec3 gold_surface = surface_tex * vec3(1.06, 1.02, 0.92);
	vec3 jade_albedo = mix(jade_base, interior, window);
	ALBEDO = mix(jade_albedo, gold_surface, wire);

	float base_rough = texture(roughness_map, UV).r * 0.46;
	METALLIC = 0.90 * wire;
	SPECULAR = mix(0.38, 0.56, wire);
	ROUGHNESS = mix(base_rough, 0.24, wire);
	// Match Mat_Core_Body clearcoat exactly for a smooth, warm, non-plastic jade glaze.
	CLEARCOAT = mix(0.42, 0.14, wire);
	CLEARCOAT_ROUGHNESS = mix(0.21, 0.20, wire);
}
