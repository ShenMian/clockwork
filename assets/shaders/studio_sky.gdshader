shader_type sky;

// Studio softbox reflection environment for EEVEE-like metallic and clearcoat sheen.
// AT_CUBEMAP_PASS renders high-contrast HDR softboxes against dark studio walls;
// the visible background pass renders a calm slate gradient for UI legibility.

uniform vec3 bg_top_color : source_color = vec3(0.215, 0.245, 0.295);
uniform vec3 bg_horizon_color : source_color = vec3(0.245, 0.275, 0.335);
uniform vec3 bg_bottom_color : source_color = vec3(0.155, 0.18, 0.22);

uniform vec3 studio_top_color : source_color = vec3(0.18, 0.21, 0.27);
uniform vec3 studio_horizon_color : source_color = vec3(0.11, 0.13, 0.17);
uniform vec3 studio_bottom_color : source_color = vec3(0.05, 0.06, 0.08);

uniform vec3 key_box_dir = vec3(0.36, 0.88, 0.31);
uniform vec3 key_box_color : source_color = vec3(1.0, 0.96, 0.89);
uniform float key_box_energy = 2.9;

uniform vec3 strip_box_dir = vec3(0.86, 0.30, -0.41);
uniform vec3 strip_box_color : source_color = vec3(1.0, 0.98, 0.95);
uniform float strip_box_energy = 3.2;

uniform vec3 fill_box_dir = vec3(-0.78, 0.26, 0.57);
uniform vec3 fill_box_color : source_color = vec3(0.74, 0.85, 1.0);
uniform float fill_box_energy = 1.6;

uniform vec3 rim_box_dir = vec3(-0.44, 0.58, -0.68);
uniform vec3 rim_box_color : source_color = vec3(0.88, 0.94, 1.0);
uniform float rim_box_energy = 3.6;

float softbox_rect(vec3 dir, vec3 center, vec2 half_size, float softness) {
	vec3 c = normalize(center);
	float facing = dot(dir, c);
	if (facing <= 0.05) {
		return 0.0;
	}
	vec3 ref_up = abs(c.y) > 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec3 tangent = normalize(cross(ref_up, c));
	vec3 bitangent = cross(c, tangent);
	vec2 uv = vec2(dot(dir, tangent), dot(dir, bitangent)) / facing;
	vec2 d = abs(uv) - half_size;
	float dist = length(max(d, vec2(0.0))) + min(max(d.x, d.y), 0.0);
	return 1.0 - smoothstep(-softness, softness, dist);
}

void sky() {
	vec3 d = normalize(EYEDIR);
	if (AT_CUBEMAP_PASS) {
		vec3 col = mix(studio_horizon_color, studio_top_color, smoothstep(0.0, 0.75, max(d.y, 0.0)));
		col = mix(col, studio_bottom_color, smoothstep(0.0, 0.65, max(-d.y, 0.0)));

		// Broad overhead key softbox for silky specular wrap on curved metals & clearcoat bevels
		col += key_box_color * key_box_energy * softbox_rect(d, key_box_dir, vec2(0.55, 0.42), 0.22);
		// Tall side strip light for crisp parallel metallic highlight bands on piston ribs/barrels
		col += strip_box_color * strip_box_energy * softbox_rect(d, strip_box_dir, vec2(0.18, 0.62), 0.14);
		// Broad cool fill reflector card
		col += fill_box_color * fill_box_energy * softbox_rect(d, fill_box_dir, vec2(0.65, 0.48), 0.30);
		// Crisp back-top rim strip to separate silhouettes from background
		col += rim_box_color * rim_box_energy * softbox_rect(d, rim_box_dir, vec2(0.70, 0.20), 0.14);
		// Secondary low horizon bounce band for lower bevel readability
		col += vec3(0.45, 0.50, 0.58) * 0.45 * exp(-pow((d.y + 0.06) * 4.5, 2.0));

		COLOR = col;
	} else {
		// Calm, slightly brighter studio sweep background with gentle vertical depth
		vec3 col = mix(bg_horizon_color, bg_top_color, smoothstep(0.0, 0.85, max(d.y, 0.0)));
		col = mix(col, bg_bottom_color, smoothstep(0.0, 0.75, max(-d.y, 0.0)));
		COLOR = col;
	}
}
