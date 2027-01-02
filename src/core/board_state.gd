class_name BoardState
extends RefCounted
## Deterministic state machine for 6-face Clockwork cube puzzles.
##
## Rules aligned with classic 3D cube pusher mechanics (Pushing Machine 3D):
## - Single-object push limit: one extend pushes AT MOST 1 crate or 1 retracted pusher.
## - Self-blocking on 6-face closed loops: a pusher's own base is always immovable.
## - Strict same-direction pipe matching for `is_expanded` and `contract`.
## - Retract clears contiguous matching-direction pipes and does NOT pull objects back.
## - `L == 0` clicks are ignored (no move increment, no undo push).

const CELL_EMPTY: int = CwlLoader.CELL_EMPTY
const CELL_CRATE: int = CwlLoader.CELL_CRATE
const CELL_WALL: int = CwlLoader.CELL_WALL
const CELL_PUSHER_BASE: int = CwlLoader.CELL_PUSHER_BASE
const CELL_PIPE_BASE: int = CwlLoader.CELL_PIPE_BASE

static var _rules_bridge: AlgorithmBridge = null

var level_id: String = ""
var title: String = ""
var pack: String = ""
var difficulty: String = ""
var size: int = 4
var par: int = 0

var dest: PackedByteArray = PackedByteArray()
var cells: PackedByteArray = PackedByteArray()
var initial_cells: PackedByteArray = PackedByteArray()

var moves_count: int = 0
var _dead_cells: PackedByteArray = PackedByteArray()

# Algebraic history and snapshot stack (cursor == moves_count)
var _move_history: Array[Vector3i] = []
var _snapshots: Array[PackedByteArray] = []
var _cursor: int = 0
var _native: Variant = null
var _use_native: bool = false


func _init() -> void:
	if ClassDB.class_exists("ClockworkSession"):
		_native = ClassDB.instantiate("ClockworkSession")
		_use_native = _native != null


static func _get_rules_bridge() -> AlgorithmBridge:
	if _rules_bridge == null:
		_rules_bridge = AlgorithmBridge.new()
	return _rules_bridge


func _sync_native() -> void:
	cells = _native.cells()
	moves_count = int(_native.moves_count())


func load_level(level_data: Dictionary) -> bool:
	if not bool(level_data.get("ok", false)):
		return false
	level_id = str(level_data.get("id", ""))
	title = str(level_data.get("title", ""))
	pack = str(level_data.get("pack", ""))
	difficulty = str(level_data.get("difficulty", ""))
	size = int(level_data.get("size", 4))
	par = int(level_data.get("par", 0))
	dest = (level_data["dest"] as PackedByteArray).duplicate()
	initial_cells = (level_data["cells"] as PackedByteArray).duplicate()
	if _use_native:
		if not bool(_native.load_level(size, initial_cells, dest)):
			_dead_cells = PackedByteArray()
			return false
		_sync_native()
	else:
		reset()
	_refresh_dead_cells()
	return true


func _refresh_dead_cells() -> void:
	_dead_cells = PackedByteArray()
	if initial_cells.is_empty() or dest.is_empty():
		return
	var bridge: AlgorithmBridge = _get_rules_bridge()
	if not bridge.available:
		return
	var analysis: Dictionary = bridge.dead_cells(size, initial_cells, dest)
	if bool(analysis.get("ok", false)):
		_dead_cells = analysis.get("dead_cells", PackedByteArray())


func dead_crates() -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if _dead_cells.is_empty() or cells.size() != _dead_cells.size():
		return result
	var analysis: Dictionary = _get_rules_bridge().dead_crates(size, cells, dest, _dead_cells)
	if not bool(analysis.get("ok", false)):
		return result
	for cell in analysis.get("dead_crates", []):
		if cell is Vector3i:
			result.append(cell as Vector3i)
	return result


func frozen_crates() -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if cells.is_empty() or dest.is_empty():
		return result
	var bridge: AlgorithmBridge = _get_rules_bridge()
	if not bridge.available:
		return result
	var analysis: Dictionary = bridge.frozen_crates(size, cells, dest)
	if not bool(analysis.get("ok", false)):
		return result
	for cell in analysis.get("frozen_crates", []):
		if cell is Vector3i:
			result.append(cell as Vector3i)
	return result


func deadlock_report() -> Dictionary:
	var frozen: Array[Vector3i] = []
	var stranded: Array[Vector3i] = []
	if cells.is_empty() or dest.is_empty():
		return {
			"ok": false,
			"deadlocked": false,
			"frozen_crates": frozen,
			"stranded_crates": stranded,
		}
	var bridge: AlgorithmBridge = _get_rules_bridge()
	if not bridge.available:
		return {
			"ok": false,
			"deadlocked": false,
			"frozen_crates": frozen,
			"stranded_crates": stranded,
		}
	var analysis: Dictionary = bridge.deadlock_report(size, cells, dest)
	if not bool(analysis.get("ok", false)):
		return {
			"ok": false,
			"deadlocked": false,
			"frozen_crates": frozen,
			"stranded_crates": stranded,
		}
	for cell in analysis.get("frozen_crates", []):
		if cell is Vector3i:
			frozen.append(cell as Vector3i)
	for cell in analysis.get("stranded_crates", []):
		if cell is Vector3i:
			stranded.append(cell as Vector3i)
	return {
		"ok": true,
		"deadlocked": bool(analysis.get("deadlocked", false)),
		"frozen_crates": frozen,
		"stranded_crates": stranded,
	}


func reset() -> void:
	if _use_native:
		_native.reset()
		_sync_native()
		return
	cells = initial_cells.duplicate()
	moves_count = 0
	_move_history.clear()
	_snapshots.clear()
	_snapshots.append(cells.duplicate())
	_cursor = 0


func get_cell(face: int, row: int, col: int) -> int:
	return cells[CubeTopology.cell_index(face, row, col, size)]


func is_dest(face: int, row: int, col: int) -> bool:
	return dest[CubeTopology.cell_index(face, row, col, size)] == 1


static func is_pusher_value(v: int) -> bool:
	return v >= CELL_PUSHER_BASE and v <= CELL_PUSHER_BASE + 3


static func is_pipe_value(v: int) -> bool:
	return v >= CELL_PIPE_BASE and v <= CELL_PIPE_BASE + 3


func is_expanded(face: int, row: int, col: int) -> bool:
	if _use_native:
		return bool(_native.is_expanded(face, row, col))
	var v: int = get_cell(face, row, col)
	if not is_pusher_value(v):
		return false
	var dir: int = v - CELL_PUSHER_BASE
	var nxt: Vector4i = CubeTopology.step(face, row, col, dir, size)
	return get_cell(nxt.x, nxt.y, nxt.z) == CELL_PIPE_BASE + nxt.w


func is_pushable(face: int, row: int, col: int) -> bool:
	if _use_native:
		return bool(_native.is_pushable(face, row, col))
	var v: int = get_cell(face, row, col)
	if v == CELL_CRATE:
		return true
	if is_pusher_value(v):
		return not is_expanded(face, row, col)
	return false


## Follows a pipe cell backward along its own direction to locate the owning pusher base.
## Useful for enlarging touch hitboxes on mobile without altering core rules.
## Returns Vector3i(face, row, col) or Vector3i(-1, -1, -1) if not found.
func find_owner_pusher(face: int, row: int, col: int) -> Vector3i:
	if _use_native:
		return _native.find_owner_pusher(face, row, col)
	var v: int = get_cell(face, row, col)
	if is_pusher_value(v):
		return Vector3i(face, row, col)
	if not is_pipe_value(v):
		return Vector3i(-1, -1, -1)

	var cf: int = face
	var cr: int = row
	var cc: int = col
	var cd: int = v - CELL_PIPE_BASE
	var max_steps: int = size * 4
	for _i in max_steps:
		var back_dir: int = CubeTopology.opp_dir(cd)
		var prev: Vector4i = CubeTopology.step(cf, cr, cc, back_dir, size)
		var pf: int = prev.x
		var pr: int = prev.y
		var pc: int = prev.z
		var arrived_back_dir: int = prev.w
		var forward_dir_at_prev: int = CubeTopology.opp_dir(arrived_back_dir)
		var pv: int = get_cell(pf, pr, pc)
		if pv == CELL_PUSHER_BASE + forward_dir_at_prev:
			return Vector3i(pf, pr, pc)
		if pv == CELL_PIPE_BASE + forward_dir_at_prev:
			cf = pf
			cr = pr
			cc = pc
			cd = forward_dir_at_prev
		else:
			break
	return Vector3i(-1, -1, -1)


## Applies a click/activation on the pusher at (face, row, col).
## Returns an event Dictionary describing the action:
##   {"ok": false}
## or:
##   {"ok": true, "type": "expand"|"contract", "head": Vector3i, "length": int,
##    "pipes": Array[Vector4i], "pushed": Dictionary (optional), "solved": bool}
func apply_move(face: int, row: int, col: int, record_history: bool = true) -> Dictionary:
	if _use_native:
		var native_event: Dictionary = _native.apply_move(face, row, col, record_history)
		_sync_native()
		return native_event
	var v: int = get_cell(face, row, col)
	if not is_pusher_value(v):
		return {"ok": false}

	var event: Dictionary
	if is_expanded(face, row, col):
		event = _apply_contract(face, row, col)
	else:
		event = _apply_expand(face, row, col)

	if not bool(event.get("ok", false)):
		return event

	if record_history:
		# Discard any redo branch
		if _cursor < _move_history.size():
			_move_history.resize(_cursor)
			_snapshots.resize(_cursor + 1)
		_move_history.append(Vector3i(face, row, col))
		_snapshots.append(cells.duplicate())
		_cursor += 1
		moves_count = _cursor

	event["solved"] = is_solved()
	return event


func _apply_expand(face: int, row: int, col: int) -> Dictionary:
	var head_val: int = get_cell(face, row, col)
	var start_dir: int = head_val - CELL_PUSHER_BASE
	var max_steps: int = size * 4

	var path: Array[Vector4i] = []
	var seen_obj: bool = false
	var obj_step_idx: int = -1 # index in `path` (0-based, so step k = idx + 1)
	var obj_val: int = 0
	var obj_dir_at_src: int = 0

	var cf: int = face
	var cr: int = row
	var cc: int = col
	var cd: int = start_dir
	var extend_len: int = 0

	for _k in max_steps:
		var p: Vector4i = CubeTopology.step(cf, cr, cc, cd, size)
		# Closed-loop self-blocking: never enter own base
		if p.x == face and p.y == row and p.z == col:
			break

		var p_val: int = get_cell(p.x, p.y, p.z)
		if not seen_obj:
			if p_val == CELL_EMPTY:
				path.append(p)
				extend_len = path.size()
			elif is_pushable(p.x, p.y, p.z):
				var nxt: Vector4i = CubeTopology.step(p.x, p.y, p.z, p.w, size)
				if nxt.x == face and nxt.y == row and nxt.z == col:
					break
				if get_cell(nxt.x, nxt.y, nxt.z) != CELL_EMPTY:
					break
				seen_obj = true
				obj_step_idx = path.size()
				obj_val = p_val
				obj_dir_at_src = p.w
				path.append(p)
				extend_len = path.size()
			else:
				break
		else:
			# Already pushing 1 object; it currently sits virtually at p.
			# Pipe can occupy p only if the cell ahead (nxt) is empty and not own base.
			if p_val != CELL_EMPTY:
				break
			var nxt: Vector4i = CubeTopology.step(p.x, p.y, p.z, p.w, size)
			if nxt.x == face and nxt.y == row and nxt.z == col:
				break
			if get_cell(nxt.x, nxt.y, nxt.z) != CELL_EMPTY:
				break
			path.append(p)
			extend_len = path.size()

		cf = p.x
		cr = p.y
		cc = p.z
		cd = p.w

	if extend_len <= 0:
		return {"ok": false}

	# Place pipes along P_1..P_L
	for i in extend_len:
		var seg: Vector4i = path[i]
		cells[CubeTopology.cell_index(seg.x, seg.y, seg.z, size)] = CELL_PIPE_BASE + seg.w

	var pushed_info: Dictionary = {}
	if seen_obj:
		var src_seg: Vector4i = path[obj_step_idx]
		var last_seg: Vector4i = path[extend_len - 1]
		var tail: Vector4i = CubeTopology.step(last_seg.x, last_seg.y, last_seg.z, last_seg.w, size)
		var final_val: int = obj_val
		if is_pusher_value(obj_val):
			var delta_cw: int = CubeTopology.transition_delta_cw(obj_dir_at_src, tail.w)
			var new_dir: int = CubeTopology.rot_dir(obj_val - CELL_PUSHER_BASE, delta_cw)
			final_val = CELL_PUSHER_BASE + new_dir
		cells[CubeTopology.cell_index(tail.x, tail.y, tail.z, size)] = final_val

		# Collect path traversed by the pushed object for smooth 3D cross-edge animation
		var obj_path: Array[Vector4i] = []
		for i in range(obj_step_idx, extend_len):
			obj_path.append(path[i])
		obj_path.append(tail)

		pushed_info = {
			"from": Vector3i(src_seg.x, src_seg.y, src_seg.z),
			"to": Vector3i(tail.x, tail.y, tail.z),
			"old_value": obj_val,
			"new_value": final_val,
			"path": obj_path,
		}

	return {
		"ok": true,
		"type": "expand",
		"head": Vector3i(face, row, col),
		"head_dir": start_dir,
		"length": extend_len,
		"pipes": path,
		"pushed": pushed_info,
	}


func _apply_contract(face: int, row: int, col: int) -> Dictionary:
	var head_val: int = get_cell(face, row, col)
	var cf: int = face
	var cr: int = row
	var cc: int = col
	var cd: int = head_val - CELL_PUSHER_BASE
	var cleared: Array[Vector4i] = []
	var max_steps: int = size * 4

	for _k in max_steps:
		var p: Vector4i = CubeTopology.step(cf, cr, cc, cd, size)
		if p.x == face and p.y == row and p.z == col:
			break
		if get_cell(p.x, p.y, p.z) != CELL_PIPE_BASE + p.w:
			break
		cells[CubeTopology.cell_index(p.x, p.y, p.z, size)] = CELL_EMPTY
		cleared.append(p)
		cf = p.x
		cr = p.y
		cc = p.z
		cd = p.w

	if cleared.is_empty():
		return {"ok": false}

	return {
		"ok": true,
		"type": "contract",
		"head": Vector3i(face, row, col),
		"head_dir": head_val - CELL_PUSHER_BASE,
		"length": cleared.size(),
		"pipes": cleared,
		"pushed": {},
	}


func can_undo() -> bool:
	if _use_native:
		return bool(_native.can_undo())
	return _cursor > 0


func undo() -> bool:
	if _use_native:
		var undone: bool = bool(_native.undo())
		if undone:
			_sync_native()
		return undone
	if not can_undo():
		return false
	_cursor -= 1
	cells = _snapshots[_cursor].duplicate()
	moves_count = _cursor
	return true


func undo_all() -> bool:
	if _use_native:
		var undone: bool = bool(_native.undo_all())
		if undone:
			_sync_native()
		return undone
	if not can_undo():
		return false
	_cursor = 0
	cells = _snapshots[0].duplicate()
	moves_count = 0
	return true


func can_redo() -> bool:
	if _use_native:
		return bool(_native.can_redo())
	return _cursor < _move_history.size()


func redo() -> bool:
	if _use_native:
		var redone: bool = bool(_native.redo())
		if redone:
			_sync_native()
		return redone
	if not can_redo():
		return false
	_cursor += 1
	cells = _snapshots[_cursor].duplicate()
	moves_count = _cursor
	return true


func redo_all() -> bool:
	if _use_native:
		var redone: bool = bool(_native.redo_all())
		if redone:
			_sync_native()
		return redone
	if not can_redo():
		return false
	_cursor = _move_history.size()
	cells = _snapshots[_cursor].duplicate()
	moves_count = _cursor
	return true


func is_solved() -> bool:
	if _use_native:
		return bool(_native.is_solved())
	for i in dest.size():
		if dest[i] == 1 and cells[i] != CELL_CRATE:
			return false
	return true


## Returns current history up to cursor as space-separated CWL algebraic moves.
func get_moves_notation() -> String:
	if _use_native:
		return str(_native.moves_notation())
	var sub: Array[Vector3i] = []
	sub.resize(_cursor)
	for i in _cursor:
		sub[i] = _move_history[i]
	return CubeTopology.format_moves(sub, size)


## Restores state by replaying algebraic notation from initial state.
func replay_moves(moves_str: String) -> bool:
	if _use_native:
		var replayed: bool = bool(_native.replay_moves(moves_str))
		_sync_native()
		return replayed
	reset()
	var parsed: Array[Vector3i] = CubeTopology.parse_moves(moves_str, size)
	for mv in parsed:
		var ev: Dictionary = apply_move(mv.x, mv.y, mv.z, true)
		if not bool(ev.get("ok", false)):
			return false
	return true


## 3D Challenge mode star formula (32-bit float ratio matching original Unity code).
## >= 0.9 -> 3 stars ("Perfect!"), >= 0.5 -> 2 stars ("Well done!"), else 1 star ("Good!").
static func compute_stars(par_moves: int, actual_moves: int) -> int:
	var bridge: AlgorithmBridge = _get_rules_bridge()
	if bridge.available:
		return bridge.compute_stars(par_moves, actual_moves)
	if actual_moves <= 0 or par_moves <= 0:
		return 0
	var ratio: float = float(par_moves) / float(actual_moves)
	if ratio >= 0.9:
		return 3
	if ratio >= 0.5:
		return 2
	return 1


static func star_message(stars: int) -> String:
	match stars:
		3: return "Perfect!"
		2: return "Well done!"
		1: return "Good!"
	return "Excellent!"


static func star_message_key(stars: int) -> String:
	var bridge: AlgorithmBridge = _get_rules_bridge()
	if bridge.available:
		return bridge.star_message_key(stars)
	match stars:
		3: return "UI_VICTORY_PERFECT"
		2: return "UI_VICTORY_WELL_DONE"
		1: return "UI_VICTORY_GOOD"
	return "UI_VICTORY_EXCELLENT"
