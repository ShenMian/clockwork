class_name LevelEditorController
extends Control
## In-game visual level editor controller.
##
## Binds declarative UI nodes authored in `res://scenes/ui/level_editor.tscn`
## to EditorDocument / EditorHistory / CustomLevelStore, the shared 3D world
## (OrbitCameraRig + BoardView3D + BoardEditorOverlay3D), EditorNetView2D,
## the Rust solver bridge, and an isolated playtest BoardState.

signal close_requested

enum Tool { VIEW, ERASE, WALL, CRATE, TARGET, PUSHER }

const TOOL_NAMES: Dictionary = {
	Tool.VIEW: "view",
	Tool.ERASE: "erase",
	Tool.WALL: "wall",
	Tool.CRATE: "crate",
	Tool.TARGET: "target",
	Tool.PUSHER: "pusher",
}
const TOOL_KEYS: Dictionary = {
	Tool.VIEW: "UI_EDITOR_TOOL_VIEW",
	Tool.ERASE: "UI_EDITOR_TOOL_ERASE",
	Tool.WALL: "UI_EDITOR_TOOL_WALL",
	Tool.CRATE: "UI_EDITOR_TOOL_CRATE",
	Tool.TARGET: "UI_EDITOR_TOOL_TARGET",
	Tool.PUSHER: "UI_EDITOR_TOOL_PUSHER",
}
const TOOL_SHORTCUT_HINTS: Dictionary = {
	Tool.VIEW: "1",
	Tool.ERASE: "2",
	Tool.WALL: "3",
	Tool.CRATE: "4",
	Tool.TARGET: "5",
	Tool.PUSHER: "6",
}
const DIR_ARROWS: Array[String] = ["↑", "→", "↓", "←"]
const EXPAND_CORNERS: Array[String] = ["top_left", "top_right", "bottom_left", "bottom_right"]
const EXPAND_HANDLE_RADIUS: float = 10.0
const LEVEL_COLORS: Dictionary = {
	EditorDocument.LEVEL_ERROR: Color(0.95, 0.44, 0.42, 1.0),
	EditorDocument.LEVEL_STRICT: Color(0.95, 0.72, 0.29, 1.0),
	EditorDocument.LEVEL_WARNING: Color(0.95, 0.72, 0.29, 1.0),
	EditorDocument.LEVEL_INFO: Color(0.62, 0.88, 1.0, 1.0),
}
const ISSUE_MESSAGE_KEYS: Dictionary = {
	"invalid_buffers": "UI_EDITOR_ISSUE_INVALID_BUFFERS",
	"extended_invalid": "UI_EDITOR_ISSUE_EXTENDED_INVALID",
	"dest_crate_mismatch": "UI_EDITOR_ISSUE_DEST_CRATE_MISMATCH",
	"no_targets": "UI_EDITOR_ISSUE_NO_TARGETS",
	"no_pushers": "UI_EDITOR_ISSUE_NO_PUSHERS",
	"initial_solved": "UI_EDITOR_ISSUE_INITIAL_SOLVED",
	"par_zero": "UI_EDITOR_ISSUE_PAR_ZERO",
	"solution_invalid": "UI_EDITOR_ISSUE_SOLUTION_INVALID",
	"crate_on_dead_cell": "UI_EDITOR_ISSUE_CRATE_DEAD",
	"frozen_crate": "UI_EDITOR_ISSUE_CRATE_FROZEN",
	"stranded_crate": "UI_EDITOR_ISSUE_CRATE_STRANDED",
}
const AUTOSAVE_DEBOUNCE_SEC: float = 2.5
const WAYPOINT_MAX_STATES: int = 50000
const COL_GOLD: Color = Color(0.91, 0.72, 0.29, 1.0)
const COL_TEXT: Color = Color(0.91, 0.93, 0.96, 1.0)
const COL_MUTED: Color = Color(0.60, 0.65, 0.73, 1.0)
const COL_OK: Color = Color(0.55, 0.90, 0.60, 1.0)
const COL_WARN: Color = Color(0.95, 0.72, 0.29, 1.0)
const COL_ERR: Color = Color(0.95, 0.44, 0.42, 1.0)

var _save: SaveManager = null
var _sfx: SfxPlayer = null
var _rig: OrbitCameraRig = null
var _board_view: BoardView3D = null
var _solver_panel: SolverPanel = null
var _overlay: BoardEditorOverlay3D = null
var _bridge: AlgorithmBridge = null
var _store: CustomLevelStore = null

var _doc: EditorDocument = null
var _history: EditorHistory = null
var _preview_board: BoardState = null
var _play_board: BoardState = null
var _saved_state: Dictionary = {}
var _current_path: String = ""
var _is_pack: bool = false
var _pack_docs: Array[EditorDocument] = []
var _pack_saved_states: Array[Dictionary] = []
var _pack_index: int = 0

var _tool: int = Tool.VIEW
var _pusher_dir: int = CubeTopology.DIR_R
var _selected_cell: Vector3i = Vector3i(-1, -1, -1)
var _hover_cell: Vector3i = Vector3i(-1, -1, -1)
var _selected_face: int = CubeTopology.FACE_F
var _is_painting: bool = false
var _paint_shift: bool = false
var _last_paint_cell: Vector3i = Vector3i(-1, -1, -1)
var _stroke_id: int = 0
var _stroke_merge_key: String = ""
var _syncing_ui: bool = false
var _active: bool = false
var _view_2d: bool = false
var _validation_issues: Array[Dictionary] = []
var _show_labels: bool = true
var _playtesting: bool = false
var _playtest_complete_shown: bool = false
var _play_selected_crate: Vector3i = Vector3i(-1, -1, -1)
var _play_waypoint_moves: Dictionary = {}
var _edit_camera_state: Dictionary = {}
var _autosave_timer: Timer = null
var _issues_popup_timer: Timer = null
var _toast_timer: Timer = null
var _autosave_checked: bool = false
var _inspector_open_portrait: bool = false
var _is_portrait: bool = false
var _pending_confirm_action: String = ""
var _solver_running: bool = false
var _solver_context: String = "edit"
var _solver_result: Dictionary = {}
var _autoplay_moves: Array[Vector3i] = []
var _autoplay_index: int = 0
var _autoplay_active: bool = false
var _autoplay_tick_pending: bool = false
var _expand_handles_3d: Dictionary = {}
var _hover_expand_corner_3d: String = ""
var _expand_face_3d: int = -1

var _tool_buttons: Dictionary = {}
var _toolbox_items: Array[Control] = []
var _view_preset_buttons: Array[Button] = []
var _file_open_dialog: FileDialog = null
var _file_save_dialog: FileDialog = null
var _web_upload_cb: Variant = null
var _file_upload_ready: bool = false

var _style_tool_active: StyleBoxFlat = null
var _style_seg_active: StyleBoxFlat = null
var _style_seg_inactive: StyleBoxFlat = null
var _style_ghost_box: StyleBoxFlat = null
var _style_solve_idle: StyleBox = null

# Scene-bound UI nodes (authored in res://scenes/ui/level_editor.tscn)
@onready var _edit_chrome: Control = $EditChrome
@onready var _top_bar: PanelContainer = $EditChrome/TopBar
@onready var _btn_back: Button = $EditChrome/TopBar/TopRow/BtnBack
@onready var _title_label: Label = $EditChrome/TopBar/TopRow/TitleLabel
@onready var _file_group: PanelContainer = $EditChrome/TopBar/TopRow/FileGroup
@onready var _file_buttons: HBoxContainer = $EditChrome/TopBar/TopRow/FileGroup/FileButtons
@onready var _btn_new: Button = $EditChrome/TopBar/TopRow/FileGroup/FileButtons/BtnNew
@onready var _btn_open: Button = $EditChrome/TopBar/TopRow/FileGroup/FileButtons/BtnOpen
@onready var _btn_save: Button = $EditChrome/TopBar/TopRow/FileGroup/FileButtons/BtnSave
@onready var _btn_save_as: Button = $EditChrome/TopBar/TopRow/FileGroup/FileButtons/BtnSaveAs
@onready var _btn_paste: Button = $EditChrome/TopBar/TopRow/FileGroup/FileButtons/BtnImport
@onready var _btn_copy: Button = $EditChrome/TopBar/TopRow/FileGroup/FileButtons/BtnExport
@onready var _btn_top_overflow: Button = $EditChrome/TopBar/TopRow/BtnOverflow
@onready var _top_overflow_menu: PopupMenu = $TopOverflowMenu
@onready var _btn_inspector_toggle: Button = $EditChrome/TopBar/TopRow/BtnInspectorToggle
@onready var _btn_view3d: Button = $EditChrome/TopBar/TopRow/ViewSwitchGroup/ViewSwitchRow/BtnView3D
@onready var _btn_view2d: Button = $EditChrome/TopBar/TopRow/ViewSwitchGroup/ViewSwitchRow/BtnView2D
@onready var _btn_playtest: Button = $EditChrome/TopBar/TopRow/BtnPlaytest

@onready var _toolbox_panel: PanelContainer = $EditChrome/Toolbox
@onready var _toolbox_scroll: ScrollContainer = $EditChrome/Toolbox/ToolboxScroll
@onready var _toolbox_container: BoxContainer = $EditChrome/Toolbox/ToolboxScroll/ToolboxContainer
@onready var _btn_labels_toggle: Button = $EditChrome/Toolbox/ToolboxScroll/ToolboxContainer/BtnToggleLabels

@onready var _inspector_panel: PanelContainer = $EditChrome/Inspector
@onready var _lbl_size: Label = $EditChrome/Inspector/InspectorVBox/SizeRow/LblSize
@onready var _spin_size: SpinBox = $EditChrome/Inspector/InspectorVBox/SizeRow/SpinSize
@onready var _lbl_par: Label = $EditChrome/Inspector/InspectorVBox/ParRow/LblPar
@onready var _spin_par: SpinBox = $EditChrome/Inspector/InspectorVBox/ParRow/SpinPar
@onready var _btn_solve_short: Button = $EditChrome/Inspector/InspectorVBox/ParRow/BtnSolveShort
@onready var _issues_popup: PanelContainer = $EditChrome/IssuesPopup
@onready var _issues_list: VBoxContainer = $EditChrome/IssuesPopup/IssuesList
@onready var _toast_panel: PanelContainer = $EditChrome/ToastPanel
@onready var _toast_label: Label = $EditChrome/ToastPanel/ToastLabel

@onready var _view2d_panel: PanelContainer = $EditChrome/View2DPanel
@onready var _btn_face_fill_wall: Button = $EditChrome/View2DPanel/View2DVBox/FaceToolbar/BtnFaceFillWall
@onready var _btn_face_clear: Button = $EditChrome/View2DPanel/View2DVBox/FaceToolbar/BtnFaceClear
@onready var _net2d: EditorNetView2D = $EditChrome/View2DPanel/View2DVBox/NetView2D

@onready var _status_bar: PanelContainer = $EditChrome/StatusBar
@onready var _coord_label: Label = $EditChrome/StatusBar/StatusRow/CoordLabel
@onready var _coord_sep: VSeparator = $EditChrome/StatusBar/StatusRow/VSeparator3
@onready var _status_dot: ColorRect = $EditChrome/StatusBar/StatusRow/StatusDot
@onready var _status_light: Label = $EditChrome/StatusBar/StatusRow/StatusLight

@onready var _playtest_hud: Control = $PlaytestHud
@onready var _playtest_toolbar: PanelContainer = $PlaytestHud/PlaytestToolbar
@onready var _playtest_title_label: Label = $PlaytestHud/PlaytestTopLeft/PTRowLeft/PTInfo/PlaytestTitleLabel
@onready var _playtest_moves_label: Label = $PlaytestHud/PlaytestTopLeft/PTRowLeft/PTInfo/PlaytestMovesLabel
@onready var _btn_pt_return: Button = $PlaytestHud/PlaytestTopLeft/PTRowLeft/BtnPlaytestReturn
@onready var _btn_pt_undo: Button = $PlaytestHud/PlaytestToolbar/PTRowRight/BtnPlaytestUndo
@onready var _btn_pt_redo: Button = $PlaytestHud/PlaytestToolbar/PTRowRight/BtnPlaytestRedo
@onready var _btn_pt_reset: Button = $PlaytestHud/PlaytestToolbar/PTRowRight/BtnPlaytestReset
@onready var _btn_pt_solve: Button = $PlaytestHud/PlaytestToolbar/PTRowRight/BtnPlaytestSolve

@onready var _playtest_complete: Control = $PlaytestCompleteDialog
@onready var _pt_complete_title: Label = $PlaytestCompleteDialog/Card/VBox/PTCompleteTitle
@onready var _pt_complete_detail: Label = $PlaytestCompleteDialog/Card/VBox/PTCompleteDetail
@onready var _btn_pt_replay: Button = $PlaytestCompleteDialog/Card/VBox/BtnPlaytestReplay
@onready var _btn_pt_return_edit: Button = $PlaytestCompleteDialog/Card/VBox/BtnPlaytestReturnEdit

@onready var _modal_overlay: Control = $ModalOverlay
@onready var _modal_title: Label = $ModalOverlay/Card/VBox/ModalTitle
@onready var _modal_text: Label = $ModalOverlay/Card/VBox/ModalText
@onready var _modal_buttons: HBoxContainer = $ModalOverlay/Card/VBox/ModalButtons


func _ready() -> void:
	_init_dynamic_styles()
	_index_scene_controls()
	_sync_overflow_menu_labels()
	_connect_scene_signals()
	_setup_timers()
	_setup_web_upload_bridge()
	refresh_translations()
	hide()


func _init_dynamic_styles() -> void:
	_style_tool_active = StyleBoxFlat.new()
	_style_tool_active.bg_color = Color(0.91, 0.72, 0.29, 0.16)
	_style_tool_active.border_color = Color(0.91, 0.72, 0.29, 0.92)
	_style_tool_active.set_border_width_all(1)
	_style_tool_active.set_corner_radius_all(2)
	_style_tool_active.set_content_margin_all(8.0)

	_style_seg_active = StyleBoxFlat.new()
	_style_seg_active.bg_color = Color(0.91, 0.72, 0.29, 0.18)
	_style_seg_active.border_color = Color(0.91, 0.72, 0.29, 0.75)
	_style_seg_active.set_border_width_all(1)
	_style_seg_active.set_corner_radius_all(2)
	_style_seg_active.content_margin_left = 6.0
	_style_seg_active.content_margin_right = 6.0
	_style_seg_active.content_margin_top = 2.0
	_style_seg_active.content_margin_bottom = 2.0

	_style_seg_inactive = StyleBoxFlat.new()
	_style_seg_inactive.bg_color = Color(0, 0, 0, 0)
	_style_seg_inactive.set_border_width_all(0)
	_style_seg_inactive.set_corner_radius_all(2)
	_style_seg_inactive.content_margin_left = 6.0
	_style_seg_inactive.content_margin_right = 6.0
	_style_seg_inactive.content_margin_top = 2.0
	_style_seg_inactive.content_margin_bottom = 2.0

	_style_ghost_box = StyleBoxFlat.new()
	_style_ghost_box.bg_color = Color(0, 0, 0, 0)
	_style_ghost_box.set_border_width_all(0)
	_style_ghost_box.set_corner_radius_all(2)
	_style_ghost_box.set_content_margin_all(8.0)

	if _btn_solve_short != null and _btn_solve_short.has_theme_stylebox_override("normal"):
		_style_solve_idle = _btn_solve_short.get_theme_stylebox("normal")


func _index_scene_controls() -> void:
	for tool_id in TOOL_NAMES.keys():
		var btn_name: String = "BtnTool_%s" % str(TOOL_NAMES[tool_id])
		var btn: Button = _toolbox_container.get_node_or_null(btn_name) as Button
		if btn != null:
			_tool_buttons[tool_id] = btn

	_toolbox_items.clear()
	for child in _toolbox_container.get_children():
		if child is Control:
			_toolbox_items.append(child as Control)

	_view_preset_buttons.clear()
	for preset in ["U", "F", "R", "L", "B", "D"]:
		var vb: Button = _status_bar.get_node_or_null("StatusRow/BtnView%s" % preset) as Button
		if vb != null:
			_view_preset_buttons.append(vb)


func _sync_overflow_menu_labels() -> void:
	var labels: Array[String] = [
		tr("UI_EDITOR_NEW"),
		tr("UI_EDITOR_OPEN"),
		tr("UI_EDITOR_SAVE"),
		tr("UI_EDITOR_COPY"),
		tr("UI_EDITOR_PASTE"),
		tr("UI_EDITOR_SAVE_AS"),
	]
	if _top_overflow_menu.item_count != labels.size():
		_top_overflow_menu.clear()
		for i in labels.size():
			_top_overflow_menu.add_item(labels[i], i)
	else:
		for i in labels.size():
			_top_overflow_menu.set_item_text(i, labels[i])


func _connect_scene_signals() -> void:
	# Top bar
	_btn_back.pressed.connect(request_exit)
	_btn_new.pressed.connect(_on_new_pressed)
	_btn_open.pressed.connect(_on_open_pressed)
	_btn_save.pressed.connect(_on_save_pressed)
	_btn_save_as.pressed.connect(_on_save_as_pressed)
	_btn_paste.pressed.connect(func() -> void:
		_open_overlay_dialogs_hidden()
		_import_from_clipboard()
	)
	_btn_copy.pressed.connect(_on_export_text_pressed)
	_btn_top_overflow.pressed.connect(_on_overflow_pressed)
	_top_overflow_menu.id_pressed.connect(_on_overflow_menu_id)
	_btn_inspector_toggle.pressed.connect(_on_inspector_toggle_pressed)
	_btn_view3d.pressed.connect(_set_view_mode.bind(false))
	_btn_view2d.pressed.connect(_set_view_mode.bind(true))
	_btn_playtest.pressed.connect(_on_playtest_pressed)

	# Toolbox
	for tool_id in _tool_buttons.keys():
		(_tool_buttons[tool_id] as Button).pressed.connect(_on_tool_button_pressed.bind(int(tool_id)))
	_btn_labels_toggle.toggled.connect(_on_labels_toggle)

	# Inspector
	_spin_size.value_changed.connect(func(value: float) -> void:
		if not _syncing_ui:
			_request_resize(int(value))
	)
	_spin_par.value_changed.connect(func(value: float) -> void:
		if not _syncing_ui:
			_apply_meta_change("par", int(value), "")
	)
	_btn_solve_short.pressed.connect(_on_solver_start_pressed)

	# 2D view
	_btn_face_fill_wall.pressed.connect(_face_op.bind("fill_wall"))
	_btn_face_clear.pressed.connect(_face_op.bind("clear"))
	_net2d.cell_drag_started.connect(_on_net_cell_drag_started)
	_net2d.cell_dragged.connect(_on_net_cell_dragged)
	_net2d.cell_released.connect(_on_net_cell_released)
	_net2d.face_selected.connect(_on_net_face_selected)
	_net2d.expand_requested.connect(_on_net_expand_requested)

	# Status bar
	_status_light.mouse_entered.connect(_show_issues_popup)
	_status_light.mouse_exited.connect(_schedule_hide_issues_popup)
	_status_dot.mouse_entered.connect(_show_issues_popup)
	_status_dot.mouse_exited.connect(_schedule_hide_issues_popup)
	_issues_popup.mouse_entered.connect(_show_issues_popup)
	_issues_popup.mouse_exited.connect(_schedule_hide_issues_popup)
	for preset in ["U", "F", "R", "L", "B", "D"]:
		var vb: Button = _status_bar.get_node_or_null("StatusRow/BtnView%s" % preset) as Button
		if vb != null:
			vb.pressed.connect(func() -> void:
				_selected_face = CubeTopology.face_from_name(preset)
				if _rig != null:
					_rig.set_view_preset(preset, true)
				_sync_selected_face_ui()
				_refresh_expand_handles_3d()
			)

	# Playtest HUD & completion
	_btn_pt_return.pressed.connect(_return_to_edit_mode)
	_btn_pt_undo.pressed.connect(_playtest_undo)
	_btn_pt_redo.pressed.connect(_playtest_redo)
	_btn_pt_reset.pressed.connect(_playtest_reset)
	_btn_pt_solve.pressed.connect(_on_playtest_solve_pressed)
	_btn_pt_replay.pressed.connect(_playtest_reset)
	_btn_pt_return_edit.pressed.connect(_return_to_edit_mode)


func setup(
	save: SaveManager,
	sfx: SfxPlayer,
	rig: OrbitCameraRig,
	board_view: BoardView3D,
	solver_panel: SolverPanel
) -> void:
	_save = save
	_sfx = sfx
	_rig = rig
	_board_view = board_view
	_solver_panel = solver_panel
	_bridge = AlgorithmBridge.new()
	_store = CustomLevelStore.new()
	_history = EditorHistory.new()
	_preview_board = BoardState.new()
	_play_board = BoardState.new()
	if _overlay == null and _board_view != null:
		_overlay = BoardEditorOverlay3D.new()
		_overlay.name = "EditorOverlay"
		_board_view.add_child(_overlay)
		_overlay.set_editor_visible(false)
	if _rig != null:
		if not _rig.cell_clicked.is_connected(_on_rig_cell_clicked):
			_rig.cell_clicked.connect(_on_rig_cell_clicked)
		if not _rig.cell_hovered_raw.is_connected(_on_rig_cell_hovered_raw):
			_rig.cell_hovered_raw.connect(_on_rig_cell_hovered_raw)
		if not _rig.cell_right_clicked.is_connected(_on_rig_cell_right_clicked):
			_rig.cell_right_clicked.connect(_on_rig_cell_right_clicked)
		if _overlay != null and not _rig.camera_moved.is_connected(_overlay.update_face_visibility):
			_rig.camera_moved.connect(_overlay.update_face_visibility)
	if _board_view != null and not _board_view.animation_finished.is_connected(_on_board_animation_finished):
		_board_view.animation_finished.connect(_on_board_animation_finished)
	if _doc == null:
		_load_new_document(EditorDocument.create_empty(4, "wall", true), true)
	_refresh_all(true)
	refresh_translations()


func _setup_timers() -> void:
	if _autosave_timer == null:
		_autosave_timer = Timer.new()
		_autosave_timer.one_shot = true
		_autosave_timer.wait_time = AUTOSAVE_DEBOUNCE_SEC
		_autosave_timer.timeout.connect(_write_autosave)
		add_child(_autosave_timer)
	if _issues_popup_timer == null:
		_issues_popup_timer = Timer.new()
		_issues_popup_timer.one_shot = true
		_issues_popup_timer.wait_time = 0.18
		_issues_popup_timer.timeout.connect(_try_hide_issues_popup)
		add_child(_issues_popup_timer)
	if _toast_timer == null:
		_toast_timer = Timer.new()
		_toast_timer.one_shot = true
		_toast_timer.wait_time = 2.0
		_toast_timer.timeout.connect(func() -> void:
			if _toast_panel != null:
				_toast_panel.visible = false
		)
		add_child(_toast_timer)


# --- Public API ---

func is_playtesting() -> bool:
	return _playtesting


func is_active() -> bool:
	return _active


func is_dirty() -> bool:
	return _is_dirty()


func activate() -> void:
	if not _active:
		_active = true
		visible = true
		if _board_view != null:
			_board_view.deadlock_warning_enabled = false
		if _overlay != null:
			_overlay.set_editor_visible(true)
			if _rig != null:
				_overlay.update_face_visibility(_rig.get_camera_world_position())
		_playtesting = false
		_playtest_hud.visible = false
		_edit_chrome.visible = true
		_apply_rig_mode_for_tool()
		_apply_responsive_layout()
		_refresh_all(true)
		refresh_translations()
		_maybe_restore_autosave()
		_refresh_expand_handles_3d()


func deactivate() -> void:
	if not _active:
		return
	_stop_solver(false)
	_finish_autoplay()
	_active = false
	_playtesting = false
	_is_painting = false
	if _issues_popup != null:
		_issues_popup.visible = false
	if _toast_panel != null:
		_toast_panel.visible = false
	if _overlay != null:
		_overlay.set_editor_visible(false)
	_expand_handles_3d.clear()
	_expand_face_3d = -1
	_hover_expand_corner_3d = ""
	queue_redraw()
	if _board_view != null:
		_board_view.deadlock_warning_enabled = true
	if _solver_panel != null:
		_solver_panel.right_margin = 14.0
		_solver_panel.top_margin = 14.0
	hide()


func request_exit() -> void:
	_open_overlay_dialogs_hidden()
	if _is_dirty():
		_write_autosave()
	close_requested.emit()


func open_level_dict(level: Dictionary, path: String = "") -> void:
	_open_loaded_docs([EditorDocument.from_level_dict(level)], path, false, true)


func _open_parsed_result(parsed: Dictionary, raw_text: String, path: String, mark_clean: bool, fail_key: String) -> Dictionary:
	if not bool(parsed.get("ok", false)):
		_show_error(tr(fail_key) % str(parsed.get("error", "")))
		return parsed
	var docs: Array[EditorDocument] = []
	for lv in parsed.get("levels", []):
		if bool(lv.get("ok", false)):
			docs.append(EditorDocument.from_level_dict(lv))
	if docs.is_empty():
		_show_error(tr(fail_key) % "No valid levels")
		return {"ok": false, "error": "No valid levels"}
	_apply_unknown_fields_from_text(docs, raw_text)
	_open_loaded_docs(docs, path, bool(parsed.get("is_pack", false)), mark_clean)
	return {"ok": true, "levels": docs.size()}


func open_path(path: String) -> Dictionary:
	var loaded: Dictionary = _store.load_file(path)
	if not bool(loaded.get("ok", false)):
		_show_error(tr("UI_EDITOR_OPEN_FAIL") % str(loaded.get("error", "")))
		return loaded
	return _open_parsed_result(loaded, FileAccess.get_file_as_string(path), path, true, "UI_EDITOR_OPEN_FAIL")


func open_custom_entry(entry: Dictionary) -> void:
	var path: String = str(entry.get("path", ""))
	if path.is_empty():
		var lv: Dictionary = entry.get("level", {})
		if bool(lv.get("ok", false)):
			open_level_dict(lv)
		return
	var res: Dictionary = open_path(path)
	if not bool(res.get("ok", false)):
		return
	if bool(entry.get("is_pack", false)):
		var idx: int = clampi(int(entry.get("index", 1)) - 1, 0, _pack_docs.size() - 1)
		if idx != _pack_index:
			_pack_select(idx)


# --- Modal helpers ---

func _open_modal(title_text: String, text: String, buttons: Array) -> void:
	_modal_title.text = title_text
	_modal_text.text = text
	for c in _modal_buttons.get_children():
		c.queue_free()
	for i in buttons.size():
		var spec: Array = buttons[i]
		var label: String = str(spec[0])
		var cb: Callable = spec[1]
		var btn := Button.new()
		btn.text = label
		btn.custom_minimum_size = Vector2(88, 30)
		btn.focus_mode = Control.FOCUS_NONE
		if i == buttons.size() - 1:
			btn.add_theme_stylebox_override("normal", _style_seg_active)
			btn.add_theme_color_override("font_color", Color(0.98, 0.91, 0.72))
		btn.pressed.connect(func() -> void:
			_modal_overlay.visible = false
			cb.call()
		)
		_modal_buttons.add_child(btn)
	_modal_overlay.visible = true


func _close_modal() -> void:
	_modal_overlay.visible = false


# --- Localization ---

func refresh_translations() -> void:
	if _top_bar == null:
		return
	_btn_back.tooltip_text = tr("UI_EDITOR_BACK")
	_btn_new.text = tr("UI_EDITOR_NEW")
	_btn_open.text = tr("UI_EDITOR_OPEN")
	_btn_save.text = tr("UI_EDITOR_SAVE")
	_btn_save_as.text = tr("UI_EDITOR_SAVE_AS")
	_btn_copy.text = tr("UI_EDITOR_COPY")
	_btn_paste.text = tr("UI_EDITOR_PASTE")
	_btn_playtest.text = tr("UI_EDITOR_PLAYTEST_SHORT") if _is_portrait else tr("UI_EDITOR_PLAYTEST")
	_btn_playtest.tooltip_text = tr("UI_EDITOR_PLAYTEST_TIP")
	_btn_inspector_toggle.text = tr("UI_EDITOR_INSPECTOR")
	_btn_top_overflow.tooltip_text = tr("UI_EDITOR_MENU")
	_sync_overflow_menu_labels()

	_btn_labels_toggle.tooltip_text = tr("UI_EDITOR_LAYER_LABELS")

	_lbl_size.text = tr("UI_EDITOR_SIZE")
	_lbl_par.text = tr("UI_EDITOR_PAR")
	_btn_solve_short.tooltip_text = tr("UI_EDITOR_STOP") if _solver_running else tr("UI_EDITOR_SOLVE")

	_update_hover_coord_label()
	if _btn_face_fill_wall != null:
		_btn_face_fill_wall.text = tr("UI_EDITOR_FACE_FILL_WALL_SHORT")
		_btn_face_fill_wall.tooltip_text = tr("UI_EDITOR_FACE_FILL_WALL")
		_btn_face_clear.text = tr("UI_EDITOR_FACE_CLEAR_SHORT")
		_btn_face_clear.tooltip_text = tr("UI_EDITOR_FACE_CLEAR")
	_refresh_view_buttons()
	_refresh_tool_buttons()
	_refresh_layer_buttons()
	refresh_playtest_translations()
	if _net2d != null:
		_net2d.queue_redraw()
	if _doc != null:
		_update_title_label()
		_rebuild_issue_list()
		_update_stats_labels()


func refresh_playtest_translations() -> void:
	if _playtest_hud == null:
		return
	_playtest_title_label.text = tr("UI_EDITOR_PLAYTEST_TITLE")
	_btn_pt_return.text = tr("UI_EDITOR_RETURN_EDIT")
	_btn_pt_undo.tooltip_text = tr("UI_HUD_UNDO")
	_btn_pt_redo.tooltip_text = tr("UI_HUD_REDO")
	_btn_pt_reset.tooltip_text = tr("UI_HUD_RESET")
	_update_playtest_hud()
	_pt_complete_title.text = tr("UI_EDITOR_PT_COMPLETE_TITLE")
	_btn_pt_replay.text = tr("UI_EDITOR_PT_REPLAY")
	_btn_pt_return_edit.text = tr("UI_EDITOR_RETURN_EDIT")


# --- Responsive layout ---

func _apply_responsive_layout() -> void:
	if _top_bar == null:
		return
	var vp_size: Vector2 = get_viewport_rect().size if is_inside_tree() else Vector2(1152, 648)
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		vp_size = Vector2(1152, 648)
	_is_portrait = vp_size.y > vp_size.x
	if _is_portrait:
		_top_bar.offset_bottom = 42.0
		_file_group.visible = false
		_btn_top_overflow.visible = true
		_btn_inspector_toggle.visible = true
		_btn_playtest.custom_minimum_size = Vector2(62, 28)
		_btn_playtest.text = tr("UI_EDITOR_PLAYTEST_SHORT")
		_btn_view3d.custom_minimum_size = Vector2(36, 26)
		_btn_view2d.custom_minimum_size = Vector2(36, 26)
		_toolbox_panel.anchor_top = 1.0
		_toolbox_panel.anchor_bottom = 1.0
		_toolbox_panel.anchor_right = 1.0
		_toolbox_panel.offset_left = 0.0
		_toolbox_panel.offset_right = 0.0
		_toolbox_panel.offset_top = -58.0
		_toolbox_panel.offset_bottom = 0.0
		_toolbox_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		_toolbox_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_swap_toolbox_orientation(true)
		_status_bar.offset_top = -88.0
		_status_bar.offset_bottom = -58.0
		_update_hover_coord_label()
		for vb in _view_preset_buttons:
			vb.visible = false
		var card_w: float = minf(224.0, vp_size.x - 16.0)
		_inspector_panel.anchor_bottom = 0.0
		_inspector_panel.offset_left = -card_w - 8.0
		_inspector_panel.offset_right = -8.0
		_inspector_panel.offset_top = 48.0
		_inspector_panel.offset_bottom = 0.0
		_inspector_panel.grow_vertical = Control.GROW_DIRECTION_END
		_inspector_panel.visible = _inspector_open_portrait
		_fit_issues_popup()
		_view2d_panel.offset_left = 4.0
		_view2d_panel.offset_right = -4.0
		_view2d_panel.offset_top = 44.0
		_view2d_panel.offset_bottom = -90.0
	else:
		_top_bar.offset_bottom = 44.0
		_file_group.visible = true
		_btn_top_overflow.visible = false
		_btn_inspector_toggle.visible = false
		_btn_playtest.custom_minimum_size = Vector2(82, 30)
		_btn_playtest.text = tr("UI_EDITOR_PLAYTEST")
		_btn_view3d.custom_minimum_size = Vector2(38, 28)
		_btn_view2d.custom_minimum_size = Vector2(38, 28)
		_toolbox_panel.anchor_top = 0.0
		_toolbox_panel.anchor_bottom = 1.0
		_toolbox_panel.anchor_right = 0.0
		_toolbox_panel.offset_left = 8.0
		_toolbox_panel.offset_right = 62.0
		_toolbox_panel.offset_top = 52.0
		_toolbox_panel.offset_bottom = -40.0
		_toolbox_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_toolbox_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		_swap_toolbox_orientation(false)
		_status_bar.offset_top = -32.0
		_status_bar.offset_bottom = 0.0
		_update_hover_coord_label()
		for vb in _view_preset_buttons:
			vb.visible = true
		_inspector_panel.anchor_bottom = 0.0
		_inspector_panel.offset_left = -224.0
		_inspector_panel.offset_right = -8.0
		_inspector_panel.offset_top = 52.0
		_inspector_panel.offset_bottom = 0.0
		_inspector_panel.grow_vertical = Control.GROW_DIRECTION_END
		_inspector_panel.visible = true
		_fit_issues_popup()
		_view2d_panel.offset_left = 68.0
		_view2d_panel.offset_right = -232.0
		_view2d_panel.offset_top = 52.0
		_view2d_panel.offset_bottom = -40.0
	_refresh_tool_buttons()
	_update_solver_panel_margins()
	_layout_playtest_hud()


func _layout_playtest_hud() -> void:
	if _playtest_toolbar == null:
		return
	var buttons: Array[Button] = [_btn_pt_reset, _btn_pt_undo, _btn_pt_redo, _btn_pt_solve]
	if _is_portrait:
		_playtest_toolbar.anchor_left = 0.0
		_playtest_toolbar.anchor_right = 1.0
		_playtest_toolbar.anchor_top = 1.0
		_playtest_toolbar.anchor_bottom = 1.0
		_playtest_toolbar.offset_left = 14.0
		_playtest_toolbar.offset_right = -14.0
		_playtest_toolbar.offset_top = -74.0
		_playtest_toolbar.offset_bottom = -16.0
		_playtest_toolbar.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_playtest_toolbar.grow_vertical = Control.GROW_DIRECTION_BEGIN
		for btn in buttons:
			btn.custom_minimum_size = Vector2(48, 48)
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	else:
		_playtest_toolbar.anchor_left = 1.0
		_playtest_toolbar.anchor_right = 1.0
		_playtest_toolbar.anchor_top = 1.0
		_playtest_toolbar.anchor_bottom = 1.0
		_playtest_toolbar.offset_left = -222.0
		_playtest_toolbar.offset_right = -18.0
		_playtest_toolbar.offset_top = -62.0
		_playtest_toolbar.offset_bottom = -14.0
		_playtest_toolbar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_playtest_toolbar.grow_vertical = Control.GROW_DIRECTION_BEGIN
		for btn in buttons:
			btn.custom_minimum_size = Vector2(40, 40)
			btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER


func _update_solver_panel_margins() -> void:
	if _solver_panel == null or not _active:
		return
	_solver_panel.right_margin = 8.0
	var top: float = 48.0
	if _inspector_panel != null and _inspector_panel.visible:
		top = _inspector_panel.offset_top + _inspector_panel.get_combined_minimum_size().y + 8.0
	_solver_panel.top_margin = top


func _swap_toolbox_orientation(horizontal: bool) -> void:
	if (_toolbox_container is HBoxContainer) == horizontal:
		return
	for item in _toolbox_items:
		if item.get_parent() == _toolbox_container:
			_toolbox_container.remove_child(item)
	var old_container: BoxContainer = _toolbox_container
	_toolbox_container = HBoxContainer.new() if horizontal else VBoxContainer.new()
	_toolbox_container.name = "ToolboxContainer"
	_toolbox_container.add_theme_constant_override("separation", 4 if horizontal else 3)
	_toolbox_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_toolbox_scroll.add_child(_toolbox_container)
	old_container.queue_free()
	for item in _toolbox_items:
		_toolbox_container.add_child(item)
		if item is Button:
			(item as Button).custom_minimum_size = Vector2(40, 40)
			(item as Button).size_flags_horizontal = Control.SIZE_SHRINK_CENTER


func update_layout(vp_size: Vector2 = Vector2.ZERO) -> void:
	_apply_responsive_layout()
	if _solver_panel != null and _active:
		_solver_panel.update_layout(vp_size if vp_size != Vector2.ZERO else get_viewport_rect().size)


func _on_inspector_toggle_pressed() -> void:
	_inspector_open_portrait = not _inspector_open_portrait
	_inspector_panel.visible = _inspector_open_portrait if _is_portrait else true


func _on_overflow_pressed() -> void:
	_top_overflow_menu.position = Vector2i(
		int(_btn_top_overflow.global_position.x),
		int(_btn_top_overflow.global_position.y + _btn_top_overflow.size.y)
	)
	_top_overflow_menu.popup()


func _on_overflow_menu_id(id: int) -> void:
	match id:
		0: _on_new_pressed()
		1: _on_open_pressed()
		2: _on_save_pressed()
		3:
			_open_overlay_dialogs_hidden()
			_on_export_text_pressed()
		4:
			_open_overlay_dialogs_hidden()
			_import_from_clipboard()
		5: _on_save_as_pressed()


# --- Document lifecycle ---

func _load_new_document(doc: EditorDocument, mark_clean: bool) -> void:
	_is_pack = false
	_pack_docs.clear()
	_pack_saved_states.clear()
	_pack_index = 0
	_current_path = ""
	_doc = doc
	if _history == null:
		_history = EditorHistory.new()
	else:
		_history.clear()
	_saved_state = _doc.capture_state() if mark_clean else {}
	_selected_cell = Vector3i(-1, -1, -1)
	_solver_result = {}
	_stop_solver(true)
	if _rig != null:
		_rig.set_board_size(_doc.size)
		_rig.set_view_preset("Iso", false)
	if _top_bar != null:
		_sync_all_ui_from_doc()
		_refresh_all(true)
		_update_title_label()


func _open_loaded_docs(docs: Array[EditorDocument], path: String, is_pack: bool, mark_clean: bool) -> void:
	_stop_solver(true)
	_solver_result = {}
	_is_pack = is_pack or docs.size() > 1
	_pack_docs = docs
	_pack_index = 0
	_current_path = path
	_doc = docs[0] if not docs.is_empty() else null
	if _doc == null:
		_doc = EditorDocument.create_empty(4, "wall", true)
		_pack_docs = [_doc]
		_is_pack = false
	_history.clear()
	_pack_saved_states.clear()
	if mark_clean:
		_saved_state = _doc.capture_state()
		for d in _pack_docs:
			_pack_saved_states.append(d.capture_state())
	else:
		_saved_state = {}
	_selected_cell = Vector3i(-1, -1, -1)
	_pending_confirm_action = ""
	if _rig != null:
		_rig.set_board_size(_doc.size)
		_rig.set_view_preset("Iso", false)
	_sync_all_ui_from_doc()
	_refresh_all(true)
	_update_title_label()


func _convert_to_pack() -> void:
	if _is_pack:
		return
	_is_pack = true
	_pack_docs = [_doc.copy()]
	_pack_index = 0
	_pack_saved_states = []
	if not _saved_state.is_empty():
		_pack_saved_states.append(_saved_state.duplicate())
	else:
		_pack_saved_states.append(_doc.capture_state())
	_update_title_label()


func _pack_select(index: int) -> void:
	if index < 0 or index >= _pack_docs.size() or index == _pack_index:
		return
	_pack_index = index
	_doc = _pack_docs[index]
	_history.clear()
	if _rig != null:
		_rig.set_board_size(_doc.size)
	_selected_cell = Vector3i(-1, -1, -1)
	_solver_result = {}
	_stop_solver(true)
	_sync_all_ui_from_doc()
	_refresh_all(true)
	_update_title_label()


func _pack_add() -> void:
	if not _is_pack:
		return
	var nd: EditorDocument = EditorDocument.create_empty(_doc.size, "wall", true)
	nd.pack = _doc.pack
	_pack_docs.append(nd)
	_pack_saved_states.append({})
	_pack_index = _pack_docs.size() - 1
	_doc = nd
	_history.clear()
	_sync_all_ui_from_doc()
	_refresh_all(true)
	_update_title_label()


func _pack_duplicate() -> void:
	if not _is_pack or _doc == null:
		return
	var dup: EditorDocument = _doc.copy()
	dup.id = EditorDocument.generate_id()
	dup.title = (_doc.title + " Copy").strip_edges()
	_pack_docs.insert(_pack_index + 1, dup)
	_pack_saved_states.insert(_pack_index + 1, {})
	_pack_index += 1
	_doc = dup
	_history.clear()
	_sync_all_ui_from_doc()
	_refresh_all(true)
	_update_title_label()


func _pack_delete() -> void:
	if not _is_pack or _pack_docs.size() <= 1:
		return
	_pack_docs.remove_at(_pack_index)
	if _pack_index < _pack_saved_states.size():
		_pack_saved_states.remove_at(_pack_index)
	_pack_index = clampi(_pack_index, 0, _pack_docs.size() - 1)
	_doc = _pack_docs[_pack_index]
	_history.clear()
	_sync_all_ui_from_doc()
	_refresh_all(true)
	_update_title_label()


func _pack_move(delta: int) -> void:
	if not _is_pack:
		return
	var target: int = _pack_index + delta
	if target < 0 or target >= _pack_docs.size():
		return
	var d: EditorDocument = _pack_docs[_pack_index]
	_pack_docs.remove_at(_pack_index)
	_pack_docs.insert(target, d)
	if _pack_index < _pack_saved_states.size() and target < _pack_saved_states.size():
		var s: Dictionary = _pack_saved_states[_pack_index]
		_pack_saved_states.remove_at(_pack_index)
		_pack_saved_states.insert(target, s)
	_pack_index = target
	_update_title_label()


func _capture_current_pack_states() -> void:
	if _is_pack:
		_pack_saved_states.clear()
		for d in _pack_docs:
			_pack_saved_states.append(d.capture_state())


func _is_dirty() -> bool:
	if _doc == null:
		return false
	if _is_pack:
		if _pack_saved_states.size() != _pack_docs.size():
			return true
		for i in _pack_docs.size():
			if not EditorHistory.states_equal(_pack_docs[i].capture_state(), _pack_saved_states[i]):
				return true
		return false
	if _saved_state.is_empty():
		return true
	return not EditorHistory.states_equal(_doc.capture_state(), _saved_state)


func _update_title_label() -> void:
	if _title_label == null or _doc == null:
		return
	var base: String = _doc.title.strip_edges()
	if base.is_empty():
		base = tr("UI_EDITOR_UNTITLED")
	var prefix: String = "[%d/%d] " % [_pack_index + 1, _pack_docs.size()] if _is_pack else ""
	var suffix: String = "  •" if _is_dirty() else ""
	_title_label.text = prefix + base + suffix


# --- UI <-> Document sync ---

func _sync_all_ui_from_doc() -> void:
	if _doc == null:
		return
	_syncing_ui = true
	_spin_par.value = _doc.par
	_spin_size.value = _doc.size
	_syncing_ui = false
	_refresh_size_controls()


func _refresh_size_controls() -> void:
	if _spin_size == null:
		return
	var allowed: bool = _doc != null and _doc.can_resize()
	_spin_size.editable = true
	_spin_size.modulate = Color.WHITE
	_spin_size.mouse_filter = Control.MOUSE_FILTER_STOP if allowed else Control.MOUSE_FILTER_IGNORE
	_spin_size.focus_mode = Control.FOCUS_ALL if allowed else Control.FOCUS_NONE
	if not allowed:
		_spin_size.release_focus()
	var value_color := Color(0.91, 0.93, 0.96, 1.0) if allowed else Color(0.78, 0.82, 0.88, 1.0)
	_spin_size.add_theme_color_override("font_uneditable_color", value_color)
	var line_edit: LineEdit = _spin_size.get_line_edit()
	if line_edit != null:
		line_edit.editable = true
		line_edit.mouse_filter = Control.MOUSE_FILTER_STOP if allowed else Control.MOUSE_FILTER_IGNORE
		line_edit.focus_mode = Control.FOCUS_ALL if allowed else Control.FOCUS_NONE
		if not allowed:
			line_edit.release_focus()
		line_edit.add_theme_color_override("font_color", value_color)
		line_edit.add_theme_color_override("font_uneditable_color", value_color)


func _apply_meta_change(key: String, value: Variant, merge_key: String) -> void:
	if _doc == null:
		return
	var changed: bool = _history.execute(_doc, func() -> void:
		_doc.set_meta_value(key, value)
	, merge_key)
	if changed:
		_after_edit(false)


func _after_edit(rebind_board: bool) -> void:
	if _solver_running:
		_stop_solver(true)
	if _rig != null and _doc != null and _rig.board_size != _doc.size:
		_rig.set_board_size(_doc.size, true)
	_solver_result = {}
	_update_solver_buttons()
	if rebind_board:
		_refresh_preview_and_view()
	else:
		_refresh_net2d()
		_apply_extension_preview()
	_refresh_validation()
	_update_title_label()
	_refresh_size_controls()
	_refresh_expand_handles_3d()
	if _autosave_timer != null:
		_autosave_timer.start()


func _refresh_all(rebind_board: bool) -> void:
	if _doc == null:
		return
	if rebind_board:
		_refresh_preview_and_view()
	_refresh_validation()
	_refresh_net2d()
	_update_title_label()
	if _overlay != null:
		_overlay.set_editor_visible(_active and not _playtesting)
	_refresh_size_controls()
	_refresh_expand_handles_3d()


func _refresh_preview_and_view() -> void:
	if _doc == null or _playtesting or _board_view == null:
		return
	var lv: Dictionary = _doc.to_level_dict()
	if _preview_board.load_level(lv):
		_board_view.bind_board(_preview_board)
	if _overlay != null:
		_overlay.build_for_size(_doc.size)
		_overlay.set_labels_visible(_show_labels)
		if _rig != null:
			_overlay.update_face_visibility(_rig.get_camera_world_position())
		_apply_selection_to_overlay()
		_apply_extension_preview()
	_refresh_ghost()


func _refresh_net2d() -> void:
	if _net2d == null:
		return
	_net2d.bind_document(_doc)
	_net2d.set_selected_cell(_selected_cell)
	_net2d.set_selected_face(_selected_face)


func _sync_selected_face_ui() -> void:
	if _net2d != null:
		_net2d.set_selected_face(_selected_face)


func _refresh_validation() -> void:
	if _doc == null:
		return
	_validation_issues = _doc.validate(_bridge, true)
	_rebuild_issue_list()
	_update_stats_labels()


func _localized_issue_message(issue: Dictionary) -> String:
	var code: String = str(issue.get("code", ""))
	if ISSUE_MESSAGE_KEYS.has(code):
		return tr(str(ISSUE_MESSAGE_KEYS[code]))
	return str(issue.get("message", ""))


func _make_issue_card_style(accent: Color, hovered: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.16 if hovered else 0.09)
	sb.border_color = accent
	sb.border_width_left = 3
	sb.border_width_top = 1 if hovered else 0
	sb.border_width_right = 1 if hovered else 0
	sb.border_width_bottom = 1 if hovered else 0
	sb.set_corner_radius_all(2)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 6.0
	sb.content_margin_top = 5.0
	sb.content_margin_bottom = 5.0
	return sb


func _rebuild_issue_list() -> void:
	if _issues_list == null:
		return
	for c in _issues_list.get_children():
		_issues_list.remove_child(c)
		c.queue_free()
	for issue in _validation_issues:
		var level: String = str(issue.get("level", "info"))
		if level == EditorDocument.LEVEL_INFO:
			continue
		var accent: Color = LEVEL_COLORS.get(level, COL_TEXT)
		var cell: Vector3i = issue.get("cell", Vector3i(-1, -1, -1))
		var loc: String = ""
		if cell.x >= 0:
			loc = "  ·  %s(%d,%d)" % [CubeTopology.face_to_name(cell.x), cell.y + 1, cell.z + 1]
		var msg_text: String = _localized_issue_message(issue) + loc

		if cell.x >= 0:
			var btn := Button.new()
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			btn.focus_mode = Control.FOCUS_NONE
			btn.add_theme_font_size_override("font_size", 11)
			btn.add_theme_color_override("font_color", COL_TEXT)
			btn.add_theme_color_override("font_hover_color", Color.WHITE)
			btn.add_theme_stylebox_override("normal", _make_issue_card_style(accent, false))
			btn.add_theme_stylebox_override("hover", _make_issue_card_style(accent, true))
			btn.add_theme_stylebox_override("pressed", _make_issue_card_style(accent, true))
			btn.text = msg_text
			btn.tooltip_text = tr("UI_EDITOR_ISSUE_FOCUS")
			btn.pressed.connect(_focus_issue.bind(issue))
			_issues_list.add_child(btn)
		else:
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", _make_issue_card_style(accent, false))
			var lbl := Label.new()
			lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			lbl.add_theme_font_size_override("font_size", 11)
			lbl.add_theme_color_override("font_color", COL_TEXT)
			lbl.text = msg_text
			card.add_child(lbl)
			_issues_list.add_child(card)

	if _issues_list.get_child_count() == 0 and _issues_popup != null:
		_issues_popup.visible = false
	_fit_issues_popup()


func _fit_issues_popup() -> void:
	if _issues_popup == null or _issues_list == null:
		return
	var popup_w: float = 260.0
	if _is_portrait and is_inside_tree():
		var vp_w: float = get_viewport_rect().size.x
		if vp_w > 0.0:
			popup_w = minf(260.0, vp_w - 16.0)
	var bottom_y: float = -94.0 if _is_portrait else -38.0
	_issues_popup.custom_minimum_size = Vector2(popup_w, 0.0)
	_issues_list.custom_minimum_size = Vector2(popup_w - 16.0, 0.0)
	_issues_popup.offset_right = -8.0
	_issues_popup.offset_left = -popup_w - 8.0
	_issues_popup.offset_bottom = bottom_y
	_issues_popup.offset_top = bottom_y
	var min_h: float = 0.0
	for c in _issues_list.get_children():
		if c is Control:
			min_h += (c as Control).get_combined_minimum_size().y
	var count: int = _issues_list.get_child_count()
	if count > 1:
		min_h += float(count - 1) * 5.0
	# Add PanelContainer top+bottom padding (8+8=16)
	_issues_popup.offset_top = bottom_y - (min_h + 16.0)


func _show_issues_popup() -> void:
	if _issues_popup_timer != null:
		_issues_popup_timer.stop()
	if (
		_issues_popup != null
		and _active
		and not _playtesting
		and _issues_list != null
		and _issues_list.get_child_count() > 0
	):
		_issues_popup.visible = true
		call_deferred("_refresh_issues_popup_height")


func _refresh_issues_popup_height() -> void:
	if _issues_popup == null or not _issues_popup.visible:
		return
	var bottom_y: float = -94.0 if _is_portrait else -38.0
	var popup_w: float = _issues_popup.custom_minimum_size.x
	var h: float = _issues_popup.get_combined_minimum_size().y
	_issues_popup.offset_right = -8.0
	_issues_popup.offset_left = -popup_w - 8.0
	_issues_popup.offset_bottom = bottom_y
	_issues_popup.offset_top = bottom_y - h


func _schedule_hide_issues_popup() -> void:
	if _issues_popup_timer != null:
		_issues_popup_timer.start()


func _try_hide_issues_popup() -> void:
	if _issues_popup == null or not _issues_popup.visible:
		return
	var mp: Vector2 = get_viewport().get_mouse_position()
	var over_status: bool = (
		(_status_light != null and _status_light.get_global_rect().grow(6.0).has_point(mp))
		or (_status_dot != null and _status_dot.get_global_rect().grow(6.0).has_point(mp))
	)
	var over_popup: bool = _issues_popup.get_global_rect().grow(4.0).has_point(mp)
	if not over_status and not over_popup:
		_issues_popup.visible = false


func _update_stats_labels() -> void:
	if _doc == null:
		return
	var sev: String = EditorDocument.severity(_validation_issues)
	var status_col: Color = COL_ERR if sev == EditorDocument.LEVEL_ERROR else (
		COL_WARN if sev in [EditorDocument.LEVEL_STRICT, EditorDocument.LEVEL_WARNING] else COL_OK
	)
	_status_light.text = _severity_text(sev)
	_status_light.add_theme_color_override("font_color", status_col)
	_status_dot.color = status_col


func _severity_text(sev: String) -> String:
	match sev:
		EditorDocument.LEVEL_ERROR: return tr("UI_EDITOR_VALID_ERROR")
		EditorDocument.LEVEL_STRICT: return tr("UI_EDITOR_VALID_STRICT")
		EditorDocument.LEVEL_WARNING: return tr("UI_EDITOR_VALID_WARNING")
	return tr("UI_EDITOR_VALID_OK")


func _update_hover_coord_label() -> void:
	if _coord_label == null:
		return
	var show_coord: bool = (not _is_portrait) and _hover_cell.x >= 0
	_coord_label.visible = show_coord
	if _coord_sep != null:
		_coord_sep.visible = show_coord
	if show_coord:
		_coord_label.text = "%s(%d,%d)" % [
			CubeTopology.face_to_name(_hover_cell.x), _hover_cell.y + 1, _hover_cell.z + 1
		]
	else:
		_coord_label.text = ""


func _refresh_tool_buttons() -> void:
	for tool_id in _tool_buttons.keys():
		var btn: Button = _tool_buttons[tool_id]
		var active: bool = int(tool_id) == _tool
		btn.add_theme_stylebox_override("normal", _style_tool_active if active else _style_ghost_box)
		btn.add_theme_color_override("icon_normal_color", COL_GOLD if active else Color(0.84, 0.87, 0.92, 0.85))
		var hint: String = str(TOOL_SHORTCUT_HINTS.get(int(tool_id), ""))
		if int(tool_id) == Tool.PUSHER:
			btn.tooltip_text = "%s %s (%s)" % [tr("UI_EDITOR_TOOL_PUSHER"), DIR_ARROWS[_pusher_dir], hint]
		else:
			btn.tooltip_text = "%s (%s)" % [tr(str(TOOL_KEYS[int(tool_id)])), hint]


func _refresh_layer_buttons() -> void:
	_btn_labels_toggle.add_theme_stylebox_override("normal", _style_tool_active if _show_labels else _style_ghost_box)
	_btn_labels_toggle.add_theme_color_override(
		"icon_normal_color", COL_GOLD if _show_labels else Color(0.65, 0.69, 0.76, 0.72)
	)


func _refresh_view_buttons() -> void:
	_btn_view3d.add_theme_stylebox_override("normal", _style_seg_inactive if _view_2d else _style_seg_active)
	_btn_view2d.add_theme_stylebox_override("normal", _style_seg_active if _view_2d else _style_seg_inactive)
	_btn_view3d.add_theme_color_override("font_color", COL_MUTED if _view_2d else COL_GOLD)
	_btn_view3d.add_theme_color_override("icon_normal_color", COL_MUTED if _view_2d else COL_GOLD)
	_btn_view2d.add_theme_color_override("font_color", COL_GOLD if _view_2d else COL_MUTED)
	_btn_view2d.add_theme_color_override("icon_normal_color", COL_GOLD if _view_2d else COL_MUTED)


# --- Selection / inspector ---

func _select_cell(cell: Vector3i) -> void:
	if _doc != null and cell.x >= 0 and not _doc.in_bounds(cell.x, cell.y, cell.z):
		cell = Vector3i(-1, -1, -1)
	_selected_cell = cell
	if cell.x >= 0:
		_selected_face = cell.x
	_apply_selection_to_overlay()
	if _net2d != null:
		_net2d.set_selected_cell(cell)
		_net2d.set_selected_face(_selected_face)
	_apply_extension_preview()
	_refresh_expand_handles_3d()


func _apply_selection_to_overlay() -> void:
	if _overlay == null or _doc == null:
		return
	if _selected_cell.x < 0:
		_overlay.set_selected_cell(Vector3i(-1, -1, -1))
		return
	var v: int = _doc.get_cell(_selected_cell.x, _selected_cell.y, _selected_cell.z)
	var lift: float = 0.03
	if v == EditorDocument.CELL_WALL or v == EditorDocument.CELL_CRATE or EditorDocument.is_pusher_value(v):
		lift = 1.035
	_overlay.set_selected_cell(_selected_cell, lift)


func _apply_extension_preview() -> void:
	if _overlay == null or _doc == null:
		return
	if _selected_cell.x < 0:
		_overlay.set_extension_preview([], Vector3i(-1, -1, -1))
		return
	var v: int = _doc.get_cell(_selected_cell.x, _selected_cell.y, _selected_cell.z)
	if not EditorDocument.is_pusher_value(v):
		_overlay.set_extension_preview([], Vector3i(-1, -1, -1))
		return
	_overlay.set_extension_preview(_doc.extension_path(_selected_cell), Vector3i(-1, -1, -1))


func _focus_cell(cell: Vector3i, color: Color = COL_GOLD) -> void:
	if _doc == null or cell.x < 0 or not _doc.in_bounds(cell.x, cell.y, cell.z):
		return
	_select_cell(cell)
	if _rig != null:
		_rig.set_view_preset(CubeTopology.FACE_NAMES[cell.x], true)
	if _overlay != null:
		_overlay.flash_cell(cell, color)


func _focus_issue(issue: Dictionary) -> void:
	var cell: Vector3i = issue.get("cell", Vector3i(-1, -1, -1))
	if cell.x < 0:
		return
	var level: String = str(issue.get("level", "warning"))
	_focus_cell(cell, LEVEL_COLORS.get(level, COL_GOLD))


# --- Tool modes / camera rig ---

func _set_tool(tool_id: int) -> void:
	_tool = tool_id
	_is_painting = false
	if _tool == Tool.VIEW:
		_selected_cell = Vector3i(-1, -1, -1)
		_apply_selection_to_overlay()
		_apply_extension_preview()
		if _net2d != null:
			_net2d.set_selected_cell(_selected_cell)
	_refresh_tool_buttons()
	_apply_rig_mode_for_tool()
	_refresh_ghost()


func _on_tool_button_pressed(tool_id: int) -> void:
	if _sfx != null:
		_sfx.play_ui_click()
	_set_tool(tool_id)


func _rotate_pusher_dir(delta: int) -> void:
	_pusher_dir = posmod(_pusher_dir + delta, 4)
	_refresh_tool_buttons()
	_refresh_ghost()


func _apply_rig_mode_for_tool() -> void:
	if _rig == null:
		return
	if _playtesting:
		_rig.lmb_orbit_enabled = true
		_rig.lmb_click_enabled = true
		_rig.rmb_orbit_enabled = false
		_rig.mmb_orbit_enabled = false
		_rig.hover_include_empty = false
		_rig.context_click_enabled = false
		_rig.touch_orbit_enabled = true
		return
	_rig.rmb_orbit_enabled = true
	_rig.mmb_orbit_enabled = true
	_rig.hover_include_empty = true
	_rig.context_click_enabled = _tool != Tool.VIEW
	if _tool == Tool.VIEW:
		_rig.lmb_orbit_enabled = true
		_rig.lmb_click_enabled = true
		_rig.touch_orbit_enabled = true
	else:
		_rig.lmb_orbit_enabled = false
		_rig.lmb_click_enabled = false
		_rig.touch_orbit_enabled = false


# --- Input handling ---

func _input(event: InputEvent) -> void:
	if not _active or _doc == null:
		return
	if _modal_overlay != null and _modal_overlay.visible:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_close_modal()
			_reset_size_spin()
			get_viewport().set_input_as_handled()
		return
	if _playtest_complete != null and _playtest_complete.visible:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_return_to_edit_mode()
			get_viewport().set_input_as_handled()
		return
	if _playtesting:
		_input_playtest(event)
		return
	if not _view_2d:
		_update_expand_hover_3d(event)
	_input_editing(event)


func _text_field_focused() -> bool:
	var focus: Control = get_viewport().gui_get_focus_owner()
	return focus is LineEdit or focus is TextEdit or focus is SpinBox


func _mouse_over_ui() -> bool:
	if _view_2d:
		return true
	var hovered: Control = get_viewport().gui_get_hovered_control()
	return hovered != null and hovered != self and hovered != _edit_chrome


func _input_editing(event: InputEvent) -> void:
	if event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if not key.pressed or key.echo:
			return
		var ctrl: bool = key.ctrl_pressed or key.meta_pressed
		if ctrl and key.keycode == KEY_Z:
			if key.shift_pressed:
				_do_redo()
			else:
				_do_undo()
			get_viewport().set_input_as_handled()
			return
		if ctrl and key.keycode == KEY_Y:
			_do_redo()
			get_viewport().set_input_as_handled()
			return
		if ctrl and key.keycode == KEY_S:
			if key.shift_pressed:
				_on_save_as_pressed()
			else:
				_save_current()
			get_viewport().set_input_as_handled()
			return
		if key.keycode == KEY_F5 or (ctrl and key.keycode == KEY_P):
			_enter_playtest()
			get_viewport().set_input_as_handled()
			return
		if key.keycode == KEY_ESCAPE:
			if _is_painting:
				_is_painting = false
			else:
				_set_tool(Tool.VIEW)
			get_viewport().set_input_as_handled()
			return
		if _text_field_focused():
			return
		match key.keycode:
			KEY_1: _set_tool(Tool.VIEW); get_viewport().set_input_as_handled()
			KEY_2: _set_tool(Tool.ERASE); get_viewport().set_input_as_handled()
			KEY_3: _set_tool(Tool.WALL); get_viewport().set_input_as_handled()
			KEY_4: _set_tool(Tool.CRATE); get_viewport().set_input_as_handled()
			KEY_5: _set_tool(Tool.TARGET); get_viewport().set_input_as_handled()
			KEY_6: _set_tool(Tool.PUSHER); get_viewport().set_input_as_handled()
			KEY_Q:
				if _tool == Tool.PUSHER:
					_rotate_pusher_dir(-1)
					get_viewport().set_input_as_handled()
			KEY_E:
				if _tool == Tool.PUSHER:
					_rotate_pusher_dir(1)
					get_viewport().set_input_as_handled()
			KEY_DELETE, KEY_BACKSPACE:
				if _selected_cell.x >= 0:
					_apply_erase_at(_selected_cell, "")
					get_viewport().set_input_as_handled()
		return

	if _view_2d:
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var corner: String = _expand_handle_at_3d(mb.position)
				if not corner.is_empty():
					_expand_toward(corner, _expand_face_3d)
					get_viewport().set_input_as_handled()
					return
				if _tool == Tool.VIEW or _mouse_over_ui():
					return
				var cell: Vector3i = _rig.raycast_cell_screen(mb.position, true)
				if cell.x < 0:
					return
				_begin_stroke()
				_paint_shift = mb.shift_pressed
				_is_painting = true
				_last_paint_cell = cell
				_apply_tool_at(cell, _stroke_merge_key, _paint_shift, true)
				get_viewport().set_input_as_handled()
			elif _is_painting:
				_end_stroke()
				get_viewport().set_input_as_handled()
		elif mb.pressed and mb.shift_pressed and (
			mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN
		):
			if _tool == Tool.PUSHER:
				_rotate_pusher_dir(-1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1)
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _is_painting:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if not (mm.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_end_stroke()
			return
		var cell: Vector3i = _rig.raycast_cell_screen(mm.position, true)
		if cell.x >= 0 and cell != _last_paint_cell:
			_last_paint_cell = cell
			_apply_tool_at(cell, _stroke_merge_key, _paint_shift, true)
		get_viewport().set_input_as_handled()


func _input_playtest(event: InputEvent) -> void:
	if event is InputEventKey:
		var key: InputEventKey = event as InputEventKey
		if not key.pressed or key.echo:
			return
		var ctrl: bool = key.ctrl_pressed or key.meta_pressed
		if key.keycode == KEY_ESCAPE or key.keycode == KEY_F5 or (ctrl and key.keycode == KEY_P):
			if _playtest_complete.visible:
				_playtest_complete.visible = false
			_return_to_edit_mode()
			get_viewport().set_input_as_handled()
			return
		if ctrl and key.keycode == KEY_Z:
			_playtest_undo()
			get_viewport().set_input_as_handled()
		elif ctrl and key.keycode == KEY_Y:
			_playtest_redo()
			get_viewport().set_input_as_handled()


func _begin_stroke() -> void:
	_stroke_id += 1
	_stroke_merge_key = "stroke:%d" % _stroke_id


func _end_stroke() -> void:
	_is_painting = false
	_last_paint_cell = Vector3i(-1, -1, -1)
	_paint_shift = false
	_stroke_merge_key = ""


func _on_rig_cell_clicked(face: int, row: int, col: int) -> void:
	if not _active or _doc == null:
		return
	var cell := Vector3i(face, row, col)
	if _playtesting:
		if cell.x >= 0:
			_on_playtest_cell_clicked(face, row, col)
		else:
			_clear_playtest_crate_selection()
		return
	if _view_2d or face < 0:
		return
	if _tool == Tool.VIEW:
		_selected_face = face
		_sync_selected_face_ui()
		_refresh_expand_handles_3d()
		return
	_begin_stroke()
	_apply_tool_at(cell, _stroke_merge_key, false, true)
	_end_stroke()


func _on_rig_cell_hovered_raw(face: int, row: int, col: int) -> void:
	if not _active or _doc == null:
		return
	if _playtesting:
		_update_playtest_hover(face, row, col)
		return
	var cell := Vector3i(face, row, col)
	_hover_cell = cell
	_update_hover_coord_label()
	_refresh_ghost()
	if _net2d != null and not _view_2d:
		_net2d.set_hovered_cell(cell)


func _on_rig_cell_right_clicked(face: int, row: int, col: int) -> void:
	if not _active or _doc == null or _playtesting or _view_2d or face < 0 or _tool == Tool.VIEW:
		return
	_begin_stroke()
	_apply_erase_at(Vector3i(face, row, col), _stroke_merge_key)
	_end_stroke()


func _refresh_ghost() -> void:
	if _overlay == null or _doc == null or _playtesting:
		return
	if _hover_cell.x < 0 or _view_2d or _tool == Tool.VIEW:
		_overlay.set_ghost(Vector3i(-1, -1, -1), "none")
		return
	var kind: String = str(TOOL_NAMES.get(_tool, "none"))
	var has_dest: bool = _doc.get_dest(_hover_cell.x, _hover_cell.y, _hover_cell.z) or _tool == Tool.TARGET
	_overlay.set_ghost(_hover_cell, kind, _pusher_dir, has_dest)


func _apply_tool_at(cell: Vector3i, merge_key: String, shift: bool, select_after: bool) -> bool:
	if _doc == null or not _doc.in_bounds(cell.x, cell.y, cell.z):
		return false
	var changed: bool = false
	match _tool:
		Tool.VIEW:
			return false
		Tool.ERASE:
			changed = _apply_erase_at(cell, merge_key, shift)
		Tool.WALL:
			changed = _history.execute(_doc, func() -> void:
				_doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_WALL)
			, merge_key)
		Tool.CRATE:
			changed = _history.execute(_doc, func() -> void:
				_doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_CRATE)
			, merge_key)
		Tool.TARGET:
			if _doc.get_cell(cell.x, cell.y, cell.z) != EditorDocument.CELL_WALL:
				changed = _history.execute(_doc, func() -> void:
					_doc.toggle_dest(cell.x, cell.y, cell.z)
				, merge_key)
		Tool.PUSHER:
			var cur_v: int = _doc.get_cell(cell.x, cell.y, cell.z)
			if EditorDocument.is_pusher_value(cur_v):
				var next_dir: int = posmod(cur_v - EditorDocument.CELL_PUSHER_BASE + 1, 4)
				changed = _history.execute(_doc, func() -> void:
					_doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_PUSHER_BASE + next_dir)
				, "")
			else:
				var place_dir: int = _pusher_dir
				changed = _history.execute(_doc, func() -> void:
					_doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_PUSHER_BASE + place_dir)
				, merge_key)
	if changed:
		if select_after:
			_selected_cell = cell
			_selected_face = cell.x
		if _sfx != null:
			_sfx.play_ui_click()
		_after_edit(true)
		if select_after:
			_select_cell(cell)
	return changed


func _apply_erase_at(cell: Vector3i, merge_key: String, also_clear_dest: bool = false) -> bool:
	var changed: bool = _history.execute(_doc, func() -> void:
		_doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_EMPTY)
		if also_clear_dest:
			_doc.toggle_dest(cell.x, cell.y, cell.z, 0)
	, merge_key)
	if changed:
		if _sfx != null:
			_sfx.play_ui_click()
		_after_edit(true)
	return changed


# --- 2D net view ---

func _on_net_face_selected(face: int) -> void:
	_selected_face = face
	_sync_selected_face_ui()
	if _rig != null and _tool == Tool.VIEW:
		_rig.set_view_preset(CubeTopology.FACE_NAMES[face], true)
	_refresh_expand_handles_3d()


func _on_net_cell_drag_started(face: int, row: int, col: int) -> void:
	if not _active or _doc == null or _playtesting:
		return
	var cell := Vector3i(face, row, col)
	if _tool == Tool.VIEW:
		if _rig != null:
			_rig.set_view_preset(CubeTopology.FACE_NAMES[face], true)
		return
	_begin_stroke()
	_apply_tool_at(cell, _stroke_merge_key, false, true)


func _on_net_cell_dragged(face: int, row: int, col: int) -> void:
	if not _active or _doc == null or _playtesting:
		return
	if _tool == Tool.VIEW:
		return
	if _stroke_merge_key.is_empty():
		_begin_stroke()
	_apply_tool_at(Vector3i(face, row, col), _stroke_merge_key, false, true)


func _on_net_cell_released() -> void:
	_end_stroke()


func _face_op(op: String) -> void:
	if _doc == null:
		return
	var face: int = _selected_face
	var changed: bool = _history.execute(_doc, func() -> void:
		match op:
			"fill_wall": _doc.fill_face_wall(face)
			"clear": _doc.clear_face(face)
	, "")
	if changed:
		if _sfx != null:
			_sfx.play_ui_click()
		_after_edit(true)


func _set_view_mode(two_d: bool) -> void:
	_view_2d = two_d
	_view2d_panel.visible = two_d and not _playtesting
	_refresh_view_buttons()
	if two_d:
		_refresh_net2d()
	_refresh_ghost()
	_refresh_expand_handles_3d()


# --- File actions ---

func _on_new_pressed() -> void:
	_open_overlay_dialogs_hidden()
	if _is_dirty():
		_ask_confirm(
			"new_level",
			tr("UI_EDITOR_DISCARD_TITLE"),
			tr("UI_EDITOR_DISCARD_TEXT"),
			tr("UI_EDITOR_NEW")
		)
		return
	_create_new_level()


func _create_new_level() -> void:
	_load_new_document(EditorDocument.create_empty(4, "wall", true), true)


func _on_open_pressed() -> void:
	_open_overlay_dialogs_hidden()
	if OS.has_feature("web") or OS.has_feature("android") or OS.has_feature("ios"):
		_import_from_clipboard()
		if OS.has_feature("web"):
			_web_pick_file()
		return
	_show_open_file_dialog()


func _make_cwl_file_dialog(mode: FileDialog.FileMode, on_selected: Callable) -> FileDialog:
	var dlg := FileDialog.new()
	dlg.use_native_dialog = true
	dlg.file_mode = mode
	dlg.access = FileDialog.ACCESS_FILESYSTEM
	dlg.filters = PackedStringArray(["*.cwl ; CWL Level"])
	dlg.size = Vector2i(760, 520)
	dlg.file_selected.connect(on_selected)
	add_child(dlg)
	return dlg


func _show_open_file_dialog() -> void:
	if _file_open_dialog == null:
		_file_open_dialog = _make_cwl_file_dialog(FileDialog.FILE_MODE_OPEN_FILE, func(path: String) -> void:
			var res: Dictionary = open_path(path)
			if bool(res.get("ok", false)) and _sfx != null:
				_sfx.play_level_load()
		)
	_file_open_dialog.title = tr("UI_EDITOR_FILE_OPEN_TITLE")
	_file_open_dialog.popup_centered()


func _on_save_pressed() -> void:
	_on_save_as_pressed()


func _on_save_as_pressed() -> void:
	if _doc == null:
		return
	if OS.has_feature("web") or OS.has_feature("android") or OS.has_feature("ios"):
		_export_to_clipboard()
		return
	_show_save_as_dialog()


func _show_save_as_dialog() -> void:
	if _file_save_dialog == null:
		_file_save_dialog = _make_cwl_file_dialog(FileDialog.FILE_MODE_SAVE_FILE, func(path: String) -> void:
			if not path.to_lower().ends_with(".cwl"):
				path += ".cwl"
			_save_current(path)
		)
	_file_save_dialog.title = tr("UI_EDITOR_FILE_SAVE_TITLE")
	var default_name: String = "custom_pack" if _is_pack else _doc.id.strip_edges()
	if default_name.is_empty():
		default_name = "custom-level"
	var current_file_name: String = default_name + ".cwl"
	if not _current_path.is_empty():
		current_file_name = _current_path.get_file()
	_file_save_dialog.current_file = current_file_name
	_file_save_dialog.popup_centered()


func _save_current(path_override: String = "") -> Dictionary:
	if _doc == null:
		return {"ok": false, "error": "No document"}
	var issues: Array[Dictionary] = _doc.validate(_bridge, false)
	if EditorDocument.count_issues(issues, EditorDocument.LEVEL_ERROR) > 0:
		_show_error(tr("UI_EDITOR_SAVE_ERROR_BLOCK"))
		return {"ok": false, "error": "validation_error"}
	var res: Dictionary
	if _is_pack:
		var levels: Array = []
		for d in _pack_docs:
			levels.append(d.to_level_dict())
		var target: String = path_override if not path_override.is_empty() else _current_path
		if target.is_empty():
			var pack_slug: String = str(levels[0].get("pack", "")).strip_edges()
			if pack_slug.is_empty():
				pack_slug = "custom_pack"
			target = _store.base_dir.path_join("%s.cwl" % pack_slug)
		res = _store.save_pack(levels, target)
	else:
		var target_single: String = path_override if not path_override.is_empty() else _current_path
		res = _store.save_level(_doc.to_level_dict(), target_single)
	if bool(res.get("ok", false)):
		_current_path = str(res.get("path", _current_path))
		if _is_pack:
			_capture_current_pack_states()
		else:
			_saved_state = _doc.capture_state()
		if _autosave_timer != null:
			_autosave_timer.stop()
		_store.clear_autosave()
		if _sfx != null:
			_sfx.play_ui_click()
		_update_title_label()
		return {"ok": true, "path": _current_path}
	_show_error(tr("UI_EDITOR_SAVE_FAIL") % str(res.get("error", "")))
	return res


func _import_from_clipboard() -> void:
	var text: String = DisplayServer.clipboard_get()
	if text.strip_edges().is_empty():
		_show_toast(tr("UI_EDITOR_IMPORT_EMPTY"), COL_WARN)
		return
	_on_cwl_import_requested(text, true)


func _on_export_text_pressed() -> void:
	if _doc == null:
		return
	var issues: Array[Dictionary] = _doc.validate(_bridge, false)
	if not EditorDocument.can_export_strict(issues):
		_ask_confirm(
			"export_text",
			tr("UI_EDITOR_STRICT_WARN_TITLE"),
			tr("UI_EDITOR_STRICT_WARN_TEXT")
		)
		return
	_export_to_clipboard()


func _serialize_current_text() -> Dictionary:
	if _is_pack:
		var levels: Array = []
		for d in _pack_docs:
			levels.append(d.to_level_dict())
		return _store.serialize_pack(levels)
	return _store.serialize_level(_doc.to_level_dict())


func _export_to_clipboard() -> String:
	var res: Dictionary = _serialize_current_text()
	if not bool(res.get("ok", false)):
		_show_error(tr("UI_EDITOR_SAVE_FAIL") % str(res.get("error", "")))
		return ""
	var text: String = str(res["text"])
	DisplayServer.clipboard_set(text)
	if _sfx != null:
		_sfx.play_ui_click()
	_show_toast(tr("UI_EDITOR_CWL_COPIED"), COL_OK)
	return text


func _show_toast(message: String, color: Color = COL_OK) -> void:
	if _toast_panel == null or _toast_label == null:
		return
	_toast_label.text = message
	_toast_label.add_theme_color_override("font_color", color)
	_toast_panel.visible = true
	_toast_panel.offset_left = -60.0
	_toast_panel.offset_right = 60.0
	_toast_panel.reset_size()
	if _toast_timer != null:
		_toast_timer.start()


func _on_cwl_import_requested(text: String, show_toast: bool = false) -> void:
	var parsed: Dictionary = _store.parse_text(text)
	var res: Dictionary = _open_parsed_result(parsed, text, "", false, "UI_EDITOR_IMPORT_FAIL")
	if not bool(res.get("ok", false)):
		return
	if _sfx != null:
		_sfx.play_level_load()
	if show_toast:
		_show_toast(tr("UI_EDITOR_IMPORT_OK"), COL_OK)


func _setup_web_upload_bridge() -> void:
	if _file_upload_ready:
		return
	_file_upload_ready = true
	if not OS.has_feature("web") or not ClassDB.class_exists("JavaScriptBridge"):
		return
	_web_upload_cb = JavaScriptBridge.create_callback(func(args: Array) -> void:
		if not args.is_empty():
			var text: String = str(args[0])
			if not text.is_empty():
				_on_cwl_import_requested(text)
	)
	JavaScriptBridge.eval("window.__cwOnFileText = null;")
	var win: JavaScriptObject = JavaScriptBridge.get_interface("window")
	if win != null:
		win.__cwOnFileText = _web_upload_cb


func _web_pick_file() -> void:
	if not OS.has_feature("web") or not ClassDB.class_exists("JavaScriptBridge"):
		return
	JavaScriptBridge.eval("""
(function(){
  var input = document.createElement('input');
  input.type = 'file';
  input.accept = '.cwl,.toml,.txt,text/plain';
  input.style.display = 'none';
  input.onchange = function(){
    var file = input.files && input.files[0];
    if (!file) return;
    var reader = new FileReader();
    reader.onload = function(){
      if (window.__cwOnFileText) window.__cwOnFileText(String(reader.result || ''));
    };
    reader.readAsText(file);
  };
  document.body.appendChild(input);
  input.click();
  document.body.removeChild(input);
})();
""")


func _ask_confirm(
	action_key: String, title_text: String, text: String, confirm_text: String = ""
) -> void:
	_pending_confirm_action = action_key
	if confirm_text.is_empty():
		confirm_text = tr("UI_EDITOR_CONTINUE")
	_open_modal(
		title_text,
		text,
		[
			[tr("UI_EDITOR_CANCEL"), func() -> void: _pending_confirm_action = ""],
			[confirm_text, _on_confirm_confirmed],
		]
	)


func _on_confirm_confirmed() -> void:
	var action_key: String = _pending_confirm_action
	_pending_confirm_action = ""
	match action_key:
		"export_text": _export_to_clipboard()
		"new_level": _create_new_level()


func _open_overlay_dialogs_hidden() -> void:
	if _modal_overlay != null:
		_modal_overlay.visible = false
	if _issues_popup != null:
		_issues_popup.visible = false


func _show_error(message: String) -> void:
	if _sfx != null:
		_sfx.play_ui_error()
	_open_modal(tr("UI_EDITOR_ERROR_TITLE"), message, [[tr("UI_EDITOR_OK"), func() -> void: pass]])


func _request_resize(new_size: int) -> void:
	if _doc == null:
		return
	new_size = clampi(new_size, 1, EditorDocument.MAX_SIZE)
	if new_size == _doc.size:
		return
	if not _doc.can_resize():
		_reset_size_spin()
		return
	_apply_resize(new_size, "center")


func _reset_size_spin() -> void:
	if _spin_size != null and _doc != null:
		_syncing_ui = true
		_spin_size.value = _doc.size
		_syncing_ui = false


func _on_net_expand_requested(face: int, corner: String) -> void:
	_selected_face = face
	_sync_selected_face_ui()
	_expand_toward(corner, face)


func _expand_toward(corner: String, face: int = -1) -> void:
	if _doc == null or _doc.size >= EditorDocument.MAX_SIZE:
		return
	var target_face: int = face if face >= 0 else _selected_face
	if _apply_resize(_doc.size + 1, corner, target_face) and _sfx != null:
		_sfx.play_ui_click()


func _apply_resize(new_size: int, mode: String, corner_face: int = -1) -> bool:
	if _doc == null:
		return false
	new_size = clampi(new_size, 1, EditorDocument.MAX_SIZE)
	var changed: bool = _history.execute(_doc, func() -> void:
		if corner_face >= 0:
			_doc.resize_toward_corner(new_size, corner_face, mode)
		else:
			_doc.resize_with_mode(new_size, mode)
	, "")
	if changed:
		_selected_cell = Vector3i(-1, -1, -1)
		if _rig != null:
			_rig.set_board_size(_doc.size, true)
		_sync_all_ui_from_doc()
		_after_edit(true)
	else:
		_reset_size_spin()
	return changed


# --- Autosave & unknown fields ---

func _write_autosave() -> void:
	if _doc == null or not _active or _playtesting:
		return
	_store.write_autosave(_doc.to_level_dict())


func _maybe_restore_autosave() -> void:
	if _autosave_checked:
		return
	_autosave_checked = true
	var res: Dictionary = _store.read_autosave()
	if not bool(res.get("ok", false)):
		return
	var docs: Array[EditorDocument] = []
	for lv in res.get("levels", []):
		if bool(lv.get("ok", false)):
			docs.append(EditorDocument.from_level_dict(lv))
	if not docs.is_empty():
		_open_loaded_docs(docs, "", bool(res.get("is_pack", false)), false)


func _apply_unknown_fields_from_text(docs: Array[EditorDocument], text: String) -> void:
	var unknown: String = _extract_unknown_fields(text)
	if unknown.is_empty():
		return
	for d in docs:
		if d.unknown_fields.is_empty():
			d.unknown_fields = unknown


func _extract_unknown_fields(text: String) -> String:
	var known_keys: Array[String] = [
		"format", "id", "title", "pack", "difficulty", "size", "par", "default_face",
		"extended", "solution", "net", "U", "F", "R", "L", "B", "D",
	]
	var unknown_lines: PackedStringArray = PackedStringArray()
	var section: String = ""
	var in_multiline: bool = false
	for raw in text.split("\n"):
		var line: String = raw.rstrip("\r")
		var trimmed: String = line.strip_edges()
		if in_multiline:
			if trimmed.ends_with("\"\"\""):
				in_multiline = false
			continue
		if trimmed.is_empty() or trimmed.begins_with("#"):
			continue
		if trimmed == "[[levels]]":
			section = ""
			continue
		if trimmed.begins_with("[") and trimmed.ends_with("]"):
			section = trimmed
			if section != "[faces]" and section != "[levels.faces]":
				unknown_lines.append(line)
			continue
		if section != "" and section != "[faces]" and section != "[levels.faces]":
			if not unknown_lines.has(line):
				unknown_lines.append(line)
			continue
		var eq: int = trimmed.find("=")
		if eq > 0:
			var key: String = trimmed.substr(0, eq).strip_edges()
			if not (key in known_keys) and not unknown_lines.has(line):
				unknown_lines.append(line)
		if trimmed.count("\"\"\"") % 2 == 1:
			in_multiline = true
	return "\n".join(unknown_lines)


# --- Undo / redo / layers ---

func _do_undo() -> void:
	if _doc == null or _playtesting:
		return
	if _history.undo(_doc):
		if _is_pack:
			_pack_docs[_pack_index] = _doc
		if _sfx != null:
			_sfx.play_undo()
		_selected_cell = Vector3i(-1, -1, -1)
		_sync_all_ui_from_doc()
		_after_edit(true)


func _do_redo() -> void:
	if _doc == null or _playtesting:
		return
	if _history.redo(_doc):
		if _is_pack:
			_pack_docs[_pack_index] = _doc
		if _sfx != null:
			_sfx.play_redo()
		_selected_cell = Vector3i(-1, -1, -1)
		_sync_all_ui_from_doc()
		_after_edit(true)


func _on_labels_toggle(pressed: bool) -> void:
	_show_labels = pressed
	_refresh_layer_buttons()
	if _overlay != null:
		_overlay.set_labels_visible(pressed)


# --- Solver integration ---

func _current_solve_options() -> Dictionary:
	var algo_idx: int = 1
	var strat_idx: int = 0
	if _save != null:
		algo_idx = maxi(0, SaveManager.SOLVER_ALGORITHMS.find(_save.get_solver_algorithm()))
		strat_idx = maxi(0, SaveManager.SOLVER_STRATEGIES.find(_save.get_solver_strategy()))
	return {
		"algorithm": algo_idx,
		"strategy": strat_idx,
	}


func _on_solver_start_pressed() -> void:
	if _solver_running:
		_stop_solver(true)
		return
	if _doc == null:
		return
	if EditorDocument.count_issues(_validation_issues, EditorDocument.LEVEL_ERROR) > 0:
		_show_error(tr("UI_EDITOR_SOLVE_BLOCKED"))
		return
	var lv: Dictionary = _doc.to_level_dict()
	var started: Dictionary = _bridge.start_solve(int(lv["size"]), lv["cells"], lv["dest"], _current_solve_options())
	_solver_context = "edit"
	_solver_result = {}
	if bool(started.get("ok", false)):
		_solver_running = true
		_open_solver_panel()
		if _sfx != null:
			_sfx.play_solver_start()
	else:
		if _sfx != null:
			_sfx.play_solver_fail()
		if _solver_panel != null:
			_solver_panel.open(_algo_label_key(), _strategy_label_key())
			_solver_panel.finish("ERROR")
		_show_error(tr("UI_EDITOR_SOLVER_ERROR") % str(started.get("error", "")))
	_update_solver_buttons()


func _algo_label_key() -> String:
	var names: Array[String] = ["UI_ALGO_BFS", "UI_ALGO_ASTAR", "UI_ALGO_IDASTAR"]
	return names[clampi(int(_current_solve_options().get("algorithm", 1)), 0, 2)]


func _strategy_label_key() -> String:
	var names: Array[String] = ["UI_STRATEGY_OPTIMAL", "UI_STRATEGY_QUICK"]
	return names[clampi(int(_current_solve_options().get("strategy", 0)), 0, 1)]


func _open_solver_panel() -> void:
	if _solver_panel == null:
		return
	_update_solver_panel_margins()
	_solver_panel.open(_algo_label_key(), _strategy_label_key())
	_solver_panel.update_layout(get_viewport_rect().size)


func _stop_solver(finish_panel: bool) -> void:
	_solver_running = false
	if _bridge != null and _bridge.available:
		_bridge.stop_solve()
	if finish_panel and _solver_panel != null and _solver_panel.is_open():
		_solver_panel.finish("IDLE")
	_update_solver_buttons()


func _refresh_expand_handles_3d() -> void:
	var next: Dictionary = {}
	var active_face: int = -1
	if (
		_active and not _playtesting and not _view_2d and _doc != null
		and _doc.size < EditorDocument.MAX_SIZE and _rig != null
	):
		var cam_pos: Vector3 = _rig.get_camera_world_position()
		var cam_dir: Vector3 = cam_pos.normalized() if cam_pos.length_squared() > 0.0001 else Vector3.FORWARD
		var best_dot: float = 0.14
		for f in CubeTopology.FACE_COUNT:
			var ndot: float = CubeTransform.FACE_NORMALS[f].dot(cam_dir)
			if ndot > best_dot + 0.001:
				best_dot = ndot
				active_face = f
			elif ndot > 0.14 and absf(ndot - best_dot) <= 0.001 and f == _selected_face:
				active_face = f
		if active_face >= 0:
			var half: float = float(_doc.size) * 0.5
			for corner in EXPAND_CORNERS:
				var sx: float = -1.0 if corner.ends_with("left") else 1.0
				var sy: float = -1.0 if corner.begins_with("top") else 1.0
				var local: Vector3 = (
					CubeTransform.FACE_NORMALS[active_face] * (half + 0.26)
					+ CubeTransform.FACE_COL_DIRS[active_face] * (sx * (half + 0.08))
					+ CubeTransform.FACE_ROW_DIRS[active_face] * (sy * (half + 0.08))
				)
				var world: Vector3 = _board_view.to_global(local) if _board_view != null else local
				var screen: Vector2 = _rig.unproject_world_position(world)
				if screen.x > -90000.0:
					next[corner] = screen
	var next_face: int = active_face if not next.is_empty() else -1
	var face_changed: bool = next_face != _expand_face_3d
	_expand_face_3d = next_face
	var same: bool = next.size() == _expand_handles_3d.size()
	if same:
		for corner in next.keys():
			if not _expand_handles_3d.has(corner) or (next[corner] as Vector2).distance_to(_expand_handles_3d[corner]) > 0.1:
				same = false
				break
	if same and not face_changed:
		return
	_expand_handles_3d = next
	if not _hover_expand_corner_3d.is_empty() and not _expand_handles_3d.has(_hover_expand_corner_3d):
		_hover_expand_corner_3d = ""
	queue_redraw()


func _point_over_chrome_ui(pos: Vector2) -> bool:
	for panel in [_top_bar, _toolbox_panel, _inspector_panel, _status_bar]:
		if panel != null and panel.visible and panel.get_global_rect().has_point(pos):
			return true
	return false


func _expand_handle_at_3d(pos: Vector2) -> String:
	if _expand_handles_3d.is_empty() or _point_over_chrome_ui(pos):
		return ""
	for corner in EXPAND_CORNERS:
		if _expand_handles_3d.has(corner):
			if pos.distance_to(_expand_handles_3d[corner]) <= EXPAND_HANDLE_RADIUS + 4.0:
				return corner
	return ""


func _update_expand_hover_3d(event: InputEvent) -> void:
	if not (event is InputEventMouseMotion):
		return
	var pos: Vector2 = (event as InputEventMouseMotion).position
	var corner: String = _expand_handle_at_3d(pos)
	if corner != _hover_expand_corner_3d:
		_hover_expand_corner_3d = corner
		queue_redraw()


func _draw() -> void:
	if _expand_handles_3d.is_empty():
		return
	for corner in EXPAND_CORNERS:
		if not _expand_handles_3d.has(corner):
			continue
		var center: Vector2 = _expand_handles_3d[corner]
		var hot: bool = corner == _hover_expand_corner_3d
		var radius: float = EXPAND_HANDLE_RADIUS
		draw_circle(center, radius, Color(0.10, 0.11, 0.14, 0.92) if not hot else Color(0.26, 0.21, 0.11, 0.96))
		draw_arc(
			center,
			radius,
			0.0,
			TAU,
			28,
			Color(0.98, 0.86, 0.52, 1.0) if hot else Color(0.91, 0.72, 0.29, 0.9),
			1.4,
			true
		)
		var arm: float = radius * 0.44
		var plus_color: Color = Color(1.0, 0.93, 0.74, 1.0) if hot else Color(0.91, 0.72, 0.29, 0.92)
		draw_line(center - Vector2(arm, 0.0), center + Vector2(arm, 0.0), plus_color, 1.7, true)
		draw_line(center - Vector2(0.0, arm), center + Vector2(0.0, arm), plus_color, 1.7, true)


func _process(_delta: float) -> void:
	if _active:
		_refresh_expand_handles_3d()
	if not _active or not _solver_running:
		return
	var poll: Dictionary = _bridge.poll_solve()
	var state: String = str(poll.get("state", "idle"))
	if state == "running":
		if _solver_panel != null:
			_solver_panel.update_stats(int(poll.get("expanded", 0)), int(poll.get("generated", 0)))
		return
	_solver_running = false
	if state == "done":
		if _solver_panel != null:
			_solver_panel.update_stats(int(poll.get("expanded", 0)), int(poll.get("generated", 0)))
		if bool(poll.get("ok", false)):
			if _sfx != null:
				_sfx.play_solver_solved()
			if _solver_panel != null:
				_solver_panel.finish("SOLVED")
			if _solver_context == "playtest":
				var moves: Array[Vector3i] = []
				for mv in poll.get("moves", []):
					if mv is Vector3i:
						moves.append(mv)
				_start_autoplay(moves)
			else:
				_solver_result = poll
				_on_apply_both_pressed()
		else:
			if _sfx != null:
				_sfx.play_solver_fail()
			var err: String = str(poll.get("error", ""))
			var status: String = "NO_SOLUTION"
			if err == "limit_exceeded":
				status = "LIMIT_EXCEEDED"
			elif err == "interrupted":
				status = "IDLE"
			elif err != "no_solution":
				status = "ERROR"
			if _solver_panel != null:
				_solver_panel.finish(status)
			if _solver_context == "edit":
				_solver_result = {}
	elif _solver_panel != null:
		_solver_panel.finish("IDLE")
	_update_solver_buttons()


func _update_solver_buttons() -> void:
	if _btn_solve_short == null:
		return
	if _playtesting:
		_update_playtest_hud()
	if _solver_running:
		_btn_solve_short.add_theme_stylebox_override("normal", _style_seg_active)
		_btn_solve_short.add_theme_color_override("icon_normal_color", COL_GOLD)
		_btn_solve_short.tooltip_text = tr("UI_EDITOR_STOP")
	else:
		if _style_solve_idle != null:
			_btn_solve_short.add_theme_stylebox_override("normal", _style_solve_idle)
		else:
			_btn_solve_short.remove_theme_stylebox_override("normal")
		_btn_solve_short.remove_theme_color_override("icon_normal_color")
		_btn_solve_short.tooltip_text = tr("UI_EDITOR_SOLVE")


func _on_apply_both_pressed() -> void:
	if _doc == null or _solver_result.is_empty():
		return
	var keep_result: Dictionary = _solver_result.duplicate(true)
	var moves: Array = _solver_result.get("moves", [])
	var notation: String = str(_solver_result.get("solution", ""))
	if moves.is_empty():
		return
	var n: int = moves.size()
	_history.execute(_doc, func() -> void:
		_doc.set_meta_value("par", n)
		_doc.set_meta_value("solution", notation)
	, "")
	_syncing_ui = true
	_spin_par.value = n
	_syncing_ui = false
	_after_edit(false)
	_solver_result = keep_result
	_update_title_label()


func _on_replay_pressed() -> void:
	if _solver_result.is_empty():
		return
	var moves: Array[Vector3i] = []
	for mv in _solver_result.get("moves", []):
		if mv is Vector3i:
			moves.append(mv)
	if moves.is_empty():
		return
	_enter_playtest()
	_start_autoplay(moves)


# --- Playtest ---

func _on_playtest_pressed() -> void:
	if _playtesting:
		_return_to_edit_mode()
	else:
		_enter_playtest()


func _enter_playtest() -> void:
	if _doc == null or _playtesting:
		return
	if EditorDocument.count_issues(_validation_issues, EditorDocument.LEVEL_ERROR) > 0:
		_show_error(tr("UI_EDITOR_SOLVE_BLOCKED"))
		return
	var lv: Dictionary = _doc.to_level_dict()
	if not _play_board.load_level(lv):
		_show_error(tr("UI_EDITOR_PLAYTEST_LOAD_FAIL"))
		return
	_finish_autoplay()
	_stop_solver(false)
	_playtesting = true
	_playtest_complete_shown = false
	_is_painting = false
	_edit_camera_state = _rig.snapshot_camera_state() if _rig != null else {}
	if _overlay != null:
		_overlay.set_editor_visible(false)
	_expand_handles_3d.clear()
	_expand_face_3d = -1
	_hover_expand_corner_3d = ""
	queue_redraw()
	_edit_chrome.visible = false
	_view2d_panel.visible = false
	if _issues_popup != null:
		_issues_popup.visible = false
	_playtest_complete.visible = false
	_playtest_hud.visible = true
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	if _board_view != null:
		_board_view.deadlock_warning_enabled = true
		_board_view.bind_board(_play_board)
	if _rig != null:
		_rig.board_size = _play_board.size
		_apply_rig_mode_for_tool()
		_rig.interaction_enabled = true
	_update_playtest_hud()
	if _sfx != null:
		_sfx.play_ui_toggle()


func _return_to_edit_mode() -> void:
	if not _playtesting:
		return
	_playtesting = false
	_finish_autoplay()
	_stop_solver(false)
	_playtest_complete.visible = false
	_playtest_hud.visible = false
	_edit_chrome.visible = true
	_view2d_panel.visible = _view_2d
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	if _board_view != null:
		_board_view.deadlock_warning_enabled = false
	if _rig != null:
		_rig.board_size = _doc.size
		_apply_rig_mode_for_tool()
		if not _edit_camera_state.is_empty():
			_rig.restore_camera_state(_edit_camera_state)
	_refresh_all(true)
	if _sfx != null:
		_sfx.play_ui_back()


func _update_playtest_hud() -> void:
	if _play_board == null:
		return
	_playtest_moves_label.text = tr("UI_EDITOR_PLAYTEST_MOVES") % [_play_board.moves_count, _play_board.par]
	var solver_busy: bool = _solver_running or _autoplay_active
	_btn_pt_undo.disabled = solver_busy or not _play_board.can_undo()
	_btn_pt_redo.disabled = solver_busy or not _play_board.can_redo()
	_btn_pt_reset.disabled = solver_busy
	_btn_pt_solve.disabled = not solver_busy and _play_board.is_solved()
	_btn_pt_solve.tooltip_text = tr("UI_HUD_SOLVE_CANCEL") if solver_busy else tr("UI_HUD_SOLVE")


func _clear_playtest_hover() -> void:
	if _board_view == null:
		return
	_board_view.set_hovered_waypoint(Vector3i(-1, -1, -1))
	_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
	_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))


func _update_playtest_hover(face: int, row: int, col: int) -> void:
	if _board_view == null or _play_board == null:
		return
	if (
		face < 0 or _playtest_complete.visible or _solver_running or _autoplay_active
		or _board_view.is_animating()
	):
		_clear_playtest_hover()
		return
	var hovered := Vector3i(face, row, col)
	if _play_waypoint_moves.has(hovered):
		_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		_board_view.set_hovered_waypoint(hovered)
		return
	_board_view.set_hovered_waypoint(Vector3i(-1, -1, -1))
	if _play_board.get_cell(face, row, col) == BoardState.CELL_CRATE:
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		_board_view.set_hovered_crate(hovered)
		return
	_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
	var owner: Vector3i = _play_board.find_owner_pusher(face, row, col)
	_board_view.set_hovered_pusher(owner)


func _on_playtest_cell_clicked(face: int, row: int, col: int) -> void:
	if not _playtesting or _playtest_complete.visible or _solver_running or _autoplay_active:
		return
	if _board_view != null and _board_view.is_animating():
		_clear_playtest_crate_selection()
		if face >= 0 and _rig != null:
			_rig.enqueue_click(face, row, col)
		return
	if face < 0:
		_clear_playtest_crate_selection()
		return
	var clicked := Vector3i(face, row, col)
	if _play_waypoint_moves.has(clicked):
		var moves: Array = _play_waypoint_moves[clicked]
		_clear_playtest_crate_selection()
		if _sfx != null:
			_sfx.play_ui_click()
		_begin_playtest_autoplay(moves)
		return
	if _play_board.get_cell(face, row, col) == BoardState.CELL_CRATE:
		if clicked == _play_selected_crate:
			_clear_playtest_crate_selection()
			if _sfx != null:
				_sfx.play_ui_back()
		else:
			_select_playtest_crate(clicked)
		return
	_clear_playtest_crate_selection()
	_playtest_activate(face, row, col)


func _select_playtest_crate(crate_cell: Vector3i) -> void:
	_clear_playtest_crate_selection()
	if _bridge == null or not _bridge.available:
		return
	var result: Dictionary = _bridge.crate_waypoints(
		_play_board.size, _play_board.cells, _play_board.dest, crate_cell,
		{"max_states": WAYPOINT_MAX_STATES}
	)
	if not bool(result.get("ok", false)):
		var err: String = str(result.get("error", ""))
		if err != "extension_unavailable" and _sfx != null:
			_sfx.play_blocked()
		return
	var restorable_cells: Array[Vector3i] = []
	var mutating_cells: Array[Vector3i] = []
	_collect_play_waypoints(result.get("restorable", []), crate_cell, restorable_cells)
	_collect_play_waypoints(result.get("mutating", []), crate_cell, mutating_cells)
	if restorable_cells.is_empty() and mutating_cells.is_empty():
		if _sfx != null:
			_sfx.play_blocked()
		return
	_play_selected_crate = crate_cell
	if _board_view != null:
		_board_view.set_selected_crate(crate_cell)
		_board_view.set_waypoints(restorable_cells, mutating_cells)
	if _sfx != null:
		_sfx.play_ui_click()


func _collect_play_waypoints(entries: Array, crate_cell: Vector3i, out_cells: Array[Vector3i]) -> void:
	for entry in entries:
		if not (entry is Dictionary):
			continue
		var dict: Dictionary = entry as Dictionary
		var cell: Variant = dict.get("cell", Vector3i(-1, -1, -1))
		if not (cell is Vector3i):
			continue
		var target_cell: Vector3i = cell as Vector3i
		var raw_moves: Array = dict.get("moves", [])
		if target_cell == crate_cell or raw_moves.is_empty():
			continue
		var typed_moves: Array[Vector3i] = []
		for mv in raw_moves:
			if mv is Vector3i:
				typed_moves.append(mv as Vector3i)
		if typed_moves.is_empty():
			continue
		_play_waypoint_moves[target_cell] = typed_moves
		out_cells.append(target_cell)


func _clear_playtest_crate_selection() -> void:
	var had_selection: bool = _play_selected_crate.x >= 0 or not _play_waypoint_moves.is_empty()
	_play_selected_crate = Vector3i(-1, -1, -1)
	_play_waypoint_moves.clear()
	if had_selection and _board_view != null:
		_board_view.clear_crate_selection()


func _begin_playtest_autoplay(moves: Array) -> void:
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	var typed: Array[Vector3i] = []
	for mv in moves:
		if mv is Vector3i:
			typed.append(mv as Vector3i)
	_start_autoplay(typed)


func _playtest_activate(face: int, row: int, col: int) -> bool:
	if _play_board.is_solved():
		return false
	_clear_playtest_crate_selection()
	var pusher_cell: Vector3i = _play_board.find_owner_pusher(face, row, col)
	if pusher_cell.x < 0:
		return false
	var before_sat: int = _playtest_satisfied_count()
	var ev: Dictionary = _play_board.apply_move(pusher_cell.x, pusher_cell.y, pusher_cell.z)
	if not bool(ev.get("ok", false)):
		if _sfx != null:
			_sfx.play_blocked()
		return false
	if _sfx != null:
		var ev_type: String = str(ev.get("type", ""))
		var length: int = int(ev.get("length", 1))
		if ev_type == "expand":
			_sfx.play_extend(length)
		else:
			_sfx.play_retract(length)
		var new_sat: int = _playtest_satisfied_count()
		if new_sat > before_sat and not _play_board.is_solved():
			_sfx.play_target_lock()
		elif new_sat < before_sat:
			_sfx.play_target_leave()
	_playtest_complete.visible = false
	_playtest_complete_shown = false
	_update_playtest_hud()
	if _board_view != null:
		_board_view.play_move_event(ev)
		if not _board_view.is_animating():
			_on_playtest_post_move()
	return true


func _playtest_satisfied_count() -> int:
	var cnt: int = 0
	for i in _play_board.dest.size():
		if int(_play_board.dest[i]) != 0 and int(_play_board.cells[i]) == BoardState.CELL_CRATE:
			cnt += 1
	return cnt


func _on_board_animation_finished() -> void:
	if not (_active and _playtesting):
		return
	_on_playtest_post_move()
	if not _playtesting or _autoplay_active or _play_board.is_solved():
		return
	if _rig != null:
		var queued: Vector3i = _rig.pop_queued_click()
		if queued.x >= 0:
			_on_playtest_cell_clicked(queued.x, queued.y, queued.z)
			if _board_view != null and _board_view.is_animating():
				return
		_rig.call_deferred("refresh_hover")


func _on_playtest_post_move() -> void:
	if not _playtesting:
		return
	if _autoplay_active:
		_schedule_autoplay_step()
		return
	if _play_board.is_solved() and not _playtest_complete_shown:
		_show_playtest_complete()


func _schedule_autoplay_step() -> void:
	if _autoplay_tick_pending:
		return
	_autoplay_tick_pending = true
	call_deferred("_autoplay_step")


func _show_playtest_complete() -> void:
	_playtest_complete_shown = true
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	_playtest_complete.visible = true
	var moves: int = _play_board.moves_count
	_pt_complete_detail.text = tr("UI_EDITOR_PT_COMPLETE_DETAIL") % [moves, _doc.par]
	if _sfx != null:
		_sfx.play_level_complete()


func _playtest_undo() -> void:
	if not _playtesting:
		return
	_finish_autoplay()
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	if _play_board.undo():
		_board_view.rebuild_dynamic()
		_playtest_complete.visible = false
		_playtest_complete_shown = false
		_update_playtest_hud()


func _playtest_redo() -> void:
	if not _playtesting:
		return
	_finish_autoplay()
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	if _play_board.redo():
		_board_view.rebuild_dynamic()
		_playtest_complete.visible = false
		_playtest_complete_shown = false
		_update_playtest_hud()


func _playtest_reset() -> void:
	if not _playtesting:
		return
	_finish_autoplay()
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	_play_board.reset()
	_playtest_complete.visible = false
	_playtest_complete_shown = false
	_board_view.rebuild_dynamic()
	_update_playtest_hud()


func _on_playtest_solve_pressed() -> void:
	if not _playtesting or _play_board.is_solved():
		return
	if _solver_running:
		_stop_solver(true)
		return
	var started: Dictionary = _bridge.start_solve(
		_play_board.size, _play_board.cells, _play_board.dest, _current_solve_options()
	)
	_solver_context = "playtest"
	if bool(started.get("ok", false)):
		_solver_running = true
		_open_solver_panel()
		if _sfx != null:
			_sfx.play_solver_start()
	elif _sfx != null:
		_sfx.play_solver_fail()
	_update_solver_buttons()


func _start_autoplay(moves: Array[Vector3i]) -> void:
	_finish_autoplay()
	if not _playtesting or moves.is_empty():
		return
	_clear_playtest_crate_selection()
	_clear_playtest_hover()
	_autoplay_moves = moves.duplicate()
	_autoplay_index = 0
	_autoplay_active = true
	_update_playtest_hud()
	_schedule_autoplay_step()


func _finish_autoplay() -> void:
	_autoplay_active = false
	_autoplay_tick_pending = false
	_autoplay_moves.clear()
	_autoplay_index = 0
	if _playtesting and _play_board != null:
		_update_playtest_hud()


func _autoplay_step() -> void:
	_autoplay_tick_pending = false
	if not _autoplay_active or not _playtesting:
		return
	if _autoplay_index >= _autoplay_moves.size() or _play_board.is_solved():
		_finish_autoplay()
		if _play_board.is_solved() and not _playtest_complete_shown:
			_show_playtest_complete()
		return
	if _board_view != null and _board_view.is_animating():
		_schedule_autoplay_step()
		return
	var mv: Vector3i = _autoplay_moves[_autoplay_index]
	_autoplay_index += 1
	_playtest_activate(mv.x, mv.y, mv.z)
	if _autoplay_active and _board_view != null and not _board_view.is_animating():
		_schedule_autoplay_step()
