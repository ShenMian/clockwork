class_name LevelThumbnailRenderer
extends Node
## Shared offscreen 3D thumbnail renderer for Levels browser cards.
## Uses a single stage World3D and a pool of SubViewports (ViewportTexture) with
## UPDATE_ONCE and LRU recycling — completely eliminating GPU->CPU get_image() readbacks.

signal thumbnail_ready(key: String, texture: Texture2D)

const BOARD_SIZE: int = 4
const CAMERA_DIST: float = 10.6

const CORE_MODEL: PackedScene = preload("res://assets/models/core_cell.glb")
const OBSTACLE_MODEL: PackedScene = preload("res://assets/models/obstacle_block.glb")
const CRATE_SCENE: PackedScene = preload("res://scenes/board/crate.tscn")
const PISTON_SCENE: PackedScene = preload("res://scenes/board/piston.tscn")
const TARGET_SCENE: PackedScene = preload("res://scenes/board/target_zone.tscn")
const GLOW_AMBER_MAT: Material = preload("res://assets/materials/mat_glow_amber.tres")

@onready var _stage_vp: SubViewport = $Viewport
@onready var _camera_rig: Node3D = $Viewport/CameraRig
@onready var _camera: Camera3D = $Viewport/CameraRig/Camera3D
@onready var _board_root: Node3D = $Viewport/BoardRoot

var _initialized: bool = false
var _front_walls_mm: MultiMeshInstance3D = null
var _crate_pool: Array[Node3D] = []
var _piston_pool: Array[Node3D] = []
var _target_pool: Array[Node3D] = []

var _thumb_size: int = 160
var _max_pool_size: int = 36
var _throttle_frames: int = 1
var _frame_skip_counter: int = 0

var _slot_vps: Array[SubViewport] = []
var _slot_free: Array[SubViewport] = []
var _cache: Dictionary = {}        # key -> SubViewport
var _lru_order: Array[String] = [] # oldest at 0, newest at end

var _queue: Array[Dictionary] = [] # [{"key": String, "grid": String}]
var _queued_keys: Dictionary = {}  # key -> true
var _pending_key: String = ""
var _pending_slot: SubViewport = null
var _waiting_frame: bool = false


func _ready() -> void:
	_ensure_stage()
	set_process(false)


func apply_quality_tier(tier: int) -> void:
	var new_size: int = QualityManager.get_thumbnail_size(tier)
	var new_pool: int = QualityManager.get_thumbnail_pool_size(tier)
	_throttle_frames = QualityManager.get_thumbnail_throttle_frames(tier)
	if new_size != _thumb_size:
		_thumb_size = new_size
		for vp in _slot_vps:
			vp.size = Vector2i(_thumb_size, _thumb_size)
	_max_pool_size = new_pool


func _ensure_stage() -> void:
	if _initialized:
		return
	_initialized = true
	if _stage_vp == null:
		_stage_vp = $Viewport
		_camera_rig = $Viewport/CameraRig
		_camera = $Viewport/CameraRig/Camera3D
		_board_root = $Viewport/BoardRoot

	# Golden isometric angle matching OrbitCameraRig.reset_view()
	_camera_rig.basis = (
		Basis(Vector3.UP, deg_to_rad(45.0)) * Basis(Vector3.RIGHT, deg_to_rad(-35.26))
	).orthonormalized()
	_camera.position = Vector3(0.0, 0.0, CAMERA_DIST)

	_build_static_core_and_back_walls()
	_build_front_walls_multimesh()
	# Stage viewport only hosts the shared World3D and lights; never renders directly.
	_stage_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _acquire_slot() -> SubViewport:
	if not _slot_free.is_empty():
		var reused: SubViewport = _slot_free.pop_back()
		reused.size = Vector2i(_thumb_size, _thumb_size)
		return reused

	if _slot_vps.size() < _max_pool_size:
		var slot := SubViewport.new()
		slot.own_world_3d = false
		slot.world_3d = _stage_vp.find_world_3d()
		slot.transparent_bg = true
		slot.msaa_3d = Viewport.MSAA_DISABLED
		slot.size = Vector2i(_thumb_size, _thumb_size)
		slot.render_target_update_mode = SubViewport.UPDATE_DISABLED
		slot.gui_disable_input = true

		var cam := Camera3D.new()
		cam.fov = _camera.fov
		cam.transform = _camera_rig.transform * _camera.transform
		cam.current = true
		slot.add_child(cam)

		add_child(slot)
		_slot_vps.append(slot)
		return slot

	# Pool full: evict oldest LRU entry and reuse its SubViewport.
	if not _lru_order.is_empty():
		var evict_key: String = _lru_order.pop_front()
		var evicted_vp: SubViewport = _cache.get(evict_key)
		_cache.erase(evict_key)
		if evicted_vp != null:
			evicted_vp.size = Vector2i(_thumb_size, _thumb_size)
			return evicted_vp

	return _slot_vps[0]


func get_cached(key: String) -> Texture2D:
	if not _cache.has(key):
		return null
	var idx: int = _lru_order.find(key)
	if idx >= 0 and idx != _lru_order.size() - 1:
		_lru_order.remove_at(idx)
		_lru_order.append(key)
	var vp: SubViewport = _cache[key]
	return vp.get_texture() if vp != null else null


func _put_cache(key: String, vp: SubViewport) -> void:
	var existing_idx: int = _lru_order.find(key)
	if existing_idx >= 0:
		_lru_order.remove_at(existing_idx)
	_lru_order.append(key)
	_cache[key] = vp


func request(key: String, grid_48: String) -> void:
	if _cache.has(key) or _queued_keys.has(key) or key == _pending_key:
		return
	if grid_48.length() < 48:
		return
	_ensure_stage()
	_queue.append({"key": key, "grid": grid_48})
	_queued_keys[key] = true
	set_process(true)


func prune_requests(visible_keys: Dictionary) -> void:
	if _queue.is_empty():
		return
	var kept: Array[Dictionary] = []
	var new_map: Dictionary = {}
	for item in _queue:
		var k: String = item["key"]
		if visible_keys.has(k):
			kept.append(item)
			new_map[k] = true
	_queue = kept
	_queued_keys = new_map


func cancel_all() -> void:
	_queue.clear()
	_queued_keys.clear()
	if _pending_slot != null:
		_pending_slot.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if not _slot_free.has(_pending_slot):
			_slot_free.append(_pending_slot)
	_pending_key = ""
	_pending_slot = null
	_waiting_frame = false
	_frame_skip_counter = 0
	set_process(false)


func _process(_delta: float) -> void:
	if _waiting_frame:
		_waiting_frame = false
		if _pending_slot != null and not _pending_key.is_empty():
			_pending_slot.render_target_update_mode = SubViewport.UPDATE_DISABLED
			_put_cache(_pending_key, _pending_slot)
			thumbnail_ready.emit(_pending_key, _pending_slot.get_texture())
		_pending_key = ""
		_pending_slot = null

	if _queue.is_empty():
		set_process(false)
		return

	if _throttle_frames > 1:
		_frame_skip_counter = (_frame_skip_counter + 1) % _throttle_frames
		if _frame_skip_counter != 0:
			return

	var item: Dictionary = _queue.pop_front()
	var key: String = item["key"]
	_queued_keys.erase(key)
	var slot: SubViewport = _acquire_slot()
	_pending_key = key
	_pending_slot = slot
	apply_grid_to_stage(item["grid"])
	slot.render_target_update_mode = SubViewport.UPDATE_ONCE
	_waiting_frame = true


func apply_grid_to_stage(grid_48: String) -> void:
	_ensure_stage()
	if grid_48.length() < 48:
		return

	var wall_mm: MultiMesh = _front_walls_mm.multimesh
	var wall_count: int = 0
	var crate_count: int = 0
	var piston_count: int = 0
	var target_count: int = 0

	for fi in 3: # U=0, F=1, R=2
		var base_idx: int = fi * 16
		for r in BOARD_SIZE:
			for c in BOARD_SIZE:
				var ch: String = grid_48[base_idx + r * BOARD_SIZE + c]
				if ch == "_":
					continue
				if ch == "#":
					wall_mm.set_instance_transform(wall_count, CubeTransform.cell_transform(fi, r, c, BOARD_SIZE))
					wall_count += 1
					continue

				if ch == "." or ch == "*" or ch == "U" or ch == "D" or ch == "L" or ch == "R":
					var tnode: Node3D = _acquire_from_pool(_target_pool, target_count, TARGET_SCENE)
					target_count += 1
					tnode.visible = true
					tnode.transform = CubeTransform.cell_transform(fi, r, c, BOARD_SIZE)
					_set_target_glow(tnode, ch == "*")

				if ch == "$" or ch == "*":
					var cnode: Node3D = _acquire_from_pool(_crate_pool, crate_count, CRATE_SCENE)
					crate_count += 1
					cnode.visible = true
					cnode.transform = CubeTransform.cell_transform(fi, r, c, BOARD_SIZE)
				elif ch != ".":
					var dir: int = _char_to_dir(ch)
					if dir >= 0:
						var pnode: Node3D = _acquire_from_pool(_piston_pool, piston_count, PISTON_SCENE)
						piston_count += 1
						pnode.visible = true
						pnode.transform = CubeTransform.dir_cell_transform(fi, r, c, dir, BOARD_SIZE)

	wall_mm.visible_instance_count = wall_count
	_front_walls_mm.visible = (wall_count > 0)
	for i in range(crate_count, _crate_pool.size()):
		_crate_pool[i].visible = false
	for i in range(piston_count, _piston_pool.size()):
		_piston_pool[i].visible = false
	for i in range(target_count, _target_pool.size()):
		_target_pool[i].visible = false


func _char_to_dir(ch: String) -> int:
	match ch.to_lower():
		"u": return CubeTopology.DIR_U
		"r": return CubeTopology.DIR_R
		"d": return CubeTopology.DIR_D
		"l": return CubeTopology.DIR_L
	return -1


func _acquire_from_pool(pool: Array[Node3D], idx: int, scene: PackedScene) -> Node3D:
	if idx < pool.size():
		return pool[idx]
	var inst: Node3D = scene.instantiate() as Node3D
	_disable_physics_recursive(inst)
	_board_root.add_child(inst)
	pool.append(inst)
	return inst


func _disable_physics_recursive(node: Node) -> void:
	if node is Area3D:
		var a: Area3D = node as Area3D
		a.monitoring = false
		a.monitorable = false
		a.input_ray_pickable = false
	for c in node.get_children():
		_disable_physics_recursive(c)


func _set_target_glow(node: Node, active: bool) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null and mi.get_surface_override_material_count() >= 4:
			mi.set_surface_override_material(3, GLOW_AMBER_MAT if active else null)
	for c in node.get_children():
		_set_target_glow(c, active)


func _extract_first_mesh(scene: PackedScene) -> Mesh:
	var inst: Node = scene.instantiate()
	var found: Mesh = _find_mesh_recursive(inst)
	inst.free()
	return found


func _find_mesh_recursive(node: Node) -> Mesh:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			return mi.mesh
	for c in node.get_children():
		var m: Mesh = _find_mesh_recursive(c)
		if m != null:
			return m
	return null


func _build_static_core_and_back_walls() -> void:
	var core_mesh: Mesh = _extract_first_mesh(CORE_MODEL)
	if core_mesh != null:
		var core_mmi := MultiMeshInstance3D.new()
		core_mmi.name = "CoreMultiMesh"
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = core_mesh
		mm.instance_count = CubeTopology.FACE_COUNT * BOARD_SIZE * BOARD_SIZE
		var i: int = 0
		for f in CubeTopology.FACE_COUNT:
			var b: Basis = CubeTransform.face_basis(f)
			for r in BOARD_SIZE:
				for c in BOARD_SIZE:
					mm.set_instance_transform(i, Transform3D(b, CubeTransform.core_cell_position(f, r, c, BOARD_SIZE)))
					i += 1
		core_mmi.multimesh = mm
		_board_root.add_child(core_mmi)

	var wall_mesh: Mesh = _extract_first_mesh(OBSTACLE_MODEL)
	if wall_mesh != null:
		var back_mmi := MultiMeshInstance3D.new()
		back_mmi.name = "BackWallsMultiMesh"
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = wall_mesh
		mm.instance_count = 3 * BOARD_SIZE * BOARD_SIZE
		var i: int = 0
		for f in [CubeTopology.FACE_L, CubeTopology.FACE_B, CubeTopology.FACE_D]:
			for r in BOARD_SIZE:
				for c in BOARD_SIZE:
					mm.set_instance_transform(i, CubeTransform.cell_transform(f, r, c, BOARD_SIZE))
					i += 1
		back_mmi.multimesh = mm
		_board_root.add_child(back_mmi)


func _build_front_walls_multimesh() -> void:
	_front_walls_mm = MultiMeshInstance3D.new()
	_front_walls_mm.name = "FrontWallsMultiMesh"
	var bounds := AABB(Vector3(-4.0, -4.0, -4.0), Vector3(8.0, 8.0, 8.0))
	_front_walls_mm.custom_aabb = bounds
	_front_walls_mm.ignore_occlusion_culling = true
	var wall_mesh: Mesh = _extract_first_mesh(OBSTACLE_MODEL)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = wall_mesh
	mm.instance_count = 3 * BOARD_SIZE * BOARD_SIZE
	mm.visible_instance_count = 0
	mm.custom_aabb = bounds
	_front_walls_mm.multimesh = mm
	_front_walls_mm.visible = false
	_board_root.add_child(_front_walls_mm)
