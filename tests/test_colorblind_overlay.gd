extends SceneTree
## Headless verification for the global ColorblindOverlay scene, SaveManager API
## and a GDScript mirror of the shader's daltonization math.
## Run: godot --headless --path . --script res://tests/test_colorblind_overlay.gd

const SHADER_PATH: String = "res://assets/shaders/colorblind_daltonize.gdshader"
const ERR_SHIFT: float = 0.7

const RGB_TO_LMS: Array[Vector3] = [
	Vector3(17.8824, 43.5161, 4.11935),
	Vector3(3.45565, 27.1554, 3.86714),
	Vector3(0.0299566, 0.184309, 1.46709),
]
const LMS_TO_RGB: Array[Vector3] = [
	Vector3(0.0809444479, -0.1305044092, 0.1167210664),
	Vector3(-0.0102485335, 0.0540193266, -0.1136147082),
	Vector3(-0.0003652969, -0.0041216147, 0.6935114049),
]
const SHADER_CONSTANTS: Array[String] = [
	"17.8824", "43.5161", "4.11935",
	"3.45565", "27.1554", "3.86714",
	"0.0299566", "0.184309", "1.46709",
	"0.0809444479", "-0.1305044092", "0.1167210664",
	"-0.0102485335", "0.0540193266", "-0.1136147082",
	"-0.0003652969", "-0.0041216147", "0.6935114049",
	"2.02344", "2.525759", "0.494207", "1.248284", "-0.395913", "0.801107",
	"ERR_SHIFT = 0.7",
]

var _checks: int = 0
var _failures: int = 0


func _init() -> void:
	call_deferred("_run")


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _srgb_channel_to_linear(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	if x <= 0.04045:
		return x / 12.92
	return pow((x + 0.055) / 1.055, 2.4)


func _linear_channel_to_srgb(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	if x <= 0.0031308:
		return x * 12.92
	return 1.055 * pow(x, 1.0 / 2.4) - 0.055


func _srgb_to_linear(c: Vector3) -> Vector3:
	return Vector3(
		_srgb_channel_to_linear(c.x),
		_srgb_channel_to_linear(c.y),
		_srgb_channel_to_linear(c.z)
	)


func _linear_to_srgb(c: Vector3) -> Vector3:
	return Vector3(
		_linear_channel_to_srgb(c.x),
		_linear_channel_to_srgb(c.y),
		_linear_channel_to_srgb(c.z)
	)


func _rgb_to_lms(c: Vector3) -> Vector3:
	return Vector3(
		RGB_TO_LMS[0].dot(c),
		RGB_TO_LMS[1].dot(c),
		RGB_TO_LMS[2].dot(c)
	)


func _lms_to_rgb(c: Vector3) -> Vector3:
	return Vector3(
		LMS_TO_RGB[0].dot(c),
		LMS_TO_RGB[1].dot(c),
		LMS_TO_RGB[2].dot(c)
	)


func _simulate_lms(lms: Vector3, mode: int) -> Vector3:
	if mode == 1:
		return Vector3(2.02344 * lms.y - 2.525759 * lms.z, lms.y, lms.z)
	if mode == 2:
		return Vector3(lms.x, 0.494207 * lms.x + 1.248284 * lms.z, lms.z)
	return Vector3(lms.x, lms.y, -0.395913 * lms.x + 0.801107 * lms.y)


func _compensate_linear(lin: Vector3, lms: Vector3, sim_lms: Vector3, mode: int) -> Vector3:
	if mode == 3:
		var s_err: float = lms.z - sim_lms.z
		return lin + _lms_to_rgb(Vector3(ERR_SHIFT * s_err, ERR_SHIFT * s_err, 0.0))
	var sim_rgb: Vector3 = _lms_to_rgb(sim_lms)
	var err: Vector3 = lin - sim_rgb
	return lin + Vector3(0.0, ERR_SHIFT * err.x + err.y, ERR_SHIFT * err.x + err.z)


func _simulate_srgb(rgb: Vector3, mode: int) -> Vector3:
	var lin: Vector3 = _srgb_to_linear(rgb)
	return _linear_to_srgb(_lms_to_rgb(_simulate_lms(_rgb_to_lms(lin), mode)))


func _daltonize_srgb(rgb: Vector3, mode: int, intensity: float = 1.0) -> Vector3:
	var lin: Vector3 = _srgb_to_linear(rgb)
	var lms: Vector3 = _rgb_to_lms(lin)
	var sim_lms: Vector3 = _simulate_lms(lms, mode)
	var corrected: Vector3 = _compensate_linear(lin, lms, sim_lms, mode)
	var out_lin: Vector3 = Vector3(
		clampf(lerpf(lin.x, corrected.x, clampf(intensity, 0.0, 1.0)), 0.0, 1.0),
		clampf(lerpf(lin.y, corrected.y, clampf(intensity, 0.0, 1.0)), 0.0, 1.0),
		clampf(lerpf(lin.z, corrected.z, clampf(intensity, 0.0, 1.0)), 0.0, 1.0)
	)
	return _linear_to_srgb(out_lin)


func _max_channel_gap(a: Vector3, b: Vector3) -> float:
	return maxf(absf(a.x - b.x), maxf(absf(a.y - b.y), absf(a.z - b.z)))


func _run() -> void:
	await process_frame
	var path: String = "user://test_clockwork_colorblind.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var scene: PackedScene = load("res://scenes/ui/colorblind_overlay.tscn")
	var overlay: CanvasLayer = scene.instantiate() as CanvasLayer
	get_root().add_child(overlay)
	await process_frame

	_assert(overlay.layer == 50, "overlay CanvasLayer should be layer 50")
	_assert(not overlay.visible, "overlay should start hidden when off")
	var rect: ColorRect = overlay.get_node("Filter") as ColorRect
	_assert(rect.mouse_filter == Control.MOUSE_FILTER_IGNORE, "filter ColorRect must ignore mouse")
	_assert(rect.anchor_right == 1.0 and rect.anchor_bottom == 1.0, "filter should cover full rect")
	var mat: ShaderMaterial = rect.material as ShaderMaterial
	_assert(mat != null and mat.shader != null, "filter needs a ShaderMaterial")
	var shader: Shader = mat.shader
	var code: String = shader.code if shader != null else ""
	_assert(code.contains("hint_screen_texture, repeat_disable, filter_nearest"), "shader screen_texture hints mismatch")
	_assert(code.contains("simulate_lms") and code.contains("compensate_linear"), "shader must separate simulation and error transfer")
	_assert(code.contains("mix(lin, corrected") and code.contains("clamp(out_rgb, 0.0, 1.0)"), "shader must mix by intensity and clamp final RGB")
	_assert(code.contains("src.a"), "shader must preserve source alpha")
	for constant in SHADER_CONSTANTS:
		_assert(code.contains(constant), "shader constant drifted from test mirror: %s" % constant)

	var states: Array = []
	overlay.state_changed.connect(func(mode: String, intensity: float) -> void:
		states.append([mode, intensity])
	)

	overlay.set_colorblind_mode("protanopia", 0.8)
	_assert(overlay.visible, "overlay should show for protanopia")
	_assert(int(mat.get_shader_parameter("mode")) == 1, "protanopia shader mode mismatch")
	_assert(is_equal_approx(float(mat.get_shader_parameter("intensity")), 0.8), "intensity param mismatch")
	_assert(
		overlay.get_colorblind_mode() == "protanopia"
		and is_equal_approx(overlay.get_colorblind_intensity(), 0.8),
		"getter mismatch"
	)
	_assert(states.size() == 1 and states.back()[0] == "protanopia", "state_changed signal mismatch")

	overlay.set_colorblind_mode("deuteranopia", 0.5)
	_assert(int(mat.get_shader_parameter("mode")) == 2 and overlay.visible, "deuteranopia apply mismatch")
	overlay.set_colorblind_mode("tritanopia", 1.0)
	_assert(int(mat.get_shader_parameter("mode")) == 3 and overlay.visible, "tritanopia apply mismatch")

	overlay.set_colorblind_mode("tritanopia", 0.0)
	_assert(not overlay.visible, "zero intensity must hide overlay")
	_assert(not overlay.is_effect_active(), "zero intensity should be inactive")
	overlay.set_colorblind_mode("tritanopia", 0.25)
	_assert(overlay.visible, "nonzero intensity should show overlay")
	overlay.set_colorblind_mode("tritanopia")
	_assert(is_equal_approx(overlay.get_colorblind_intensity(), 0.25), "omitted intensity should keep previous value")

	overlay.set_colorblind_mode("off", 1.0)
	_assert(not overlay.visible, "off mode must hide overlay")
	_assert(int(mat.get_shader_parameter("mode")) == 0, "off mode shader param mismatch")
	overlay.set_colorblind_mode("bogus", 0.7)
	_assert(overlay.get_colorblind_mode() == "off" and not overlay.visible, "invalid mode should fall back to off")

	var sm: SaveManager = SaveManager.new(path)
	_assert(
		sm.get_colorblind_mode() == "off"
		and is_equal_approx(sm.get_colorblind_intensity(), 1.0),
		"missing save should default to off at 1.0"
	)
	sm.set_colorblind_mode("deuteranopia")
	sm.set_colorblind_intensity(0.45)
	sm.save_to_disk()
	var reloaded: SaveManager = SaveManager.new(path)
	overlay.apply_from_save(reloaded)
	_assert(
		overlay.visible
		and overlay.get_colorblind_mode() == "deuteranopia"
		and is_equal_approx(overlay.get_colorblind_intensity(), 0.45),
		"apply_from_save mismatch"
	)
	_assert(
		int(mat.get_shader_parameter("mode")) == 2
		and is_equal_approx(float(mat.get_shader_parameter("intensity")), 0.45),
		"apply_from_save shader uniforms mismatch"
	)
	overlay.apply_from_save(null)
	_assert(not overlay.visible and overlay.get_colorblind_mode() == "off", "null save should disable overlay")

	# Neutral colors must stay neutral in every mode.
	var neutrals: Array[Vector3] = [Vector3(0.0, 0.0, 0.0), Vector3(0.5, 0.5, 0.5), Vector3(1.0, 1.0, 1.0)]
	for mode in [1, 2, 3]:
		for c in neutrals:
			var out: Vector3 = _daltonize_srgb(c, mode, 1.0)
			var diff: float = _max_channel_gap(out, c)
			_assert(diff < 1e-3, "neutral color shifted in mode %d: diff %.6f" % [mode, diff])

	# Intensity 0 is identity and intermediate intensity blends smoothly in linear light.
	var probes: Array[Vector3] = [Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, 1.0)]
	for mode in [1, 2, 3]:
		for c in probes:
			var zero: Vector3 = _daltonize_srgb(c, mode, 0.0)
			var half: Vector3 = _daltonize_srgb(c, mode, 0.5)
			var full: Vector3 = _daltonize_srgb(c, mode, 1.0)
			_assert(_max_channel_gap(zero, c) < 1e-4, "intensity 0 should be identity (mode %d)" % mode)
			for channel in 3:
				var lo: float = minf(c[channel], full[channel]) - 1e-4
				var hi: float = maxf(c[channel], full[channel]) + 1e-4
				_assert(
					half[channel] >= lo and half[channel] <= hi,
					"intensity 0.5 should blend between original and corrected (mode %d)" % mode
				)

	# Protanopia / Deuteranopia: red and green must be pulled apart into visible
	# channels instead of collapsing into their simulated colors.
	for mode in [1, 2]:
		var red: Vector3 = Vector3(1.0, 0.0, 0.0)
		var green: Vector3 = Vector3(0.0, 1.0, 0.0)
		var corr_red: Vector3 = _daltonize_srgb(red, mode, 1.0)
		var corr_green: Vector3 = _daltonize_srgb(green, mode, 1.0)
		var sim_red: Vector3 = _simulate_srgb(red, mode)
		var sim_green: Vector3 = _simulate_srgb(green, mode)
		_assert(corr_red.distance_to(sim_red) > 0.3, "correction must not equal simulation (mode %d)" % mode)
		_assert(
			_max_channel_gap(corr_red, corr_green) > _max_channel_gap(sim_red, sim_green) + 0.2,
			"red/green corrected gap should exceed simulated gap (mode %d)" % mode
		)
		_assert(corr_red.z > 0.5, "lost red error should be shifted into blue (mode %d)" % mode)
		_assert(corr_green.x < 0.05, "green should not collapse toward red (mode %d)" % mode)

	# Tritanopia: lost S-cone error moves into L/M, so reds shift toward orange
	# and greens gain red instead of being washed out.
	var tri_red: Vector3 = _daltonize_srgb(Vector3(1.0, 0.0, 0.0), 3, 1.0)
	var tri_green: Vector3 = _daltonize_srgb(Vector3(0.0, 1.0, 0.0), 3, 1.0)
	var tri_blue: Vector3 = _daltonize_srgb(Vector3(0.0, 0.0, 1.0), 3, 1.0)
	_assert(tri_red.y > 0.2, "tritanopia correction should shift red toward orange")
	_assert(tri_green.x > 0.2, "tritanopia correction should shift green away from blue")
	_assert(_max_channel_gap(tri_blue, Vector3(0.0, 0.0, 1.0)) < 1e-3, "tritanopia correction should keep blue stable")

	get_root().remove_child(overlay)
	overlay.free()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	if _failures == 0:
		print("COLORBLIND OVERLAY TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("COLORBLIND OVERLAY TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)
