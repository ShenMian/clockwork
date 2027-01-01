class_name WaypointParser
extends RefCounted
## Converts crate waypoint entries returned by the solver into typed cells,
## action sequences, and trajectory maps shared by gameplay and playtest.

const EMPTY_CELL: Vector3i = Vector3i(-1, -1, -1)


static func parse(
	restorable_entries: Array, mutating_entries: Array, crate_cell: Vector3i
) -> Dictionary:
	var restorable: Array[Vector3i] = []
	var mutating: Array[Vector3i] = []
	var moves: Dictionary = {}
	var trajectories: Dictionary = {}
	_parse_entries(restorable_entries, crate_cell, restorable, moves, trajectories)
	_parse_entries(mutating_entries, crate_cell, mutating, moves, trajectories)
	return {
		"restorable": restorable,
		"mutating": mutating,
		"moves": moves,
		"trajectories": trajectories,
	}


static func _parse_entries(
	entries: Array,
	crate_cell: Vector3i,
	out_cells: Array[Vector3i],
	moves: Dictionary,
	trajectories: Dictionary
) -> void:
	for entry in entries:
		if not (entry is Dictionary):
			continue
		var dict: Dictionary = entry as Dictionary
		var raw_cell: Variant = dict.get("cell", EMPTY_CELL)
		if not (raw_cell is Vector3i):
			continue
		var target_cell: Vector3i = raw_cell as Vector3i
		var raw_moves: Variant = dict.get("moves", [])
		if target_cell == crate_cell or not (raw_moves is Array):
			continue
		var typed_moves: Array[Vector3i] = []
		for move in raw_moves as Array:
			if move is Vector3i:
				typed_moves.append(move as Vector3i)
		if typed_moves.is_empty():
			continue
		moves[target_cell] = typed_moves
		var raw_trajectory: Variant = dict.get("trajectory", [])
		if raw_trajectory is Array:
			var typed_trajectory: Array[Vector3i] = []
			for cell_entry in raw_trajectory as Array:
				if cell_entry is Vector3i:
					typed_trajectory.append(cell_entry as Vector3i)
			if typed_trajectory.size() >= 2:
				trajectories[target_cell] = typed_trajectory
		out_cells.append(target_cell)
