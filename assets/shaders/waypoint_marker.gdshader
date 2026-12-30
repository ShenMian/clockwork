shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back;

uniform vec3 marker_color : source_color = vec3(0.24, 0.86, 0.78);
uniform vec3 box_half = vec3(0.45, 0.45, 0.45);
uniform float hovered = 0.0;
uniform float is_pad = 0.0;
uniform float pulse_speed = 2.6;

varying vec3 local_pos;
varying vec3 local_nrm;

void vertex() {
	local_pos = VERTEX;
	local_nrm = NORMAL;
}

void fragment() {
	vec3 ap = abs(local_pos) / max(box_half, vec3(0.001));
	vec3 an = abs(local_nrm);
	float u = an.x > 0.5 ? max(ap.y, ap.z) : (an.y > 0.5 ? max(ap.x, ap.z) : max(ap.x, ap.y));
	float corner_min = an.x > 0.5 ? min(ap.y, ap.z) : (an.y > 0.5 ? min(ap.x, ap.z) : min(ap.x, ap.y));
	float pulse = 0.80 + 0.20 * sin(TIME * pulse_speed);
	float alpha;
	float brightness;
	if (is_pad > 0.5) {
		float border = smoothstep(0.70, 0.88, u);
		alpha = clamp(0.22 + border * 0.48 + hovered * 0.20, 0.0, 0.92) * pulse;
		brightness = 1.0 + border * 0.30 + hovered * 0.45;
	} else {
		float border = smoothstep(0.80, 0.92, u);
		float corner = border * smoothstep(0.55, 0.74, corner_min);
		alpha = clamp(0.05 + border * (0.46 + 0.26 * hovered) + corner * 0.24 + hovered * 0.10, 0.0, 0.92) * pulse;
		brightness = 1.05 + corner * 0.25 + hovered * 0.50;
	}
	ALBEDO = marker_color * brightness;
	ALPHA = alpha;
}
