class_name StateRow
extends PanelContainer
## Single saved-state entry row rendered inside StatePanel.

signal play_pressed(entry: Dictionary)
signal load_pressed(entry: Dictionary)
signal copy_pressed(entry: Dictionary)
signal delete_pressed(entry_id: int)
signal rename_started(entry_id: int)
signal edit_submitted(text: String)
signal edit_focus_exited
signal edit_cancelled

const COL_DRAFT := Color(0.68, 0.72, 0.78, 1.0)
const COL_SOLVED := Color(0.55, 0.9, 0.6, 0.92)

@export var normal_style: StyleBoxFlat
@export var active_style: StyleBoxFlat

@onready var _title_label: Label = %TitleLabel
@onready var _title_edit: LineEdit = %TitleEdit
@onready var _meta_label: Label = %MetaLabel
@onready var _play_button: Button = %PlayButton
@onready var _load_button: Button = %LoadButton
@onready var _load_spacer: Control = %LoadSpacer
@onready var _copy_button: Button = %CopyButton
@onready var _delete_button: Button = %DeleteButton

var sfx: SfxPlayer = null
var _entry: Dictionary = {}
var _entry_id: int = -1


func _ready() -> void:
	_title_label.gui_input.connect(_on_title_gui_input)
	_title_edit.text_submitted.connect(func(text: String) -> void: edit_submitted.emit(text))
	_title_edit.focus_exited.connect(func() -> void: edit_focus_exited.emit())
	_title_edit.gui_input.connect(_on_edit_gui_input)
	_play_button.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_click()
		play_pressed.emit(_entry.duplicate())
	)
	_load_button.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_click()
		load_pressed.emit(_entry.duplicate())
	)
	_copy_button.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_click()
		copy_pressed.emit(_entry.duplicate())
	)
	_delete_button.pressed.connect(func() -> void:
		if sfx != null:
			sfx.play_ui_back()
		delete_pressed.emit(_entry_id)
	)


func setup(entry: Dictionary, title_text: String, is_active: bool, is_editing: bool) -> void:
	_entry = entry.duplicate()
	_entry_id = int(entry.get("id", -1))
	var solved: bool = bool(entry.get("solved", false))
	var steps: int = int(entry.get("steps", 0))

	if is_active and active_style != null:
		add_theme_stylebox_override("panel", active_style)
	elif normal_style != null:
		add_theme_stylebox_override("panel", normal_style)

	_title_label.text = title_text
	_title_label.tooltip_text = tr("UI_STATE_RENAME_TIP")
	_title_label.visible = not is_editing

	_title_edit.text = title_text
	_title_edit.visible = is_editing

	_meta_label.text = tr("UI_STATE_STEPS") % steps
	_meta_label.visible = not is_editing
	_meta_label.add_theme_color_override("font_color", COL_SOLVED if solved else COL_DRAFT)

	_play_button.tooltip_text = tr("UI_STATE_PLAY")
	_load_button.tooltip_text = tr("UI_STATE_LOAD")
	_load_button.visible = not solved
	_load_spacer.visible = solved
	_copy_button.tooltip_text = tr("UI_STATE_COPY")
	_delete_button.tooltip_text = tr("UI_STATE_DELETE")


func get_edit_input() -> LineEdit:
	return _title_edit if _title_edit.visible else null


func _on_title_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed and mb.double_click:
			_title_label.accept_event()
			rename_started.emit(_entry_id)


func _on_edit_gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if ke.pressed and not ke.echo and (ke.keycode == KEY_ESCAPE or ke.is_action_pressed("ui_cancel")):
			_title_edit.accept_event()
			edit_cancelled.emit()
