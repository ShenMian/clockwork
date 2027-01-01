shader_type sky;

// The board and thumbnails share the same HDR reflection cards.

uniform vec3 bg_top_color : source_color = vec3(0.246, 0.294, 0.338);
uniform vec3 bg_horizon_color : source_color = vec3(0.335, 0.396, 0.457);
uniform vec3 bg_bottom_color : source_color = vec3(0.37, 0.432, 0.49);

uniform vec3 studio_top_color : source_color = vec3(0.26, 0.32, 0.39);
uniform vec3 studio_horizon_color : source_color = vec3(0.20, 0.19, 0.18);
uniform vec3 studio_bottom_color : source_color = vec3(0.24, 0.23, 0.22);

uniform vec3 key_box_dir = vec3(0.88, 0.69, -0.10);
uniform vec3 key_box_color : source_color = vec3(1.0, 0.96, 0.89);
uniform float key_box_energy = 2.4;

uniform vec3 strip_box_dir = vec3(0.79, 0.32, -0.43);
uniform vec3 strip_box_color : source_color = vec3(1.0, 0.98, 0.95);
uniform float strip_box_energy = 4.8;

uniform vec3 fill_box_dir = vec3(-0.39, 0.08, 0.75);
uniform vec3 fill_box_color : source_color = vec3(1.0, 0.91, 0.78);
uniform float fill_box_energy = 0.84;

uniform vec3 rim_box_dir = vec3(-0.27, 0.94, -0.085);
uniform vec3 rim_box_color : source_color = vec3(0.91, 0.96, 1.0);
uniform float rim_box_energy = 1.3;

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
		// Warm bounce from the front reflector
		col += fill_box_color * fill_box_energy * softbox_rect(d, fill_box_dir, vec2(0.65, 0.48), 0.30);
		// Crisp back-top rim strip to separate silhouettes from background
		col += rim_box_color * rim_box_energy * softbox_rect(d, rim_box_dir, vec2(0.70, 0.20), 0.14);
		// Secondary low horizon bounce band for lower bevel readability
		float band = (d.y + 0.06) * 4.5;
		col += vec3(0.14, 0.15, 0.17) * exp(-band * band);

		COLOR = col;
	} else {
		// Keep the light on the sweep aligned with the camera-mounted key.
		vec2 uv = SCREEN_UV;
		vec3 col = mix(bg_top_color, bg_horizon_color, smoothstep(0.0, 0.52, uv.y));
		col = mix(col, bg_bottom_color, smoothstep(0.52, 1.0, uv.y));
		vec2 spill = (uv - vec2(0.81, 0.84)) * vec2(3.75, 3.55);
		vec2 shade = (uv - vec2(0.443, 0.81)) * vec2(5.9, 5.3);
		col += vec3(0.12, 0.115, 0.105) * exp(-dot(spill, spill));
		COLOR = col * (1.0 - 0.85 * exp(-dot(shade, shade)));
	}
}
