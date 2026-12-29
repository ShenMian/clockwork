class_name CubeTopology
extends RefCounted
## Pure mathematical topology of a 6-face N×N cube net (Standard Cross Net).
##
## Net layout:
##          [U]
##   [L]    [F]    [R]    [B]
##          [D]
##
## Per face, row in [0..size-1] goes downward, col in [0..size-1] goes rightward.

const FACE_U: int = 0
const FACE_F: int = 1
const FACE_R: int = 2
const FACE_L: int = 3
const FACE_B: int = 4
const FACE_D: int = 5
const FACE_COUNT: int = 6

const DIR_U: int = 0
const DIR_R: int = 1
const DIR_D: int = 2
const DIR_L: int = 3

const FACE_NAMES: Array[String] = ["U", "F", "R", "L", "B", "D"]
const DIR_NAMES: Array[String] = ["u", "r", "d", "l"]

const DIR_DR: Array[int] = [-1, 0, 1, 0]
const DIR_DC: Array[int] = [0, 1, 0, -1]

static var _native_bridge: AlgorithmBridge = null


static func _get_native_bridge() -> AlgorithmBridge:
	if _native_bridge == null:
		_native_bridge = AlgorithmBridge.new()
	return _native_bridge


static func face_from_name(name: String) -> int:
	match name.strip_edges().to_upper():
		"U": return FACE_U
		"F": return FACE_F
		"R": return FACE_R
		"L": return FACE_L
		"B": return FACE_B
		"D": return FACE_D
	return -1


static func face_to_name(face: int) -> String:
	if face >= 0 and face < FACE_COUNT:
		return FACE_NAMES[face]
	return ""


static func rot_dir(dir: int, delta_cw: int) -> int:
	return posmod(dir + delta_cw, 4)


static func opp_dir(dir: int) -> int:
	return (dir + 2) & 3


static func cell_index(face: int, row: int, col: int, size: int) -> int:
	return (face * size + row) * size + col


static func index_to_coord(idx: int, size: int) -> Vector3i:
	var area: int = size * size
	var face: int = idx / area
	var rem: int = idx % area
	var row: int = rem / size
	var col: int = rem % size
	return Vector3i(face, row, col)


## Advances one cell from (face, row, col) in local direction `dir`.
## Returns Vector4i(next_face, next_row, next_col, next_dir).
## The clockwise local-frame rotation applied during the transition is
## `posmod(next_dir - dir, 4)`.
static func step(face: int, row: int, col: int, dir: int, size: int) -> Vector4i:
	var bridge: AlgorithmBridge = _get_native_bridge()
	if bridge.available:
		return bridge.step_topology(face, row, col, dir, size)
	var nr: int = row + DIR_DR[dir]
	var nc: int = col + DIR_DC[dir]
	if nr >= 0 and nr < size and nc >= 0 and nc < size:
		return Vector4i(face, nr, nc, dir)

	var last: int = size - 1
	var inv_r: int = last - row
	var inv_c: int = last - col

	match face:
		FACE_U:
			match dir:
				DIR_U: return Vector4i(FACE_B, 0, inv_c, DIR_D)     # 180°
				DIR_D: return Vector4i(FACE_F, 0, col, DIR_D)       # 0°
				DIR_R: return Vector4i(FACE_R, 0, inv_r, DIR_D)     # +90° CW
				DIR_L: return Vector4i(FACE_L, 0, row, DIR_D)       # -90° CCW
		FACE_F:
			match dir:
				DIR_U: return Vector4i(FACE_U, last, col, DIR_U)    # 0°
				DIR_D: return Vector4i(FACE_D, 0, col, DIR_D)       # 0°
				DIR_R: return Vector4i(FACE_R, row, 0, DIR_R)       # 0°
				DIR_L: return Vector4i(FACE_L, row, last, DIR_L)    # 0°
		FACE_R:
			match dir:
				DIR_U: return Vector4i(FACE_U, inv_c, last, DIR_L)  # -90° CCW
				DIR_D: return Vector4i(FACE_D, col, last, DIR_L)    # +90° CW
				DIR_R: return Vector4i(FACE_B, row, 0, DIR_R)       # 0°
				DIR_L: return Vector4i(FACE_F, row, last, DIR_L)    # 0°
		FACE_L:
			match dir:
				DIR_U: return Vector4i(FACE_U, col, 0, DIR_R)       # +90° CW
				DIR_D: return Vector4i(FACE_D, inv_c, 0, DIR_R)     # -90° CCW
				DIR_R: return Vector4i(FACE_F, row, 0, DIR_R)       # 0°
				DIR_L: return Vector4i(FACE_B, row, last, DIR_L)    # 0°
		FACE_B:
			match dir:
				DIR_U: return Vector4i(FACE_U, 0, inv_c, DIR_D)     # 180°
				DIR_D: return Vector4i(FACE_D, last, inv_c, DIR_U)  # 180°
				DIR_R: return Vector4i(FACE_L, row, 0, DIR_R)       # 0°
				DIR_L: return Vector4i(FACE_R, row, last, DIR_L)    # 0°
		FACE_D:
			match dir:
				DIR_U: return Vector4i(FACE_F, last, col, DIR_U)    # 0°
				DIR_D: return Vector4i(FACE_B, last, inv_c, DIR_U)  # 180°
				DIR_R: return Vector4i(FACE_R, last, row, DIR_U)    # -90° CCW
				DIR_L: return Vector4i(FACE_L, last, inv_r, DIR_U)  # +90° CW

	return Vector4i(-1, -1, -1, dir)


## Returns the clockwise rotation delta (0, 1, 2, or 3) between two directions.
static func transition_delta_cw(from_dir: int, to_dir: int) -> int:
	var bridge: AlgorithmBridge = _get_native_bridge()
	if bridge.available:
		return bridge.transition_delta_cw(from_dir, to_dir)
	return posmod(to_dir - from_dir, 4)


## Encodes a 0-indexed (face, row, col) coordinate into CWL algebraic notation.
## Example: size=4 -> "R43", size=10 -> "R10,4".
static func format_move(face: int, row: int, col: int, size: int) -> String:
	var bridge: AlgorithmBridge = _get_native_bridge()
	if bridge.available:
		return bridge.format_move(face, row, col, size)
	var fn: String = face_to_name(face)
	if fn.is_empty():
		return ""
	if size <= 9:
		return "%s%d%d" % [fn, row + 1, col + 1]
	return "%s%d,%d" % [fn, row + 1, col + 1]


## Parses CWL algebraic notation ("R43" or "R10,4") into 0-indexed Vector3i(face, row, col).
## Returns Vector3i(-1, -1, -1) on invalid input.
static func parse_move(token: String, size: int) -> Vector3i:
	var bridge: AlgorithmBridge = _get_native_bridge()
	if bridge.available:
		return bridge.parse_move(token, size)
	var s: String = token.strip_edges()
	if s.length() < 3:
		return Vector3i(-1, -1, -1)
	var face: int = face_from_name(s.substr(0, 1))
	if face < 0:
		return Vector3i(-1, -1, -1)
	var rest: String = s.substr(1)
	var row1: int = -1
	var col1: int = -1
	if "," in rest:
		var parts: PackedStringArray = rest.split(",", false)
		if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
			return Vector3i(-1, -1, -1)
		row1 = parts[0].to_int()
		col1 = parts[1].to_int()
	elif rest.length() == 2 and rest.is_valid_int():
		row1 = rest.substr(0, 1).to_int()
		col1 = rest.substr(1, 1).to_int()
	else:
		return Vector3i(-1, -1, -1)

	if row1 < 1 or row1 > size or col1 < 1 or col1 > size:
		return Vector3i(-1, -1, -1)
	return Vector3i(face, row1 - 1, col1 - 1)


## Parses a sequence of space-separated algebraic moves.
static func parse_moves(moves_str: String, size: int) -> Array[Vector3i]:
	var bridge: AlgorithmBridge = _get_native_bridge()
	if bridge.available:
		return bridge.parse_moves(moves_str, size)
	var result: Array[Vector3i] = []
	for tok in moves_str.split(" ", false):
		var t: String = tok.strip_edges()
		if t.is_empty():
			continue
		var mv: Vector3i = parse_move(t, size)
		if mv.x >= 0:
			result.append(mv)
	return result


## Serializes a list of 0-indexed moves into space-separated algebraic notation.
static func format_moves(moves: Array[Vector3i], size: int) -> String:
	var bridge: AlgorithmBridge = _get_native_bridge()
	if bridge.available:
		return bridge.format_moves(moves, size)
	var parts: PackedStringArray = PackedStringArray()
	parts.resize(moves.size())
	for i in moves.size():
		var m: Vector3i = moves[i]
		parts[i] = format_move(m.x, m.y, m.z, size)
	return " ".join(parts)
