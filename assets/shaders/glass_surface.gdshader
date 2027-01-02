shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

uniform vec2 rect_size = vec2(256.0, 48.0);
uniform float corner_radius : hint_range(0.0, 64.0) = 2.0;
uniform float blur_lod : hint_range(0.0, 5.0) = 2.0;
uniform float blur_radius : hint_range(0.0, 24.0) = 6.0;
uniform float pixel_ratio : hint_range(0.5, 4.0) = 1.0;
uniform vec4 tint_color : source_color = vec4(0.09, 0.105, 0.135, 1.0);
uniform float tint_amount : hint_range(0.0, 1.0) = 0.62;
uniform vec4 border_color : source_color = vec4(0.85, 0.88, 0.94, 0.12);
uniform float border_width : hint_range(0.0, 4.0) = 1.0;
uniform float saturation : hint_range(0.0, 2.0) = 1.0;

float rounded_box_sdf(vec2 p, vec2 half_size, float radius) {
	vec2 q = abs(p) - half_size + radius;
	return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - radius;
}

vec3 blur_backdrop(vec2 uv, vec2 screen_pixel_size) {
	// Skip full-screen mipmap pyramid generation (hint_screen_texture with filter_linear)
	// and approximate frosted glass using a 9-tap dual-radius tent filter.
	vec2 step_uv = screen_pixel_size * blur_radius * pixel_ratio;
	vec2 d1 = step_uv * 0.65;
	vec2 d2 = step_uv * 1.35;
	vec3 acc = texture(screen_texture, uv).rgb * 2.0;
	acc += texture(screen_texture, uv + vec2(-d1.x, -d1.y)).rgb;
	acc += texture(screen_texture, uv + vec2(d1.x, -d1.y)).rgb;
	acc += texture(screen_texture, uv + vec2(-d1.x, d1.y)).rgb;
	acc += texture(screen_texture, uv + vec2(d1.x, d1.y)).rgb;
	acc += texture(screen_texture, uv + vec2(d2.x, 0.0)).rgb * 0.5;
	acc += texture(screen_texture, uv + vec2(-d2.x, 0.0)).rgb * 0.5;
	acc += texture(screen_texture, uv + vec2(0.0, d2.y)).rgb * 0.5;
	acc += texture(screen_texture, uv + vec2(0.0, -d2.y)).rgb * 0.5;
	return acc * 0.125;
}

void fragment() {
	vec2 sz = max(rect_size, vec2(1.0));
	vec2 p = (UV - 0.5) * sz;
	float radius = min(corner_radius, min(sz.x, sz.y) * 0.5);
	float d = rounded_box_sdf(p, sz * 0.5, radius);
	float aa = max(fwidth(d), 0.5);
	float mask = 1.0 - smoothstep(-aa, aa, d);
	if (mask <= 0.0) {
		discard;
	}

	vec3 blurred = blur_backdrop(SCREEN_UV, SCREEN_PIXEL_SIZE);
	float luma = dot(blurred, vec3(0.2126, 0.7152, 0.0722));
	blurred = mix(vec3(luma), blurred, saturation);
	vec3 col = mix(blurred, tint_color.rgb, tint_amount);

	float inner_mask = 1.0 - smoothstep(-aa, aa, d + border_width);
	float border_mask = clamp(mask - inner_mask, 0.0, 1.0);
	col = mix(col, border_color.rgb, border_mask * border_color.a);

	COLOR = vec4(clamp(col, 0.0, 1.0), mask);
}
