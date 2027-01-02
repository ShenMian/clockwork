shader_type canvas_item;

uniform vec4 outline_color : source_color = vec4(1.0, 0.84, 0.46, 1.0);
uniform float outline_width : hint_range(1.0, 5.0, 1.0) = 2.0;
uniform float fill_tint : hint_range(0.0, 0.5) = 0.08;
uniform float pulse_speed : hint_range(0.0, 10.0) = 0.0;

const float ALPHA_LOW = 0.25;
const float ALPHA_HIGH = 0.75;

void fragment() {
	vec2 offset = TEXTURE_PIXEL_SIZE * outline_width;
	float center_alpha = texture(TEXTURE, UV).a;

	float pulse = 1.0;
	if (pulse_speed > 0.0) {
		pulse = 0.78 + 0.22 * sin(TIME * pulse_speed * 6.28318530718);
	}

	float fill_mask = smoothstep(ALPHA_LOW, ALPHA_HIGH, center_alpha);
	float neighbor_alpha = 0.0;
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(offset.x, 0.0)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(-offset.x, 0.0)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(0.0, offset.y)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(0.0, -offset.y)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(offset.x, offset.y)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(-offset.x, offset.y)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(offset.x, -offset.y)).a);
	neighbor_alpha = max(neighbor_alpha, texture(TEXTURE, UV + vec2(-offset.x, -offset.y)).a);

	float edge_mask = smoothstep(ALPHA_LOW, ALPHA_HIGH, neighbor_alpha) * (1.0 - fill_mask);
	float out_alpha = max(edge_mask, fill_mask * fill_tint);
	if (out_alpha <= 0.004) {
		discard;
	}
	COLOR = vec4(outline_color.rgb * pulse, outline_color.a * out_alpha);
}
