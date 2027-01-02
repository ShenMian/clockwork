shader_type canvas_item;

uniform vec2 rect_size = vec2(1152.0, 648.0);
uniform vec2 strip_offset = vec2(0.0, 0.0);
uniform vec2 strip_size = vec2(1152.0, 648.0);
uniform vec3 stripe_color : source_color = vec3(0.88, 0.24, 0.18);
uniform vec3 rim_color : source_color = vec3(1.0, 0.38, 0.26);
uniform vec3 gap_color : source_color = vec3(0.11, 0.06, 0.06);
uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float band_thickness = 10.0;
uniform float stripe_period = 22.0;
uniform float stripe_duty : hint_range(0.1, 0.9) = 0.48;
uniform float scroll_speed = 20.0;
uniform float stripe_alpha : hint_range(0.0, 1.0) = 0.88;
uniform float gap_alpha : hint_range(0.0, 1.0) = 0.52;
uniform float rim_width = 1.5;
uniform float glow_size = 16.0;
uniform float glow_alpha : hint_range(0.0, 0.5) = 0.10;
uniform float pulse_speed : hint_range(0.0, 6.0) = 2.0;

void fragment() {
	vec2 px = strip_offset + UV * strip_size;
	// Distance in logical pixels from the nearest screen edge.
	float dist = min(min(px.x, rect_size.x - px.x), min(px.y, rect_size.y - px.y));
	// Band slides inward from outside the viewport as progress goes 0 -> 1.
	float inner_edge = band_thickness * progress;
	float shift = inner_edge - band_thickness;

	if (progress <= 0.001 || dist > inner_edge + glow_size + 1.0) {
		discard;
	}

	float band_mask = 1.0 - smoothstep(inner_edge - 1.0, inner_edge + 0.5, dist);
	float pulse = 0.88 + 0.12 * sin(TIME * pulse_speed);

	// Diagonal stripes slide along with the band while gently scrolling.
	float diag = (px.x + px.y - shift * 0.5 - TIME * scroll_speed) / stripe_period;
	float f = fract(diag);
	float aa = clamp(1.2 / stripe_period, 0.02, 0.08);
	float stripe = smoothstep(0.0, aa, f) * (1.0 - smoothstep(stripe_duty, stripe_duty + aa, f));

	// Crisp inner highlight line so the frame reads as a clean mechanical bezel.
	float rim = 1.0 - smoothstep(0.0, rim_width, abs(dist - inner_edge + 0.5));
	// Subtle soft glow just inside the band edge.
	float glow = (1.0 - smoothstep(inner_edge, inner_edge + glow_size, dist))
		* step(inner_edge, dist) * glow_alpha * progress * pulse;

	vec3 band_rgb = mix(gap_color, stripe_color, stripe);
	float band_a = mix(gap_alpha, stripe_alpha, stripe) * pulse;
	band_rgb = mix(band_rgb, rim_color, rim * 0.85);
	band_a = max(band_a, rim * 0.90) * band_mask;

	// Premix glow and band cleanly.
	float out_a = max(band_a, glow);
	vec3 out_rgb = mix(stripe_color, band_rgb, band_mask);
	COLOR = vec4(out_rgb, clamp(out_a, 0.0, 1.0));
}
