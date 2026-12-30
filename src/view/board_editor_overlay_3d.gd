class_name BoardEditorOverlay3D
extends Node3D
## Editing aid overlay rendered on top of BoardView3D:
## camera-culled face labels, hollow selection frame, hover ghost preview with
## wedge arrow and extension preview.

const GOLD: Color = Color(0.91, 0.72, 0.29, 1.0)
const ERROR_COLOR: Color = Color(0.95, 0.42, 0.40, 1.0)
const PATH_COLOR: Color = Color(0.32, 0.86, 0.78, 0.52)

const OBSTACLE_MODEL: PackedScene = preload("res://assets/models/obstacle_block.glb")
const CRATE_MODEL: PackedScene = preload("res://assets/models/crate.glb")
const TARGET_MODEL: PackedScene = preload("res://assets/models/target_zone.glb")
const PISTON_SCENE: PackedScene = preload("res://scenes/board/piston.tscn")

const GHOST_ALPHA_WALL: float = 0.48
const GHOST_ALPHA_CRATE: float = 0.54
const GHOST_ALPHA_TARGET: float = 0.68
const GHOST_ALPHA_PUSHER: float = 0.56

var _size: int = 0
var _labels_root: Node3D = null
var _label_nodes: Array[Label3D] = []
var _selection_node: Node3D = null
var _ghost_wall_node: Node3D = null
var _ghost_crate_node: Node3D = null
var _ghost_target_node: Node3D = null
var _ghost_pusher_node: Node3D = null
var _ghost_pad_node: Node3D = null
var _path_mmi: MultiMeshInstance3D = null
var _flash_node: Node3D = null
var _flash_tween: Tween = null

var _labels_visible: bool = true
var _selected_cell: Vector3i = Vector3i(-1, -1, -1)
var _last_cam_pos: Vector3 = Vector3(INF, INF, INF)


func _ready() -> void:
	_ensure_nodes()


func _make_hollow_frame(node_name: String, span: float, thickness: float, height: float, color: Color) -> Array:
	var root := Node3D.new()
	root.name = node_name
	var mat: StandardMaterial3D = _make_material(color)
	var half: float = (span - thickness) * 0.5
	var specs: Array = [
		[Vector3(span, height, thickness), Vector3(0.0, 0.0, -half)],
		[Vector3(span, height, thickness), Vector3(0.0, 0.0, half)],
		[Vector3(thickness, height, span - thickness * 2.0), Vector3(-half, 0.0, 0.0)],
		[Vector3(thickness, height, span - thickness * 2.0), Vector3(half, 0.0, 0.0)],
	]
	for spec in specs:
		var mi := MeshInstance3D.new()
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var bm := BoxMesh.new()
		bm.size = spec[0]
		mi.mesh = bm
		mi.position = spec[1]
		mi.material_override = mat
		root.add_child(mi)
	return [root, mat]


func _ensure_nodes() -> void:
	if _labels_root != null:
		return
	_labels_root = Node3D.new()
	_labels_root.name = "FaceLabels"
	add_child(_labels_root)

	var sel_pair: Array = _make_hollow_frame("SelectionFrame", 0.98, 0.065, 0.035, Color(0.95, 0.76, 0.30, 0.92))
	_selection_node = sel_pair[0]
	_selection_node.visible = false
	add_child(_selection_node)

	_ghost_wall_node = _build_ghost_instance("GhostWall", OBSTACLE_MODEL, GHOST_ALPHA_WALL)
	add_child(_ghost_wall_node)

	_ghost_crate_node = _build_ghost_instance("GhostCrate", CRATE_MODEL, GHOST_ALPHA_CRATE)
	add_child(_ghost_crate_node)

	_ghost_target_node = _build_ghost_instance("GhostTarget", TARGET_MODEL, GHOST_ALPHA_TARGET)
	add_child(_ghost_target_node)

	_ghost_pusher_node = _build_ghost_instance("GhostPusher", PISTON_SCENE, GHOST_ALPHA_PUSHER)
	var head_pivot: Node3D = _ghost_pusher_node.get_node_or_null("HeadPivot") as Node3D
	if head_pivot != null:
		head_pivot.transform = Transform3D.IDENTITY
	add_child(_ghost_pusher_node)

	var pad_pair: Array = _make_hollow_frame("GhostPad", 0.88, 0.09, 0.025, Color(0.95, 0.35, 0.32, 0.82))
	_ghost_pad_node = pad_pair[0]
	_ghost_pad_node.visible = false
	add_child(_ghost_pad_node)

	_path_mmi = MultiMeshInstance3D.new()
	_path_mmi.name = "ExtensionPathOverlay"
	_path_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var path_mesh := BoxMesh.new()
	path_mesh.size = Vector3(0.56, 0.04, 0.56)
	var path_mm := MultiMesh.new()
	path_mm.transform_format = MultiMesh.TRANSFORM_3D
	path_mm.mesh = path_mesh
	path_mm.instance_count = 0
	_path_mmi.multimesh = path_mm
	_path_mmi.material_override = _make_material(PATH_COLOR)
	_path_mmi.visible = false
	add_child(_path_mmi)

	var flash_pair: Array = _make_hollow_frame("FlashMarker", 1.04, 0.09, 0.055, GOLD)
	_flash_node = flash_pair[0]
	_flash_node.visible = false
	add_child(_flash_node)


func _make_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = false
	return mat


func _set_frame_material(frame: Node3D, mat: StandardMaterial3D) -> void:
	for child in frame.get_children():
		if child is MeshInstance3D:
			(child as MeshInstance3D).material_override = mat


func _build_ghost_instance(node_name: String, scene: PackedScene, alpha: float) -> Node3D:
	var inst: Node3D = scene.instantiate() as Node3D
	inst.name = node_name
	inst.visible = false
	_apply_ghost_recursive(inst, alpha)
	return inst


func _apply_ghost_recursive(node: Node, alpha: float) -> void:
	for child in node.get_children():
		if child is CollisionObject3D:
			child.queue_free()
			continue
		if child is MeshInstance3D:
			var mi: MeshInstance3D = child as MeshInstance3D
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					var src: Material = mi.get_active_material(s)
					var gmat: StandardMaterial3D
					if src is StandardMaterial3D:
						gmat = (src as StandardMaterial3D).duplicate() as StandardMaterial3D
					else:
						gmat = StandardMaterial3D.new()
					gmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					gmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
					var col: Color = gmat.albedo_color
					col.a = alpha
					gmat.albedo_color = col
					if gmat.emission_enabled:
						gmat.emission_energy_multiplier *= 0.85
					mi.set_surface_override_material(s, gmat)
		_apply_ghost_recursive(child, alpha)


func _hide_all_ghosts() -> void:
	if _ghost_wall_node != null:
		_ghost_wall_node.visible = false
	if _ghost_crate_node != null:
		_ghost_crate_node.visible = false
	if _ghost_target_node != null:
		_ghost_target_node.visible = false
	if _ghost_pusher_node != null:
		_ghost_pusher_node.visible = false
	if _ghost_pad_node != null:
		_ghost_pad_node.visible = false


func build_for_size(size: int) -> void:
	_ensure_nodes()
	if _size == size and _labels_root.get_child_count() > 0:
		return
	_size = size
	_rebuild_labels()
	_path_mmi.multimesh.instance_count = 0
	_selected_cell = Vector3i(-1, -1, -1)
	_selection_node.visible = false
	if _last_cam_pos.is_finite():
		update_face_visibility(_last_cam_pos)


func is_built_for(size: int) -> bool:
	return _size == size and _labels_root != null and _labels_root.get_child_count() > 0


func _surface_pos(face: int, row: int, col: int, lift: float = 0.0) -> Vector3:
	var n: int = _size
	var half: float = float(n) * 0.5
	var u: float = (float(col) + 0.5) - half
	var v: float = (float(row) + 0.5) - half
	return CubeTransform.FACE_NORMALS[face] * (half + lift) \
		+ CubeTransform.FACE_COL_DIRS[face] * u \
		+ CubeTransform.FACE_ROW_DIRS[face] * v


func _rebuild_labels() -> void:
	for node in _label_nodes:
		if is_instance_valid(node):
			node.queue_free()
	_label_nodes.clear()
	if _size <= 0:
		return
	var half: float = float(_size) * 0.5
	for f in CubeTopology.FACE_COUNT:
		var lbl := Label3D.new()
		lbl.text = CubeTopology.FACE_NAMES[f]
		lbl.font_size = 56
		lbl.pixel_size = 0.0046
		lbl.modulate = Color(0.95, 0.78, 0.34, 0.92)
		lbl.outline_modulate = Color(0.05, 0.06, 0.08, 0.92)
		lbl.outline_size = 10
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.no_depth_test = true
		lbl.shaded = false
		# Place centered above each face along its outward normal so adjacent labels never collide.
		lbl.position = CubeTransform.FACE_NORMALS[f] * (half + 0.55)
		_labels_root.add_child(lbl)
		_label_nodes.append(lbl)
	_labels_root.visible = _labels_visible
	if _last_cam_pos.is_finite():
		update_face_visibility(_last_cam_pos)


## Hides back-facing face labels and fades grazing ones so labels never pile up on top of each other.
func update_face_visibility(cam_pos: Vector3) -> void:
	_last_cam_pos = cam_pos
	if _label_nodes.is_empty() or not cam_pos.is_finite():
		return
	var cam_dir: Vector3 = cam_pos.normalized() if cam_pos.length_squared() > 0.0001 else Vector3.FORWARD
	for f in mini(_label_nodes.size(), CubeTopology.FACE_COUNT):
		var lbl: Label3D = _label_nodes[f]
		if not is_instance_valid(lbl):
			continue
		var ndot: float = CubeTransform.FACE_NORMALS[f].dot(cam_dir)
		var vis: bool = _labels_visible and ndot > 0.14
		lbl.visible = vis
		if vis:
			var a: float = clampf((ndot - 0.14) / 0.35, 0.0, 1.0)
			lbl.modulate.a = a * 0.92
			lbl.outline_modulate.a = a * 0.92


func set_labels_visible(visible_flag: bool) -> void:
	_labels_visible = visible_flag
	if _labels_root != null:
		_labels_root.visible = visible_flag
	if _last_cam_pos.is_finite():
		update_face_visibility(_last_cam_pos)


func set_selected_cell(cell: Vector3i, top_lift: float = 0.03) -> void:
	_ensure_nodes()
	_selected_cell = cell
	if cell.x < 0 or _size <= 0:
		_selection_node.visible = false
		return
	_selection_node.transform = Transform3D(
		CubeTransform.face_basis(cell.x),
		_surface_pos(cell.x, cell.y, cell.z, top_lift)
	)
	_selection_node.visible = true


func set_ghost(cell: Vector3i, kind: String, dir: int = 0, has_dest: bool = false) -> void:
	_ensure_nodes()
	_hide_all_ghosts()
	if cell.x < 0 or _size <= 0 or kind == "none" or kind == "view":
		return
	match kind:
		"wall":
			_ghost_wall_node.transform = CubeTransform.cell_transform(cell.x, cell.y, cell.z, _size)
			_ghost_wall_node.visible = true
		"crate":
			_ghost_crate_node.transform = CubeTransform.cell_transform(cell.x, cell.y, cell.z, _size)
			_ghost_crate_node.visible = true
			if has_dest:
				_ghost_target_node.transform = CubeTransform.cell_transform(cell.x, cell.y, cell.z, _size)
				_ghost_target_node.visible = true
		"target":
			var tgt_xf: Transform3D = CubeTransform.cell_transform(cell.x, cell.y, cell.z, _size)
			tgt_xf.origin += CubeTransform.FACE_NORMALS[cell.x] * 0.004
			_ghost_target_node.transform = tgt_xf
			_ghost_target_node.visible = true
		"pusher":
			_ghost_pusher_node.transform = CubeTransform.dir_cell_transform(cell.x, cell.y, cell.z, dir, _size)
			_ghost_pusher_node.visible = true
			if has_dest:
				_ghost_target_node.transform = CubeTransform.cell_transform(cell.x, cell.y, cell.z, _size)
				_ghost_target_node.visible = true
		"erase":
			_ghost_pad_node.transform = Transform3D(
				CubeTransform.face_basis(cell.x),
				_surface_pos(cell.x, cell.y, cell.z, 0.07)
			)
			_ghost_pad_node.visible = true


func set_extension_preview(path_cells: Array[Vector3i], conflict_cell: Vector3i = Vector3i(-1, -1, -1)) -> void:
	_ensure_nodes()
	var mm: MultiMesh = _path_mmi.multimesh
	if _size <= 0 or (path_cells.is_empty() and conflict_cell.x < 0):
		mm.instance_count = 0
		_path_mmi.visible = false
		return
	var transforms: Array[Transform3D] = []
	for c in path_cells:
		if c.x < 0:
			continue
		var pos: Vector3 = _surface_pos(c.x, c.y, c.z, 0.055)
		transforms.append(Transform3D(CubeTransform.face_basis(c.x), pos))
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	_path_mmi.material_override = _make_material(PATH_COLOR)
	_path_mmi.visible = transforms.size() > 0
	if conflict_cell.x >= 0:
		flash_cell(conflict_cell, ERROR_COLOR)


func flash_cell(cell: Vector3i, color: Color = Color(0.91, 0.72, 0.29, 0.95)) -> void:
	_ensure_nodes()
	if cell.x < 0 or _size <= 0:
		return
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	var mat: StandardMaterial3D = _make_material(color)
	_set_frame_material(_flash_node, mat)
	_flash_node.transform = Transform3D(
		CubeTransform.face_basis(cell.x),
		_surface_pos(cell.x, cell.y, cell.z, 0.12)
	)
	_flash_node.visible = true
	_flash_tween = create_tween()
	_flash_tween.tween_interval(0.18)
	_flash_tween.tween_property(mat, "albedo_color:a", 0.0, 0.55)
	_flash_tween.tween_callback(func() -> void:
		_flash_node.visible = false
	)


func clear_transient() -> void:
	_ensure_nodes()
	_hide_all_ghosts()
	_selection_node.visible = false
	_path_mmi.visible = false
	_selected_cell = Vector3i(-1, -1, -1)


func set_editor_visible(visible_flag: bool) -> void:
	_ensure_nodes()
	visible = visible_flag
	if not visible_flag:
		clear_transient()
