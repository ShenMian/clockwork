// Legacy Fresnel rim highlight kept as reference only.
// Active hover/selection outlines use screen_space_outline.gd + outline_post.gdshader.
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded;

uniform vec3 rim_color : source_color = vec3(1.0, 0.84, 0.46);
uniform float rim_power : hint_range(1.0, 6.0) = 2.6;
uniform float rim_intensity : hint_range(0.0, 2.0) = 0.85;
uniform float fill_intensity : hint_range(0.0, 0.3) = 0.07;

void fragment() {
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, rim_power);
	float strength = clamp(fresnel * rim_intensity + fill_intensity, 0.0, 1.0);
	ALBEDO = rim_color * strength;
	ALPHA = strength;
}
