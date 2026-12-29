shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool has_albedo_tex = false;
uniform vec4 albedo_col : source_color = vec4(1.0);
uniform float metallic_val : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap;
uniform bool has_roughness_tex = false;
uniform float roughness_val : hint_range(0.0, 1.0) = 1.0;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform bool has_normal_tex = false;
uniform float normal_scale_val : hint_range(-16.0, 16.0) = 1.0;
uniform float alpha_val : hint_range(0.0, 1.0) = 1.0;

// Ordered 4x4 Bayer matrix (values 0..15 mapped to 0.5..15.5 / 16.0).
// Produces a uniform, noise-free screen-door pattern in the opaque pass so
// depth writes stay exact and transparent overlays (hover outline) never
// affect wall sorting.
float bayer4x4(ivec2 p) {
	int x = p.x & 3;
	int y = p.y & 3;
	int idx = 0;
	if (y == 0) {
		idx = (x == 0) ? 0 : ((x == 1) ? 8 : ((x == 2) ? 2 : 10));
	} else if (y == 1) {
		idx = (x == 0) ? 12 : ((x == 1) ? 4 : ((x == 2) ? 14 : 6));
	} else if (y == 2) {
		idx = (x == 0) ? 3 : ((x == 1) ? 11 : ((x == 2) ? 1 : 9));
	} else {
		idx = (x == 0) ? 15 : ((x == 1) ? 7 : ((x == 2) ? 13 : 5));
	}
	return (float(idx) + 0.5) / 16.0;
}

void fragment() {
	if (alpha_val < 0.999) {
		float threshold = bayer4x4(ivec2(FRAGCOORD.xy));
		if (alpha_val < threshold) {
			discard;
		}
	}
	vec3 col = albedo_col.rgb;
	if (has_albedo_tex) {
		col *= texture(albedo_tex, UV).rgb;
	}
	float rgh = roughness_val;
	if (has_roughness_tex) {
		rgh *= texture(roughness_tex, UV).g;
	}
	ALBEDO = col;
	METALLIC = metallic_val;
	ROUGHNESS = rgh;
	if (has_normal_tex) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
		NORMAL_MAP_DEPTH = normal_scale_val;
	}
}
