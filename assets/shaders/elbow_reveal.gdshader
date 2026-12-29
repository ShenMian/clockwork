shader_type spatial;
render_mode cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform bool has_albedo_tex = false;
uniform vec4 albedo_col : source_color = vec4(1.0);
uniform float metallic_val : hint_range(0.0, 1.0) = 0.85;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap;
uniform bool has_roughness_tex = false;
uniform float roughness_val : hint_range(0.0, 1.0) = 0.3;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform bool has_normal_tex = false;
uniform float normal_scale_val : hint_range(-16.0, 16.0) = 1.0;
uniform float progress : hint_range(0.0, 1.0) = 1.0;

varying vec3 v_local_pos;

void vertex() {
	v_local_pos = VERTEX;
}

void fragment() {
	// Elbow arc center is local (0, -0.5, +0.5).
	// Entry port (+Z) sits at angle 0; exit port (-Y) sits at angle PI/2.
	float dy = v_local_pos.y + 0.5;
	float dz = 0.5 - v_local_pos.z;
	float ang = atan(dz, dy);
	if (ang > progress * 1.57079632679 + 0.02) {
		discard;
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
