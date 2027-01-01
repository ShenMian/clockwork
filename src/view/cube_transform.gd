class_name CubeTransform
extends RefCounted
## Deterministic mapping between discrete CubeTopology coordinates (face, row, col, dir)
## and 3D world-space Transform3D (1.0m voxel grid, cube centered at world origin).
##
## Model conventions (matching docs/assets.md):
## - core_cell / crate / obstacle_block: 1.0m centered at origin
## - piston_base: local +Y outward normal, pushes toward local -Z
## - piston_head: body z in [-0.066, +0.15], front at z=-0.066
## - piston_pipe_straight: along local Z in [-0.5, +0.5]
## - piston_pipe_elbow: R=0.50m quarter arc connecting local +Z and local -Y

const CELL_SIZE: float = 1.0

# Face normals, +col tangent, +row tangent (right-handed: col × normal = row)
const FACE_NORMALS: Array[Vector3] = [
	Vector3(0.0, 1.0, 0.0),   # U (+Y)
	Vector3(0.0, 0.0, 1.0),   # F (+Z)
	Vector3(1.0, 0.0, 0.0),   # R (+X)
	Vector3(-1.0, 0.0, 0.0),  # L (-X)
	Vector3(0.0, 0.0, -1.0),  # B (-Z)
	Vector3(0.0, -1.0, 0.0),  # D (-Y)
]

const FACE_COL_DIRS: Array[Vector3] = [
	Vector3(1.0, 0.0, 0.0),   # U
	Vector3(1.0, 0.0, 0.0),   # F
	Vector3(0.0, 0.0, -1.0),  # R
	Vector3(0.0, 0.0, 1.0),   # L
	Vector3(-1.0, 0.0, 0.0),  # B
	Vector3(1.0, 0.0, 0.0),   # D
]

const FACE_ROW_DIRS: Array[Vector3] = [
	Vector3(0.0, 0.0, 1.0),   # U
	Vector3(0.0, -1.0, 0.0),  # F
	Vector3(0.0, -1.0, 0.0),  # R
	Vector3(0.0, -1.0, 0.0),  # L
	Vector3(0.0, -1.0, 0.0),  # B
	Vector3(0.0, 0.0, -1.0),  # D
]


static func face_normal(face: int) -> Vector3:
	return FACE_NORMALS[face]


static func dir_world_vec(face: int, dir: int) -> Vector3:
	return (FACE_ROW_DIRS[face] * float(CubeTopology.DIR_DR[dir])
		+ FACE_COL_DIRS[face] * float(CubeTopology.DIR_DC[dir])).normalized()


## Center position of a static core voxel (inside the cube surface).
static func core_cell_position(face: int, row: int, col: int, size: int) -> Vector3:
	var half: float = float(size) * 0.5 * CELL_SIZE
	var u: float = (float(col) + 0.5) * CELL_SIZE - half
	var v: float = (float(row) + 0.5) * CELL_SIZE - half
	return FACE_NORMALS[face] * (half - 0.5 * CELL_SIZE) \
		+ FACE_COL_DIRS[face] * u \
		+ FACE_ROW_DIRS[face] * v


static func core_cell_transform(face: int, row: int, col: int, size: int) -> Transform3D:
	var pos: Vector3 = core_cell_position(face, row, col, size)
	# Adjacent faces share edge cells. Vary the inlay by position so both copies agree.
	var turns: int = roundi(pos.x + 2.0 * pos.y - 3.0 * pos.z) % 4
	return Transform3D(Basis(Vector3.UP, turns * PI * 0.5), pos)


## Center position of a surface cell (crate, wall, pusher, pipe, target zone).
static func surface_cell_position(face: int, row: int, col: int, size: int) -> Vector3:
	var half: float = float(size) * 0.5 * CELL_SIZE
	var u: float = (float(col) + 0.5) * CELL_SIZE - half
	var v: float = (float(row) + 0.5) * CELL_SIZE - half
	return FACE_NORMALS[face] * (half + 0.5 * CELL_SIZE) \
		+ FACE_COL_DIRS[face] * u \
		+ FACE_ROW_DIRS[face] * v


## Basis for a face-aligned object (local +Y = face outward normal).
static func face_basis(face: int) -> Basis:
	var x_axis: Vector3 = FACE_COL_DIRS[face]
	var y_axis: Vector3 = FACE_NORMALS[face]
	var z_axis: Vector3 = FACE_ROW_DIRS[face]
	return Basis(x_axis, y_axis, z_axis).orthonormalized()


## Basis for a directional object (local +Y = outward normal, local -Z = forward dir).
static func dir_basis(face: int, dir: int) -> Basis:
	var y_axis: Vector3 = FACE_NORMALS[face]
	var fwd: Vector3 = dir_world_vec(face, dir)
	var z_axis: Vector3 = -fwd
	var x_axis: Vector3 = y_axis.cross(z_axis).normalized()
	return Basis(x_axis, y_axis, z_axis).orthonormalized()


static func cell_transform(face: int, row: int, col: int, size: int) -> Transform3D:
	return Transform3D(face_basis(face), surface_cell_position(face, row, col, size))


static func dir_cell_transform(face: int, row: int, col: int, dir: int, size: int) -> Transform3D:
	return Transform3D(dir_basis(face, dir), surface_cell_position(face, row, col, size))


## Transform for a 90° elbow pipe placed at the shared edge between two adjacent cells
## crossing from `from_face` along `from_dir` into `to_face`.
## `piston_pipe_elbow.glb` connects local +Z to local -Y.
static func edge_elbow_transform(
	from_face: int,
	from_row: int,
	from_col: int,
	from_dir: int,
	size: int
) -> Transform3D:
	var p_from: Vector3 = surface_cell_position(from_face, from_row, from_col, size)
	var fwd: Vector3 = dir_world_vec(from_face, from_dir)
	var n_from: Vector3 = FACE_NORMALS[from_face]
	# Elbow ports are at local (0, 0, +0.5) and (0, -0.5, 0).
	# Place origin at the outer edge corner (p_from + fwd * 1.0) so:
	#   port A (+Z) == p_from + fwd * 0.5  (meets incoming straight pipe end)
	#   port B (-Y) == p_to   - to_fwd * 0.5 (meets outgoing straight pipe start)
	var pos: Vector3 = p_from + fwd * CELL_SIZE
	var z_axis: Vector3 = -fwd       # incoming pipe sits toward -fwd (local +Z)
	var y_axis: Vector3 = n_from     # outgoing bend heads toward -n_from (local -Y)
	var x_axis: Vector3 = y_axis.cross(z_axis).normalized()
	return Transform3D(Basis(x_axis, y_axis, z_axis).orthonormalized(), pos)


## Pure math ray-AABB intersection against a cube centered at origin with half-extent `half_ext`.
## Returns Dictionary {"hit": bool, "face": int, "row": int, "col": int, "distance": float, "point": Vector3}.
static func raycast_cube(
	ray_origin: Vector3,
	ray_dir: Vector3,
	size: int,
	shell_offset: float = 0.0
) -> Dictionary:
	var half: float = float(size) * 0.5 * CELL_SIZE + shell_offset
	var t_min: float = -1e20
	var t_max: float = 1e20
	var hit_axis: int = -1
	var hit_sign: float = 1.0

	for axis in 3:
		var o: float = ray_origin[axis]
		var d: float = ray_dir[axis]
		if absf(d) < 1e-8:
			if o < -half or o > half:
				return {"hit": false}
			continue
		var inv_d: float = 1.0 / d
		var t1: float = (-half - o) * inv_d
		var t2: float = (half - o) * inv_d
		var s: float = -1.0
		if t1 > t2:
			var tmp: float = t1
			t1 = t2
			t2 = tmp
			s = 1.0
		if t1 > t_min:
			t_min = t1
			hit_axis = axis
			hit_sign = s
		if t2 < t_max:
			t_max = t2
		if t_min > t_max:
			return {"hit": false}

	if t_min < 0.0 or hit_axis < 0:
		return {"hit": false}

	var hit_pt: Vector3 = ray_origin + ray_dir * t_min
	var face: int = _axis_sign_to_face(hit_axis, hit_sign)
	if face < 0:
		return {"hit": false}

	var grid_half: float = float(size) * 0.5 * CELL_SIZE
	var u: float = hit_pt.dot(FACE_COL_DIRS[face]) + grid_half
	var v: float = hit_pt.dot(FACE_ROW_DIRS[face]) + grid_half
	var col: int = int(floor(u / CELL_SIZE))
	var row: int = int(floor(v / CELL_SIZE))
	if col < 0 or col >= size or row < 0 or row >= size:
		return {"hit": false}

	return {
		"hit": true,
		"face": face,
		"row": row,
		"col": col,
		"distance": t_min,
		"point": hit_pt,
	}


static func _axis_sign_to_face(axis: int, s: float) -> int:
	if axis == 1:
		return CubeTopology.FACE_U if s > 0.0 else CubeTopology.FACE_D
	if axis == 2:
		return CubeTopology.FACE_F if s > 0.0 else CubeTopology.FACE_B
	if axis == 0:
		return CubeTopology.FACE_R if s > 0.0 else CubeTopology.FACE_L
	return -1
