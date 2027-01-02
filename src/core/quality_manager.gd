extends Node
## Centralized quality tier & platform graphics policy.
## The tier is selected automatically from platform/renderer; individual user
## overrides in SaveManager (shadows, ambient) take precedence.

enum Tier { LOW = 0, MEDIUM = 1, HIGH = 2 }

const AMBIENT_FALLBACK_COLOR: Color = Color(0.65, 0.68, 0.73, 1.0)
const COMPAT_SKY_AMBIENT_COLOR: Color = Color(0.76, 0.78, 0.80, 1.0)
const COMPAT_SKY_AMBIENT_ENERGY: float = 1.0
const COMPAT_LIGHT_ENERGY_SCALE: float = 0.25
const COMPAT_ADJUSTMENT_CONTRAST: float = 1.02
const COMPAT_SHADOW_BIAS: float = 0.05
const COMPAT_SHADOW_NORMAL_BIAS: float = 0.9
const MSAA_MODES: Dictionary = {
	"off": Viewport.MSAA_DISABLED,
	"2x": Viewport.MSAA_2X,
	"4x": Viewport.MSAA_4X,
	"8x": Viewport.MSAA_8X,
}
const SSAO_QUALITY_CONFIG: Dictionary = {
	"very_low": {"quality": RenderingServer.ENV_SSAO_QUALITY_VERY_LOW, "half_size": true, "blur_passes": 1},
	"low": {"quality": RenderingServer.ENV_SSAO_QUALITY_LOW, "half_size": true, "blur_passes": 2},
	"medium": {"quality": RenderingServer.ENV_SSAO_QUALITY_MEDIUM, "half_size": true, "blur_passes": 2},
	"high": {"quality": RenderingServer.ENV_SSAO_QUALITY_HIGH, "half_size": false, "blur_passes": 2},
	"ultra": {"quality": RenderingServer.ENV_SSAO_QUALITY_ULTRA, "half_size": false, "blur_passes": 3},
}
const SSAO_ADAPTIVE_TARGET: float = 0.5
const SSAO_FADEOUT_FROM: float = 50.0
const SSAO_FADEOUT_TO: float = 300.0


static func is_forward_plus() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"


static func is_compatibility() -> bool:
	return RenderingServer.get_current_rendering_method() == "gl_compatibility"


static func detect_auto_tier(method: String = "") -> int:
	var m: String = method if not method.is_empty() else RenderingServer.get_current_rendering_method()
	if OS.has_feature("web"):
		return Tier.MEDIUM
	if OS.has_feature("android"):
		return Tier.LOW if m == "gl_compatibility" else Tier.MEDIUM
	return Tier.HIGH


static func get_effective_tier(save: SaveManager = null) -> int:
	if save != null:
		match save.get_quality_preset():
			"low": return Tier.LOW
			"medium": return Tier.MEDIUM
			"high": return Tier.HIGH
	return detect_auto_tier()


static func get_supported_aa_modes(method: String = "") -> Array[String]:
	var m: String = method if not method.is_empty() else RenderingServer.get_current_rendering_method()
	match m:
		"forward_plus":
			return ["off", "fxaa", "smaa", "taa", "msaa_2x", "msaa_4x", "msaa_8x"]
		"mobile":
			return ["off", "fxaa", "smaa", "msaa_2x", "msaa_4x", "msaa_8x"]
		_:
			return ["off", "msaa_2x", "msaa_4x", "msaa_8x"]


static func get_default_aa_mode(method: String = "") -> String:
	var m: String = method if not method.is_empty() else RenderingServer.get_current_rendering_method()
	return "off" if m == "gl_compatibility" else "fxaa"


static func resolve_aa_mode(requested: String, method: String = "") -> String:
	var m: String = method if not method.is_empty() else RenderingServer.get_current_rendering_method()
	var supported: Array[String] = get_supported_aa_modes(m)
	if requested in supported:
		return requested
	if requested == "taa" and "fxaa" in supported:
		return "fxaa"
	return "off"


static func get_preset_values(preset: String, method: String = "") -> Dictionary:
	var m: String = method if not method.is_empty() else RenderingServer.get_current_rendering_method()
	var tier: int
	match preset:
		"low": tier = Tier.LOW
		"medium": tier = Tier.MEDIUM
		"high": tier = Tier.HIGH
		_: tier = detect_auto_tier(m)
	var default_aa: String = get_default_aa_mode(m)
	match tier:
		Tier.LOW:
			return {
				"shadows_mode": "off",
				"ambient_mode": "color",
				"ssao_enabled": false,
				"ssao_quality": "very_low",
				"aa_mode": "off",
			}
		Tier.MEDIUM:
			return {
				"shadows_mode": "on",
				"ambient_mode": "sky",
				"ssao_enabled": false,
				"ssao_quality": "very_low",
				"aa_mode": default_aa,
			}
		_:
			return {
				"shadows_mode": "on",
				"ambient_mode": "sky",
				"ssao_enabled": true,
				"ssao_quality": "very_low",
				"aa_mode": default_aa,
			}


static func apply_preset_to_save(save: SaveManager, preset: String, method: String = "") -> void:
	if save == null:
		return
	save.set_quality_preset(preset)
	if preset == "custom":
		return
	var vals: Dictionary = get_preset_values(preset, method)
	save.set_shadows_mode(str(vals["shadows_mode"]))
	save.set_ambient_mode(str(vals["ambient_mode"]))
	save.set_ssao_enabled(bool(vals["ssao_enabled"]))
	save.set_ssao_quality(str(vals["ssao_quality"]))
	save.set_aa_mode(str(vals["aa_mode"]))


static func apply_aa_mode_to_viewport(viewport: Viewport, aa_mode: String) -> void:
	if viewport == null:
		return
	viewport.use_taa = false
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	match aa_mode:
		"fxaa":
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
		"smaa":
			viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
		"taa":
			viewport.use_taa = true
		"msaa_2x":
			viewport.msaa_3d = Viewport.MSAA_2X
		"msaa_4x":
			viewport.msaa_3d = Viewport.MSAA_4X
		"msaa_8x":
			viewport.msaa_3d = Viewport.MSAA_8X


static func get_effective_shadows(save: SaveManager) -> bool:
	if save != null:
		return save.get_shadows_mode() == "on"
	return detect_auto_tier() != Tier.LOW


static func get_effective_ambient_sky(save: SaveManager) -> bool:
	if save != null:
		return save.get_ambient_mode() == "sky"
	return detect_auto_tier() != Tier.LOW


static func get_shadow_atlas_size(tier: int) -> int:
	return 2048 if tier == Tier.HIGH else 1024


static func get_thumbnail_size(tier: int) -> int:
	match tier:
		Tier.LOW: return 128
		Tier.MEDIUM: return 160
		_: return 192


static func get_thumbnail_pool_size(tier: int) -> int:
	match tier:
		Tier.LOW: return 24
		Tier.MEDIUM: return 36
		_: return 48


static func get_thumbnail_throttle_frames(tier: int) -> int:
	return 2 if tier == Tier.LOW else 1


static func get_lod_threshold(tier: int) -> float:
	match tier:
		Tier.LOW: return 4.0
		Tier.MEDIUM: return 2.0
		_: return 1.0


static func get_scaling_3d(tier: int) -> float:
	if OS.has_feature("android") or OS.has_feature("web"):
		match tier:
			Tier.LOW: return 0.6
			Tier.MEDIUM: return 0.75
			_: return 1.0
	return 1.0


func apply_to_scene(
	save: SaveManager,
	env: Environment,
	key_light: SpotLight3D,
	viewport: Viewport
) -> void:
	var tier: int = get_effective_tier(save)
	var use_shadows: bool = get_effective_shadows(save)
	var use_sky: bool = get_effective_ambient_sky(save)

	var compat: bool = is_compatibility()

	if env != null:
		if compat:
			# Compatibility renders 3D to LDR before AgX tonemapping; high
			# contrast amplifies clipping on bright maple crates.
			env.adjustment_contrast = COMPAT_ADJUSTMENT_CONTRAST
		if use_sky:
			# In Godot's Compatibility renderer, AMBIENT_SOURCE_SKY ignores
			# ambient_light_energy and renders clamped LDR ambient far too dark.
			# Keep sky reflections while supplying calibrated ambient color.
			if compat:
				env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
				env.ambient_light_color = COMPAT_SKY_AMBIENT_COLOR
				env.ambient_light_energy = COMPAT_SKY_AMBIENT_ENERGY
			else:
				env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
			if env.sky != null:
				env.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
				env.sky.radiance_size = Sky.RADIANCE_SIZE_256 if tier == Tier.HIGH else Sky.RADIANCE_SIZE_128
		else:
			env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			env.ambient_light_color = AMBIENT_FALLBACK_COLOR
			if compat:
				env.ambient_light_energy = COMPAT_SKY_AMBIENT_ENERGY
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED

		var fp: bool = is_forward_plus()
		var ao_on: bool = save.get_ssao_enabled() if save != null else (tier == Tier.HIGH)
		env.ssao_enabled = fp and ao_on
		if fp:
			var ao_q: String = save.get_ssao_quality() if save != null else "very_low"
			var cfg: Dictionary = SSAO_QUALITY_CONFIG.get(ao_q, SSAO_QUALITY_CONFIG["very_low"])
			RenderingServer.environment_set_ssao_quality(
				int(cfg["quality"]),
				bool(cfg["half_size"]),
				SSAO_ADAPTIVE_TARGET,
				int(cfg["blur_passes"]),
				SSAO_FADEOUT_FROM,
				SSAO_FADEOUT_TO
			)

	if key_light != null:
		key_light.shadow_enabled = use_shadows
		if compat:
			key_light.shadow_bias = COMPAT_SHADOW_BIAS
			key_light.shadow_normal_bias = COMPAT_SHADOW_NORMAL_BIAS
			var rig: Node = key_light.get_parent()
			if rig != null:
				for child in rig.get_children():
					if (child is SpotLight3D or child is OmniLight3D or child is DirectionalLight3D) and not child.has_meta("compat_light_scaled"):
						child.light_energy *= COMPAT_LIGHT_ENERGY_SCALE
						child.set_meta("compat_light_scaled", true)

	if viewport != null:
		viewport.positional_shadow_atlas_size = get_shadow_atlas_size(tier) if use_shadows else 0
		# SpotLight3D uses the positional shadow atlas; 16-bit depth causes
		# severe shadow acne in WebGL2 / Compatibility.
		viewport.positional_shadow_atlas_16_bits = false
		viewport.set_positional_shadow_atlas_quadrant_subdiv(0, Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_1)
		var req_aa: String = save.get_aa_mode() if save != null else get_default_aa_mode()
		var resolved_aa: String = resolve_aa_mode(req_aa)
		apply_aa_mode_to_viewport(viewport, resolved_aa)
		viewport.mesh_lod_threshold = get_lod_threshold(tier)
		var target_scale: float = get_scaling_3d(tier)
		if not is_equal_approx(viewport.scaling_3d_scale, target_scale):
			viewport.scaling_3d_scale = target_scale
