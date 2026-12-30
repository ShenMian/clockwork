class_name EditorHistory
extends RefCounted
## Undo / redo command stack for EditorDocument edits.
##
## Each entry stores the document state before and after a mutation. Commands
## carrying the same non-empty `merge_key` are folded into a single undo step,
## which turns continuous paint strokes into one action.

signal history_changed

const DEFAULT_LIMIT: int = 200

var limit: int = DEFAULT_LIMIT
var _undo_stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []


func _init(max_steps: int = DEFAULT_LIMIT) -> void:
	limit = maxi(1, max_steps)


func can_undo() -> bool:
	return not _undo_stack.is_empty()


func can_redo() -> bool:
	return not _redo_stack.is_empty()


func undo_count() -> int:
	return _undo_stack.size()


func redo_count() -> int:
	return _redo_stack.size()


func clear() -> void:
	_undo_stack.clear()
	_redo_stack.clear()
	history_changed.emit()


## Applies `action` to `doc`, recording the before/after states. Returns true
## when the document actually changed.
func execute(doc: EditorDocument, action: Callable, merge_key: String = "") -> bool:
	var before: Dictionary = doc.capture_state()
	action.call()
	var after: Dictionary = doc.capture_state()
	if states_equal(before, after):
		return false
	_record(doc, before, after, merge_key)
	return true


func _record(_doc: EditorDocument, before: Dictionary, after: Dictionary, merge_key: String) -> void:
	_redo_stack.clear()
	if not merge_key.is_empty() and not _undo_stack.is_empty():
		var top: Dictionary = _undo_stack.back()
		if str(top.get("merge_key", "")) == merge_key:
			top["after"] = after
			history_changed.emit()
			return
	_undo_stack.append({
		"before": before,
		"after": after,
		"merge_key": merge_key,
		"label": merge_key,
	})
	while _undo_stack.size() > limit:
		_undo_stack.pop_front()
	history_changed.emit()


func undo(doc: EditorDocument) -> bool:
	if _undo_stack.is_empty():
		return false
	var entry: Dictionary = _undo_stack.pop_back()
	doc.restore_state(entry["before"])
	_redo_stack.append(entry)
	history_changed.emit()
	return true


func redo(doc: EditorDocument) -> bool:
	if _redo_stack.is_empty():
		return false
	var entry: Dictionary = _redo_stack.pop_back()
	doc.restore_state(entry["after"])
	_undo_stack.append(entry)
	history_changed.emit()
	return true


static func states_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a.keys():
		if not b.has(key):
			return false
		var va: Variant = a[key]
		var vb: Variant = b[key]
		if va is Dictionary and vb is Dictionary:
			if not _dicts_equal(va, vb):
				return false
		elif va != vb:
			return false
	return true


static func _dicts_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a.keys():
		if not b.has(key) or a[key] != b[key]:
			return false
	return true
