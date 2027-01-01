class_name EditorPack
extends RefCounted
## Owns the editor document collection, current index, pack mode, and saved
## snapshots without depending on any Control or scene node.

var _docs: Array[EditorDocument] = []
var _saved_states: Array[Dictionary] = []
var _cache_status: Array[int] = []
var _cache_revisions: Array[int] = []
var _index: int = 0
var _is_pack: bool = false


func load_single(doc: EditorDocument, mark_clean: bool) -> void:
	_docs.clear()
	_docs.append(doc)
	_index = 0
	_is_pack = false
	_reset_saved_states(mark_clean)


func load_documents(docs: Array[EditorDocument], is_pack: bool, mark_clean: bool) -> void:
	_docs.clear()
	if docs.is_empty():
		_docs.append(EditorDocument.create_empty(4, "wall", true))
	else:
		for doc in docs:
			_docs.append(doc)
	_index = 0
	_is_pack = is_pack or _docs.size() > 1
	_reset_saved_states(mark_clean)


func _reset_saved_states(mark_clean: bool) -> void:
	_saved_states.clear()
	_cache_status.clear()
	_cache_revisions.clear()
	if not mark_clean:
		_reset_dirty_cache()
		return
	for doc in _docs:
		_saved_states.append(doc.capture_state())
		_cache_status.append(0)
		_cache_revisions.append(doc.revision)


func _reset_dirty_cache() -> void:
	_cache_status.clear()
	_cache_revisions.clear()
	for _doc in _docs:
		_cache_status.append(-1)
		_cache_revisions.append(-1)


func convert_to_pack() -> bool:
	if _is_pack or _docs.is_empty():
		return false
	_is_pack = true
	_index = 0
	return true


func current_doc() -> EditorDocument:
	if _index < 0 or _index >= _docs.size():
		return null
	return _docs[_index]


func docs() -> Array[EditorDocument]:
	return _docs


func count() -> int:
	return _docs.size()


func index() -> int:
	return _index


func is_pack() -> bool:
	return _is_pack


func select(new_index: int) -> bool:
	if new_index < 0 or new_index >= _docs.size() or new_index == _index:
		return false
	_index = new_index
	return true


func add_empty() -> EditorDocument:
	if not _is_pack:
		return null
	var current: EditorDocument = current_doc()
	var new_doc: EditorDocument = EditorDocument.create_empty(
		current.size if current != null else 4, "wall", true
	)
	if current != null:
		new_doc.pack = current.pack
	_docs.append(new_doc)
	_index = _docs.size() - 1
	_reset_dirty_cache()
	return new_doc


func duplicate_current() -> EditorDocument:
	if not _is_pack or _docs.is_empty():
		return null
	var current: EditorDocument = current_doc()
	if current == null:
		return null
	var duplicate: EditorDocument = current.copy()
	duplicate.id = EditorDocument.generate_id()
	duplicate.title = (current.title + " Copy").strip_edges()
	_docs.insert(_index + 1, duplicate)
	_index += 1
	_reset_dirty_cache()
	return duplicate


func delete_current() -> bool:
	if not _is_pack or _docs.size() <= 1:
		return false
	_docs.remove_at(_index)
	_index = clampi(_index, 0, _docs.size() - 1)
	_reset_dirty_cache()
	return true


func move_current(delta: int) -> bool:
	if not _is_pack or _docs.is_empty():
		return false
	var target: int = _index + delta
	if target < 0 or target >= _docs.size():
		return false
	var doc: EditorDocument = _docs[_index]
	_docs.remove_at(_index)
	_docs.insert(target, doc)
	_index = target
	_reset_dirty_cache()
	return true


func mark_saved() -> void:
	_saved_states.clear()
	_cache_status.clear()
	_cache_revisions.clear()
	for doc in _docs:
		_saved_states.append(doc.capture_state())
		_cache_status.append(0)
		_cache_revisions.append(doc.revision)


func is_dirty() -> bool:
	if _docs.is_empty():
		return false
	if _saved_states.size() != _docs.size():
		return true
	for i in _docs.size():
		var doc: EditorDocument = _docs[i]
		if _cache_status[i] >= 0 and _cache_revisions[i] == doc.revision:
			if _cache_status[i] == 1:
				return true
			continue
		var dirty: bool = not EditorHistory.states_equal(doc.capture_state(), _saved_states[i])
		_cache_status[i] = 1 if dirty else 0
		_cache_revisions[i] = doc.revision
		if dirty:
			return true
	return false
