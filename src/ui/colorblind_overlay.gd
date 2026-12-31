extends CanvasLayer
## Global color-vision-deficiency compensation (Daltonization) overlay.
##
## CanvasLayer.layer = 50 places it above the world, the screen-space outline
## pass (layer 0) and the main UI / HUD / SettingsOverlay (layer 1), so the
## settings panel itself is filtered for live preview. It stays below the
## developer DebugMenu (layer 128). OS-level dialogs and the hardware cursor
## are composited outside the game viewport and are unaffected. The full-rect
## ColorRect uses MOUSE_FILTER_IGNORE, so input is never intercepted.
## When off or at zero intensity the CanvasLayer is hidden and the shader is
## not executed at all.

signal state_changed(mode: String, intensity: float)

const SHADER_MODE: Dictionary = {
	"off": 0,
	"protanopia": 1,
	"deuteranopia": 2,
	"tritanopia": 3,
}

var _mode: String = "off"
var _intensity: float = SaveManager.DEFAULT_COLORBLIND_INTENSITY

@onready var _rect: ColorRect = $Filter
@onready var _material: ShaderMaterial = _rect.material as ShaderMaterial


func _ready() -> void:
	_apply()


## Public API, e.g. set_colorblind_mode("deuteranopia", 0.8).
## Pass a negative intensity to keep the current strength.
func set_colorblind_mode(mode: String, intensity: float = -1.0) -> void:
	if mode not in SaveManager.COLORBLIND_MODES:
		mode = "off"
	var next_intensity: float = _intensity if intensity < 0.0 else clampf(intensity, 0.0, 1.0)
	var changed: bool = mode != _mode or not is_equal_approx(next_intensity, _intensity)
	_mode = mode
	_intensity = next_intensity
	_apply()
	if changed:
		state_changed.emit(_mode, _intensity)


func apply_from_save(save: SaveManager) -> void:
	if save == null:
		set_colorblind_mode("off", SaveManager.DEFAULT_COLORBLIND_INTENSITY)
		return
	set_colorblind_mode(save.get_colorblind_mode(), save.get_colorblind_intensity())


func get_colorblind_mode() -> String:
	return _mode


func get_colorblind_intensity() -> float:
	return _intensity


func is_effect_active() -> bool:
	return _mode != "off" and _intensity > 0.0


func _apply() -> void:
	if _material == null:
		return
	_material.set_shader_parameter("mode", int(SHADER_MODE.get(_mode, 0)))
	_material.set_shader_parameter("intensity", _intensity)
	_material.set_shader_parameter("screen_is_linear", _screen_is_linear())
	visible = is_effect_active()


func _screen_is_linear() -> bool:
	# Default 2D canvas output is sRGB-encoded on every renderer; only
	# Forward+/Mobile with HDR 2D enabled produce a linear screen texture.
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		return false
	var vp: Viewport = get_viewport()
	return vp != null and vp.use_hdr_2d
