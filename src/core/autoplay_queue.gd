class_name AutoplayQueue
extends RefCounted
## Typed move queue with a cursor and generation token. Stale deferred steps can
## check their token and avoid acting after a cancel or restart.

const NO_MOVE: Vector3i = Vector3i(-1, -1, -1)

var _moves: Array[Vector3i] = []
var _cursor: int = 0
var _generation: int = 0
var active: bool = false


func start(moves: Array) -> int:
	_moves.clear()
	_cursor = 0
	for move in moves:
		if move is Vector3i:
			_moves.append(move as Vector3i)
	active = not _moves.is_empty()
	_generation += 1
	return _generation


func stop() -> void:
	_moves.clear()
	_cursor = 0
	active = false
	_generation += 1


func token() -> int:
	return _generation


func is_current(value: int) -> bool:
	return value == _generation


func has_next() -> bool:
	return active and _cursor < _moves.size()


func next() -> Vector3i:
	if not has_next():
		return NO_MOVE
	var move: Vector3i = _moves[_cursor]
	_cursor += 1
	return move


func cursor() -> int:
	return _cursor


func size() -> int:
	return _moves.size()
