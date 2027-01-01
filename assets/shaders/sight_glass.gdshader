shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;

uniform float progress : hint_range(0.0, 1.0) = 1.0;
varying vec3 local_position;

void vertex() {
	local_position = VERTEX;
}

void fragment() {
	if (progress < 1.0 && atan(0.5 - local_position.z, local_position.y + 0.5) > progress * PI * 0.5 + 0.02) {
		discard;
	}
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float edge = 1.0 - ndv;
	float fresnel = pow(edge, 2.6);
	ALBEDO = vec3(0.08, 0.10, 0.115);
	METALLIC = 0.12;
	ROUGHNESS = 0.035;
	SPECULAR = 1.0;
	CLEARCOAT = 1.0;
	CLEARCOAT_ROUGHNESS = 0.025;
	ALPHA = 0.16 + 0.72 * fresnel + 0.06 * edge;
}
