shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back;

uniform vec3 stripe_color : source_color = vec3(1.0, 0.16, 0.10);
uniform vec3 rim_color : source_color = vec3(1.0, 0.32, 0.16);
uniform float stripe_density = 8.0;
uniform float stripe_width = 0.34;
uniform float scroll_speed = 0.45;
uniform float pulse_speed = 2.8;
uniform float glow_strength = 1.15;

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
	VERTEX += NORMAL * 0.0025;
}

void fragment() {
	float diagonal = local_pos.x + local_pos.y + local_pos.z;
	float coord = fract(diagonal * stripe_density - TIME * scroll_speed);
	float stripe = smoothstep(0.0, 0.05, coord)
		* (1.0 - smoothstep(stripe_width, stripe_width + 0.05, coord));
	float pulse = 0.72 + 0.28 * sin(TIME * pulse_speed);
	float rim = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 2.2);
	float mask = clamp(stripe * 0.78 + rim * 0.6, 0.0, 1.0) * pulse;
	ALBEDO = mix(stripe_color, rim_color, rim * 0.45) * glow_strength;
	ALPHA = mask;
}
