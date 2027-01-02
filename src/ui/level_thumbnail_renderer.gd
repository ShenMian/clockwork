class_name LevelThumbnailRenderer
extends Node
## Shared offscreen 3D thumbnail renderer for Levels browser cards.
## Uses a single 3D stage SubViewport and a single 2D atlas SubViewport with
## blend_disabled blitting and LRU slot recycling — zero GPU->CPU readbacks and
## drastically lower VRAM / instantiation cost than a pool of 3D SubViewports.

signal thumbnail_ready(key: String, texture: Texture2D)

const BOARD_SIZE: int = 4
const ATLAS_COLS: int = 8

const CORE_MODEL: PackedScene = preload("res://assets/models/core_cell.glb")
const OBSTACLE_MODEL: PackedScene = preload("res://assets/models/obstacle_block.glb")
const CRATE_SCENE: PackedScene = preload("res://scenes/board/crate.tscn")
const PISTON_SCENE: PackedScene = preload("res://scenes/board/piston.tscn")
const TARGET_SCENE: PackedScene = preload("res://scenes/board/target_zone.tscn")
const TARGET_GLASS_ON_MAT: Material = preload("res://assets/materials/mat_target_glass_on.tres")

const BLIT_SHADER_CODE := """shader_type canvas_item;
render_mode unshaded, blend_disabled;

void fragment() {
	COLOR = texture(TEXTURE, UV);
}
"""

@onready var _stage_vp: SubViewport = $Viewport
@onready var _camera_rig: Node3D = $Viewport/CameraRig
@onready var _camera: Camera3D = $Viewport/CameraRig/Camera3D
@onready var _board_root: Node3D = $Viewport/BoardRoot
@onready var _core_mmi: MultiMeshInstance3D = $Viewport/BoardRoot/CoreMultiMesh
@onready var _back_walls_mmi: MultiMeshInstance3D = $Viewport/BoardRoot/BackWallsMultiMesh
@onready var _front_walls_mm: MultiMeshInstance3D = $Viewport/BoardRoot/FrontWallsMultiMesh

var _initialized: bool = false
var _crate_pool: Array[Node3D] = []
var _piston_pool: Array[Node3D] = []
var _target_pool: Array[Node3D] = []

var _thumb_size: int = 160
var _max_pool_size: int = 36
var _throttle_frames: int = 1
var _frame_skip_counter: int = 0

var _atlas_vp: SubViewport = null
var _blit_rect: TextureRect = null
var _slot_textures: Array[AtlasTexture] = []
var _slot_free: Array[int] = []
var _cache: Dictionary = {}        # key -> int (slot_idx)
var _lru_order: Array[String] = [] # oldest at 0, newest at end

var _queue: Array[Dictionary] = [] # [{"key": String, "grid": String}]
var _queued_keys: Dictionary = {}  # key -> true
var _pending_key: String = ""
var _pending_slot_idx: int = -1
var _stage_phase: int = 0          # 0=idle, 1=wait_stage_render, 2=wait_atlas_blit


func _ready() -> void:
	_ensure_stage()
	set_process(false)


func apply_quality_tier(tier: int) -> void:
	var new_size: int = QualityManager.get_thumbnail_size(tier)
	var new_pool: int = QualityManager.get_thumbnail_pool_size(tier)
	_throttle_frames = QualityManager.get_thumbnail_throttle_frames(tier)
	if new_size != _thumb_size or new_pool != _max_pool_size:
		_thumb_size = new_size
		_max_pool_size = new_pool
		if _initialized:
			_rebuild_atlas()


func clear_cache() -> void:
	cancel_all()
	_cache.clear()
	_lru_order.clear()
	_slot_free.clear()
	for i in range(_max_pool_size - 1, -1, -1):
		_slot_free.append(i)
	if _atlas_vp != null:
		_atlas_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE


func _ensure_stage() -> void:
	if _initialized:
		return
	_initialized = true
	if _stage_vp == null:
		_stage_vp = $Viewport
		_camera_rig = $Viewport/CameraRig
		_camera = $Viewport/CameraRig/Camera3D
		_board_root = $Viewport/BoardRoot

	_stage_vp.positional_shadow_atlas_size = 0
	_stage_vp.msaa_3d = Viewport.MSAA_DISABLED
	_stage_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	_stage_vp.use_taa = false
	_stage_vp.use_debanding = false
	_stage_vp.use_occlusion_culling = false
	_stage_vp.canvas_cull_mask = 0
	if RenderingServer.has_method("viewport_set_disable_2d"):
		RenderingServer.viewport_set_disable_2d(_stage_vp.get_viewport_rid(), true)
	_stage_vp.size = Vector2i(_thumb_size, _thumb_size)
	_stage_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED

	_build_static_core_and_back_walls()
	_build_front_walls_multimesh()
	_rebuild_atlas()


func _rebuild_atlas() -> void:
	_stage_vp.size = Vector2i(_thumb_size, _thumb_size)
	var rows: int = maxi(1, ceili(float(_max_pool_size) / float(ATLAS_COLS)))
	var atlas_size := Vector2i(ATLAS_COLS * _thumb_size, rows * _thumb_size)

	if _atlas_vp == null:
		_atlas_vp = SubViewport.new()
		_atlas_vp.name = "ThumbnailAtlasViewport"
		_atlas_vp.transparent_bg = true
		_atlas_vp.handle_input_locally = false
		_atlas_vp.gui_disable_input = true
		_atlas_vp.use_debanding = false
		_atlas_vp.positional_shadow_atlas_size = 0
		_atlas_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE
		_atlas_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		if RenderingServer.has_method("viewport_set_disable_3d"):
			RenderingServer.viewport_set_disable_3d(_atlas_vp.get_viewport_rid(), true)
		add_child(_atlas_vp)

		var shader := Shader.new()
		shader.code = BLIT_SHADER_CODE
		var mat := ShaderMaterial.new()
		mat.shader = shader

		_blit_rect = TextureRect.new()
		_blit_rect.name = "BlitRect"
		_blit_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_blit_rect.stretch_mode = TextureRect.STRETCH_SCALE
		_blit_rect.texture = _stage_vp.get_texture()
		_blit_rect.material = mat
		_blit_rect.visible = false
		_atlas_vp.add_child(_blit_rect)

	_atlas_vp.size = atlas_size
	_atlas_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE

	var atlas_tex: Texture2D = _atlas_vp.get_texture()
	_slot_textures.clear()
	_slot_textures.resize(_max_pool_size)
	_slot_free.clear()
	_cache.clear()
	_lru_order.clear()
	for i in _max_pool_size:
		var col: int = i % ATLAS_COLS
		var row: int = i / ATLAS_COLS
		var at := AtlasTexture.new()
		at.atlas = atlas_tex
		at.region = Rect2(
			float(col * _thumb_size),
			float(row * _thumb_size),
			float(_thumb_size),
			float(_thumb_size)
		)
		_slot_textures[i] = at
	for i in range(_max_pool_size - 1, -1, -1):
		_slot_free.append(i)


func _acquire_slot_index() -> int:
	if not _slot_free.is_empty():
		return _slot_free.pop_back()
	if not _lru_order.is_empty():
		var evict_key: String = _lru_order.pop_front()
		var evicted_idx: int = int(_cache.get(evict_key, 0))
		_cache.erase(evict_key)
		return evicted_idx
	return 0


func get_cached(key: String) -> Texture2D:
	if not _cache.has(key):
		return null
	var idx: int = _lru_order.find(key)
	if idx >= 0 and idx != _lru_order.size() - 1:
		_lru_order.remove_at(idx)
		_lru_order.append(key)
	var slot_idx: int = int(_cache[key])
	return _slot_textures[slot_idx] if slot_idx >= 0 and slot_idx < _slot_textures.size() else null


func _put_cache(key: String, slot_idx: int) -> void:
	var existing_idx: int = _lru_order.find(key)
	if existing_idx >= 0:
		_lru_order.remove_at(existing_idx)
	_lru_order.append(key)
	_cache[key] = slot_idx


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
	if _stage_vp != null:
		_stage_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _atlas_vp != null:
		_atlas_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _blit_rect != null:
		_blit_rect.visible = false
	if _pending_slot_idx >= 0 and not _slot_free.has(_pending_slot_idx):
		_slot_free.append(_pending_slot_idx)
	_pending_key = ""
	_pending_slot_idx = -1
	_stage_phase = 0
	_frame_skip_counter = 0
	set_process(false)


func _process(_delta: float) -> void:
	if _stage_phase == 1:
		# 3D stage finished rendering; blit into atlas slot using blend_disabled.
		_stage_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var col: int = _pending_slot_idx % ATLAS_COLS
		var row: int = _pending_slot_idx / ATLAS_COLS
		_blit_rect.position = Vector2(float(col * _thumb_size), float(row * _thumb_size))
		_blit_rect.size = Vector2(float(_thumb_size), float(_thumb_size))
		_blit_rect.visible = true
		_atlas_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		_stage_phase = 2
		return

	if _stage_phase == 2:
		# Switch clear mode to NEVER after first atlas render so existing slots persist.
		_atlas_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		_atlas_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_blit_rect.visible = false
		if not _pending_key.is_empty() and _pending_slot_idx >= 0:
			_put_cache(_pending_key, _pending_slot_idx)
			thumbnail_ready.emit(_pending_key, _slot_textures[_pending_slot_idx])
		_pending_key = ""
		_pending_slot_idx = -1
		_stage_phase = 0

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
	_pending_slot_idx = _acquire_slot_index()
	_pending_key = key
	apply_grid_to_stage(item["grid"])
	_stage_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_stage_phase = 1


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
			mi.set_surface_override_material(3, TARGET_GLASS_ON_MAT if active else null)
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
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = core_mesh
		var tiles: Dictionary[Vector3, Transform3D] = {}
		for f in CubeTopology.FACE_COUNT:
			for r in BOARD_SIZE:
				for c in BOARD_SIZE:
					var tile := CubeTransform.core_cell_transform(f, r, c, BOARD_SIZE)
					tiles[tile.origin] = tile
		mm.instance_count = tiles.size()
		var i: int = 0
		for tile in tiles.values():
			mm.set_instance_transform(i, tile)
			i += 1
		_core_mmi.multimesh = mm

	var wall_mesh: Mesh = _extract_first_mesh(OBSTACLE_MODEL)
	if wall_mesh != null:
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
		_back_walls_mmi.multimesh = mm


func _build_front_walls_multimesh() -> void:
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
