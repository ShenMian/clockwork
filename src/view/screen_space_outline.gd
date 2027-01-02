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
@export_range(0.5, 1.0, 0.25) var resolution_scale: float = 0.5:
	set(value):
		resolution_scale = value
		_apply_shader_parameters()
		_sync_viewport_size()
		if _active:
			request_redraw()

var _main_camera: Camera3D = null
var _camera_rig: Node = null
var _source_viewport: Viewport = null
var _active: bool = false
var _continuous: bool = false
var _last_cam_xf: Transform3D = Transform3D.IDENTITY
var _last_cam_fov: float = -1.0
var _last_cam_size: float = -1.0
var _last_cam_proj: int = -1
var _has_synced_cam: bool = false

@onready var _outline_viewport: SubViewport = $OutlineViewport
@onready var _outline_camera: Camera3D = $OutlineViewport/OutlineCamera
@onready var _canvas_layer: CanvasLayer = $OutlineLayer
@onready var _outline_rect: TextureRect = $OutlineLayer/OutlineOverlay
@onready var _material: ShaderMaterial = _outline_rect.material as ShaderMaterial


func _ready() -> void:
	_resolve_nodes()
	_bind_scene_nodes()
	_connect_size_signal()
	_connect_camera_signal()
	set_process(false)
	set_active(false)


func _exit_tree() -> void:
	if _source_viewport != null and _source_viewport.size_changed.is_connected(_on_source_size_changed):
		_source_viewport.size_changed.disconnect(_on_source_size_changed)
	if _camera_rig != null and _camera_rig.has_signal("camera_moved") and _camera_rig.is_connected("camera_moved", _on_camera_moved):
		_camera_rig.disconnect("camera_moved", _on_camera_moved)


func _process(_delta: float) -> void:
	if not _active or not _continuous:
		set_process(false)
		return
	_sync_camera()
	_sync_viewport_size()


func set_active(active: bool) -> void:
	var was_active: bool = _active
	_active = active
	if _outline_viewport == null:
		return
	if _canvas_layer != null:
		_canvas_layer.visible = active
	if active:
		_sync_camera()
		_sync_viewport_size()
		if _continuous:
			_outline_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			set_process(true)
		elif not was_active:
			_outline_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	else:
		_continuous = false
		set_process(false)
		_outline_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func request_redraw() -> void:
	if not _active or _outline_viewport == null:
		return
	_sync_camera()
	_sync_viewport_size()
	if _continuous:
		_outline_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	else:
		_outline_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func set_continuous_update(enabled: bool) -> void:
	if _continuous == enabled:
		return
	_continuous = enabled
	if not _active or _outline_viewport == null:
		set_process(false)
		return
	if enabled:
		_sync_camera()
		_sync_viewport_size()
		_outline_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		set_process(true)
	else:
		set_process(false)
		_outline_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func is_active() -> bool:
	return _active


func refresh_camera() -> void:
	if _active:
		request_redraw()


func _resolve_nodes() -> void:
	if not camera_path.is_empty():
		_main_camera = get_node_or_null(camera_path) as Camera3D
	if _main_camera == null:
		push_warning("ScreenSpaceOutline: main Camera3D not found at %s" % camera_path)
	else:
		var p: Node = _main_camera.get_parent()
		if p != null and p.has_signal("camera_moved"):
			_camera_rig = p
	if not source_viewport_path.is_empty():
		_source_viewport = get_node_or_null(source_viewport_path) as Viewport
	else:
		_source_viewport = get_viewport()


func _bind_scene_nodes() -> void:
	_canvas_layer.layer = canvas_layer_index
	_outline_rect.texture = _outline_viewport.get_texture()
	_outline_viewport.positional_shadow_atlas_size = 0
	_outline_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_outline_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_outline_viewport.use_taa = false
	_outline_viewport.use_debanding = false
	_outline_viewport.use_occlusion_culling = false
	_outline_viewport.canvas_cull_mask = 0
	if RenderingServer.has_method("viewport_set_disable_2d"):
		RenderingServer.viewport_set_disable_2d(_outline_viewport.get_viewport_rid(), true)
	if _source_viewport != null:
		_outline_viewport.world_3d = _source_viewport.find_world_3d()
	_apply_shader_parameters()


func _apply_shader_parameters() -> void:
	if _material == null:
		return
	_material.set_shader_parameter("outline_color", outline_color)
	_material.set_shader_parameter("outline_width", maxf(1.0, outline_width * resolution_scale))
	_material.set_shader_parameter("fill_tint", fill_tint)
	_material.set_shader_parameter("pulse_speed", pulse_speed)


func _connect_size_signal() -> void:
	if _source_viewport != null and not _source_viewport.size_changed.is_connected(_on_source_size_changed):
		_source_viewport.size_changed.connect(_on_source_size_changed)
	_sync_viewport_size()


func _connect_camera_signal() -> void:
	if _camera_rig != null and _camera_rig.has_signal("camera_moved") and not _camera_rig.is_connected("camera_moved", _on_camera_moved):
		_camera_rig.connect("camera_moved", _on_camera_moved)


func _on_source_size_changed() -> void:
	if _sync_viewport_size() and _active:
		request_redraw()


func _on_camera_moved(_cam_pos: Vector3) -> void:
	if _active:
		request_redraw()


func _target_viewport_size() -> Vector2i:
	var base := Vector2i(1, 1)
	if _source_viewport != null:
		var source_size: Vector2i = _source_viewport.size
		if source_size.x > 0 and source_size.y > 0:
			base = source_size
		else:
			var visible_size: Vector2 = _source_viewport.get_visible_rect().size
			if visible_size.x > 0.0 and visible_size.y > 0.0:
				base = Vector2i(maxi(1, roundi(visible_size.x)), maxi(1, roundi(visible_size.y)))
	return Vector2i(
		maxi(1, roundi(float(base.x) * resolution_scale)),
		maxi(1, roundi(float(base.y) * resolution_scale))
	)


func _sync_viewport_size() -> bool:
	if _outline_viewport == null:
		return false
	var target_size: Vector2i = _target_viewport_size()
	if _outline_viewport.size != target_size:
		_outline_viewport.size = target_size
		return true
	return false


func _sync_camera() -> void:
	if _main_camera == null or _outline_camera == null:
		return
	var cam_xf: Transform3D = _main_camera.global_transform
	if (
		_has_synced_cam
		and _last_cam_xf.is_equal_approx(cam_xf)
		and is_equal_approx(_last_cam_fov, _main_camera.fov)
		and is_equal_approx(_last_cam_size, _main_camera.size)
		and _last_cam_proj == int(_main_camera.projection)
	):
		return
	_has_synced_cam = true
	_last_cam_xf = cam_xf
	_last_cam_fov = _main_camera.fov
	_last_cam_size = _main_camera.size
	_last_cam_proj = int(_main_camera.projection)
	_outline_camera.global_transform = cam_xf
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
