class_name BoardView3D
extends Node3D
## 3D visual representation of a Clockwork BoardState.
##
## - Static core cells and walls are batched via MultiMeshInstance3D.
## - Dynamic crates, pushers, targets, straight pipes, and cross-edge elbows
##   are placed using CubeTransform.
## - Supports smooth per-step tweens (same-face slide + cross-edge 90° flip)
##   and instant snap when `animations_enabled` is false.

signal animation_finished
signal crate_slide_started
signal pusher_slide_started
signal edge_flip_started
signal crate_stopped
signal pusher_stopped
signal piston_exhausted
signal deadlock_state_changed(deadlocked: bool)

const CORE_MODEL: PackedScene = preload("res://assets/models/core_cell.glb")
const OBSTACLE_MODEL: PackedScene = preload("res://assets/models/obstacle_block.glb")
const PIPE_STRAIGHT_SCENE: PackedScene = preload("res://scenes/board/pipe_straight.tscn")
const PIPE_ELBOW_SCENE: PackedScene = preload("res://scenes/board/pipe_elbow.tscn")

const CRATE_SCENE: PackedScene = preload("res://scenes/board/crate.tscn")
const CRATE_DUST_SCENE: PackedScene = preload("res://scenes/vfx/crate_dust.tscn")
const PISTON_EXHAUST_SCENE: PackedScene = preload("res://scenes/vfx/piston_exhaust.tscn")
const PISTON_SCENE: PackedScene = preload("res://scenes/board/piston.tscn")
const TARGET_SCENE: PackedScene = preload("res://scenes/board/target_zone.tscn")
const WAYPOINT_MARKER_SCENE: PackedScene = preload("res://scenes/board/waypoint_marker.tscn")

const GLOW_AMBER_MAT: Material = preload("res://assets/materials/mat_glow_amber.tres")
const OutlineLayer = preload("res://src/view/outline_layer.gd")
const ELBOW_REVEAL_SHADER: Shader = preload("res://assets/shaders/elbow_reveal.gdshader")
const WALL_DITHER_SHADER: Shader = preload("res://assets/shaders/wall_dither.gdshader")
const HAZARD_OVERLAY_SHADER: Shader = preload("res://assets/shaders/hazard_overlay.gdshader")
const WAYPOINT_MARKER_SHADER: Shader = preload("res://assets/shaders/waypoint_marker.gdshader")
const WAYPOINT_PATH_PREVIEW_SCRIPT = preload("res://src/view/waypoint_path_preview.gd")

const WAYPOINT_RESTORABLE_COLOR: Color = Color(0.24, 0.86, 0.78)
const WAYPOINT_MUTATING_COLOR: Color = Color(1.0, 0.56, 0.18)

const CORE_FACE_CULL_MARGIN: float = 0.05
const CORE_OCCLUDER_INSET: float = 0.12
# Side-view fade: walls stay solid when viewed front-on (ndot >= 0.52) or far
# behind the cube (ndot <= -0.38), and fade smoothly to translucent when viewed
# from the side / grazing angle so crates, targets, and pistons remain readable.
const WALL_FADE_FRONT_START: float = 0.52
const WALL_FADE_FRONT_FULL: float = 0.20
const WALL_FADE_BACK_FULL: float = -0.15
const WALL_FADE_BACK_END: float = -0.38
const WALL_FADE_MIN_ALPHA: float = 0.25
const WALL_FADE_EPSILON: float = 0.01

@export var animations_enabled: bool = true
@export var hover_highlight_enabled: bool = true:
	set(value):
		hover_highlight_enabled = value
		if not hover_highlight_enabled:
			set_hovered_pusher(Vector3i(-1, -1, -1))
			set_hovered_crate(Vector3i(-1, -1, -1))
@export var outline_overlay_path: NodePath = ^"../../ScreenSpaceOutline"
@export var wall_fade_enabled: bool = true:
	set(value):
		wall_fade_enabled = value
		if _last_cam_pos.is_finite():
			update_face_culling(_last_cam_pos)
@export var step_duration: float = 0.09
@export var deadlock_warning_enabled: bool = true:
	set(value):
		deadlock_warning_enabled = value
		if not deadlock_warning_enabled:
			_set_deadlocked(false)

var _core_face_mmis: Array[MultiMeshInstance3D] = []
var _wall_face_mmis: Array[MultiMeshInstance3D] = []
var _wall_shadow_mmis: Array[MultiMeshInstance3D] = []
var _wall_face_alpha: Array[float] = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]
var _wall_fade_meshes: Array[Mesh] = []
var _wall_fade_mats: Array = [] # Array of Array[ShaderMaterial]
var _face_visible: Array[bool] = [true, true, true, true, true, true]
var _last_cam_pos: Vector3 = Vector3(INF, INF, INF)
var _core_occluder: Area3D
var _targets_root: Node3D
var _entities_root: Node3D
var _pipes_root: Node3D
var _waypoints_root: Node3D
var _path_preview: WaypointPathPreview = null
var _vfx_root: Node3D

var _core_mesh_cache: Mesh = null
var _wall_mesh_cache: Mesh = null
var _crate_pool: Array[Node3D] = []
var _piston_pool: Array[Node3D] = []
var _target_pool: Array[Node3D] = []
var _pipe_straight_pool: Array[Node3D] = []
var _pipe_elbow_pool: Array[Node3D] = []
var _waypoint_pool: Array[Node3D] = []
var _active_crates: Array[Node3D] = []
var _active_pistons: Array[Node3D] = []
var _active_targets: Array[Node3D] = []
var _active_straight_pipes: Array[Node3D] = []
var _active_elbow_pipes: Array[Node3D] = []
var _active_waypoints: Array[Node3D] = []

var _board: BoardState = null
var _target_nodes: Dictionary = {} # cell_idx -> Node3D
var _entity_nodes: Dictionary = {} # cell_idx -> Node3D (crate or pusher)
var _pipe_nodes: Array[Node3D] = []
var _pusher_pipes: Dictionary = {} # base_idx -> Array[Node3D]
var _waypoint_nodes: Dictionary = {} # cell_idx -> {"node": Node3D, "mutating": bool}
var _waypoint_mats: Dictionary = {} # key -> ShaderMaterial
var _hovered_pusher_idx: int = -1
var _hovered_crate_idx: int = -1
var _selected_crate_idx: int = -1
var _hovered_waypoint_idx: int = -1
var _outline_overlay: Node = null
var _active_pusher_indices: Dictionary = {}
var _active_pushers_available: bool = false
var _hazard_material: ShaderMaterial = null
var _stranded_material: ShaderMaterial = null
var _algorithm_bridge: AlgorithmBridge = null
var _is_deadlocked: bool = false
var _is_animating: bool = false
var _active_tween: Tween = null


func _ready() -> void:
	_ensure_containers()


func _ensure_containers() -> void:
	if not _core_face_mmis.is_empty():
		return
	for f in CubeTopology.FACE_COUNT:
		var cm := MultiMeshInstance3D.new()
		cm.name = "CoreFace_%d" % f
		add_child(cm)
		_core_face_mmis.append(cm)

		var wm := MultiMeshInstance3D.new()
		wm.name = "WallFace_%d" % f
		add_child(wm)
		_wall_face_mmis.append(wm)

		var ws := MultiMeshInstance3D.new()
		ws.name = "WallShadow_%d" % f
		ws.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		ws.visible = false
		add_child(ws)
		_wall_shadow_mmis.append(ws)

	_core_occluder = Area3D.new()
	_core_occluder.name = "CoreOccluder"
	_core_occluder.collision_mask = 0
	_core_occluder.monitoring = false
	add_child(_core_occluder)

	_targets_root = Node3D.new()
	_targets_root.name = "Targets"
	add_child(_targets_root)

	_entities_root = Node3D.new()
	_entities_root.name = "Entities"
	add_child(_entities_root)

	_pipes_root = Node3D.new()
	_pipes_root.name = "Pipes"
	add_child(_pipes_root)

	_waypoints_root = Node3D.new()
	_waypoints_root.name = "Waypoints"
	add_child(_waypoints_root)

	_path_preview = WAYPOINT_PATH_PREVIEW_SCRIPT.new() as WaypointPathPreview
	_path_preview.name = "WaypointPathPreview"
	add_child(_path_preview)

	_vfx_root = Node3D.new()
	_vfx_root.name = "Effects"
	add_child(_vfx_root)


func is_animating() -> bool:
	return _is_animating


func is_deadlocked() -> bool:
	return _is_deadlocked


## Full rebuild of static core, walls, targets, entities, and pipes from `board`.
func bind_board(board: BoardState) -> void:
	_ensure_containers()
	_kill_tween()
	set_hovered_crate(Vector3i(-1, -1, -1))
	clear_crate_selection()
	_board = board
	if _board == null:
		_set_deadlocked(false)
		return

	_build_core_multimesh()
	_build_wall_multimesh()
	_rebuild_targets()
	rebuild_dynamic()


func update_face_culling(cam_pos: Vector3) -> void:
	if _board == null or _core_face_mmis.is_empty():
		_last_cam_pos = cam_pos
		return
	_last_cam_pos = cam_pos
	var half_extent: float = float(_board.size) * CubeTransform.CELL_SIZE * 0.5
	var cam_dir: Vector3 = cam_pos.normalized() if cam_pos.length_squared() > 0.0001 else Vector3.ZERO
	for f in CubeTopology.FACE_COUNT:
		var normal: Vector3 = CubeTransform.face_normal(f)
		# Core cells sit flush at n·p <= half_extent, so n·cam_pos <= half_extent
		# guarantees the entire face plane is strictly back-facing (zero popping).
		var core_vis: bool = normal.dot(cam_pos) > (half_extent - CORE_FACE_CULL_MARGIN)
		_face_visible[f] = core_vis
		_core_face_mmis[f].visible = core_vis
		# Walls protrude 1m past the core silhouette and can peek around edges
		# from nearly opposite angles, so keep all wall faces visible and fade
		# them smoothly when viewed at grazing or back-facing angles.
		_wall_face_mmis[f].visible = true
		var alpha: float = _compute_wall_fade_alpha(normal.dot(cam_dir)) if wall_fade_enabled else 1.0
		_apply_wall_face_alpha(f, alpha)


func _compute_wall_fade_alpha(ndot: float) -> float:
	if ndot >= WALL_FADE_FRONT_START or ndot <= WALL_FADE_BACK_END:
		return 1.0
	if ndot <= WALL_FADE_FRONT_FULL and ndot >= WALL_FADE_BACK_FULL:
		return WALL_FADE_MIN_ALPHA
	var t: float
	if ndot > WALL_FADE_FRONT_FULL:
		t = (ndot - WALL_FADE_FRONT_FULL) / (WALL_FADE_FRONT_START - WALL_FADE_FRONT_FULL)
	else:
		t = (WALL_FADE_BACK_FULL - ndot) / (WALL_FADE_BACK_FULL - WALL_FADE_BACK_END)
	t = clampf(t, 0.0, 1.0)
	var smooth_t: float = t * t * (3.0 - 2.0 * t)
	return lerpf(WALL_FADE_MIN_ALPHA, 1.0, smooth_t)


func _ensure_wall_fade_resources() -> void:
	if not _wall_fade_meshes.is_empty() or _wall_mesh_cache == null:
		return
	for f in CubeTopology.FACE_COUNT:
		var dup_mesh: Mesh = _wall_mesh_cache.duplicate() as Mesh
		var mats: Array[ShaderMaterial] = []
		if dup_mesh != null:
			for s in dup_mesh.get_surface_count():
				var orig: Material = dup_mesh.surface_get_material(s)
				var sm := ShaderMaterial.new()
				sm.shader = WALL_DITHER_SHADER
				sm.set_shader_parameter("alpha_val", 1.0)
				if orig is StandardMaterial3D:
					var std: StandardMaterial3D = orig as StandardMaterial3D
					sm.set_shader_parameter("albedo_col", std.albedo_color)
					sm.set_shader_parameter("metallic_val", std.metallic)
					sm.set_shader_parameter("roughness_val", std.roughness)
					if std.albedo_texture != null:
						sm.set_shader_parameter("albedo_tex", std.albedo_texture)
						sm.set_shader_parameter("has_albedo_tex", true)
					if std.roughness_texture != null:
						sm.set_shader_parameter("roughness_tex", std.roughness_texture)
						sm.set_shader_parameter("has_roughness_tex", true)
					if std.normal_enabled and std.normal_texture != null:
						sm.set_shader_parameter("normal_tex", std.normal_texture)
						sm.set_shader_parameter("has_normal_tex", true)
						sm.set_shader_parameter("normal_scale_val", std.normal_scale)
				dup_mesh.surface_set_material(s, sm)
				mats.append(sm)
		_wall_fade_meshes.append(dup_mesh)
		_wall_fade_mats.append(mats)


func _apply_wall_face_alpha(face: int, alpha: float) -> void:
	var mm: MultiMesh = _wall_face_mmis[face].multimesh
	if mm == null or mm.instance_count <= 0:
		_wall_face_alpha[face] = alpha
		return
	var target_opaque: bool = alpha >= 0.999
	var was_opaque: bool = _wall_face_alpha[face] >= 0.999
	if target_opaque:
		if not was_opaque or mm.mesh != _wall_mesh_cache:
			mm.mesh = _wall_mesh_cache
		_wall_face_mmis[face].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_wall_shadow_mmis[face].visible = false
		_wall_face_alpha[face] = 1.0
		return
	if not was_opaque and absf(alpha - _wall_face_alpha[face]) < WALL_FADE_EPSILON:
		return
	_ensure_wall_fade_resources()
	if face >= _wall_fade_meshes.size() or _wall_fade_meshes[face] == null:
		return
	if mm.mesh != _wall_fade_meshes[face]:
		mm.mesh = _wall_fade_meshes[face]
	_wall_face_mmis[face].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wall_shadow_mmis[face].visible = true
	var mats: Array = _wall_fade_mats[face]
	for m in mats:
		var sm: ShaderMaterial = m as ShaderMaterial
		if sm != null:
			sm.set_shader_parameter("alpha_val", alpha)
	_wall_face_alpha[face] = alpha


func _acquire_pooled(pool: Array[Node3D], active_list: Array[Node3D], scene: PackedScene, parent: Node) -> Node3D:
	var node: Node3D
	if not pool.is_empty():
		node = pool.pop_back()
	else:
		node = scene.instantiate() as Node3D
		parent.add_child(node)
	node.visible = true
	node.scale = Vector3.ONE
	OutlineLayer.set_recursive(node, false)
	var area: Area3D = node.get_node_or_null("ClickArea") as Area3D
	if area != null:
		area.collision_layer = 1
		area.monitorable = true
		area.input_ray_pickable = true
		for child in area.get_children():
			if child is CollisionShape3D:
				(child as CollisionShape3D).disabled = false
	active_list.append(node)
	return node


func _recycle_all(active_list: Array[Node3D], pool: Array[Node3D]) -> void:
	for node in active_list:
		if is_instance_valid(node):
			node.visible = false
			node.scale = Vector3.ONE
			OutlineLayer.set_recursive(node, false)
			_set_overlay_recursive(node, null)
			var area: Area3D = node.get_node_or_null("ClickArea") as Area3D
			if area != null:
				area.collision_layer = 0
				area.monitorable = false
				area.input_ray_pickable = false
				if area.has_meta("cell"):
					area.remove_meta("cell")
				for child in area.get_children():
					if child is CollisionShape3D:
						(child as CollisionShape3D).disabled = true
			pool.append(node)
	active_list.clear()


func rebuild_dynamic() -> void:
	_ensure_containers()
	_kill_tween()
	if _board == null:
		return

	_recycle_all(_active_crates, _crate_pool)
	_recycle_all(_active_pistons, _piston_pool)
	_entity_nodes.clear()

	_clear_pipe_nodes()

	var n: int = _board.size
	for f in CubeTopology.FACE_COUNT:
		for r in n:
			for c in n:
				var idx: int = CubeTopology.cell_index(f, r, c, n)
				var v: int = _board.cells[idx]
				if v == BoardState.CELL_CRATE:
					var crate: Node3D = _acquire_pooled(_crate_pool, _active_crates, CRATE_SCENE, _entities_root)
					crate.transform = CubeTransform.cell_transform(f, r, c, n)
					_set_click_meta(crate, Vector3i(f, r, c))
					_entity_nodes[idx] = crate
				elif BoardState.is_pusher_value(v):
					var d: int = v - BoardState.CELL_PUSHER_BASE
					var piston: Node3D = _acquire_pooled(_piston_pool, _active_pistons, PISTON_SCENE, _entities_root)
					piston.transform = CubeTransform.dir_cell_transform(f, r, c, d, n)
					var head_pivot: Node3D = piston.get_node_or_null("HeadPivot") as Node3D
					if head_pivot != null:
						head_pivot.transform = Transform3D.IDENTITY
					_set_click_meta(piston, Vector3i(f, r, c))
					_entity_nodes[idx] = piston

	_rebuild_all_pipes()
	_update_target_highlights()
	_update_active_pushers()
	_update_dead_crates()
	_apply_hover_outline(_hovered_pusher_idx, true)
	_apply_crate_outline(_hovered_crate_idx, true)
	_apply_crate_outline(_selected_crate_idx, true)
	_refresh_outline_pass_active()


## Animates or snaps a single BoardState move event returned by `BoardState.apply_move`.
func play_move_event(event: Dictionary) -> void:
	if _board == null or not bool(event.get("ok", false)):
		return

	if not animations_enabled:
		rebuild_dynamic()
		animation_finished.emit()
		return

	var ev_type: String = str(event.get("type", ""))
	var head: Vector3i = event.get("head", Vector3i(-1, -1, -1))
	var head_idx: int = CubeTopology.cell_index(head.x, head.y, head.z, _board.size)
	var pushed: Dictionary = event.get("pushed", {})
	var pipe_path: Array = event.get("pipes", [])
	var length: int = pipe_path.size()
	if length <= 0:
		rebuild_dynamic()
		animation_finished.emit()
		return

	var seg_dur: float = maxf(0.045, step_duration * 0.75)

	if ev_type == "expand" or ev_type == "contract":
		var is_expand: bool = (ev_type == "expand")
		_kill_tween()
		_is_animating = true
		_clear_pipe_nodes()
		# Draw all other pushers' static pipes immediately, skipping the animating one
		_rebuild_all_pipes(head_idx)

		var active_piston: Node3D = _entity_nodes.get(head_idx)
		var head_pivot: Node3D = null
		if active_piston != null:
			head_pivot = active_piston.get_node_or_null("HeadPivot") as Node3D

		var moving_node: Node3D = null
		var obj_path: Array = []
		var is_pusher_obj: bool = false
		var is_crate_obj: bool = false
		var obj_start_idx: int = length
		if is_expand and not pushed.is_empty():
			var from_v: Vector3i = pushed["from"]
			var from_idx: int = CubeTopology.cell_index(from_v.x, from_v.y, from_v.z, _board.size)
			moving_node = _entity_nodes.get(from_idx)
			obj_path = pushed.get("path", [])
			is_pusher_obj = BoardState.is_pusher_value(int(pushed["old_value"]))
			is_crate_obj = int(pushed["old_value"]) == BoardState.CELL_CRATE
			for i in length:
				var p: Vector4i = pipe_path[i]
				if p.x == from_v.x and p.y == from_v.y and p.z == from_v.z:
					obj_start_idx = i
					break

		# Pre-spawn this pusher's pipe segments (hidden for expand, visible for contract)
		var step_nodes: Array = []
		var step_tips: Array[Transform3D] = []
		var n: int = _board.size
		var prev_f: int = head.x
		var prev_r: int = head.y
		var prev_c: int = head.z
		var prev_d: int = int(event.get("head_dir", 0))
		for i in length:
			var p: Vector4i = pipe_path[i]
			var seg_group: Array[Node3D] = []
			var seg: Node3D = _acquire_pooled(_pipe_straight_pool, _active_straight_pipes, PIPE_STRAIGHT_SCENE, _pipes_root)
			seg.transform = CubeTransform.dir_cell_transform(p.x, p.y, p.z, p.w, n)
			seg.visible = not is_expand
			_pipe_nodes.append(seg)
			seg_group.append(seg)
			if prev_f != p.x:
				var elbow: Node3D = _acquire_pooled(_pipe_elbow_pool, _active_elbow_pipes, PIPE_ELBOW_SCENE, _pipes_root)
				elbow.transform = CubeTransform.edge_elbow_transform(prev_f, prev_r, prev_c, prev_d, n)
				elbow.visible = not is_expand
				_pipe_nodes.append(elbow)
				seg_group.append(elbow)
			step_nodes.append(seg_group)

			var tip_xf: Transform3D = CubeTransform.dir_cell_transform(p.x, p.y, p.z, p.w, n)
			tip_xf.origin += CubeTransform.dir_world_vec(p.x, p.w) * 0.46
			step_tips.append(tip_xf)

			prev_f = p.x
			prev_r = p.y
			prev_c = p.z
			prev_d = p.w

		# Anchor the first straight segment one cell behind its tip so the head
		# stays flush with the pipe front throughout expand and contract.
		var first_pipe: Vector4i = pipe_path[0]
		var first_fwd: Vector3 = CubeTransform.dir_world_vec(first_pipe.x, first_pipe.w)
		var retracted_tip: Transform3D = Transform3D(
			step_tips[0].basis,
			step_tips[0].origin - first_fwd * CubeTransform.CELL_SIZE
		)
		if not is_expand and head_pivot != null:
			# On contract, the board state already cleared the pipes; place head at the far tip first
			head_pivot.global_transform = step_tips[length - 1]

		_active_tween = create_tween()
		var order: Array[int] = []
		if is_expand:
			for i in length:
				order.append(i)
		else:
			for i in range(length - 1, -1, -1):
				order.append(i)

		for i in order:
			var seg_group: Array = step_nodes[i]
			var tip_xf: Transform3D = step_tips[i]
			var move_obj_step: bool = (
				is_expand and moving_node != null and i >= obj_start_idx and (i - obj_start_idx + 1) < obj_path.size()
			)
			var straight_seg: Node3D = seg_group[0]
			var seg_origin: Vector3 = straight_seg.transform.origin
			var seg_fwd: Vector3 = CubeTransform.dir_world_vec(pipe_path[i].x, pipe_path[i].w)
			var start_tip: Transform3D = step_tips[i - 1] if i > 0 else retracted_tip
			var has_elbow: bool = seg_group.size() > 1
			var elbow_node: Node3D = seg_group[1] if has_elbow else null
			var obj_start_xf: Transform3D = moving_node.transform if move_obj_step else Transform3D.IDENTITY
			var obj_target_xf: Transform3D = Transform3D.IDENTITY
			if move_obj_step:
				var obj_p: Vector4i = obj_path[i - obj_start_idx + 1]
				obj_target_xf = _compute_pushed_transform(
					obj_p, obj_path[0], is_pusher_obj, int(pushed["old_value"]), n
				)
				if i - obj_start_idx >= 0 and (i - obj_start_idx) < obj_path.size():
					obj_start_xf = _compute_pushed_transform(
						obj_path[i - obj_start_idx], obj_path[0], is_pusher_obj, int(pushed["old_value"]), n
					)
			if has_elbow:
				_active_tween.tween_callback(edge_flip_started.emit)
			if move_obj_step and i == obj_start_idx:
				if is_crate_obj:
					_active_tween.tween_callback(_spawn_crate_dust.bind(obj_start_xf))
					_active_tween.tween_callback(crate_slide_started.emit)
				elif is_pusher_obj:
					_active_tween.tween_callback(pusher_slide_started.emit)
			var elbow_xf: Transform3D = elbow_node.transform if elbow_node != null else Transform3D.IDENTITY
			var arc_center: Vector3 = elbow_xf * Vector3(0.0, -0.5, 0.5)
			var arc_ra: Vector3 = elbow_xf.basis * Vector3(0.0, 0.5, 0.0)
			var arc_rb: Vector3 = elbow_xf.basis * Vector3(0.0, 0.0, -0.5)
			var arc_x: Vector3 = elbow_xf.basis.x.normalized()
			var straight_start_tip: Transform3D = Transform3D(tip_xf.basis, elbow_xf * Vector3(0.0, -0.5, 0.0))
			var elbow_mats: Array[ShaderMaterial] = []
			if has_elbow:
				elbow_mats = _prepare_elbow_reveal_materials(elbow_node)
				if not is_expand:
					for em in elbow_mats:
						em.set_shader_parameter("progress", 1.0)
			var step_anim_dur: float = seg_dur * (1.785 if has_elbow else 1.0)
			var arc_split: float = 0.785 / 1.785
			var t_from: float = 0.0 if is_expand else 1.0
			var t_to: float = 1.0 if is_expand else 0.0
			_active_tween.tween_method(func(t: float) -> void:
				if has_elbow:
					if is_instance_valid(elbow_node):
						elbow_node.visible = (t > 0.001)
						elbow_node.transform = elbow_xf
					if t < arc_split:
						var u: float = clampf(t / arc_split, 0.0, 1.0)
						var ang: float = u * (PI * 0.5)
						var ca: float = cos(ang)
						var sa: float = sin(ang)
						var r_vec: Vector3 = arc_ra * ca + arc_rb * sa
						var up_v: Vector3 = r_vec.normalized()
						var z_v: Vector3 = -(-arc_ra * sa + arc_rb * ca).normalized()
						var arc_pos: Vector3 = arc_center + r_vec
						var arc_xf: Transform3D = Transform3D(Basis(arc_x, up_v, z_v).orthonormalized(), arc_pos)
						for em in elbow_mats:
							em.set_shader_parameter("progress", u)
						if is_instance_valid(straight_seg):
							straight_seg.visible = false
						if head_pivot != null and is_instance_valid(head_pivot):
							head_pivot.global_transform = arc_xf
						if move_obj_step and is_instance_valid(moving_node):
							moving_node.transform = obj_start_xf.interpolate_with(obj_target_xf, t)
					else:
						var s: float = clampf((t - arc_split) / (1.0 - arc_split), 0.0, 1.0)
						for em in elbow_mats:
							em.set_shader_parameter("progress", 1.0)
						if is_instance_valid(straight_seg):
							straight_seg.visible = (s > 0.001)
							straight_seg.scale = Vector3(1.0, 1.0, maxf(0.001, s))
							straight_seg.position = seg_origin - seg_fwd * (0.5 * (1.0 - s))
						if head_pivot != null and is_instance_valid(head_pivot):
							head_pivot.global_transform = straight_start_tip.interpolate_with(tip_xf, s)
						if move_obj_step and is_instance_valid(moving_node):
							moving_node.transform = obj_start_xf.interpolate_with(obj_target_xf, t)
				else:
					if is_instance_valid(straight_seg):
						straight_seg.visible = (t > 0.001)
						straight_seg.scale = Vector3(1.0, 1.0, maxf(0.001, t))
						straight_seg.position = seg_origin - seg_fwd * (0.5 * (1.0 - t))
					if head_pivot != null and is_instance_valid(head_pivot):
						head_pivot.global_transform = start_tip.interpolate_with(tip_xf, t)
					if move_obj_step and is_instance_valid(moving_node):
						moving_node.transform = obj_start_xf.interpolate_with(obj_target_xf, t)
			, t_from, t_to, step_anim_dur).set_trans(Tween.TRANS_LINEAR)

		_active_tween.finished.connect(func() -> void:
			_is_animating = false
			rebuild_dynamic()
			if is_crate_obj:
				var to_v: Vector3i = pushed["to"]
				_spawn_crate_dust(CubeTransform.cell_transform(to_v.x, to_v.y, to_v.z, n))
				crate_stopped.emit()
			elif is_pusher_obj:
				pusher_stopped.emit()
			var completed_piston: Node3D = _entity_nodes.get(head_idx) as Node3D
			if _is_piston_node(completed_piston):
				_spawn_piston_exhaust(completed_piston.transform)
				piston_exhausted.emit()
			animation_finished.emit()
		)
		return

	rebuild_dynamic()
	animation_finished.emit()


func _spawn_crate_dust(crate_xf: Transform3D) -> void:
	var fx: Node3D = CRATE_DUST_SCENE.instantiate() as Node3D
	if fx == null:
		return
	fx.transform = crate_xf
	_vfx_root.add_child(fx)
	var particles: CPUParticles3D = fx.get_node_or_null("Particles") as CPUParticles3D
	if particles == null:
		fx.queue_free()
		return
	particles.one_shot = true
	particles.finished.connect(fx.queue_free)
	particles.emitting = true


func _is_piston_node(node: Node3D) -> bool:
	return node != null and is_instance_valid(node) and node.get_node_or_null("HeadPivot") != null


func _spawn_piston_exhaust(piston_xf: Transform3D) -> void:
	var fx: Node3D = PISTON_EXHAUST_SCENE.instantiate() as Node3D
	if fx == null:
		return
	fx.transform = piston_xf
	_vfx_root.add_child(fx)
	var particles: CPUParticles3D = fx.get_node_or_null("Particles") as CPUParticles3D
	if particles == null:
		fx.queue_free()
		return
	particles.one_shot = true
	particles.finished.connect(fx.queue_free)
	particles.emitting = true


func _compute_pushed_transform(
	p: Vector4i,
	p0: Vector4i,
	is_pusher_obj: bool,
	old_value: int,
	n: int
) -> Transform3D:
	if is_pusher_obj:
		var old_dir: int = old_value - BoardState.CELL_PUSHER_BASE
		var delta_cw: int = CubeTopology.transition_delta_cw(p0.w, p.w)
		var cur_dir: int = CubeTopology.rot_dir(old_dir, delta_cw)
		return CubeTransform.dir_cell_transform(p.x, p.y, p.z, cur_dir, n)
	return CubeTransform.cell_transform(p.x, p.y, p.z, n)


func _set_cached_elbow_reveal_progress(node: Node, progress: float) -> void:
	if not node.has_meta("reveal_mats"):
		return
	var cached: Array[ShaderMaterial] = node.get_meta("reveal_mats")
	for sm in cached:
		sm.set_shader_parameter("progress", progress)


func _prepare_elbow_reveal_materials(node: Node) -> Array[ShaderMaterial]:
	if node.has_meta("reveal_mats"):
		var cached: Array[ShaderMaterial] = node.get_meta("reveal_mats")
		for sm in cached:
			sm.set_shader_parameter("progress", 0.0)
		return cached
	var result: Array[ShaderMaterial] = []
	_collect_elbow_reveal_mats(node, result)
	node.set_meta("reveal_mats", result)
	return result


func _collect_elbow_reveal_mats(node: Node, out: Array[ShaderMaterial]) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var sm: ShaderMaterial = ShaderMaterial.new()
				sm.shader = ELBOW_REVEAL_SHADER
				sm.set_shader_parameter("progress", 0.0)
				var orig: Material = mi.get_active_material(s)
				if orig is StandardMaterial3D:
					var std: StandardMaterial3D = orig as StandardMaterial3D
					sm.set_shader_parameter("albedo_col", std.albedo_color)
					sm.set_shader_parameter("metallic_val", std.metallic)
					sm.set_shader_parameter("roughness_val", std.roughness)
					if std.albedo_texture != null:
						sm.set_shader_parameter("albedo_tex", std.albedo_texture)
						sm.set_shader_parameter("has_albedo_tex", true)
					if std.roughness_texture != null:
						sm.set_shader_parameter("roughness_tex", std.roughness_texture)
						sm.set_shader_parameter("has_roughness_tex", true)
					if std.normal_enabled and std.normal_texture != null:
						sm.set_shader_parameter("normal_tex", std.normal_texture)
						sm.set_shader_parameter("has_normal_tex", true)
						sm.set_shader_parameter("normal_scale_val", std.normal_scale)
				mi.set_surface_override_material(s, sm)
				out.append(sm)
	for c in node.get_children():
		_collect_elbow_reveal_mats(c, out)


func _clear_pipe_nodes() -> void:
	_recycle_all(_active_straight_pipes, _pipe_straight_pool)
	_recycle_all(_active_elbow_pipes, _pipe_elbow_pool)
	_pipe_nodes.clear()
	_pusher_pipes.clear()


## Marks the specified pusher (and all of its extended pipes) on the outline
## layer. Pass Vector3i(-1, -1, -1) to clear.
func set_hovered_pusher(owner_head: Vector3i) -> void:
	var new_idx: int = -1
	if _board != null and owner_head.x >= 0 and hover_highlight_enabled:
		new_idx = CubeTopology.cell_index(owner_head.x, owner_head.y, owner_head.z, _board.size)
	if new_idx == _hovered_pusher_idx:
		return
	if _hovered_pusher_idx >= 0:
		_apply_hover_outline(_hovered_pusher_idx, false)
	_hovered_pusher_idx = new_idx
	if _hovered_pusher_idx >= 0:
		_apply_hover_outline(_hovered_pusher_idx, true)
	_refresh_outline_pass_active()


## Marks the specified crate on the outline layer when hovered.
## Pass Vector3i(-1, -1, -1) to clear.
func set_hovered_crate(cell: Vector3i) -> void:
	var new_idx: int = -1
	if _board != null and cell.x >= 0 and hover_highlight_enabled:
		new_idx = CubeTopology.cell_index(cell.x, cell.y, cell.z, _board.size)
	if new_idx == _hovered_crate_idx:
		return
	if _hovered_crate_idx >= 0 and _hovered_crate_idx != _selected_crate_idx:
		_apply_crate_outline(_hovered_crate_idx, false)
	_hovered_crate_idx = new_idx
	if _hovered_crate_idx >= 0:
		_apply_crate_outline(_hovered_crate_idx, true)
	_refresh_outline_pass_active()


## Highlights the selected crate on the outline layer. Pass Vector3i(-1, -1, -1) to clear.
func set_selected_crate(cell: Vector3i) -> void:
	var new_idx: int = -1
	if _board != null and cell.x >= 0:
		new_idx = CubeTopology.cell_index(cell.x, cell.y, cell.z, _board.size)
	if new_idx == _selected_crate_idx:
		return
	if _selected_crate_idx >= 0 and _selected_crate_idx != _hovered_crate_idx:
		_apply_crate_outline(_selected_crate_idx, false)
	_selected_crate_idx = new_idx
	if _selected_crate_idx >= 0:
		_apply_crate_outline(_selected_crate_idx, true)
	_refresh_outline_pass_active()


## Renders clickable waypoint markers for reachable crate positions.
## Expects arrays of cell Vector3i (or Dictionaries containing a "cell" Vector3i).
## Optional `trajectories` maps destination cells to their crate trajectory.
func set_waypoints(restorable: Array, mutating: Array, trajectories: Dictionary = {}) -> void:
	_ensure_containers()
	clear_waypoints()
	if _board == null:
		return
	var n: int = _board.size
	for entry in restorable:
		var cell: Vector3i = entry["cell"] if entry is Dictionary else (entry as Vector3i)
		var trajectory: Array = _resolve_trajectory(entry, cell, trajectories)
		_spawn_waypoint_marker(cell, trajectory, false, n)
	for entry in mutating:
		var cell: Vector3i = entry["cell"] if entry is Dictionary else (entry as Vector3i)
		var trajectory: Array = _resolve_trajectory(entry, cell, trajectories)
		_spawn_waypoint_marker(cell, trajectory, true, n)


func clear_waypoints() -> void:
	_hovered_waypoint_idx = -1
	_waypoint_nodes.clear()
	_clear_path_preview()
	if not _active_waypoints.is_empty():
		_recycle_all(_active_waypoints, _waypoint_pool)


func set_hovered_waypoint(cell: Vector3i) -> void:
	var new_idx: int = -1
	if _board != null and cell.x >= 0:
		var idx: int = CubeTopology.cell_index(cell.x, cell.y, cell.z, _board.size)
		if _waypoint_nodes.has(idx):
			new_idx = idx
	if new_idx == _hovered_waypoint_idx:
		return
	if _hovered_waypoint_idx >= 0 and _waypoint_nodes.has(_hovered_waypoint_idx):
		var old_entry: Dictionary = _waypoint_nodes[_hovered_waypoint_idx]
		_apply_waypoint_material(old_entry["node"] as Node3D, bool(old_entry["mutating"]), false)
	_hovered_waypoint_idx = new_idx
	if _hovered_waypoint_idx >= 0 and _waypoint_nodes.has(_hovered_waypoint_idx):
		var new_entry: Dictionary = _waypoint_nodes[_hovered_waypoint_idx]
		_apply_waypoint_material(new_entry["node"] as Node3D, bool(new_entry["mutating"]), true)
	_refresh_path_preview()


func clear_crate_selection() -> void:
	clear_waypoints()
	set_selected_crate(Vector3i(-1, -1, -1))


func _spawn_waypoint_marker(cell: Vector3i, trajectory: Array, is_mutating: bool, n: int) -> void:
	if cell.x < 0 or cell.y < 0 or cell.z < 0:
		return
	var idx: int = CubeTopology.cell_index(cell.x, cell.y, cell.z, n)
	if _waypoint_nodes.has(idx):
		return
	var marker: Node3D = _acquire_pooled(
		_waypoint_pool, _active_waypoints, WAYPOINT_MARKER_SCENE, _waypoints_root
	)
	marker.transform = CubeTransform.cell_transform(cell.x, cell.y, cell.z, n)
	_set_click_meta(marker, cell)
	_apply_waypoint_material(marker, is_mutating, false)
	_waypoint_nodes[idx] = {
		"node": marker,
		"mutating": is_mutating,
		"trajectory": trajectory,
	}


func _resolve_trajectory(entry: Variant, cell: Vector3i, trajectories: Dictionary) -> Array:
	if entry is Dictionary:
		var raw: Variant = (entry as Dictionary).get("trajectory", [])
		if raw is Array and not (raw as Array).is_empty():
			return raw as Array
	if trajectories.has(cell):
		var mapped: Variant = trajectories[cell]
		if mapped is Array:
			return mapped as Array
	return []


func _refresh_path_preview() -> void:
	if _path_preview == null:
		return
	if _board == null or _hovered_waypoint_idx < 0:
		_clear_path_preview()
		return
	if not _waypoint_nodes.has(_hovered_waypoint_idx):
		_clear_path_preview()
		return
	var entry: Dictionary = _waypoint_nodes[_hovered_waypoint_idx]
	var trajectory: Variant = entry.get("trajectory", [])
	if not (trajectory is Array) or (trajectory as Array).size() < 2:
		_clear_path_preview()
		return
	_path_preview.show_path(
		trajectory as Array,
		_board.size,
		bool(entry.get("mutating", false)),
		animations_enabled
	)


func _clear_path_preview() -> void:
	if _path_preview != null:
		_path_preview.clear()


func _get_waypoint_material(is_mutating: bool, is_pad: bool, hovered: bool) -> ShaderMaterial:
	var key: String = "%d_%d_%d" % [int(is_mutating), int(is_pad), int(hovered)]
	if _waypoint_mats.has(key):
		return _waypoint_mats[key] as ShaderMaterial
	var sm := ShaderMaterial.new()
	sm.shader = WAYPOINT_MARKER_SHADER
	sm.set_shader_parameter(
		"marker_color", WAYPOINT_MUTATING_COLOR if is_mutating else WAYPOINT_RESTORABLE_COLOR
	)
	sm.set_shader_parameter(
		"box_half", Vector3(0.40, 0.02, 0.40) if is_pad else Vector3(0.45, 0.45, 0.45)
	)
	sm.set_shader_parameter("is_pad", 1.0 if is_pad else 0.0)
	sm.set_shader_parameter("hovered", 1.0 if hovered else 0.0)
	_waypoint_mats[key] = sm
	return sm


func _apply_waypoint_material(marker: Node3D, is_mutating: bool, hovered: bool) -> void:
	if marker == null or not is_instance_valid(marker):
		return
	var shell: MeshInstance3D = marker.get_node_or_null("Shell") as MeshInstance3D
	if shell != null:
		shell.material_override = _get_waypoint_material(is_mutating, false, hovered)
	var pad: MeshInstance3D = marker.get_node_or_null("Pad") as MeshInstance3D
	if pad != null:
		pad.material_override = _get_waypoint_material(is_mutating, true, hovered)


func _update_active_pushers() -> void:
	_active_pusher_indices.clear()
	_active_pushers_available = false
	if _board == null:
		return
	if _algorithm_bridge == null:
		_algorithm_bridge = AlgorithmBridge.new()
	if not _algorithm_bridge.available:
		return
	var analysis: Dictionary = _algorithm_bridge.active_pushers(
		_board.size, _board.cells, _board.dest
	)
	if not bool(analysis.get("ok", false)):
		return
	_active_pushers_available = true
	for p in analysis.get("active_pushers", []):
		_active_pusher_indices[CubeTopology.cell_index(p.x, p.y, p.z, _board.size)] = true


func _get_hazard_material() -> ShaderMaterial:
	if _hazard_material == null:
		_hazard_material = ShaderMaterial.new()
		_hazard_material.shader = HAZARD_OVERLAY_SHADER
	return _hazard_material


func _get_stranded_material() -> ShaderMaterial:
	if _stranded_material == null:
		_stranded_material = ShaderMaterial.new()
		_stranded_material.shader = HAZARD_OVERLAY_SHADER
		_stranded_material.set_shader_parameter("stripe_color", Color(1.0, 0.62, 0.10))
		_stranded_material.set_shader_parameter("rim_color", Color(1.0, 0.78, 0.24))
		_stranded_material.set_shader_parameter("scroll_speed", 0.30)
		_stranded_material.set_shader_parameter("pulse_speed", 2.1)
		_stranded_material.set_shader_parameter("glow_strength", 1.05)
	return _stranded_material


func _set_overlay_recursive(node: Node, material: Material) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_overlay = material
	for child in node.get_children():
		_set_overlay_recursive(child, material)


func _set_deadlocked(deadlocked: bool) -> void:
	if _is_deadlocked == deadlocked:
		return
	_is_deadlocked = deadlocked
	deadlock_state_changed.emit(deadlocked)


func _update_dead_crates() -> void:
	if not deadlock_warning_enabled:
		_set_deadlocked(false)
		return
	if _board == null or _board.is_solved():
		_set_deadlocked(false)
		return
	var report: Dictionary = _board.deadlock_report()
	if not bool(report.get("ok", false)):
		_set_deadlocked(false)
		var fallback_mat: ShaderMaterial = _get_hazard_material()
		for cell in _board.dead_crates():
			var idx: int = CubeTopology.cell_index(cell.x, cell.y, cell.z, _board.size)
			var crate: Node3D = _entity_nodes.get(idx) as Node3D
			if crate != null and is_instance_valid(crate):
				_set_overlay_recursive(crate, fallback_mat)
		return

	var frozen_set: Dictionary = {}
	for cell in report.get("frozen_crates", []):
		if cell is Vector3i:
			var fc: Vector3i = cell as Vector3i
			frozen_set[CubeTopology.cell_index(fc.x, fc.y, fc.z, _board.size)] = true

	var frozen_mat: ShaderMaterial = _get_hazard_material()
	var stranded_mat: ShaderMaterial = _get_stranded_material()
	for cell in report.get("stranded_crates", []):
		if not (cell is Vector3i):
			continue
		var sc: Vector3i = cell as Vector3i
		var idx: int = CubeTopology.cell_index(sc.x, sc.y, sc.z, _board.size)
		var crate: Node3D = _entity_nodes.get(idx) as Node3D
		if crate != null and is_instance_valid(crate):
			var mat: ShaderMaterial = frozen_mat if frozen_set.has(idx) else stranded_mat
			_set_overlay_recursive(crate, mat)
	_set_deadlocked(bool(report.get("deadlocked", false)))


func _apply_hover_outline(base_idx: int, enabled: bool) -> void:
	if base_idx < 0:
		return
	var allow_outline: bool = (
		not _active_pushers_available or _active_pusher_indices.has(base_idx)
	)
	var show: bool = enabled and allow_outline
	var piston_node: Node3D = _entity_nodes.get(base_idx)
	if piston_node != null and is_instance_valid(piston_node):
		OutlineLayer.set_recursive(piston_node, show)
	if _pusher_pipes.has(base_idx):
		for seg in _pusher_pipes[base_idx]:
			if is_instance_valid(seg):
				OutlineLayer.set_recursive(seg, show)


func _apply_crate_outline(crate_idx: int, enabled: bool) -> void:
	if crate_idx < 0:
		return
	var crate_node: Node3D = _entity_nodes.get(crate_idx)
	if crate_node != null and is_instance_valid(crate_node):
		OutlineLayer.set_recursive(crate_node, enabled)


func _refresh_outline_pass_active() -> void:
	var pusher_active: bool = (
		_hovered_pusher_idx >= 0
		and (not _active_pushers_available or _active_pusher_indices.has(_hovered_pusher_idx))
		and (
			is_instance_valid(_entity_nodes.get(_hovered_pusher_idx))
			or _pusher_pipes.has(_hovered_pusher_idx)
		)
	)
	var crate_active: bool = (
		(_selected_crate_idx >= 0 and is_instance_valid(_entity_nodes.get(_selected_crate_idx)))
		or (_hovered_crate_idx >= 0 and is_instance_valid(_entity_nodes.get(_hovered_crate_idx)))
	)
	_set_outline_pass_active(pusher_active or crate_active)


func _set_outline_pass_active(active: bool) -> void:
	if _outline_overlay == null and not outline_overlay_path.is_empty():
		_outline_overlay = get_node_or_null(outline_overlay_path)
	if _outline_overlay != null and _outline_overlay.has_method("set_active"):
		_outline_overlay.call("set_active", active)


func _kill_tween() -> void:
	if _active_tween != null and _active_tween.is_valid():
		_active_tween.kill()
	_active_tween = null
	_is_animating = false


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


func _build_core_multimesh() -> void:
	if _core_mesh_cache == null:
		_core_mesh_cache = _extract_first_mesh(CORE_MODEL)
	if _core_mesh_cache == null:
		return
	var n: int = _board.size
	for f in CubeTopology.FACE_COUNT:
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _core_mesh_cache
		mm.instance_count = n * n
		var b: Basis = CubeTransform.face_basis(f)
		var i: int = 0
		for r in n:
			for c in n:
				var pos: Vector3 = CubeTransform.core_cell_position(f, r, c, n)
				mm.set_instance_transform(i, Transform3D(b, pos))
				i += 1
		_core_face_mmis[f].multimesh = mm

	for child in _core_occluder.get_children():
		child.queue_free()
	var cs: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	var s: float = maxf(0.1, float(n) * CubeTransform.CELL_SIZE - CORE_OCCLUDER_INSET * 2.0)
	box.size = Vector3(s, s, s)
	cs.shape = box
	_core_occluder.add_child(cs)
	if _last_cam_pos.is_finite():
		update_face_culling(_last_cam_pos)


func _build_wall_multimesh() -> void:
	if _wall_mesh_cache == null:
		_wall_mesh_cache = _extract_first_mesh(OBSTACLE_MODEL)
	if _wall_mesh_cache == null:
		return
	var n: int = _board.size
	for f in CubeTopology.FACE_COUNT:
		var face_transforms: Array[Transform3D] = []
		for r in n:
			for c in n:
				if _board.get_cell(f, r, c) == BoardState.CELL_WALL:
					var xf: Transform3D = CubeTransform.cell_transform(f, r, c, n)
					face_transforms.append(xf)
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _wall_mesh_cache
		mm.instance_count = face_transforms.size()
		for i in face_transforms.size():
			mm.set_instance_transform(i, face_transforms[i])
		_wall_face_mmis[f].multimesh = mm
		_wall_face_mmis[f].cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var smm: MultiMesh = MultiMesh.new()
		smm.transform_format = MultiMesh.TRANSFORM_3D
		smm.mesh = _wall_mesh_cache
		smm.instance_count = face_transforms.size()
		for i in face_transforms.size():
			smm.set_instance_transform(i, face_transforms[i])
		_wall_shadow_mmis[f].multimesh = smm
		_wall_shadow_mmis[f].visible = false
		_wall_face_alpha[f] = 1.0

	if _last_cam_pos.is_finite():
		update_face_culling(_last_cam_pos)


func _rebuild_targets() -> void:
	_recycle_all(_active_targets, _target_pool)
	_target_nodes.clear()
	var n: int = _board.size
	for f in CubeTopology.FACE_COUNT:
		for r in n:
			for c in n:
				if _board.is_dest(f, r, c):
					var idx: int = CubeTopology.cell_index(f, r, c, n)
					var node: Node3D = _acquire_pooled(_target_pool, _active_targets, TARGET_SCENE, _targets_root)
					node.transform = CubeTransform.cell_transform(f, r, c, n)
					_target_nodes[idx] = node
	_update_target_highlights()


func _update_target_highlights() -> void:
	if _board == null:
		return
	for idx in _target_nodes.keys():
		var satisfied: bool = _board.cells[idx] == BoardState.CELL_CRATE
		var node: Node3D = _target_nodes[idx]
		if node != null:
			_set_node_emissive_boost(node, satisfied)


func _set_node_emissive_boost(node: Node, active: bool) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		if mi.mesh != null:
			# TargetZone material slot 3 is Mat_Glow_Amber (per docs/assets.md)
			if mi.get_surface_override_material_count() >= 4:
				mi.set_surface_override_material(3, GLOW_AMBER_MAT if active else null)
	for c in node.get_children():
		_set_node_emissive_boost(c, active)


func _set_click_meta(node: Node, cell: Vector3i) -> void:
	var area: Area3D = node.get_node_or_null("ClickArea") as Area3D
	if area != null:
		area.set_meta("cell", cell)


func _rebuild_all_pipes(skip_pusher_idx: int = -1) -> void:
	var n: int = _board.size
	for f in CubeTopology.FACE_COUNT:
		for r in n:
			for c in n:
				var base_idx: int = CubeTopology.cell_index(f, r, c, n)
				if base_idx == skip_pusher_idx:
					continue
				var v: int = _board.get_cell(f, r, c)
				if not BoardState.is_pusher_value(v):
					continue
				if not _board.is_expanded(f, r, c):
					continue
				var cf: int = f
				var cr: int = r
				var cc: int = c
				var cd: int = v - BoardState.CELL_PUSHER_BASE
				var last_seg: Vector4i = Vector4i(cf, cr, cc, cd)
				var pipe_count: int = 0
				var owned_segs: Array[Node3D] = []

				for _k in n * 4:
					var nxt: Vector4i = CubeTopology.step(cf, cr, cc, cd, n)
					if nxt.x == f and nxt.y == r and nxt.z == c:
						break
					if _board.get_cell(nxt.x, nxt.y, nxt.z) != BoardState.CELL_PIPE_BASE + nxt.w:
						break
					# Place straight pipe at nxt
					var seg: Node3D = _acquire_pooled(_pipe_straight_pool, _active_straight_pipes, PIPE_STRAIGHT_SCENE, _pipes_root)
					seg.transform = CubeTransform.dir_cell_transform(nxt.x, nxt.y, nxt.z, nxt.w, n)
					_set_click_meta(seg, Vector3i(nxt.x, nxt.y, nxt.z))
					_pipe_nodes.append(seg)
					owned_segs.append(seg)
					# Cross-edge 90° elbow at shared edge
					if cf != nxt.x:
						var elbow: Node3D = _acquire_pooled(_pipe_elbow_pool, _active_elbow_pipes, PIPE_ELBOW_SCENE, _pipes_root)
						elbow.transform = CubeTransform.edge_elbow_transform(cf, cr, cc, cd, n)
						_set_cached_elbow_reveal_progress(elbow, 1.0)
						_set_click_meta(elbow, Vector3i(nxt.x, nxt.y, nxt.z))
						_pipe_nodes.append(elbow)
						owned_segs.append(elbow)
					cf = nxt.x
					cr = nxt.y
					cc = nxt.z
					cd = nxt.w
					last_seg = nxt
					pipe_count += 1

				if not owned_segs.is_empty():
					_pusher_pipes[base_idx] = owned_segs

				# Reposition pusher head at the tip of the extended pipe
				var piston_node: Node3D = _entity_nodes.get(base_idx)
				if piston_node != null and pipe_count > 0:
					var head_pivot: Node3D = piston_node.get_node_or_null("HeadPivot") as Node3D
					if head_pivot != null:
						var tip_xform: Transform3D = CubeTransform.dir_cell_transform(
							last_seg.x, last_seg.y, last_seg.z, last_seg.w, n
						)
						# Mount at front face of last pipe cell (local -0.5)
						tip_xform.origin += CubeTransform.dir_world_vec(last_seg.x, last_seg.w) * 0.46
						head_pivot.global_transform = tip_xform
