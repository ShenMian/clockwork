shader_type spatial;

uniform sampler2D enamel : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D inlay : filter_linear_mipmap, repeat_disable;
uniform sampler2D roughness_map : filter_linear_mipmap;
uniform vec2 layer_depth = vec2(0.14, 0.28);

varying vec2 gear_uv;
varying flat float gear_visibility;

void vertex() {
	// Edge cells belong to two face batches. Both copies must sample the same movement.
	vec3 cell = MODEL_MATRIX[3].xyz;
	vec3 seed = vec3(
		dot(cell, vec3(0.37, 0.71, 0.23)),
		dot(cell, vec3(0.59, 0.17, 0.67)),
		dot(cell, vec3(0.29, 0.43, 0.61))
	);
	seed = fract(seed + 0.5) - 0.5;
	gear_uv = UV + 0.14 * seed.xy + (UV - 0.5) * (0.26 * seed.z);
	gear_visibility = 0.92 + 0.30 * seed.z;
}

void fragment() {
	// Refract the tangent-space view ray through jade (IOR 1.5).
	float facing = max(dot(VIEW, NORMAL), 0.0);
	vec2 ray = vec2(dot(VIEW, TANGENT), -dot(VIEW, BINORMAL)) * inversesqrt(1.25 + facing * facing);
	vec2 near_offset = ray * layer_depth.x;
	vec2 far_offset = ray * layer_depth.y;

	// R: fixed wirework, G: front wheel, B: rear movement, A: shadow on the back plate.
	float wire = texture(inlay, UV).r;
	float wheel = texture(inlay, gear_uv - near_offset).g;
	vec2 back = texture(inlay, gear_uv - far_offset).ba;

	// Soft rounded-square translucency aperture so jade stays monolithic without boxy edge shadows.
	vec2 q = abs(UV - 0.5) - vec2(0.30);
	float window = (1.0 - smoothstep(0.05, 0.155, length(max(q, vec2(0.0))))) * (1.0 - wire);
	vec2 wall = abs(UV - far_offset - 0.5);
	float depth = smoothstep(0.32, 0.54, max(wall.x, wall.y));

	vec3 base = texture(enamel, UV).rgb;
	vec3 interior = base * (0.91 - 0.19 * back.y - 0.18 * depth);
	// Soft warm antique gold showing distinct front vs rear mechanical depth under jade.
	float rear_veil = mix(1.0, 0.72, depth);
	vec3 brass = back.x * (1.0 - wheel) * rear_veil * vec3(0.052, 0.029, 0.008);
	brass += wheel * vec3(0.095, 0.052, 0.013);
	interior += brass * gear_visibility;

	ALBEDO = mix(base, interior, window);
	METALLIC = 0.88 * wire;
	SPECULAR = mix(0.20, 0.50, wire);
	ROUGHNESS = texture(roughness_map, UV).r * mix(0.51, 0.38, wire);
}
