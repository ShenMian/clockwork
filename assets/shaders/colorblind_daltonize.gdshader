shader_type canvas_item;
render_mode unshaded;

// Global color-vision-deficiency compensation (Daltonization) pass.
//
// Linear-light pipeline:
//   sRGB screen -> linear RGB -> LMS -> simulate dichromacy (SIMULATION)
//   -> lost error = original - simulated -> map error onto perceivable
//      channels (ERROR TRANSFER) -> corrected linear RGB
//   -> mix(original, corrected, intensity) -> sRGB.
//
// This is daltonization (compensation), NOT simulation. The simulation
// matrices only estimate which part of a color a dichromat cannot see; that
// lost error is then added back on channels they can still perceive.

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;

// 0 = off, 1 = protanopia, 2 = deuteranopia, 3 = tritanopia.
uniform int mode = 0;
uniform float intensity : hint_range(0.0, 1.0) = 1.0;
// false: 2D canvas backbuffer is sRGB-encoded (default in Forward+, Mobile and
// Compatibility). true: HDR 2D is enabled (Forward+/Mobile only) and the
// backbuffer is already linear.
uniform bool screen_is_linear = false;

const float ERR_SHIFT = 0.7;


vec3 srgb_to_linear(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	vec3 lo = c / 12.92;
	vec3 hi = pow((c + 0.055) / 1.055, vec3(2.4));
	return mix(lo, hi, step(vec3(0.04045), c));
}


vec3 linear_to_srgb(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	vec3 lo = c * 12.92;
	vec3 hi = 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055;
	return mix(lo, hi, step(vec3(0.0031308), c));
}


// Linear RGB -> LMS (Smith-Pokorny cone fundamentals, as used by Daltonize).
vec3 rgb_to_lms(vec3 c) {
	return vec3(
		dot(vec3(17.8824, 43.5161, 4.11935), c),
		dot(vec3(3.45565, 27.1554, 3.86714), c),
		dot(vec3(0.0299566, 0.184309, 1.46709), c)
	);
}


// LMS -> linear RGB (inverse of rgb_to_lms).
vec3 lms_to_rgb(vec3 c) {
	return vec3(
		dot(vec3(0.0809444479, -0.1305044092, 0.1167210664), c),
		dot(vec3(-0.0102485335, 0.0540193266, -0.1136147082), c),
		dot(vec3(-0.0003652969, -0.0041216147, 0.6935114049), c)
	);
}


// SIMULATION matrices (LMS -> LMS): replace the missing cone response with a
// mix of the other two. The last coefficient is solved so that neutral
// gray/white/black are fixed points (D * LMS(white) = LMS(white)).
// Model: Smith & Pokorny (1975) / Fidaner et al. (2005) Daltonize.
vec3 simulate_lms(vec3 lms, int m) {
	if (m == 1) {
		// Protanopia (L missing): L' = 2.02344 M - 2.525759 S
		return vec3(2.02344 * lms.y - 2.525759 * lms.z, lms.y, lms.z);
	}
	if (m == 2) {
		// Deuteranopia (M missing): M' = 0.494207 L + 1.248284 S
		return vec3(lms.x, 0.494207 * lms.x + 1.248284 * lms.z, lms.z);
	}
	// Tritanopia (S missing): S' = -0.395913 L + 0.801107 M
	return vec3(lms.x, lms.y, -0.395913 * lms.x + 0.801107 * lms.y);
}


// ERROR-TRANSFER matrices: map the lost error (original - simulated) onto
// channels the dichromat still perceives and add it back to the original.
//   Protanopia / Deuteranopia: classic Daltonize error shift, 0.7 of the red
//   channel error is pushed into green and blue; the residual green/blue
//   error is kept. Blues and yellows stay stable, reds gain green/blue.
//   Tritanopia: the lost S-cone error is redistributed in LMS onto L and M
//   (0.7 each). Shifting blue error into green in RGB washes tritanopia out,
//   while LMS redistribution moves reds toward orange and greens away from
//   blue without touching neutral colors.
vec3 compensate_linear(vec3 linear_rgb, vec3 lms, vec3 sim_lms, int m) {
	if (m == 3) {
		float s_err = lms.z - sim_lms.z;
		vec3 delta_lms = vec3(ERR_SHIFT * s_err, ERR_SHIFT * s_err, 0.0);
		return linear_rgb + lms_to_rgb(delta_lms);
	}
	vec3 simulated_rgb = lms_to_rgb(sim_lms);
	vec3 err = linear_rgb - simulated_rgb;
	return linear_rgb + vec3(0.0, ERR_SHIFT * err.r + err.g, ERR_SHIFT * err.r + err.b);
}


void fragment() {
	vec4 src = texture(screen_texture, SCREEN_UV);
	vec3 out_rgb = src.rgb;
	if (mode > 0 && intensity > 0.0) {
		vec3 lin = screen_is_linear ? src.rgb : srgb_to_linear(src.rgb);
		vec3 lms = rgb_to_lms(lin);
		vec3 sim_lms = simulate_lms(lms, mode);
		vec3 corrected = compensate_linear(lin, lms, sim_lms, mode);

		vec3 out_lin = clamp(mix(lin, corrected, clamp(intensity, 0.0, 1.0)), 0.0, 1.0);
		out_rgb = screen_is_linear ? out_lin : linear_to_srgb(out_lin);
	}
	COLOR = vec4(clamp(out_rgb, 0.0, 1.0), src.a);
}
