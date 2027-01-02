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
const COL_DRAFT := Color(0.68, 0.72, 0.78, 1.0)
const COL_SOLVED := Color(0.55, 0.9, 0.6, 0.92)
const COL_SAVE_NORMAL := Color(0.95, 0.8, 0.42, 0.95)
const COL_SAVE_HOVER := Color(1.0, 0.88, 0.56, 1.0)
const COL_SAVE_DISABLED := Color(0.62, 0.66, 0.72, 0.45)

const TEX_PLAY: Texture2D = preload("res://assets/ui/icons/playtest.svg")
const TEX_LOAD: Texture2D = preload("res://assets/ui/icons/export.svg")
const TEX_COPY: Texture2D = preload("res://assets/ui/icons/copy.svg")
const TEX_TRASH: Texture2D = preload("res://assets/ui/icons/trash.svg")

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

var _row_style: StyleBoxFlat = null
var _row_active_style: StyleBoxFlat = null
var _icon_btn_normal: StyleBoxEmpty = null
var _icon_btn_hover: StyleBoxFlat = null
var _icon_btn_pressed: StyleBoxFlat = null
var _edit_style: StyleBoxFlat = null
var _edit_focus_style: StyleBoxFlat = null


func _ready() -> void:
	super()
	_build_styles()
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
	if _editing_id >= 0 and _edit_input != null and is_instance_valid(_edit_input):
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event as InputEventMouseButton
			if mb.pressed and (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT):
				var local_pos: Vector2 = _edit_input.get_global_transform_with_canvas().affine_inverse() * mb.position
				if not Rect2(Vector2.ZERO, _edit_input.size).has_point(local_pos):
					_commit_edit()
	super._input(event)


func _get_resize_min_size() -> Vector2:
	var min_size: Vector2 = get_combined_minimum_size()
	if _scroll != null and _has_axis(ResizeAxis.VERTICAL):
		var list_floor: float = 32.0 if _entries.is_empty() else MIN_LIST_HEIGHT
		var extra_h: float = maxf(0.0, _scroll.custom_minimum_size.y - list_floor)
		min_size.y = maxf(0.0, min_size.y - extra_h)
	return min_size


func _on_user_resized(new_size: Vector2) -> void:
	if _scroll != null and absf(new_size.y - _resize_start_size.y) > 0.5:
		_user_resized_y = true
		var min_h: float = 32.0 if _entries.is_empty() else MIN_LIST_HEIGHT
		_scroll.custom_minimum_size.y = min_h
	_sync_scroll_gutter()


func _on_scroll_resized() -> void:
	_sync_scroll_gutter()


func _build_styles() -> void:
	_row_style = StyleBoxFlat.new()
	_row_style.content_margin_left = 7.0
	_row_style.content_margin_top = 4.0
	_row_style.content_margin_right = 5.0
	_row_style.content_margin_bottom = 4.0
	_row_style.bg_color = Color(1.0, 1.0, 1.0, 0.045)
	_row_style.border_width_left = 1
	_row_style.border_width_top = 1
	_row_style.border_width_right = 1
	_row_style.border_width_bottom = 1
	_row_style.border_color = Color(0.85, 0.88, 0.94, 0.08)
	_row_style.set_corner_radius_all(4)

	_row_active_style = _row_style.duplicate() as StyleBoxFlat
	_row_active_style.bg_color = Color(0.91, 0.72, 0.29, 0.1)
	_row_active_style.border_color = Color(0.91, 0.72, 0.29, 0.5)

	_icon_btn_normal = StyleBoxEmpty.new()
	_icon_btn_normal.content_margin_left = 4.0
	_icon_btn_normal.content_margin_top = 4.0
	_icon_btn_normal.content_margin_right = 4.0
	_icon_btn_normal.content_margin_bottom = 4.0

	_icon_btn_hover = StyleBoxFlat.new()
	_icon_btn_hover.content_margin_left = 4.0
	_icon_btn_hover.content_margin_top = 4.0
	_icon_btn_hover.content_margin_right = 4.0
	_icon_btn_hover.content_margin_bottom = 4.0
	_icon_btn_hover.bg_color = Color(1.0, 1.0, 1.0, 0.1)
	_icon_btn_hover.set_corner_radius_all(4)

	_icon_btn_pressed = _icon_btn_hover.duplicate() as StyleBoxFlat
	_icon_btn_pressed.bg_color = Color(0.91, 0.72, 0.29, 0.18)

	_edit_style = StyleBoxFlat.new()
	_edit_style.content_margin_left = 4.0
	_edit_style.content_margin_top = 1.0
	_edit_style.content_margin_right = 4.0
	_edit_style.content_margin_bottom = 1.0
	_edit_style.bg_color = Color(0.06, 0.07, 0.09, 0.78)
	_edit_style.border_width_left = 1
	_edit_style.border_width_top = 1
	_edit_style.border_width_right = 1
	_edit_style.border_width_bottom = 1
	_edit_style.border_color = Color(0.85, 0.88, 0.94, 0.24)
	_edit_style.set_corner_radius_all(3)

	_edit_focus_style = _edit_style.duplicate() as StyleBoxFlat
	_edit_focus_style.border_color = Color(0.91, 0.72, 0.29, 0.82)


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


func format_entry_title(entry: Dictionary) -> String:
	var custom_name: String = str(entry.get("name", "")).strip_edges()
	if not custom_name.is_empty():
		return custom_name
	var source: String = str(entry.get("source", "draft"))
	var solved: bool = bool(entry.get("solved", false))
	var entry_id: int = int(entry.get("id", 0))
	if source == "solver":
		return tr("UI_STATE_SOURCE_SOLVER")
	if solved:
		return tr("UI_STATE_SOURCE_SOLVED")
	if entry_id > 0:
		return tr("UI_STATE_SOURCE_DRAFT") % entry_id
	return tr("UI_STATE_UNSOLVED")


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
	var min_h: float = 32.0 if _entries.is_empty() else MIN_LIST_HEIGHT
	var target_h: float = clampf(content_h, min_h, _max_list_height)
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
		_list_box.add_child(_create_row(entry))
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


func _on_edit_submitted(_text: String) -> void:
	_commit_edit()


func _on_edit_focus_exited() -> void:
	_commit_edit()


func _on_edit_gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if ke.pressed and not ke.echo and (ke.keycode == KEY_ESCAPE or ke.is_action_pressed("ui_cancel")):
			if _edit_input != null and is_instance_valid(_edit_input):
				_edit_input.accept_event()
			cancel_edit()


func _create_row(entry: Dictionary) -> PanelContainer:
	var entry_id: int = int(entry.get("id", -1))
	var is_active: bool = entry_id == _active_play_id
	var solved: bool = bool(entry.get("solved", false))
	var steps: int = int(entry.get("steps", 0))

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _row_active_style if is_active else _row_style)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	card.add_child(row)

	var is_editing_row: bool = entry_id == _editing_id
	if is_editing_row:
		var edit := LineEdit.new()
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.custom_minimum_size = Vector2(0, 20)
		edit.text = format_entry_title(entry)
		edit.max_length = 48
		edit.select_all_on_focus = true
		edit.caret_blink = true
		edit.add_theme_font_size_override("font_size", 12)
		edit.add_theme_color_override("font_color", Color(0.92, 0.94, 0.97, 1.0))
		edit.add_theme_color_override("caret_color", Color(0.91, 0.72, 0.29, 1.0))
		edit.add_theme_color_override("selection_color", Color(0.91, 0.72, 0.29, 0.35))
		edit.add_theme_stylebox_override("normal", _edit_style)
		edit.add_theme_stylebox_override("focus", _edit_focus_style)
		edit.text_submitted.connect(_on_edit_submitted)
		edit.focus_exited.connect(_on_edit_focus_exited)
		edit.gui_input.connect(_on_edit_gui_input)
		_edit_input = edit
		row.add_child(edit)
	else:
		var title := Label.new()
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.mouse_filter = Control.MOUSE_FILTER_PASS
		title.tooltip_text = tr("UI_STATE_RENAME_TIP")
		title.text = format_entry_title(entry)
		title.clip_text = true
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		title.add_theme_font_size_override("font_size", 12)
		title.add_theme_color_override("font_color", Color(0.92, 0.94, 0.97, 1.0))
		title.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton:
				var mb: InputEventMouseButton = ev as InputEventMouseButton
				if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and mb.double_click:
					title.accept_event()
					start_rename(entry_id)
		)
		row.add_child(title)

	var meta_lbl := Label.new()
	meta_lbl.text = tr("UI_STATE_STEPS") % steps
	meta_lbl.visible = not is_editing_row
	meta_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	meta_lbl.add_theme_font_size_override("font_size", 10)
	meta_lbl.add_theme_color_override("font_color", COL_SOLVED if solved else COL_DRAFT)
	row.add_child(meta_lbl)

	var btn_play := _make_icon_button(TEX_PLAY, tr("UI_STATE_PLAY"), Color(0.91, 0.72, 0.29, 0.95), Color(1.0, 0.86, 0.5, 1.0))
	btn_play.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_click()
		play_requested.emit(entry.duplicate())
	)
	row.add_child(btn_play)

	if not solved:
		var btn_load := _make_icon_button(TEX_LOAD, tr("UI_STATE_LOAD"), Color(0.84, 0.87, 0.92, 0.85), Color(0.96, 0.98, 1.0, 1.0))
		btn_load.pressed.connect(func() -> void:
			if sfx != null:
				sfx.play_ui_click()
			load_requested.emit(entry.duplicate())
		)
		row.add_child(btn_load)
	else:
		var load_spacer := Control.new()
		load_spacer.custom_minimum_size = Vector2(22, 22)
		load_spacer.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		load_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(load_spacer)

	var btn_copy := _make_icon_button(TEX_COPY, tr("UI_STATE_COPY"), Color(0.76, 0.8, 0.86, 0.82), Color(0.96, 0.98, 1.0, 1.0))
	btn_copy.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_click()
		copy_requested.emit(entry.duplicate())
	)
	row.add_child(btn_copy)

	var btn_del := _make_icon_button(TEX_TRASH, tr("UI_STATE_DELETE"), Color(0.68, 0.72, 0.78, 0.7), Color(0.95, 0.55, 0.5, 1.0))
	btn_del.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_back()
		delete_requested.emit(entry_id)
	)
	row.add_child(btn_del)

	return card


func _make_icon_button(tex: Texture2D, tip: String, normal_col: Color, hover_col: Color) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(22, 22)
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.focus_mode = Control.FOCUS_NONE
	btn.tooltip_text = tip
	btn.icon = tex
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.expand_icon = true
	btn.add_theme_stylebox_override("normal", _icon_btn_normal)
	btn.add_theme_stylebox_override("hover", _icon_btn_hover)
	btn.add_theme_stylebox_override("pressed", _icon_btn_pressed)
	btn.add_theme_stylebox_override("disabled", _icon_btn_normal)
	btn.add_theme_color_override("icon_normal_color", normal_col)
	btn.add_theme_color_override("icon_hover_color", hover_col)
	btn.add_theme_color_override("icon_pressed_color", hover_col)
	return btn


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
