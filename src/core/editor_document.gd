class_name EditorDocument
extends RefCounted
## Editable draft data model for the in-game level editor.
##
## Stores base entity cells (no pipe cells) plus target flags and derives
## pusher initial extensions as `extended` lengths keyed by pusher base cell.
## `to_level_dict()` produces a complete, valid level dictionary including
## derived pipe cells so it can be fed to BoardState, AlgorithmBridge and the
## Rust CWL writer without stray pipes.

const CELL_EMPTY: int = CwlLoader.CELL_EMPTY
const CELL_CRATE: int = CwlLoader.CELL_CRATE
const CELL_WALL: int = CwlLoader.CELL_WALL
const CELL_PUSHER_BASE: int = CwlLoader.CELL_PUSHER_BASE
const CELL_PIPE_BASE: int = CwlLoader.CELL_PIPE_BASE
const FACE_COUNT: int = CubeTopology.FACE_COUNT
const MAX_SIZE: int = 64
const EDITOR_SOFT_SIZE_LIMIT: int = 10

const LEVEL_ERROR: String = "error"
const LEVEL_STRICT: String = "strict"
const LEVEL_WARNING: String = "warning"
const LEVEL_INFO: String = "info"

var id: String = ""
var title: String = ""
var pack: String = ""
var difficulty: String = ""
var size: int = 4
var par: int = 0
var default_face: String = "wall"
var solution: String = ""
var unknown_fields: String = ""
var cells: PackedByteArray = PackedByteArray()
var dest: PackedByteArray = PackedByteArray()
var extended: Dictionary = {} # Vector3i base -> requested length
var revision: int = 0
var board_revision: int = 0
var _solver_cache_board_revision: int = -1
var _solver_warning_issues: Array[Dictionary] = []


func _touch() -> void:
	revision += 1


func _touch_board() -> void:
	revision += 1
	board_revision += 1


func _init() -> void:
	cells.resize(FACE_COUNT * size * size)
	dest.resize(FACE_COUNT * size * size)
	for i in cells.size():
		cells[i] = CELL_WALL if default_face == "wall" else CELL_EMPTY
	dest.fill(0)


static func create_empty(
	new_size: int = 4, face_mode: String = "wall", three_faces_only: bool = false, level_id: String = ""
) -> EditorDocument:
	var doc := EditorDocument.new()
	doc.size = clampi(new_size, 1, MAX_SIZE)
	doc.default_face = "empty" if face_mode == "empty" and not three_faces_only else "wall"
	doc.id = level_id if not level_id.is_empty() else generate_id()
	doc.title = ""
	doc.reset_buffers_to_default(three_faces_only)
	return doc


static func generate_id() -> String:
	var dt: Dictionary = Time.get_datetime_dict_from_system()
	var rnd: int = randi() % 1000
	return "custom-%04d%02d%02d-%03d" % [int(dt.year), int(dt.month), int(dt.day), rnd]


static func from_level_dict(level: Dictionary) -> EditorDocument:
	var doc := EditorDocument.new()
	doc.id = str(level.get("id", ""))
	doc.title = str(level.get("title", ""))
	doc.pack = str(level.get("pack", ""))
	doc.difficulty = str(level.get("difficulty", ""))
	doc.size = clampi(int(level.get("size", 4)), 1, MAX_SIZE)
	doc.par = maxi(0, int(level.get("par", 0)))
	doc.default_face = "empty" if str(level.get("default_face", "wall")).to_lower() == "empty" else "wall"
	doc.solution = str(level.get("solution", ""))
	doc.unknown_fields = str(level.get("unknown_fields", ""))

	var total: int = FACE_COUNT * doc.size * doc.size
	var src_cells: PackedByteArray = level.get("cells", PackedByteArray())
	var src_dest: PackedByteArray = level.get("dest", PackedByteArray())
	doc.cells.resize(total)
	doc.dest.resize(total)
	for i in total:
		var v: int = int(src_cells[i]) if i < src_cells.size() else 0
		var d: int = int(src_dest[i]) if i < src_dest.size() else 0
		if v >= CELL_PIPE_BASE and v <= CELL_PIPE_BASE + 3:
			v = CELL_EMPTY
		doc.cells[i] = v
		doc.dest[i] = 1 if d != 0 else 0

	# Derive initial extensions from pipe cells along each pusher's path.
	for i in total:
		if not EditorDocument.is_pusher_value(doc.cells[i]):
			continue
		var coord: Vector3i = CubeTopology.index_to_coord(i, doc.size)
		var dir: int = doc.cells[i] - CELL_PUSHER_BASE
		var cf: int = coord.x
		var cr: int = coord.y
		var cc: int = coord.z
		var cd: int = dir
		var count: int = 0
		for _step_i in doc.size * 4 - 1:
			var nxt: Vector4i = CubeTopology.step(cf, cr, cc, cd, doc.size)
			if nxt.x == coord.x and nxt.y == coord.y and nxt.z == coord.z:
				break
			var pidx: int = CubeTopology.cell_index(nxt.x, nxt.y, nxt.z, doc.size)
			if int(src_cells[pidx]) != CELL_PIPE_BASE + nxt.w:
				break
			count += 1
			cf = nxt.x
			cr = nxt.y
			cc = nxt.z
			cd = nxt.w
		if count > 0:
			doc.extended[coord] = count
	return doc


static func is_pusher_value(v: int) -> bool:
	return v >= CELL_PUSHER_BASE and v <= CELL_PUSHER_BASE + 3


static func is_pipe_value(v: int) -> bool:
	return v >= CELL_PIPE_BASE and v <= CELL_PIPE_BASE + 3


func cell_count() -> int:
	return FACE_COUNT * size * size


func in_bounds(face: int, row: int, col: int) -> bool:
	return face >= 0 and face < FACE_COUNT and row >= 0 and row < size and col >= 0 and col < size


func idx(face: int, row: int, col: int) -> int:
	return CubeTopology.cell_index(face, row, col, size)


func coord_of(index: int) -> Vector3i:
	return CubeTopology.index_to_coord(index, size)


func get_cell(face: int, row: int, col: int) -> int:
	if not in_bounds(face, row, col):
		return CELL_EMPTY
	var i: int = idx(face, row, col)
	if i < 0 or i >= cells.size():
		return CELL_EMPTY
	return int(cells[i])


func get_dest(face: int, row: int, col: int) -> bool:
	if not in_bounds(face, row, col):
		return false
	var i: int = idx(face, row, col)
	if i < 0 or i >= dest.size():
		return false
	return int(dest[i]) != 0


func reset_buffers_to_default(three_faces_only: bool = false) -> void:
	var total: int = FACE_COUNT * size * size
	cells.resize(total)
	dest.resize(total)
	var default_cell: int = CELL_WALL if default_face == "wall" else CELL_EMPTY
	if three_faces_only:
		default_face = "wall"
	for f in FACE_COUNT:
		var is_front_face: bool = (
			f == CubeTopology.FACE_U or f == CubeTopology.FACE_F or f == CubeTopology.FACE_R
		)
		var fill_wall: bool = (default_cell == CELL_WALL)
		if three_faces_only:
			fill_wall = not is_front_face
		for r in size:
			for c in size:
				var i: int = idx(f, r, c)
				cells[i] = CELL_WALL if fill_wall else CELL_EMPTY
				dest[i] = 0
	extended.clear()
	_touch_board()


func capture_state() -> Dictionary:
	return {
		"id": id,
		"title": title,
		"pack": pack,
		"difficulty": difficulty,
		"size": size,
		"par": par,
		"default_face": default_face,
		"solution": solution,
		"unknown_fields": unknown_fields,
		"cells": cells.duplicate(),
		"dest": dest.duplicate(),
		"extended": extended.duplicate(),
	}


func restore_state(state: Dictionary) -> void:
	id = str(state.get("id", ""))
	title = str(state.get("title", ""))
	pack = str(state.get("pack", ""))
	difficulty = str(state.get("difficulty", ""))
	size = int(state.get("size", 4))
	par = int(state.get("par", 0))
	default_face = str(state.get("default_face", "wall"))
	solution = str(state.get("solution", ""))
	unknown_fields = str(state.get("unknown_fields", ""))
	cells = (state["cells"] as PackedByteArray).duplicate()
	dest = (state["dest"] as PackedByteArray).duplicate()
	extended = (state["extended"] as Dictionary).duplicate()
	_touch_board()


func copy() -> EditorDocument:
	var doc := EditorDocument.new()
	doc.restore_state(capture_state())
	return doc


# --- Extension derivation ---

func _pusher_direction(base: Vector3i) -> int:
	if not in_bounds(base.x, base.y, base.z):
		return -1
	var v: int = get_cell(base.x, base.y, base.z)
	if not is_pusher_value(v):
		return -1
	return v - CELL_PUSHER_BASE


func _trace_path(base: Vector3i, max_len: int, blocked: Dictionary) -> Array[Vector4i]:
	var out: Array[Vector4i] = []
	var dir: int = _pusher_direction(base)
	if dir < 0 or max_len <= 0:
		return out
	var cf: int = base.x
	var cr: int = base.y
	var cc: int = base.z
	var cd: int = dir
	var limit: int = mini(max_len, size * 4 - 1)
	for _i in limit:
		var nxt: Vector4i = CubeTopology.step(cf, cr, cc, cd, size)
		if nxt.x == base.x and nxt.y == base.y and nxt.z == base.z:
			break
		var pidx: int = CubeTopology.cell_index(nxt.x, nxt.y, nxt.z, size)
		if int(cells[pidx]) != CELL_EMPTY:
			break
		if blocked.has(pidx):
			break
		out.append(nxt)
		cf = nxt.x
		cr = nxt.y
		cc = nxt.z
		cd = nxt.w
	return out


func _sorted_extension_bases() -> Array[Vector3i]:
	var keys: Array = extended.keys()
	keys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return CubeTopology.cell_index(a.x, a.y, a.z, size) < CubeTopology.cell_index(b.x, b.y, b.z, size)
	)
	var out: Array[Vector3i] = []
	for k in keys:
		if k is Vector3i:
			out.append(k as Vector3i)
	return out


## Computes `{effective: Dictionary, paths: Dictionary}`. Effective lengths are
## clamped so that no two extensions overlap or run into occupied cells.
func _compute_layout() -> Dictionary:
	var effective: Dictionary = {}
	var paths: Dictionary = {}
	var occupied: Dictionary = {}
	for base in _sorted_extension_bases():
		var requested: int = int(extended.get(base, 0))
		if requested <= 0:
			continue
		var path: Array[Vector4i] = _trace_path(base, requested, occupied)
		if path.is_empty():
			continue
		var eff: int = mini(requested, path.size())
		effective[base] = eff
		var kept: Array[Vector4i] = []
		for i in eff:
			var p: Vector4i = path[i]
			kept.append(p)
			occupied[CubeTopology.cell_index(p.x, p.y, p.z, size)] = true
		paths[base] = kept
	return {"effective": effective, "paths": paths}


func effective_extensions() -> Dictionary:
	return _compute_layout()["effective"]


func max_extension_len(base: Vector3i) -> int:
	if _pusher_direction(base) < 0:
		return 0
	var layout: Dictionary = _compute_layout()
	var paths: Dictionary = layout["paths"]
	var occupied: Dictionary = {}
	for other in paths.keys():
		if other == base:
			continue
		for p in paths[other]:
			var seg: Vector4i = p
			occupied[CubeTopology.cell_index(seg.x, seg.y, seg.z, size)] = true
	var free_path: Array[Vector4i] = _trace_path(base, size * 4 - 1, occupied)
	return free_path.size()


func set_extension(base: Vector3i, length: int) -> int:
	var before: int = get_extension(base)
	if _pusher_direction(base) < 0:
		extended.erase(base)
		if before != 0:
			_touch_board()
		return 0
	if length <= 0:
		extended.erase(base)
		if before != 0:
			_touch_board()
		return 0
	var max_len: int = max_extension_len(base)
	var eff: int = mini(length, max_len)
	if eff > 0:
		extended[base] = eff
	else:
		extended.erase(base)
	if eff != before:
		_touch_board()
	return eff


func get_extension(base: Vector3i) -> int:
	return int(extended.get(base, 0))


func extension_path(base: Vector3i) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var layout: Dictionary = _compute_layout()
	var paths: Dictionary = layout["paths"]
	if not paths.has(base):
		return out
	for seg in paths[base]:
		var p: Vector4i = seg
		out.append(Vector3i(p.x, p.y, p.z))
	return out


func _clamp_extensions() -> void:
	var eff: Dictionary = effective_extensions()
	var next: Dictionary = {}
	for base in eff.keys():
		if _pusher_direction(base as Vector3i) >= 0:
			next[base] = int(eff[base])
	extended = next


func build_cells_with_pipes() -> PackedByteArray:
	var out: PackedByteArray = cells.duplicate()
	var layout: Dictionary = _compute_layout()
	var paths: Dictionary = layout["paths"]
	for base in paths.keys():
		for seg in paths[base]:
			var p: Vector4i = seg
			out[CubeTopology.cell_index(p.x, p.y, p.z, size)] = CELL_PIPE_BASE + p.w
	return out


func to_level_dict() -> Dictionary:
	var layout: Dictionary = _compute_layout()
	var effective: Dictionary = layout["effective"]
	var ext_list: Array[String] = []
	for base in _sorted_extension_bases():
		var eff: int = int(effective.get(base, 0))
		if eff <= 0:
			continue
		var coord: String = CubeTopology.format_move(base.x, base.y, base.z, size)
		ext_list.append("%s:%d" % [coord, eff])
	var out_cells: PackedByteArray = cells.duplicate()
	var paths: Dictionary = layout["paths"]
	for base in paths.keys():
		for seg in paths[base]:
			var p: Vector4i = seg
			out_cells[CubeTopology.cell_index(p.x, p.y, p.z, size)] = CELL_PIPE_BASE + p.w
	return {
		"ok": true,
		"error": "",
		"format": "cwl/1",
		"id": id,
		"title": title,
		"pack": pack,
		"difficulty": difficulty,
		"size": size,
		"par": par,
		"default_face": default_face,
		"extended": ext_list,
		"solution": solution,
		"cells": out_cells,
		"dest": dest.duplicate(),
	}


# --- Simple editing mutations (callers wrap in EditorHistory) ---

func set_entity(face: int, row: int, col: int, value: int) -> bool:
	if not in_bounds(face, row, col):
		return false
	var i: int = idx(face, row, col)
	if int(cells[i]) == value:
		return false
	cells[i] = value
	if value == CELL_WALL:
		dest[i] = 0
	if not is_pusher_value(value):
		extended.erase(Vector3i(face, row, col))
	_clamp_extensions()
	_touch_board()
	return true


func set_cell_full(face: int, row: int, col: int, value: int, dest_flag: bool) -> bool:
	if not in_bounds(face, row, col):
		return false
	var i: int = idx(face, row, col)
	var new_dest: int = 1 if (dest_flag and value != CELL_WALL) else 0
	if int(cells[i]) == value and int(dest[i]) == new_dest:
		return false
	cells[i] = value
	dest[i] = new_dest
	extended.erase(Vector3i(face, row, col))
	_clamp_extensions()
	_touch_board()
	return true


func toggle_dest(face: int, row: int, col: int, force: int = -1) -> bool:
	if not in_bounds(face, row, col):
		return false
	var i: int = idx(face, row, col)
	var v: int = int(cells[i])
	if v == CELL_WALL:
		return false
	var target: int = force if force in [0, 1] else (0 if dest[i] == 1 else 1)
	if int(dest[i]) == target:
		return false
	dest[i] = target
	_touch_board()
	return true


func set_meta_value(key: String, value: Variant) -> bool:
	match key:
		"id":
			var v: String = str(value)
			if v == id: return false
			id = v
		"title":
			var v: String = str(value)
			if v == title: return false
			title = v
		"pack":
			var v: String = str(value)
			if v == pack: return false
			pack = v
		"difficulty":
			var v: String = str(value)
			if v == difficulty: return false
			difficulty = v
		"par":
			var v: int = maxi(0, int(value))
			if v == par: return false
			par = v
		"solution":
			var v: String = str(value).strip_edges()
			if v == solution: return false
			solution = v
		"default_face":
			var v: String = "empty" if str(value).to_lower() == "empty" else "wall"
			if v == default_face: return false
			default_face = v
		_:
			return false
	_touch()
	return true


## Manual resizing is only allowed while every face is uniformly empty or wall.
func can_resize() -> bool:
	var total: int = cell_count()
	if cells.size() != total or dest.size() != total:
		return false
	for f in FACE_COUNT:
		var first: int = CubeTopology.cell_index(f, 0, 0, size)
		var fill_v: int = int(cells[first])
		if fill_v != CELL_EMPTY and fill_v != CELL_WALL:
			return false
		for r in size:
			for c in size:
				var cell_i: int = CubeTopology.cell_index(f, r, c, size)
				if int(dest[cell_i]) != 0 or int(cells[cell_i]) != fill_v:
					return false
	return true


func _uniform_face_fills(old_size: int, old_cells: PackedByteArray, old_dest: PackedByteArray) -> Array[Vector2i]:
	var fills: Array[Vector2i] = []
	for f in FACE_COUNT:
		var first: int = CubeTopology.cell_index(f, 0, 0, old_size)
		var fill_v: int = int(old_cells[first])
		var fill_d: int = 1 if int(old_dest[first]) != 0 else 0
		var uniform: bool = true
		for r in old_size:
			for c in old_size:
				var cell_i: int = CubeTopology.cell_index(f, r, c, old_size)
				var d: int = 1 if int(old_dest[cell_i]) != 0 else 0
				if int(old_cells[cell_i]) != fill_v or d != fill_d:
					uniform = false
					break
			if not uniform:
				break
		if uniform and fill_v == CELL_WALL:
			fills.append(Vector2i(CELL_WALL, 0))
		else:
			fills.append(Vector2i(CELL_EMPTY, 0))
	return fills


func resize_with_mode(new_size: int, mode: String = "center") -> bool:
	new_size = clampi(new_size, 1, MAX_SIZE)
	if new_size == size:
		return false
	var diff: int = new_size - size
	var row_offset: int = 0
	var col_offset: int = 0
	match mode:
		"center":
			row_offset = int(diff / 2.0)
			col_offset = row_offset
		"top_left":
			row_offset = diff
			col_offset = diff
		"top_right":
			row_offset = diff
		"bottom_left":
			col_offset = diff
	var row_offsets: Array[int] = []
	var col_offsets: Array[int] = []
	for f in FACE_COUNT:
		row_offsets.append(row_offset)
		col_offsets.append(col_offset)
	return _resize_with_offsets(new_size, row_offsets, col_offsets, mode == "clear")


## Expands or shrinks toward the chosen 3D corner of `face`, keeping every face
## aligned to the same world-space anchor corner.
func resize_toward_corner(new_size: int, face: int, corner: String) -> bool:
	if face < 0 or face >= FACE_COUNT:
		return false
	if not (corner in ["top_left", "top_right", "bottom_left", "bottom_right"]):
		return false
	new_size = clampi(new_size, 1, MAX_SIZE)
	if new_size == size:
		return false
	var sx: float = -1.0 if corner.ends_with("left") else 1.0
	var sy: float = -1.0 if corner.begins_with("top") else 1.0
	var dir_vec: Vector3 = (
		CubeTransform.FACE_NORMALS[face]
		+ CubeTransform.FACE_COL_DIRS[face] * sx
		+ CubeTransform.FACE_ROW_DIRS[face] * sy
	)
	var diff: int = new_size - size
	var row_offsets: Array[int] = []
	var col_offsets: Array[int] = []
	for f in FACE_COUNT:
		row_offsets.append(diff if CubeTransform.FACE_ROW_DIRS[f].dot(dir_vec) < -0.5 else 0)
		col_offsets.append(diff if CubeTransform.FACE_COL_DIRS[f].dot(dir_vec) < -0.5 else 0)
	return _resize_with_offsets(new_size, row_offsets, col_offsets, false)


func _resize_with_offsets(
	new_size: int, row_offsets: Array[int], col_offsets: Array[int], clear_all: bool
) -> bool:
	new_size = clampi(new_size, 1, MAX_SIZE)
	if new_size == size:
		return false
	var old_size: int = size
	var old_cells: PackedByteArray = cells
	var old_dest: PackedByteArray = dest
	var default_cell: int = CELL_WALL if default_face == "wall" else CELL_EMPTY
	var total: int = FACE_COUNT * new_size * new_size
	var new_cells: PackedByteArray = PackedByteArray()
	var new_dest: PackedByteArray = PackedByteArray()
	new_cells.resize(total)
	new_dest.resize(total)
	new_cells.fill(default_cell)
	new_dest.fill(0)
	if not clear_all:
		var face_fills: Array[Vector2i] = _uniform_face_fills(old_size, old_cells, old_dest)
		for f in FACE_COUNT:
			var fill: Vector2i = face_fills[f]
			var row_offset: int = row_offsets[f] if f < row_offsets.size() else 0
			var col_offset: int = col_offsets[f] if f < col_offsets.size() else 0
			for r in new_size:
				for c in new_size:
					var sr: int = r - row_offset
					var sc: int = c - col_offset
					var dst_i: int = CubeTopology.cell_index(f, r, c, new_size)
					if sr < 0 or sc < 0 or sr >= old_size or sc >= old_size:
						new_cells[dst_i] = fill.x
						new_dest[dst_i] = fill.y
						continue
					var src_i: int = CubeTopology.cell_index(f, sr, sc, old_size)
					new_cells[dst_i] = old_cells[src_i]
					new_dest[dst_i] = old_dest[src_i]
	var new_extended: Dictionary = {}
	if not clear_all:
		for base in extended.keys():
			var b: Vector3i = base
			var row_offset: int = row_offsets[b.x] if b.x < row_offsets.size() else 0
			var col_offset: int = col_offsets[b.x] if b.x < col_offsets.size() else 0
			var mapped: Vector3i = Vector3i(b.x, b.y + row_offset, b.z + col_offset)
			if mapped.y >= 0 and mapped.z >= 0 and mapped.y < new_size and mapped.z < new_size:
				new_extended[mapped] = int(extended[base])
	size = new_size
	cells = new_cells
	dest = new_dest
	extended = new_extended
	_clamp_extensions()
	_touch_board()
	return true


func _fill_face(face: int, target_cell: int) -> bool:
	if face < 0 or face >= FACE_COUNT:
		return false
	if not _face_needs_fill(face, target_cell) and not _has_extensions_on_face(face):
		return false
	extended = _erase_extensions_on_face(extended, face)
	for r in size:
		for c in size:
			var i: int = idx(face, r, c)
			cells[i] = target_cell
			dest[i] = 0
	_clamp_extensions()
	_touch_board()
	return true


func fill_face_with_default(face: int) -> bool:
	return _fill_face(face, CELL_WALL if default_face == "wall" else CELL_EMPTY)


func _face_needs_fill(face: int, target_cell: int) -> bool:
	for r in size:
		for c in size:
			var i: int = idx(face, r, c)
			if int(cells[i]) != target_cell or int(dest[i]) != 0:
				return true
	return false


func _has_extensions_on_face(face: int) -> bool:
	for base in extended.keys():
		if (base as Vector3i).x == face:
			return true
	return false


func _erase_extensions_on_face(ext: Dictionary, face: int) -> Dictionary:
	var out: Dictionary = {}
	for base in ext.keys():
		if (base as Vector3i).x != face:
			out[base] = ext[base]
	return out


func clear_face(face: int) -> bool:
	return _fill_face(face, CELL_EMPTY)


func restrict_to_front_faces() -> bool:
	var changed: bool = false
	for f in [CubeTopology.FACE_L, CubeTopology.FACE_B, CubeTopology.FACE_D]:
		if _fill_face(f, CELL_WALL):
			changed = true
	return changed


func fill_face_wall(face: int) -> bool:
	return _fill_face(face, CELL_WALL)


func _transform_face(face: int, map_cell: Callable, map_dir: Callable) -> bool:
	if face < 0 or face >= FACE_COUNT:
		return false
	var n: int = size
	var new_cells: PackedByteArray = cells.duplicate()
	var new_dest: PackedByteArray = dest.duplicate()
	var base_map: Dictionary = {}
	for r in n:
		for c in n:
			var dst: Vector2i = map_cell.call(r, c, n)
			var si: int = idx(face, r, c)
			var di: int = idx(face, dst.x, dst.y)
			var v: int = int(cells[si])
			if is_pusher_value(v):
				v = CELL_PUSHER_BASE + int(map_dir.call(v - CELL_PUSHER_BASE))
				base_map[Vector3i(face, r, c)] = Vector3i(face, dst.x, dst.y)
			new_cells[di] = v
			new_dest[di] = dest[si]
	var new_ext: Dictionary = {}
	for base in extended.keys():
		var b: Vector3i = base
		if base_map.has(b):
			new_ext[base_map[b]] = int(extended[base])
		elif b.x != face:
			new_ext[b] = int(extended[base])
	cells = new_cells
	dest = new_dest
	extended = new_ext
	_clamp_extensions()
	_touch_board()
	return true


func rotate_face(face: int, clockwise: bool = true) -> bool:
	return _transform_face(
		face,
		func(r: int, c: int, n: int) -> Vector2i:
			return Vector2i(c, n - 1 - r) if clockwise else Vector2i(n - 1 - c, r),
		func(dir: int) -> int:
			return posmod(dir + (1 if clockwise else 3), 4)
	)


func mirror_face(face: int, horizontal: bool = true) -> bool:
	return _transform_face(
		face,
		func(r: int, c: int, n: int) -> Vector2i:
			return Vector2i(r, n - 1 - c) if horizontal else Vector2i(n - 1 - r, c),
		func(dir: int) -> int:
			return [0, 3, 2, 1][dir] if horizontal else [2, 1, 0, 3][dir]
	)


func get_stats() -> Dictionary:
	var crate_count: int = 0
	var dest_count: int = 0
	var pusher_count: int = 0
	var active_faces: int = 0
	var active_mask: int = 0
	var total: int = FACE_COUNT * size * size
	var cell_limit: int = mini(total, cells.size())
	var dest_limit: int = mini(total, dest.size())
	var area: int = maxi(1, size * size)
	for i in maxi(cell_limit, dest_limit):
		var cell_v: int = int(cells[i]) if i < cell_limit else CELL_WALL
		var has_dest: bool = i < dest_limit and int(dest[i]) != 0
		if i < cell_limit:
			if cell_v == CELL_CRATE:
				crate_count += 1
			elif is_pusher_value(cell_v):
				pusher_count += 1
		if has_dest:
			dest_count += 1
		if has_dest or cell_v != CELL_WALL:
			active_mask |= 1 << (i / area)
	for f in FACE_COUNT:
		if active_mask & (1 << f):
			active_faces += 1
	return {
		"crates": crate_count,
		"targets": dest_count,
		"pushers": pusher_count,
		"active_faces": active_faces,
		"size": size,
	}


func validate(bridge: AlgorithmBridge = null, check_solver_warnings: bool = true) -> Array[Dictionary]:
	var issues: Array[Dictionary] = []
	var expected_len: int = FACE_COUNT * size * size
	if size <= 0 or size > MAX_SIZE or cells.size() != expected_len or dest.size() != expected_len:
		issues.append(_issue(LEVEL_ERROR, "invalid_buffers",
			"Board buffers do not match size %d" % size, Vector3i(-1, -1, -1)))
		return issues

	# ERROR: extension validity (raw requested vs actually available path)
	var layout: Dictionary = _compute_layout()
	var effective: Dictionary = layout["effective"]
	for base in _sorted_extension_bases():
		var requested: int = int(extended.get(base, 0))
		if requested <= 0:
			continue
		if not in_bounds(base.x, base.y, base.z) or _pusher_direction(base) < 0:
			issues.append(_issue(LEVEL_ERROR, "extended_invalid",
				"Extension target is not a pusher", base))
			continue
		var eff: int = int(effective.get(base, 0))
		if requested > eff:
			var bad_cell: Vector3i = base
			var free_path: Array[Vector4i] = _trace_path(base, 1, {})
			if not free_path.is_empty():
				bad_cell = Vector3i(free_path[0].x, free_path[0].y, free_path[0].z)
			issues.append(_issue(LEVEL_ERROR, "extended_invalid",
				"Extension length %d exceeds available path %d" % [requested, eff], bad_cell))

	# STRICT: CWL strict loader constraints
	var stats: Dictionary = get_stats()
	var crate_count: int = int(stats["crates"])
	var dest_count: int = int(stats["targets"])
	var pusher_count: int = int(stats["pushers"])
	if dest_count != crate_count:
		issues.append(_issue(LEVEL_STRICT, "dest_crate_mismatch",
			"Target count (%d) != crate count (%d)" % [dest_count, crate_count],
			Vector3i(-1, -1, -1)))
	if dest_count == 0:
		issues.append(_issue(LEVEL_STRICT, "no_targets", "Level has no target cells",
			Vector3i(-1, -1, -1)))

	# WARNING
	if pusher_count == 0:
		issues.append(_issue(LEVEL_WARNING, "no_pushers", "Level has no pushers",
			Vector3i(-1, -1, -1)))
	if dest_count > 0:
		var solved: bool = true
		for i in expected_len:
			if int(dest[i]) != 0 and int(cells[i]) != CELL_CRATE:
				solved = false
				break
		if solved:
			issues.append(_issue(LEVEL_WARNING, "initial_solved",
				"Level is already solved at start", Vector3i(-1, -1, -1)))
	if par == 0:
		issues.append(_issue(LEVEL_WARNING, "par_zero", "Par is not set (0)", Vector3i(-1, -1, -1)))
	if not solution.is_empty():
		var board := BoardState.new()
		var lv: Dictionary = to_level_dict()
		if board.load_level(lv) and not board.replay_moves(solution):
			issues.append(_issue(LEVEL_WARNING, "solution_invalid",
				"Stored solution does not replay to solved state", Vector3i(-1, -1, -1)))

	var eff_bridge: AlgorithmBridge = bridge
	if eff_bridge == null:
		eff_bridge = AlgorithmBridge.new()
	if check_solver_warnings and eff_bridge != null and eff_bridge.available:
		if _solver_cache_board_revision != board_revision:
			_compute_solver_warning_issues(eff_bridge)
			_solver_cache_board_revision = board_revision
		for issue in _solver_warning_issues:
			issues.append(issue.duplicate())

	# INFO
	issues.append(_issue(LEVEL_INFO, "summary",
		"Crates %d · Targets %d · Pushers %d · Active faces %d" % [
			crate_count, dest_count, pusher_count, int(stats["active_faces"])
		], Vector3i(-1, -1, -1)))
	return issues


func _compute_solver_warning_issues(bridge: AlgorithmBridge) -> void:
	_solver_warning_issues.clear()
	var lv: Dictionary = to_level_dict()
	var cells_with_pipes: PackedByteArray = lv["cells"]
	var dest_bytes: PackedByteArray = lv["dest"]
	var dead_res: Dictionary = bridge.dead_cells(size, cells_with_pipes, dest_bytes)
	if bool(dead_res.get("ok", false)):
		var dead_cells: PackedByteArray = dead_res.get("dead_cells", PackedByteArray())
		var dead_crates_res: Dictionary = bridge.dead_crates(
			size, cells_with_pipes, dest_bytes, dead_cells
		)
		if bool(dead_crates_res.get("ok", false)):
			for cell in dead_crates_res.get("dead_crates", []):
				if cell is Vector3i:
					_solver_warning_issues.append(_issue(LEVEL_WARNING, "crate_on_dead_cell",
						"Crate placed on a dead cell", cell))
	var report: Dictionary = bridge.deadlock_report(size, cells_with_pipes, dest_bytes)
	if bool(report.get("ok", false)) and bool(report.get("deadlocked", false)):
		for cell in report.get("frozen_crates", []):
			if cell is Vector3i:
				_solver_warning_issues.append(_issue(LEVEL_WARNING, "frozen_crate",
					"Crate is frozen", cell))
		for cell in report.get("stranded_crates", []):
			if cell is Vector3i:
				_solver_warning_issues.append(_issue(LEVEL_WARNING, "stranded_crate",
					"Crate is stranded", cell))


func _issue(level: String, code: String, message: String, cell: Vector3i) -> Dictionary:
	return {"level": level, "code": code, "message": message, "cell": cell}


static func count_issues(issues: Array[Dictionary], level: String) -> int:
	var n: int = 0
	for issue in issues:
		if str(issue.get("level", "")) == level:
			n += 1
	return n


static func severity(issues: Array[Dictionary]) -> String:
	if count_issues(issues, LEVEL_ERROR) > 0:
		return LEVEL_ERROR
	if count_issues(issues, LEVEL_STRICT) > 0:
		return LEVEL_STRICT
	if count_issues(issues, LEVEL_WARNING) > 0:
		return LEVEL_WARNING
	return "ok"


static func can_export_strict(issues: Array[Dictionary]) -> bool:
	return count_issues(issues, LEVEL_ERROR) == 0 and count_issues(issues, LEVEL_STRICT) == 0
