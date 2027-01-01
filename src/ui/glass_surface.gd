@tool
extends Control
## Draws a flat frosted-glass surface behind a control's content: blurs the
## scene behind it, applies a uniform translucent tint, and draws a thin border.

const GLASS_SHADER: Shader = preload("res://assets/shaders/glass_surface.gdshader")

@export var corner_radius: float = 2.0:
	set(value):
		corner_radius = value
		_sync_params()
@export_range(0.0, 5.0, 0.05) var blur_lod: float = 2.0:
	set(value):
		blur_lod = value
		_sync_params()
@export_range(0.0, 24.0, 0.5) var blur_radius: float = 6.0:
	set(value):
		blur_radius = value
		_sync_params()
@export var tint_color: Color = Color(0.09, 0.105, 0.135, 1.0):
	set(value):
		tint_color = value
		_sync_params()
@export_range(0.0, 1.0, 0.01) var tint_amount: float = 0.62:
	set(value):
		tint_amount = value
		_sync_params()
@export var border_color: Color = Color(0.85, 0.88, 0.94, 0.12):
	set(value):
		border_color = value
		_sync_params()
@export_range(0.0, 4.0, 0.25) var border_width: float = 1.0:
	set(value):
		border_width = value
		_sync_params()
@export_range(0.0, 2.0, 0.01) var saturation: float = 1.0:
	set(value):
		saturation = value
		_sync_params()

var _mat: ShaderMaterial = null


func _ready() -> void:
	_ensure_material()
	resized.connect(_on_resized)
	var vp: Viewport = get_viewport()
	if vp != null and not vp.size_changed.is_connected(_sync_pixel_ratio):
		vp.size_changed.connect(_sync_pixel_ratio)
	_sync_params()


func _draw() -> void:
	if _mat == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color.WHITE, true)


func _on_resized() -> void:
	_sync_rect()
	queue_redraw()


func _ensure_material() -> void:
	if _mat != null:
		return
	if material is ShaderMaterial and (material as ShaderMaterial).shader == GLASS_SHADER:
		_mat = material as ShaderMaterial
	else:
		_mat = ShaderMaterial.new()
		_mat.shader = GLASS_SHADER
		material = _mat


func _sync_params() -> void:
	if not is_node_ready():
		return
	_ensure_material()
	if _mat == null:
		return
	_mat.set_shader_parameter("corner_radius", corner_radius)
	_mat.set_shader_parameter("blur_lod", blur_lod)
	_mat.set_shader_parameter("blur_radius", blur_radius)
	_mat.set_shader_parameter("tint_color", tint_color)
	_mat.set_shader_parameter("tint_amount", tint_amount)
	_mat.set_shader_parameter("border_color", border_color)
	_mat.set_shader_parameter("border_width", border_width)
	_mat.set_shader_parameter("saturation", saturation)
	_sync_rect()
	_sync_pixel_ratio()
	queue_redraw()


func _sync_rect() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("rect_size", Vector2(maxf(size.x, 1.0), maxf(size.y, 1.0)))


func _sync_pixel_ratio() -> void:
	if _mat == null:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var logical_h: float = vp.get_visible_rect().size.y
	var win: Window = get_window()
	var physical_h: float = float(win.size.y) if win != null else 0.0
	var ratio: float = 1.0
	if logical_h > 0.0 and physical_h > 0.0:
		ratio = clampf(physical_h / logical_h, 0.5, 4.0)
	_mat.set_shader_parameter("pixel_ratio", ratio)
