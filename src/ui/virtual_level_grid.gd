class_name VirtualLevelGrid
extends Control
## Virtualized, recycling card grid for browsing large level packs smoothly inside a ScrollContainer.
## Only visible rows plus a small buffer are instantiated as LevelPreviewCard nodes.
## Thumbnails are requested lazily from a shared LevelThumbnailRenderer with LRU caching.

signal level_selected(level_index: int)

const CARD_SCENE: PackedScene = preload("res://scenes/ui/level_preview_card.tscn")
const MIN_CARD_W: float = 152.0
const GAP: float = 12.0
const BUFFER_ROWS: int = 1
const SCROLLBAR_ALLOWANCE: float = 14.0
const NEW_CARDS_PER_FRAME: int = 3

var _scroll: ScrollContainer = null
var _connected_scroll: bool = false
var _thumb_renderer: LevelThumbnailRenderer = null
var _connected_thumb: bool = false

var _previews: Array[Dictionary] = []
var _save: SaveManager = null
var _diff_num: int = 1
var _active_level_id: String = ""

var _active_cards: Dictionary = {}       # int (0-based idx) -> LevelPreviewCard
var _active_key_to_idx: Dictionary = {}  # String (cache_key) -> int (0-based idx)
var _free_pool: Array[LevelPreviewCard] = []

var _cols: int = 5
var _card_w: float = MIN_CARD_W
var _card_h: float = 180.0
var _row_stride: float = 192.0
var _total_rows: int = 0
var _level_ids: PackedStringArray = PackedStringArray()
var _last_first_idx: int = -1
var _last_last_idx: int = -1
var _pending_indices: Array[int] = []
var _pending_visible_keys: Dictionary = {}


func _ready() -> void:
	set_process(false)


func _process(_delta: float) -> void:
	if _pending_indices.is_empty():
		set_process(false)
		return
	var created: int = 0
	while not _pending_indices.is_empty() and created < NEW_CARDS_PER_FRAME:
		var idx: int = _pending_indices.pop_front()
		if idx < _last_first_idx or idx > _last_last_idx or _active_cards.has(idx):
			continue
		if idx < 0 or idx >= _previews.size():
			continue
		var had_pooled: bool = not _free_pool.is_empty()
		var card: LevelPreviewCard = _acquire_card()
		_active_cards[idx] = card
		_bind_card_at(card, idx, true)
		if not had_pooled:
			created += 1
	if _pending_indices.is_empty():
		set_process(false)
		if _thumb_renderer != null and not _pending_visible_keys.is_empty():
			_thumb_renderer.prune_requests(_pending_visible_keys)


func setup(
	scroll: ScrollContainer,
	previews: Array[Dictionary],
	save: SaveManager,
	diff_num: int,
	active_level_id: String,
	thumb_renderer: LevelThumbnailRenderer
) -> void:
	_scroll = scroll
	if _scroll != null and not _connected_scroll:
		_connected_scroll = true
		_scroll.get_v_scroll_bar().value_changed.connect(_on_scroll_changed)
		_scroll.resized.connect(_on_scroll_resized)

	_thumb_renderer = thumb_renderer
	if _thumb_renderer != null and not _connected_thumb:
		_connected_thumb = true
		_thumb_renderer.thumbnail_ready.connect(_on_thumbnail_ready)

	_previews = previews
	_save = save
	_diff_num = diff_num
	_active_level_id = active_level_id

	_level_ids = PackedStringArray()
	_level_ids.resize(_previews.size())
	for i in _previews.size():
		var lid: String = str(_previews[i].get("id", ""))
		if lid.is_empty():
			lid = GameCatalog.level_id(_diff_num, i + 1)
		_level_ids[i] = lid

	_release_all()
	_recompute_layout()
	_update_visible(true)


func scroll_to_level(level_index_1based: int) -> void:
	if _scroll == null or _previews.is_empty() or _cols <= 0:
		return
	var clamped: int = clampi(level_index_1based - 1, 0, _previews.size() - 1)
	var row: int = clamped / _cols
	_scroll.scroll_vertical = maxi(0, int(row * _row_stride - _row_stride * 0.5))
	_update_visible(false)


func refresh_layout() -> void:
	_recompute_layout()
	_update_visible(false)


func refresh_translations() -> void:
	_update_visible(true)


func get_instantiated_card_count() -> int:
	return _active_cards.size() + _free_pool.size()


func _on_scroll_changed(_val: float) -> void:
	_update_visible(false)


func _on_scroll_resized() -> void:
	_recompute_layout()
	_update_visible(false)


func _on_thumbnail_ready(key: String, tex: Texture2D) -> void:
	if not _active_key_to_idx.has(key):
		return
	var idx: int = int(_active_key_to_idx[key])
	var card: LevelPreviewCard = _active_cards.get(idx)
	if card != null and card.get_cache_key() == key:
		card.set_thumbnail(tex)


func _release_all() -> void:
	for k in _active_cards.keys():
		var card: LevelPreviewCard = _active_cards[k]
		card.visible = false
		_free_pool.append(card)
	_active_cards.clear()
	_active_key_to_idx.clear()
	_pending_indices.clear()
	_pending_visible_keys.clear()
	set_process(false)
	_last_first_idx = -1
	_last_last_idx = -1


func _recompute_layout() -> void:
	if _scroll == null:
		return
	var vw: float = maxf(200.0, _scroll.size.x - SCROLLBAR_ALLOWANCE)
	_cols = clampi(int(floor((vw + GAP) / (MIN_CARD_W + GAP))), 2, 6)
	_card_w = floor((vw - GAP * float(_cols - 1)) / float(_cols))
	_card_h = floor(_card_w * 1.18)
	_row_stride = _card_h + GAP
	_total_rows = ceili(float(_previews.size()) / float(_cols)) if not _previews.is_empty() else 0
	custom_minimum_size = Vector2(0.0, maxf(0.0, float(_total_rows) * _row_stride - GAP))


func _acquire_card() -> LevelPreviewCard:
	if not _free_pool.is_empty():
		return _free_pool.pop_back()
	var card: LevelPreviewCard = CARD_SCENE.instantiate() as LevelPreviewCard
	card.level_selected.connect(func(lv_idx: int) -> void:
		level_selected.emit(lv_idx)
	)
	add_child(card)
	return card


func _bind_card_at(card: LevelPreviewCard, idx: int, bind_data: bool) -> void:
	var row: int = idx / _cols
	var col: int = idx % _cols
	card.visible = true
	card.position = Vector2(float(col) * (_card_w + GAP), float(row) * _row_stride)
	card.size = Vector2(_card_w, _card_h)

	var lid: String = _level_ids[idx] if idx < _level_ids.size() else ""
	_active_key_to_idx[lid] = idx

	if bind_data:
		var entry: Dictionary = _previews[idx]
		var best: int = _save.get_best_moves(lid) if _save != null else 0
		var tex: Texture2D = _thumb_renderer.get_cached(lid) if _thumb_renderer != null else null
		card.bind(idx + 1, lid, int(entry["par"]), best, lid == _active_level_id, tex)
		if tex == null and _thumb_renderer != null:
			_thumb_renderer.request(lid, str(entry["grid"]))


func _update_visible(force_rebind: bool) -> void:
	if _scroll == null or _previews.is_empty() or _cols <= 0:
		return

	var scroll_y: float = float(_scroll.scroll_vertical)
	var view_h: float = maxf(_row_stride, _scroll.size.y)
	var first_row: int = maxi(0, int(floor(scroll_y / _row_stride)) - BUFFER_ROWS)
	var last_row: int = mini(_total_rows - 1, int(ceil((scroll_y + view_h) / _row_stride)) + BUFFER_ROWS)
	if last_row < first_row:
		return

	var first_idx: int = first_row * _cols
	var last_idx: int = mini(_previews.size() - 1, (last_row + 1) * _cols - 1)
	if not force_rebind and first_idx == _last_first_idx and last_idx == _last_last_idx:
		return
	_last_first_idx = first_idx
	_last_last_idx = last_idx
	_pending_indices.clear()

	# Recycle out-of-range cards
	var to_recycle: Array[int] = []
	for k in _active_cards.keys():
		var idx: int = int(k)
		if idx < first_idx or idx > last_idx:
			to_recycle.append(idx)
	for idx in to_recycle:
		var card: LevelPreviewCard = _active_cards[idx]
		var old_key: String = card.get_cache_key()
		if not old_key.is_empty():
			_active_key_to_idx.erase(old_key)
		card.visible = false
		_free_pool.append(card)
		_active_cards.erase(idx)

	# Bind visible cards and budget fresh instantiations across frames
	var visible_keys: Dictionary = {}
	var created_this_frame: int = 0
	for idx in range(first_idx, last_idx + 1):
		var lid: String = _level_ids[idx] if idx < _level_ids.size() else ""
		visible_keys[lid] = true
		var is_new: bool = not _active_cards.has(idx)
		if is_new:
			if _free_pool.is_empty() and created_this_frame >= NEW_CARDS_PER_FRAME:
				_pending_indices.append(idx)
				continue
			var had_pooled: bool = not _free_pool.is_empty()
			var card: LevelPreviewCard = _acquire_card()
			_active_cards[idx] = card
			_bind_card_at(card, idx, true)
			if not had_pooled:
				created_this_frame += 1
		else:
			_bind_card_at(_active_cards[idx], idx, force_rebind)

	_pending_visible_keys = visible_keys
	if not _pending_indices.is_empty():
		set_process(true)
	else:
		set_process(false)
	if _thumb_renderer != null:
		_thumb_renderer.prune_requests(visible_keys)
