class_name ScreenSpaceOutline
extends Node
## Screen-space silhouette outline pass.
##
## Renders only meshes on the reserved outline layer into a transparent
## SubViewport using a camera synchronized to the main Camera3D, then draws
## the result with a canvas_item post-process shader below the HUD.

const OutlineLayer = preload("res://src/view/outline_layer.gd")

@export var camera_path: NodePath = ^"../World/OrbitCameraRig/Camera3D"
@export var source_viewport_path: NodePath
@export var canvas_layer_index: int = 0
@export var outline_color: Color = Color(1.0, 0.84, 0.46, 1.0):
	set(value):
		outline_color = value
		_apply_shader_parameters()
@export_range(1.0, 5.0, 1.0) var outline_width: float = 2.0:
	set(value):
		outline_width = value
		_apply_shader_parameters()
@export_range(0.0, 0.5) var fill_tint: float = 0.08:
	set(value):
		fill_tint = value
		_apply_shader_parameters()
@export_range(0.0, 10.0) var pulse_speed: float = 0.0:
	set(value):
		pulse_speed = value
		_apply_shader_parameters()

var _main_camera: Camera3D = null
var _source_viewport: Viewport = null
var _active: bool = false

@onready var _outline_viewport: SubViewport = $OutlineViewport
@onready var _outline_camera: Camera3D = $OutlineViewport/OutlineCamera
@onready var _canvas_layer: CanvasLayer = $OutlineLayer
@onready var _outline_rect: TextureRect = $OutlineLayer/OutlineOverlay
@onready var _material: ShaderMaterial = _outline_rect.material as ShaderMaterial


func _ready() -> void:
	_resolve_nodes()
	_bind_scene_nodes()
	_connect_size_signal()
	set_active(false)


func _exit_tree() -> void:
	if _source_viewport != null and _source_viewport.size_changed.is_connected(_sync_viewport_size):
		_source_viewport.size_changed.disconnect(_sync_viewport_size)


func _process(_delta: float) -> void:
	if not _active:
		return
	_sync_camera()
	_sync_viewport_size()


func set_active(active: bool) -> void:
	_active = active
	if _outline_viewport == null:
		return
	_outline_viewport.render_target_update_mode = (
		SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
	)
	if _canvas_layer != null:
		_canvas_layer.visible = active
	if active:
		_sync_camera()
		_sync_viewport_size()


func is_active() -> bool:
	return _active


func refresh_camera() -> void:
	if _active:
		_sync_camera()


func _resolve_nodes() -> void:
	if not camera_path.is_empty():
		_main_camera = get_node_or_null(camera_path) as Camera3D
	if _main_camera == null:
		push_warning("ScreenSpaceOutline: main Camera3D not found at %s" % camera_path)
	if not source_viewport_path.is_empty():
		_source_viewport = get_node_or_null(source_viewport_path) as Viewport
	else:
		_source_viewport = get_viewport()


func _bind_scene_nodes() -> void:
	_canvas_layer.layer = canvas_layer_index
	_outline_rect.texture = _outline_viewport.get_texture()
	if _source_viewport != null:
		_outline_viewport.world_3d = _source_viewport.find_world_3d()
	_apply_shader_parameters()


func _apply_shader_parameters() -> void:
	if _material == null:
		return
	_material.set_shader_parameter("outline_color", outline_color)
	_material.set_shader_parameter("outline_width", outline_width)
	_material.set_shader_parameter("fill_tint", fill_tint)
	_material.set_shader_parameter("pulse_speed", pulse_speed)


func _connect_size_signal() -> void:
	if _source_viewport != null and not _source_viewport.size_changed.is_connected(_sync_viewport_size):
		_source_viewport.size_changed.connect(_sync_viewport_size)
	_sync_viewport_size()


func _target_viewport_size() -> Vector2i:
	if _source_viewport != null:
		var source_size: Vector2i = _source_viewport.size
		if source_size.x > 0 and source_size.y > 0:
			return source_size
		var visible_size: Vector2 = _source_viewport.get_visible_rect().size
		if visible_size.x > 0.0 and visible_size.y > 0.0:
			return Vector2i(maxi(1, roundi(visible_size.x)), maxi(1, roundi(visible_size.y)))
	return Vector2i(1, 1)


func _sync_viewport_size() -> void:
	if _outline_viewport == null:
		return
	var target_size: Vector2i = _target_viewport_size()
	if _outline_viewport.size != target_size:
		_outline_viewport.size = target_size


func _sync_camera() -> void:
	if _main_camera == null or _outline_camera == null:
		return
	_outline_camera.global_transform = _main_camera.global_transform
	_outline_camera.projection = _main_camera.projection
	_outline_camera.keep_aspect = _main_camera.keep_aspect
	_outline_camera.fov = _main_camera.fov
	_outline_camera.size = _main_camera.size
	_outline_camera.near = _main_camera.near
	_outline_camera.far = _main_camera.far
	_outline_camera.h_offset = _main_camera.h_offset
	_outline_camera.v_offset = _main_camera.v_offset
	_outline_camera.frustum_offset = _main_camera.frustum_offset
	_outline_camera.cull_mask = OutlineLayer.LAYER_MASK
