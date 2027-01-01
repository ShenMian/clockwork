shader_type spatial;

uniform sampler2D enamel : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D inlay : filter_linear_mipmap, repeat_disable;
uniform sampler2D roughness_map : filter_linear_mipmap;
uniform vec2 layer_depth = vec2(0.15, 0.29);

void fragment() {
	// Refract the tangent-space view ray through jade (IOR 1.5).
	float facing = max(dot(VIEW, NORMAL), 0.0);
	vec2 ray = vec2(dot(VIEW, TANGENT), -dot(VIEW, BINORMAL)) * inversesqrt(1.25 + facing * facing);
	vec2 near_uv = UV - ray * layer_depth.x;
	vec2 far_uv = UV - ray * layer_depth.y;

	// R: fixed wirework, G: front wheel, B: back wheels, A: shadow on the back plate.
	float wire = texture(inlay, UV).r;
	float wheel = texture(inlay, near_uv).g;
	vec2 back = texture(inlay, far_uv).ba;
	vec2 edge = abs(UV - 0.5);
	float window = 1.0 - smoothstep(0.375, 0.46, max(edge.x, edge.y));
	vec2 wall = abs(far_uv - 0.5);
	float depth = smoothstep(0.28, 0.52, max(wall.x, wall.y));
	vec3 base = texture(enamel, UV).rgb;
	vec3 interior = base * (0.84 - 0.34 * back.y - 0.33 * depth);
	interior += back.x * (1.0 - wheel) * vec3(0.069, 0.04, 0.01);
	interior += wheel * vec3(0.102, 0.06, 0.015);
	ALBEDO = mix(base, interior, window);
	METALLIC = 0.82 * wire;
	ROUGHNESS = texture(roughness_map, UV).r * 0.74;
	CLEARCOAT = 0.38;
	CLEARCOAT_ROUGHNESS = 0.2;
}
