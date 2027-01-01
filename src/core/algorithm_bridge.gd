class_name AlgorithmBridge
extends RefCounted
## Thin GDScript wrapper around the Clockwork GDExtension bridge.

const ALGORITHM_LABEL_KEYS: Array[String] = ["UI_ALGO_BFS", "UI_ALGO_ASTAR", "UI_ALGO_IDASTAR"]
const STRATEGY_LABEL_KEYS: Array[String] = ["UI_STRATEGY_OPTIMAL", "UI_STRATEGY_QUICK"]

var _bridge: Variant = null
var available: bool = false


func _init() -> void:
	if ClassDB.class_exists("ClockworkBridge"):
		_bridge = ClassDB.instantiate("ClockworkBridge")
		available = _bridge != null


func dead_cells(size: int, cells: PackedByteArray, dest: PackedByteArray) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.dead_cells(size, cells, dest)


func dead_crates(
	size: int, cells: PackedByteArray, dest: PackedByteArray, dead_cells: PackedByteArray
) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.dead_crates(size, cells, dest, dead_cells)


func frozen_crates(size: int, cells: PackedByteArray, dest: PackedByteArray) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.frozen_crates(size, cells, dest)


func deadlock_report(size: int, cells: PackedByteArray, dest: PackedByteArray) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.deadlock_report(size, cells, dest)


func active_pushers(size: int, cells: PackedByteArray, dest: PackedByteArray) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.active_pushers(size, cells, dest)


func write_level(level: Dictionary) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.write_level(level)


func write_pack(levels: Array) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.write_pack(levels)


func validate_level(level: Dictionary) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.validate_level(level)


func parse_level(text: String) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.parse_level(text)


func parse_pack(text: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not available:
		return result
	for item in _bridge.parse_pack(text):
		result.append(item)
	return result


func parse_level_from_pack(text: String, level_index: int) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.parse_level_from_pack(text, level_index)


func pack_previews(text: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not available:
		return result
	for item in _bridge.pack_previews(text):
		result.append(item)
	return result


func step_topology(face: int, row: int, col: int, dir: int, size: int) -> Vector4i:
	if not available:
		return Vector4i(-1, -1, -1, dir)
	return _bridge.step_topology(face, row, col, dir, size)


func transition_delta_cw(from_dir: int, to_dir: int) -> int:
	if not available:
		return posmod(to_dir - from_dir, 4)
	return _bridge.transition_delta_cw(from_dir, to_dir)


func parse_move(token: String, size: int) -> Vector3i:
	if not available:
		return Vector3i(-1, -1, -1)
	return _bridge.parse_move(token, size)


func parse_moves(text: String, size: int) -> Array[Vector3i]:
	var result: Array[Vector3i] = []
	if not available:
		return result
	for item in _bridge.parse_moves(text, size):
		result.append(item)
	return result


func format_move(face: int, row: int, col: int, size: int) -> String:
	if not available:
		return ""
	return str(_bridge.format_move(face, row, col, size))


func format_moves(moves: Array[Vector3i], size: int) -> String:
	if not available:
		return ""
	return str(_bridge.format_moves(moves, size))


func compute_stars(par_moves: int, actual_moves: int) -> int:
	if not available:
		return 0
	return int(_bridge.compute_stars(par_moves, actual_moves))


func star_message_key(stars: int) -> String:
	if not available:
		return ""
	return str(_bridge.star_message_key(stars))


func solve_from_state(
	size: int, cells: PackedByteArray, dest: PackedByteArray, options: Dictionary = {}
) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.solve_from_state(size, cells, dest, options)


func crate_waypoints(
	size: int,
	cells: PackedByteArray,
	dest: PackedByteArray,
	crate_cell: Vector3i,
	options: Dictionary = {}
) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.crate_waypoints(size, cells, dest, crate_cell, options)


func start_solve(
	size: int, cells: PackedByteArray, dest: PackedByteArray, options: Dictionary = {}
) -> Dictionary:
	if not available:
		return {"ok": false, "error": "extension_unavailable"}
	return _bridge.start_solve(size, cells, dest, options)


func poll_solve() -> Dictionary:
	if not available:
		return {"state": "idle", "ok": false, "error": "extension_unavailable"}
	return _bridge.poll_solve()


func stop_solve() -> void:
	if available:
		_bridge.stop_solve()


static func solve_options(save: SaveManager) -> Dictionary:
	var algorithm_idx: int = 1
	var strategy_idx: int = 0
	if save != null:
		algorithm_idx = maxi(0, SaveManager.SOLVER_ALGORITHMS.find(save.get_solver_algorithm()))
		strategy_idx = maxi(0, SaveManager.SOLVER_STRATEGIES.find(save.get_solver_strategy()))
	return {
		"algorithm": algorithm_idx,
		"strategy": strategy_idx,
	}


static func algorithm_label_key(options: Dictionary) -> String:
	return ALGORITHM_LABEL_KEYS[clampi(int(options.get("algorithm", 1)), 0, 2)]


static func strategy_label_key(options: Dictionary) -> String:
	return STRATEGY_LABEL_KEYS[clampi(int(options.get("strategy", 0)), 0, 1)]


static func status_for_error(error: String) -> String:
	if error == "no_solution":
		return "NO_SOLUTION"
	if error == "limit_exceeded":
		return "LIMIT_EXCEEDED"
	if error == "interrupted":
		return "IDLE"
	return "ERROR"


static func poll_outcome(poll: Dictionary) -> Dictionary:
	var state: String = str(poll.get("state", "idle"))
	var moves: Array[Vector3i] = []
	var outcome: Dictionary = {
		"state": state,
		"status": "IDLE",
		"ok": false,
		"error": "",
		"expanded": int(poll.get("expanded", 0)),
		"generated": int(poll.get("generated", 0)),
		"moves": moves,
		"solution": "",
	}
	if state == "running":
		outcome["status"] = "SEARCHING"
		return outcome
	if state != "done":
		return outcome
	if bool(poll.get("ok", false)):
		var raw_moves: Variant = poll.get("moves", [])
		if raw_moves is Array:
			for move in raw_moves as Array:
				if move is Vector3i:
					moves.append(move as Vector3i)
		outcome["status"] = "SOLVED"
		outcome["ok"] = true
		outcome["moves"] = moves
		outcome["solution"] = str(poll.get("solution", ""))
		return outcome
	var error: String = str(poll.get("error", ""))
	outcome["error"] = error
	outcome["status"] = status_for_error(error)
	return outcome
