extends Node
## Centralized quality tier & platform graphics policy.
## Tiers provide defaults; individual user overrides in SaveManager (shadows, ambient)
## take precedence over the active tier.

enum Tier { LOW = 0, MEDIUM = 1, HIGH = 2 }

const TIER_NAMES: Dictionary = {
	"low": Tier.LOW,
	"medium": Tier.MEDIUM,
	"high": Tier.HIGH,
}

const AMBIENT_FALLBACK_COLOR: Color = Color(0.36, 0.39, 0.44, 1.0)


static func is_forward_plus() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"


static func detect_auto_tier() -> int:
	var method: String = RenderingServer.get_current_rendering_method()
	if OS.has_feature("web"):
		return Tier.MEDIUM
	if OS.has_feature("android"):
		return Tier.LOW if method == "gl_compatibility" else Tier.MEDIUM
	return Tier.HIGH


static func get_effective_tier(save: SaveManager) -> int:
	var raw: String = save.get_quality_tier() if save != null else "auto"
	if TIER_NAMES.has(raw):
		return int(TIER_NAMES[raw])
	return detect_auto_tier()


static func get_effective_shadows(save: SaveManager) -> bool:
	var raw: String = save.get_shadows_mode() if save != null else "auto"
	if raw == "on":
		return true
	if raw == "off":
		return false
	return get_effective_tier(save) != Tier.LOW


static func get_effective_ambient_sky(save: SaveManager) -> bool:
	var raw: String = save.get_ambient_mode() if save != null else "auto"
	if raw == "sky":
		return true
	if raw == "color":
		return false
	return get_effective_tier(save) != Tier.LOW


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
	key_light: DirectionalLight3D,
	viewport: Viewport
) -> void:
	var tier: int = get_effective_tier(save)
	var use_shadows: bool = get_effective_shadows(save)
	var use_sky: bool = get_effective_ambient_sky(save)

	if env != null:
		if use_sky:
			env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
			env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
			if env.sky != null:
				env.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
				env.sky.radiance_size = Sky.RADIANCE_SIZE_64 if tier == Tier.HIGH else Sky.RADIANCE_SIZE_32
		else:
			env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
			env.ambient_light_color = AMBIENT_FALLBACK_COLOR
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED

		if is_forward_plus():
			env.ssao_enabled = save.get_ssao_enabled() if save != null else (tier == Tier.HIGH)

	if key_light != null:
		key_light.shadow_enabled = use_shadows

	if DisplayServer.get_name() != "headless":
		RenderingServer.directional_shadow_atlas_set_size(get_shadow_atlas_size(tier), true)

	if viewport != null:
		viewport.mesh_lod_threshold = get_lod_threshold(tier)
		var target_scale: float = get_scaling_3d(tier)
		if not is_equal_approx(viewport.scaling_3d_scale, target_scale):
			viewport.scaling_3d_scale = target_scale
