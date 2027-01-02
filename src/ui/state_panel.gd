class_name StatePanel
extends DraggablePanel
## Compact glass panel listing saved level states (solved answers and drafts).
## Emits user actions to MainController, which owns SaveManager persistence.

signal close_requested
signal play_requested(entry: Dictionary)
signal load_requested(entry: Dictionary)
signal copy_requested(entry: Dictionary)
signal delete_requested(entry_id: int)
signal rename_requested(entry_id: int, new_name: String)
signal save_requested
signal import_requested

const MIN_LIST_HEIGHT: float = 36.0
const EMPTY_LIST_HEIGHT: float = 32.0
const COL_SAVE_NORMAL := Color(0.95, 0.8, 0.42, 0.95)
const COL_SAVE_HOVER := Color(1.0, 0.88, 0.56, 1.0)
const COL_SAVE_DISABLED := Color(0.62, 0.66, 0.72, 0.45)

const STATE_ROW_SCENE: PackedScene = preload("res://scenes/ui/state_row.tscn")

@onready var _title_label: Label = %TitleLabel
@onready var _close_button: Button = %CloseButton
@onready var _scroll: ScrollContainer = %ListScroll
@onready var _list_pad: MarginContainer = %ListPad
@onready var _list_box: VBoxContainer = %ListBox
@onready var _empty_label: Label = %EmptyLabel
@onready var _save_button: Button = %SaveCurrentButton
@onready var _save_icon: TextureRect = %SaveIcon
@onready var _save_label: Label = %SaveLabel
@onready var _import_button: Button = %ImportButton

var sfx: SfxPlayer = null
var right_margin: float = 18.0
var top_margin: float = 14.0
var _open: bool = false
var _entries: Array[Dictionary] = []
var _can_save_current: bool = false
var _active_play_id: int = -1
var _max_list_height: float = 148.0
var _user_resized_y: bool = false
var _editing_id: int = -1
var _edit_input: LineEdit = null
var _edit_finishing: bool = false


func _ready() -> void:
	super()
	_close_button.pressed.connect(_on_close_pressed)
	_save_button.pressed.connect(_on_save_pressed)
	_save_button.mouse_entered.connect(_sync_save_button_tint)
	_save_button.mouse_exited.connect(_sync_save_button_tint)
	_save_button.button_down.connect(_sync_save_button_tint)
	_save_button.button_up.connect(_sync_save_button_tint)
	_import_button.pressed.connect(_on_import_pressed)
	_scroll.resized.connect(_on_scroll_resized)
	_sync_save_button_tint()
	refresh_translations()
	_rebuild_list()
	hide()


func _input(event: InputEvent) -> void:
	if (
		is_visible_in_tree()
		and _editing_id >= 0
		and _edit_input != null
		and is_instance_valid(_edit_input)
		and event is InputEventMouseButton
	):
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed and (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT):
			var local_pos: Vector2 = _edit_input.get_global_transform_with_canvas().affine_inverse() * mb.position
			if not Rect2(Vector2.ZERO, _edit_input.size).has_point(local_pos):
				_commit_edit()
	super._input(event)


func _min_list_height() -> float:
	return EMPTY_LIST_HEIGHT if _entries.is_empty() else MIN_LIST_HEIGHT


func _get_resize_min_size() -> Vector2:
	var min_size: Vector2 = get_combined_minimum_size()
	if _scroll != null and _has_axis(ResizeAxis.VERTICAL):
		var extra_h: float = maxf(0.0, _scroll.custom_minimum_size.y - _min_list_height())
		min_size.y = maxf(0.0, min_size.y - extra_h)
	return min_size


func _on_user_resized(new_size: Vector2, start_size: Vector2) -> void:
	if _scroll != null and absf(new_size.y - start_size.y) > 0.5:
		_user_resized_y = true
		_scroll.custom_minimum_size.y = _min_list_height()
	_sync_scroll_gutter()


func _on_scroll_resized() -> void:
	_sync_scroll_gutter()


func set_entries(entries: Array[Dictionary]) -> void:
	_entries.clear()
	var has_editing: bool = false
	for entry in entries:
		var dup: Dictionary = entry.duplicate()
		_entries.append(dup)
		if int(dup.get("id", -1)) == _editing_id:
			has_editing = true
	if _editing_id >= 0 and not has_editing:
		_editing_id = -1
		_edit_input = null
	_rebuild_list()


func open() -> void:
	_open = true
	show()


func close() -> void:
	_open = false
	_editing_id = -1
	_edit_input = null
	_edit_finishing = false
	hide()


func is_open() -> bool:
	return _open


func is_editing() -> bool:
	return _editing_id >= 0


func start_rename(entry_id: int) -> bool:
	if _editing_id == entry_id:
		return true
	if _find_entry(entry_id).is_empty():
		return false
	if _editing_id >= 0:
		_commit_edit()
	_editing_id = entry_id
	_rebuild_list()
	return true


func cancel_edit() -> void:
	if _edit_finishing or _editing_id < 0:
		return
	_edit_finishing = true
	_editing_id = -1
	_edit_input = null
	_rebuild_list()
	_edit_finishing = false


func set_can_save_current(enabled: bool) -> void:
	_can_save_current = enabled
	if _save_button != null:
		_save_button.disabled = not enabled
	_sync_save_button_tint()


func _sync_save_button_tint() -> void:
	if _save_button == null:
		return
	var col: Color = COL_SAVE_DISABLED
	if not _save_button.disabled:
		col = COL_SAVE_HOVER if (_save_button.is_hovered() or _save_button.button_pressed) else COL_SAVE_NORMAL
	if _save_icon != null:
		_save_icon.modulate = col
	if _save_label != null:
		_save_label.add_theme_color_override("font_color", col)


func set_active_play_id(entry_id: int) -> void:
	if _active_play_id == entry_id:
		return
	_active_play_id = entry_id
	_rebuild_list()


static func format_entry_title(entry: Dictionary) -> String:
	var custom_name: String = str(entry.get("name", "")).strip_edges()
	if not custom_name.is_empty():
		return custom_name
	var source: String = str(entry.get("source", "draft"))
	var solved: bool = bool(entry.get("solved", false))
	var entry_id: int = int(entry.get("id", 0))
	if source == "solver":
		return TranslationServer.translate("UI_STATE_SOURCE_SOLVER")
	if solved:
		return TranslationServer.translate("UI_STATE_SOURCE_SOLVED")
	if entry_id > 0:
		return TranslationServer.translate("UI_STATE_SOURCE_DRAFT") % entry_id
	return TranslationServer.translate("UI_STATE_UNSOLVED")


func refresh_translations() -> void:
	if _title_label == null:
		return
	_title_label.text = tr("UI_STATE_TITLE")
	_close_button.tooltip_text = tr("UI_STATE_CLOSE")
	_empty_label.text = tr("UI_STATE_EMPTY")
	if _save_label != null:
		_save_label.text = tr("UI_STATE_SAVE_CURRENT")
	_import_button.text = tr("UI_STATE_IMPORT")
	_import_button.tooltip_text = tr("UI_STATE_IMPORT_TIP")
	_rebuild_list()


func update_layout(vp_size: Vector2) -> void:
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	if is_floating():
		clamp_to_viewport(vp_size)
		_sync_scroll_height()
		return
	var is_portrait: bool = vp_size.y > vp_size.x
	if is_portrait:
		var margin: float = 14.0
		var width: float = maxf(220.0, vp_size.x - margin * 2.0)
		custom_minimum_size.x = width
		anchor_left = 0.0
		anchor_right = 1.0
		anchor_top = 1.0
		anchor_bottom = 1.0
		offset_left = margin
		offset_right = -margin
		offset_bottom = -78.0
		offset_top = -78.0
		_max_list_height = clampf(vp_size.y * 0.22, 100.0, 148.0)
	else:
		var margin: float = right_margin
		var width: float = minf(296.0, maxf(220.0, vp_size.x - margin * 2.0))
		custom_minimum_size.x = minf(220.0, width)
		anchor_left = 1.0
		anchor_right = 1.0
		anchor_top = 0.0
		anchor_bottom = 0.0
		offset_right = -margin
		offset_left = -margin - width
		offset_top = top_margin
		offset_bottom = top_margin
		_max_list_height = clampf(vp_size.y * 0.24, 110.0, 148.0)
	_sync_scroll_height()


func _sync_scroll_height() -> void:
	if _scroll == null or _list_box == null:
		return
	if _user_resized_y:
		_sync_scroll_gutter()
		return
	var content_h: float = _list_box.get_combined_minimum_size().y
	var target_h: float = clampf(content_h, _min_list_height(), _max_list_height)
	_sync_scroll_gutter(target_h)
	if not is_equal_approx(_scroll.custom_minimum_size.y, target_h):
		var prev_width: float = size.x
		_scroll.custom_minimum_size.y = target_h
		var min_size: Vector2 = get_combined_minimum_size()
		size = Vector2(maxf(prev_width, min_size.x), min_size.y)
		if not is_floating() and anchor_left >= 1.0 and anchor_right >= 1.0:
			var target_w: float = size.x
			offset_right = -right_margin
			offset_left = -right_margin - target_w


func _sync_scroll_gutter(visible_h: float = -1.0) -> void:
	if _scroll == null or _list_box == null or _list_pad == null:
		return
	var content_h: float = _list_box.get_combined_minimum_size().y
	var check_h: float = _scroll.size.y if visible_h < 0.0 else visible_h
	if check_h <= 0.0:
		check_h = _max_list_height
	var needs_scroll: bool = content_h > check_h + 0.5
	var target_pad: int = 6 if needs_scroll else 0
	if _list_pad.get_theme_constant("margin_right") != target_pad:
		_list_pad.add_theme_constant_override("margin_right", target_pad)


func _rebuild_list() -> void:
	if _list_box == null:
		return
	_edit_input = null
	for child in _list_box.get_children():
		if child != _empty_label:
			_list_box.remove_child(child)
			child.queue_free()
	_empty_label.visible = _entries.is_empty()
	for entry in _entries:
		var entry_id: int = int(entry.get("id", -1))
		var row: StateRow = _create_row()
		_list_box.add_child(row)
		row.setup(
			entry,
			format_entry_title(entry),
			entry_id == _active_play_id,
			entry_id == _editing_id
		)
		var edit: LineEdit = row.get_edit_input()
		if edit != null:
			_edit_input = edit
	if _edit_input != null:
		call_deferred("_focus_edit_input")
	call_deferred("_sync_scroll_height")


func _find_entry(entry_id: int) -> Dictionary:
	for entry in _entries:
		if int(entry.get("id", -1)) == entry_id:
			return entry
	return {}


func _focus_edit_input() -> void:
	if _edit_input == null or not is_instance_valid(_edit_input):
		return
	_edit_input.grab_focus()
	_edit_input.select_all()


func _commit_edit() -> void:
	if _edit_finishing or _editing_id < 0:
		return
	_edit_finishing = true
	var target_id: int = _editing_id
	var raw_text: String = _edit_input.text if (_edit_input != null and is_instance_valid(_edit_input)) else ""
	_editing_id = -1
	_edit_input = null
	var clean_name: String = raw_text.strip_edges()
	var should_emit: bool = false
	for i in _entries.size():
		if int(_entries[i].get("id", -1)) != target_id:
			continue
		var prev_custom: String = str(_entries[i].get("name", "")).strip_edges()
		var prev_display: String = format_entry_title(_entries[i])
		if prev_custom.is_empty() and clean_name == prev_display:
			break
		if prev_custom == clean_name:
			break
		_entries[i]["name"] = clean_name
		should_emit = true
		break
	_rebuild_list()
	_edit_finishing = false
	if should_emit:
		rename_requested.emit(target_id, clean_name)


func _create_row() -> StateRow:
	var row: StateRow = STATE_ROW_SCENE.instantiate() as StateRow
	row.sfx = sfx
	row.play_pressed.connect(func(e: Dictionary) -> void: play_requested.emit(e))
	row.load_pressed.connect(func(e: Dictionary) -> void: load_requested.emit(e))
	row.copy_pressed.connect(func(e: Dictionary) -> void: copy_requested.emit(e))
	row.delete_pressed.connect(func(id: int) -> void: delete_requested.emit(id))
	row.rename_started.connect(start_rename)
	row.edit_submitted.connect(func(_text: String) -> void: _commit_edit())
	row.edit_focus_exited.connect(_commit_edit)
	row.edit_cancelled.connect(cancel_edit)
	return row


func _on_save_pressed() -> void:
	if sfx != null:
		sfx.play_ui_click()
	save_requested.emit()


func _on_import_pressed() -> void:
	if sfx != null:
		sfx.play_ui_click()
	import_requested.emit()


func _on_close_pressed() -> void:
	if sfx != null:
		sfx.play_ui_back()
	close()
	close_requested.emit()
