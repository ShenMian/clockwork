class_name OrbitCameraRig
extends Node3D
## Roll-locked turntable orbit camera rig for desktop and Android portrait.
##
## - Default angle matches original Pushing Machine 3D isometric pose (45°, -35.26°).
## - World-up yaw (unlimited 360°) + clamped pitch ([-80°, +80°]) with zero roll drift:
##   horizon always stays level while all 6 faces (U/F/R/L/B/D) remain easy to inspect.
## - Desktop & Mobile unified: LMB/1-finger drag to orbit, LMB/1-finger tap
##   (<10px) to activate pusher; wheel or 2-finger pinch to zoom.
## - Narrow portrait aspect ratios automatically switch Camera3D to KEEP_WIDTH and
##   apply vertical offset (`v_offset`) so the cube clears bottom thumb controls.
## - Includes a 2-slot click buffer queue during animations.

signal cell_clicked(face: int, row: int, col: int)
signal cell_right_clicked(face: int, row: int, col: int)
signal cell_hovered(face: int, row: int, col: int)
signal cell_hovered_raw(face: int, row: int, col: int)
signal camera_moved(cam_pos: Vector3)

const TAP_MAX_DIST_PX: float = 10.0
const TAP_MAX_TIME_MS: int = 250
const CLICK_QUEUE_CAPACITY: int = 2
const PITCH_MIN_RAD: float = deg_to_rad(-80.0)
const PITCH_MAX_RAD: float = deg_to_rad(80.0)
const ZOOM_OUT_DISTANCE_PER_CELL: float = 6.0
const PORTRAIT_FOV_DEG: float = 50.0
const PORTRAIT_FIT_MARGIN: float = 1.06
const LANDSCAPE_FOV_DEG: float = 42.0
const LANDSCAPE_FIT_MARGIN: float = 1.06

@export var board_size: int = 4:
	set(value):
		if is_node_ready() and value != board_size:
			_resize_lights(float(maxi(value, 4)) / float(maxi(board_size, 4)))
		board_size = value
@export var interaction_enabled: bool = true:
	set(value):
		interaction_enabled = value
		if not interaction_enabled:
			_lmb_down = false
			_lmb_dragging = false
			_rmb_down = false
			_rmb_dragging = false
			_mmb_down = false
			_mmb_dragging = false
			_touches.clear()
			_prev_pinch_dist = 0.0
			_last_hover_screen_pos = Vector2(-1.0, -1.0)
			_update_hover(Vector2(-1.0, -1.0))
@export var orbit_sensitivity: float = 1.0
@export var orbit_smoothing: float = 18.0
@export var zoom_speed: float = 0.8
@export var min_distance: float = 7.0
@export var max_distance: float = 24.0
@export var portrait_v_offset: float = -0.35

@export var lmb_orbit_enabled: bool = true
@export var lmb_click_enabled: bool = true
@export var rmb_orbit_enabled: bool = false
@export var mmb_orbit_enabled: bool = false
@export var hover_include_empty: bool = false
@export var context_click_enabled: bool = false
@export var touch_orbit_enabled: bool = true
@export var sky_environment_path: NodePath = ^"../WorldEnvironment"

var distance: float = 12.0
var _target_distance: float = 12.0
var _yaw: float = deg_to_rad(45.0)
var _pitch: float = deg_to_rad(-35.26)
var _target_yaw: float = deg_to_rad(45.0)
var _target_pitch: float = deg_to_rad(-35.26)
@onready var _camera: Camera3D = $Camera3D
var _sky_env_node: WorldEnvironment = null
var _default_basis_inv: Basis = Basis.IDENTITY

# Pointer / touch tracking
var _lmb_down: bool = false
var _lmb_dragging: bool = false
var _press_pos: Vector2 = Vector2.ZERO
var _rmb_down: bool = false
var _rmb_dragging: bool = false
var _rmb_press_pos: Vector2 = Vector2.ZERO
var _mmb_down: bool = false
var _mmb_dragging: bool = false
var _mmb_press_pos: Vector2 = Vector2.ZERO

var _touches: Dictionary = {} # finger_idx -> Vector2
var _touch_moved: bool = false
var _touch_start_pos: Vector2 = Vector2.ZERO
var _touch_start_ms: int = 0
var _prev_pinch_dist: float = 0.0
var _base_max_distance: float = 24.0

var _click_queue: Array[Vector3i] = []
var _last_hovered: Vector3i = Vector3i(-1, -1, -1)
var _last_hover_screen_pos: Vector2 = Vector2(-1.0, -1.0)


func _ready() -> void:
	_base_max_distance = max_distance
	_default_basis_inv = Basis.from_euler(Vector3(deg_to_rad(-35.26), deg_to_rad(45.0), 0.0), EULER_ORDER_YXZ).inverse()
	if not sky_environment_path.is_empty():
		_sky_env_node = get_node_or_null(sky_environment_path) as WorldEnvironment
	_resize_lights(float(maxi(board_size, 4)) / 4.0)
	reset_view()
	get_viewport().size_changed.connect(_update_camera_framing)
	_update_camera_framing()
	set_process(false)


func _resize_lights(ratio: float) -> void:
	if is_equal_approx(ratio, 1.0):
		return
	# Preserve inverse-square illumination when the editor enlarges the board.
	for child in get_children():
		if child is SpotLight3D:
			child.spot_range *= ratio
		elif child is OmniLight3D:
			child.omni_range *= ratio
		else:
			continue
		child.position *= ratio
		child.light_size *= ratio
		child.light_energy *= ratio * ratio


func _default_distance() -> float:
	var n: float = float(maxi(board_size, 1))
	var half_n: float = n * 0.5
	# Fit the rotating puzzle's outer-entity bounding sphere to the limiting FOV axis.
	var outer_radius: float = sqrt(2.0 * half_n * half_n + (half_n + 1.0) * (half_n + 1.0))
	var is_portrait: bool = false
	var vp: Viewport = get_viewport()
	if vp != null:
		var vp_size: Vector2 = vp.get_visible_rect().size
		is_portrait = vp_size.y > 0.0 and vp_size.x < vp_size.y
	var fov_deg: float = PORTRAIT_FOV_DEG if is_portrait else LANDSCAPE_FOV_DEG
	var margin: float = PORTRAIT_FIT_MARGIN if is_portrait else LANDSCAPE_FIT_MARGIN
	var sin_half_fov: float = sin(deg_to_rad(fov_deg * 0.5))
	return clampf((outer_radius / sin_half_fov) * margin, min_distance, max_distance)


func reset_view() -> void:
	# Original golden isometric angle: yaw=45°, pitch=-35.26°, roll=0°
	_target_yaw = deg_to_rad(45.0)
	_target_pitch = deg_to_rad(-35.26)
	_yaw = _target_yaw
	_pitch = _target_pitch
	_target_distance = _default_distance()
	distance = _target_distance
	_apply_transform()


func _process(delta: float) -> void:
	var t: float = 1.0 - exp(-orbit_smoothing * delta)
	var changed: bool = false
	if absf(_yaw - _target_yaw) > 0.0001 or absf(_pitch - _target_pitch) > 0.0001:
		_yaw = lerpf(_yaw, _target_yaw, t)
		_pitch = lerpf(_pitch, _target_pitch, t)
		changed = true
	if absf(distance - _target_distance) > 0.001:
		distance = lerpf(distance, _target_distance, t)
		changed = true
	if changed:
		_apply_transform()
	else:
		set_process(false)


func set_board_size(new_size: int, preserve_view: bool = false) -> void:
	var snapshot: Dictionary = snapshot_camera_state() if preserve_view else {}
	board_size = new_size
	max_distance = maxf(_base_max_distance, float(board_size) * ZOOM_OUT_DISTANCE_PER_CELL)
	if preserve_view:
		snapshot["target_distance"] = clampf(float(snapshot.get("target_distance", max_distance)), min_distance, max_distance)
		snapshot["distance"] = clampf(float(snapshot.get("distance", max_distance)), min_distance, max_distance)
		restore_camera_state(snapshot)
	else:
		reset_view()
	_update_camera_framing()


func pop_queued_click() -> Vector3i:
	if _click_queue.is_empty():
		return Vector3i(-1, -1, -1)
	return _click_queue.pop_front()


func enqueue_click(face: int, row: int, col: int) -> void:
	if _click_queue.size() < CLICK_QUEUE_CAPACITY:
		_click_queue.append(Vector3i(face, row, col))


func _update_camera_framing() -> void:
	if _camera == null:
		return
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	if vp_size.y <= 0.0:
		return
	var aspect: float = vp_size.x / vp_size.y
	if aspect < 1.0:
		_camera.keep_aspect = Camera3D.KEEP_WIDTH
		_camera.fov = PORTRAIT_FOV_DEG
		_camera.v_offset = portrait_v_offset
	else:
		_camera.keep_aspect = Camera3D.KEEP_HEIGHT
		_camera.fov = LANDSCAPE_FOV_DEG
		_camera.v_offset = 0.0


func _apply_transform() -> void:
	if _camera == null:
		return
	global_basis = Basis.from_euler(Vector3(_pitch, _yaw, 0.0), EULER_ORDER_YXZ)
	_camera.position = Vector3(0.0, 0.0, distance)
	if _sky_env_node != null and _sky_env_node.environment != null:
		var env: Environment = _sky_env_node.environment
		if (
			env.ambient_light_source == Environment.AMBIENT_SOURCE_SKY
			or env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY
		):
			env.sky_rotation = (global_basis * _default_basis_inv).get_euler()
	camera_moved.emit(_camera.global_position)


func get_camera_world_position() -> Vector3:
	return _camera.global_position if _camera != null else Vector3(8.0, 8.0, 8.0)


func unproject_world_position(world_pos: Vector3) -> Vector2:
	if _camera == null or _camera.is_position_behind(world_pos):
		return Vector2(-100000.0, -100000.0)
	return _camera.unproject_position(world_pos)


const MOUSE_ORBIT_SCALE: float = 0.005
const TOUCH_ORBIT_SCALE: float = 0.005
const PINCH_ZOOM_SCALE: float = 0.02

func _orbit_by_pixels(delta: Vector2, base_scale: float = MOUSE_ORBIT_SCALE) -> void:
	var scale: float = base_scale * orbit_sensitivity
	_target_yaw -= delta.x * scale
	_target_pitch = clampf(_target_pitch - delta.y * scale, PITCH_MIN_RAD, PITCH_MAX_RAD)
	set_process(true)


func _unhandled_input(event: InputEvent) -> void:
	if not interaction_enabled:
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return
		_last_hover_screen_pos = mb.position
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if not lmb_orbit_enabled and not lmb_click_enabled:
				return
			if mb.pressed:
				_lmb_down = true
				_lmb_dragging = false
				_press_pos = mb.position
			elif _lmb_down:
				_lmb_down = false
				var was_drag: bool = _lmb_dragging
				_lmb_dragging = false
				if not was_drag and lmb_click_enabled and mb.position.distance_to(_press_pos) < TAP_MAX_DIST_PX:
					_pick_cell(mb.position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				if rmb_orbit_enabled or context_click_enabled:
					_rmb_down = true
					_rmb_dragging = false
					_rmb_press_pos = mb.position
			elif _rmb_down:
				_rmb_down = false
				var was_drag: bool = _rmb_dragging
				_rmb_dragging = false
				if not was_drag and context_click_enabled and mb.position.distance_to(_rmb_press_pos) < TAP_MAX_DIST_PX:
					var c: Vector3i = raycast_cell_screen(mb.position, true)
					cell_right_clicked.emit(c.x, c.y, c.z)
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			if mb.pressed and mmb_orbit_enabled:
				_mmb_down = true
				_mmb_dragging = false
				_mmb_press_pos = mb.position
			elif _mmb_down:
				_mmb_down = false
				_mmb_dragging = false
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_target_distance = clampf(_target_distance - zoom_speed, min_distance, max_distance)
			set_process(true)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_target_distance = clampf(_target_distance + zoom_speed, min_distance, max_distance)
			set_process(true)

	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if mm.device == InputEvent.DEVICE_ID_EMULATION:
			return
		_last_hover_screen_pos = mm.position
		if _lmb_down:
			if not _lmb_dragging and mm.position.distance_to(_press_pos) >= TAP_MAX_DIST_PX:
				_lmb_dragging = true
			if _lmb_dragging and lmb_orbit_enabled:
				_orbit_by_pixels(mm.relative)
				_update_hover(Vector2(-1.0, -1.0))
		elif _rmb_down:
			if not _rmb_dragging and mm.position.distance_to(_rmb_press_pos) >= TAP_MAX_DIST_PX:
				_rmb_dragging = true
			if _rmb_dragging and rmb_orbit_enabled:
				_orbit_by_pixels(mm.relative)
				_update_hover(Vector2(-1.0, -1.0))
		elif _mmb_down:
			if not _mmb_dragging and mm.position.distance_to(_mmb_press_pos) >= TAP_MAX_DIST_PX:
				_mmb_dragging = true
			if _mmb_dragging and mmb_orbit_enabled:
				_orbit_by_pixels(mm.relative)
				_update_hover(Vector2(-1.0, -1.0))
		else:
			_update_hover(mm.position)

	elif event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event as InputEventScreenTouch
		if st.pressed:
			_touches[st.index] = st.position
			if _touches.size() == 1:
				_touch_start_pos = st.position
				_touch_start_ms = Time.get_ticks_msec()
				_touch_moved = false
			elif _touches.size() == 2:
				_prev_pinch_dist = _current_pinch_dist()
		else:
			if _touches.size() == 1 and not _touch_moved:
				var elapsed: int = Time.get_ticks_msec() - _touch_start_ms
				if elapsed < TAP_MAX_TIME_MS and st.position.distance_to(_touch_start_pos) < TAP_MAX_DIST_PX:
					_pick_cell(st.position)
			_touches.erase(st.index)
			if _touches.size() < 2:
				_prev_pinch_dist = 0.0

	elif event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event as InputEventScreenDrag
		_touches[sd.index] = sd.position
		if _touches.size() == 1:
			if sd.position.distance_to(_touch_start_pos) >= TAP_MAX_DIST_PX:
				_touch_moved = true
			if touch_orbit_enabled:
				_orbit_by_pixels(sd.relative, TOUCH_ORBIT_SCALE)
		elif _touches.size() == 2:
			_touch_moved = true
			var cur_dist: float = _current_pinch_dist()
			if _prev_pinch_dist > 1.0:
				var delta_d: float = (_prev_pinch_dist - cur_dist) * PINCH_ZOOM_SCALE
				_target_distance = clampf(_target_distance + delta_d, min_distance, max_distance)
				set_process(true)
			_prev_pinch_dist = cur_dist


func _current_pinch_dist() -> float:
	if _touches.size() < 2:
		return 0.0
	var vals: Array = _touches.values()
	return (vals[0] as Vector2).distance_to(vals[1] as Vector2)


func refresh_hover() -> void:
	if not interaction_enabled or _lmb_dragging:
		_update_hover(Vector2(-1.0, -1.0))
		return
	var screen_pos: Vector2 = _last_hover_screen_pos
	if screen_pos.x < 0.0 or screen_pos.y < 0.0:
		screen_pos = get_viewport().get_mouse_position()
	var visible_rect: Rect2 = get_viewport().get_visible_rect()
	if not visible_rect.has_point(screen_pos):
		_update_hover(Vector2(-1.0, -1.0))
		return
	_last_hovered = Vector3i(-1, -1, -1)
	_update_hover(screen_pos)


func _update_hover(screen_pos: Vector2) -> void:
	var hit_cell: Vector3i = Vector3i(-1, -1, -1)
	if screen_pos.x >= 0.0 and screen_pos.y >= 0.0:
		hit_cell = _raycast_cell(screen_pos)
	if hit_cell != _last_hovered:
		_last_hovered = hit_cell
		cell_hovered.emit(hit_cell.x, hit_cell.y, hit_cell.z)
		cell_hovered_raw.emit(hit_cell.x, hit_cell.y, hit_cell.z)


## Public picking helper used by the editor for empty cells as well.
func raycast_cell_screen(screen_pos: Vector2, include_empty: bool = false) -> Vector3i:
	if _camera == null:
		return Vector3i(-1, -1, -1)
	var origin: Vector3 = _camera.project_ray_origin(screen_pos)
	var dir: Vector3 = _camera.project_ray_normal(screen_pos)
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		origin, origin + dir * (max_distance * 4.0)
	)
	query.collide_with_areas = true
	query.collide_with_bodies = false
	var hit: Dictionary = space.intersect_ray(query)
	if not hit.is_empty():
		var area: Area3D = hit.get("collider") as Area3D
		if area != null and area.has_meta("cell"):
			return area.get_meta("cell") as Vector3i
	if include_empty and board_size > 0:
		var raw: Dictionary = CubeTransform.raycast_cube(origin, dir, board_size, 0.0)
		if bool(raw.get("hit", false)):
			return Vector3i(int(raw["face"]), int(raw["row"]), int(raw["col"]))
	return Vector3i(-1, -1, -1)


func _raycast_cell(screen_pos: Vector2) -> Vector3i:
	return raycast_cell_screen(screen_pos, hover_include_empty)


func _pick_cell(screen_pos: Vector2) -> void:
	var c: Vector3i = raycast_cell_screen(screen_pos, hover_include_empty)
	cell_clicked.emit(c.x, c.y, c.z)


## Smoothly moves the rig to a named orthographic-style face preset.
## Supported names: iso, U, F, R, L, B, D (case-insensitive).
func set_view_preset(preset: String, animate: bool = true) -> void:
	var key: String = preset.strip_edges().to_upper()
	var yaw_deg: float = 45.0
	var pitch_deg: float = -35.26
	match key:
		"ISO":
			yaw_deg = 45.0
			pitch_deg = -35.26
		"U":
			yaw_deg = 0.0
			pitch_deg = -89.9
		"D":
			yaw_deg = 0.0
			pitch_deg = 89.9
		"F":
			yaw_deg = 0.0
			pitch_deg = 0.0
		"B":
			yaw_deg = 180.0
			pitch_deg = 0.0
		"R":
			yaw_deg = 90.0
			pitch_deg = 0.0
		"L":
			yaw_deg = -90.0
			pitch_deg = 0.0
		_:
			yaw_deg = 45.0
			pitch_deg = -35.26
	var target_yaw: float = deg_to_rad(yaw_deg)
	var current_yaw: float = _target_yaw
	while target_yaw - current_yaw > PI:
		target_yaw -= TAU
	while target_yaw - current_yaw < -PI:
		target_yaw += TAU
	_target_yaw = target_yaw
	_target_pitch = deg_to_rad(pitch_deg)
	if not animate:
		_yaw = _target_yaw
		_pitch = _target_pitch
		_apply_transform()
	else:
		set_process(true)


func get_view_preset_name() -> String:
	var yaw_deg: float = rad_to_deg(wrapf(_target_yaw, -PI, PI))
	var pitch_deg: float = rad_to_deg(_target_pitch)
	if pitch_deg < -80.0:
		return "U"
	if pitch_deg > 80.0:
		return "D"
	if absf(pitch_deg) < 1.0:
		if absf(yaw_deg) < 1.0:
			return "F"
		if absf(absf(yaw_deg) - 180.0) < 1.0:
			return "B"
		if absf(yaw_deg - 90.0) < 1.0:
			return "R"
		if absf(yaw_deg + 90.0) < 1.0:
			return "L"
	return "ISO"


func snapshot_camera_state() -> Dictionary:
	return {
		"yaw": _yaw, "pitch": _pitch, "distance": distance,
		"target_yaw": _target_yaw, "target_pitch": _target_pitch,
		"target_distance": _target_distance,
	}


func restore_camera_state(state: Dictionary) -> void:
	_yaw = float(state.get("yaw", _yaw))
	_pitch = float(state.get("pitch", _pitch))
	distance = float(state.get("distance", distance))
	_target_yaw = float(state.get("target_yaw", _yaw))
	_target_pitch = float(state.get("target_pitch", _pitch))
	_target_distance = float(state.get("target_distance", distance))
	_apply_transform()
	set_process(
		absf(_yaw - _target_yaw) > 0.0001
		or absf(_pitch - _target_pitch) > 0.0001
		or absf(distance - _target_distance) > 0.001
	)
