extends Node
## Root game controller connecting BoardState, BoardView3D, OrbitCameraRig,
## SaveManager, SfxPlayer, and all native .tscn UI views.

enum Screen {
	MAIN_MENU,
	LEVEL_SELECT,
	GAMEPLAY,
	EDITOR,
}

var _save: SaveManager = SaveManager.new()
var _board: BoardState = BoardState.new()
var _current_mode: String = SaveManager.MODE_CHALLENGE
var _selected_diff: Dictionary = {}
var _loaded_diff_num: int = 0
var _current_level_index: int = 1
var _screen: Screen = Screen.MAIN_MENU
var _prev_satisfied_count: int = 0
var _victory_shown: bool = false
var _diff_buttons: Array[Button] = []
var _diff_normal_style: StyleBoxFlat = null
var _diff_hover_style: StyleBoxFlat = null
var _diff_active_style: StyleBoxFlat = null

const CUSTOM_LEVEL_CARD_SCENE: PackedScene = preload("res://scenes/ui/custom_level_card.tscn")
const TEX_STAR_FILLED: Texture2D = preload("res://assets/ui/icons/star_filled.svg")
const TEX_STAR_EMPTY: Texture2D = preload("res://assets/ui/icons/star_empty.svg")
const TEX_PB_PLAY: Texture2D = preload("res://assets/ui/icons/playtest.svg")
const TEX_PB_PAUSE: Texture2D = preload("res://assets/ui/icons/pause.svg")
const PB_SPEEDS: Array[float] = [0.5, 1.0, 2.0]
const COL_STAR_GOLD: Color = Color(0.91, 0.72, 0.29, 1.0)
const COL_STAR_EMPTY: Color = Color(0.55, 0.59, 0.66, 0.75)
const DIFF_NORMAL_STYLE: StyleBoxFlat = preload("res://assets/ui/style_diff_normal.tres")
const DIFF_HOVER_STYLE: StyleBoxFlat = preload("res://assets/ui/style_diff_hover.tres")
const DIFF_ACTIVE_STYLE: StyleBoxFlat = preload("res://assets/ui/style_diff_active.tres")
const BASE_STEP_DURATION: float = 0.09
const WAYPOINT_MAX_STATES: int = 50000
const DEADLOCK_FX_IN_SEC: float = 0.28
const DEADLOCK_FX_OUT_SEC: float = 0.20
const WEB_FONT_PATH: String = "res://assets/fonts/Sarasa-1.0.33/SarasaUiSC-Regular.woff2"
const WINDOW_MODE_DISPLAY: Dictionary = {
	"windowed": DisplayServer.WINDOW_MODE_WINDOWED,
	"maximized": DisplayServer.WINDOW_MODE_MAXIMIZED,
	"fullscreen": DisplayServer.WINDOW_MODE_FULLSCREEN,
	"exclusive_fullscreen": DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN,
}

var _save_timer: Timer = null
var _save_dirty: bool = false
var _web_flush_cb: Variant = null
var _hover_refresh_pending: bool = false
var _applied_window_mode: String = ""
var _focus_muted: bool = false

var _solver: AlgorithmBridge = AlgorithmBridge.new()
var _solver_running: bool = false
var _solver_autoplay: bool = false
var _autoplay_from_solver: bool = false
var _autoplay: AutoplayQueue = AutoplayQueue.new()
var _autoplay_step_pending: bool = false
var _autoplay_stepping: bool = false
var _solve_tween: Tween = null
var _more_menu_open: bool = false
var _more_menu_tween: Tween = null
var _victory_chime_tween: Tween = null
var _solver_started_at_ms: int = 0
var _playback_active: bool = false
var _pb_playing: bool = false
var _pb_step: int = 0
var _pb_total: int = 0
var _pb_speed_idx: int = 1
var _pb_entry: Dictionary = {}
var _pb_moves: Array[Vector3i] = []
var _pb_restore_moves: String = ""
var _pb_step_pending: bool = false
var _pb_stepping: bool = false
var _pb_generation: int = 0
var _selected_crate: Vector3i = Vector3i(-1, -1, -1)
var _waypoint_moves: Dictionary = {} # Vector3i -> Array[Vector3i]
var _waypoint_trajectories: Dictionary = {} # Vector3i -> Array[Vector3i]
var _is_deadlocked: bool = false
var _deadlock_fx_amount: float = 0.0
var _deadlock_fx_target: bool = false
var _deadlock_fx_tween: Tween = null
var _deadlock_border_mat: ShaderMaterial = null
var _deadlock_strips: Array[ColorRect] = []
var _deadlock_strip_mats: Array[ShaderMaterial] = []

var _editor_return_screen: Screen = Screen.MAIN_MENU
var _playing_custom: bool = false
var _custom_current_entry: Dictionary = {}
var _custom_play_list: Array[Dictionary] = []
var _custom_store: CustomLevelStore = null
var _show_custom_levels: bool = false
var _custom_entries_by_idx: Dictionary = {}
var _custom_card_by_key: Dictionary = {}
var _custom_cards: Array[LevelPreviewCard] = []

@onready var _camera_rig: OrbitCameraRig = $World/OrbitCameraRig
@onready var _board_view: BoardView3D = $World/BoardView3D
@onready var _sfx: SfxPlayer = $SfxPlayer
@onready var _deadlock_border: Control = $UI/DeadlockBorder

@onready var _main_menu: Control = $UI/MainMenu
@onready var _level_select: Control = $UI/LevelSelect
@onready var _diff_bar: HBoxContainer = $UI/LevelSelect/Margin/VBox/DiffGroup/DiffScroll/DiffBar
@onready var _virtual_scroll: ScrollContainer = $UI/LevelSelect/Margin/VBox/VirtualScroll
@onready var _virtual_grid: VirtualLevelGrid = $UI/LevelSelect/Margin/VBox/VirtualScroll/VirtualContent
@onready var _custom_tab_btn: Button = $UI/LevelSelect/Margin/VBox/TopBar/BtnCustomTab
@onready var _custom_scroll: ScrollContainer = $UI/LevelSelect/Margin/VBox/CustomScroll
@onready var _custom_grid: GridContainer = $UI/LevelSelect/Margin/VBox/CustomScroll/Margin/CustomGrid
@onready var _custom_empty_label: Label = $UI/LevelSelect/Margin/VBox/CustomScroll/Margin/CustomGrid/CustomEmptyLabel
@onready var _thumb_renderer: LevelThumbnailRenderer = $UI/LevelSelect/ThumbnailRenderer
@onready var _hud: Control = $UI/Hud
@onready var _victory_overlay: Control = $UI/VictoryOverlay
@onready var _settings_overlay: SettingsOverlay = $UI/SettingsOverlay
@onready var _solver_panel: SolverPanel = $UI/SolverPanel
@onready var _state_panel: StatePanel = $UI/StatePanel
@onready var _level_editor: LevelEditorController = $UI/LevelEditor


func _ready() -> void:
	GameCatalog.ensure_loaded()
	_apply_web_font()
	_setup_save_debounce()
	_setup_deadlock_fx()
	if _solver_panel != null:
		_solver_panel.sfx = _sfx
	if _state_panel != null:
		_state_panel.sfx = _sfx
		_state_panel.play_requested.connect(_on_state_play_requested)
		_state_panel.load_requested.connect(_on_state_load_requested)
		_state_panel.copy_requested.connect(_on_state_copy_requested)
		_state_panel.delete_requested.connect(_on_state_delete_requested)
		_state_panel.rename_requested.connect(_on_state_rename_requested)
		_state_panel.save_requested.connect(_on_state_save_requested)
		_state_panel.import_requested.connect(_on_state_import_requested)
	_settings_overlay.setup(_save, _sfx)
	_settings_overlay.settings_changed.connect(_on_settings_changed)
	_settings_overlay.close_requested.connect(_close_settings)
	_apply_settings()
	_setup_editor_integration()
	_connect_world()
	_connect_ui()
	_build_custom_tab_ui()
	_apply_responsive_layout()
	get_viewport().size_changed.connect(_apply_responsive_layout)

	# Show a live 3D puzzle behind the main menu, matching the active session if any
	var diffs: Array[Dictionary] = GameCatalog.get_difficulties()
	if not diffs.is_empty():
		var last_diff: Dictionary = GameCatalog.get_difficulty_by_pack(_save.get_last_pack())
		_selected_diff = last_diff if not last_diff.is_empty() else diffs[0]
		_current_mode = _save.get_last_mode()
		var init_idx: int = int(GameCatalog.parse_level_id(_save.get_last_level_id()).get("index", 1))
		var active_sess: Dictionary = _save.get_active_session()
		if not active_sess.is_empty():
			var active_parsed: Dictionary = GameCatalog.parse_level_id(str(active_sess.get("level_id", "")))
			if not active_parsed.is_empty():
				_current_mode = str(active_sess.get("mode", SaveManager.MODE_CHALLENGE))
				_selected_diff = active_parsed["diff"]
				init_idx = int(active_parsed["index"])
		_load_level(_selected_diff, init_idx, false)

	_show_screen(Screen.MAIN_MENU)
	set_process(false)


func _apply_web_font() -> void:
	# Web builds cannot access host OS fonts via SystemFont; swap in the bundled font only on Web.
	if not OS.has_feature("web"):
		return
	if not ResourceLoader.exists(WEB_FONT_PATH):
		return
	var web_font: Font = load(WEB_FONT_PATH) as Font
	if web_font == null:
		return
	var theme: Theme = _main_menu.theme
	if theme != null:
		theme.default_font = web_font
	if _level_editor != null and _level_editor.theme != null:
		_level_editor.theme.default_font = web_font


func _setup_save_debounce() -> void:
	_save_timer = $SaveTimer as Timer
	_save_timer.timeout.connect(_flush_save)

	if OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge"):
		_web_flush_cb = JavaScriptBridge.create_callback(func(_args: Array) -> void:
			_flush_save()
		)
		var win: JavaScriptObject = JavaScriptBridge.get_interface("window")
		var doc: JavaScriptObject = JavaScriptBridge.get_interface("document")
		if win != null:
			win.addEventListener("pagehide", _web_flush_cb)
		if doc != null:
			doc.addEventListener("visibilitychange", _web_flush_cb)


func _flush_save() -> void:
	if _save_timer != null:
		_save_timer.stop()
	if _save_dirty:
		_save_dirty = false
		_save.save_to_disk()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_flush_save()
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_flush_save()
		if _save.get_mute_on_unfocused() and not _focus_muted:
			_focus_muted = true
			var master_bus: int = AudioServer.get_bus_index("Master")
			if master_bus >= 0:
				AudioServer.set_bus_mute(master_bus, true)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		if _focus_muted:
			_focus_muted = false
			var master_bus: int = AudioServer.get_bus_index("Master")
			if master_bus >= 0:
				AudioServer.set_bus_mute(master_bus, false)


func _apply_language() -> void:
	var pref: String = _save.get_language()
	var locale: String = pref
	if pref == "auto":
		var os_locale: String = OS.get_locale()
		locale = "zh_CN" if os_locale.begins_with("zh") else "en"
	if TranslationServer.get_locale() != locale:
		TranslationServer.set_locale(locale)
	_refresh_localized_ui()


func _refresh_localized_ui() -> void:
	if _settings_overlay != null:
		_settings_overlay.refresh_translations()

	var diffs: Array[Dictionary] = GameCatalog.get_difficulties()
	for i in _diff_buttons.size():
		if i < diffs.size():
			_diff_buttons[i].text = GameCatalog.get_difficulty_label(diffs[i])

	if _virtual_grid != null:
		_virtual_grid.refresh_translations()
	if _custom_tab_btn != null:
		_custom_tab_btn.text = tr("UI_LEVELS_BUILTIN") if _show_custom_levels else tr("UI_LEVELS_CUSTOM")
	if _custom_scroll != null and _custom_scroll.visible:
		_populate_custom_levels()
	if _board != null and _playing_custom and _hud != null:
		_update_hud()

	if _solver_panel != null:
		_solver_panel.refresh_translations()
	if _state_panel != null:
		_state_panel.refresh_translations()
	if _playback_active:
		_update_playback_ui()

	if _level_editor != null:
		_level_editor.refresh_translations()

	if _board != null and not _board.level_id.is_empty():
		_update_hud()


func _apply_settings() -> void:
	_apply_language()
	_save.apply_bindings()
	_apply_gameplay_settings()
	_apply_audio_settings()
	_apply_video_settings()
	_apply_window_mode()
	_apply_accessibility_settings()


func _apply_gameplay_settings() -> void:
	var animations_on: bool = _save.get_animations_enabled()
	_sfx.animations_enabled = animations_on
	_board_view.animations_enabled = animations_on
	_board_view.step_duration = clampf(
		BASE_STEP_DURATION * _save.get_animation_duration_scale(), 0.01, 1.0
	)
	_board_view.wall_fade_enabled = _save.get_wall_fade_enabled()
	_board_view.hover_highlight_enabled = _save.get_hover_highlight_enabled()
	_camera_rig.orbit_sensitivity = _save.get_orbit_sensitivity()


func _apply_audio_settings() -> void:
	_sfx.apply_audio_settings(_save.get_master_volume(), _save.get_sfx_volume())


func _apply_video_settings() -> void:
	var env_node: WorldEnvironment = get_node_or_null("World/WorldEnvironment") as WorldEnvironment
	var key_light: SpotLight3D = get_node_or_null("World/OrbitCameraRig/KeyLight") as SpotLight3D
	var env_res: Environment = env_node.environment if env_node != null else null
	var vp: Viewport = get_viewport()
	QualityManager.apply_to_scene(_save, env_res, key_light, vp)
	if _thumb_renderer != null:
		_thumb_renderer.apply_quality_tier(QualityManager.get_effective_tier(_save))
	if DisplayServer.get_name() != "headless":
		var vsync_mode: int = (
			DisplayServer.VSYNC_ENABLED if _save.get_vsync_enabled() else DisplayServer.VSYNC_DISABLED
		)
		if DisplayServer.window_get_vsync_mode() != vsync_mode:
			DisplayServer.window_set_vsync_mode(vsync_mode)
	var fps_limit: int = _save.get_frame_rate_limit()
	if Engine.max_fps != fps_limit:
		Engine.max_fps = fps_limit


func _apply_accessibility_settings() -> void:
	var overlay: Node = get_node_or_null("/root/ColorblindOverlay")
	if overlay != null and overlay.has_method("apply_from_save"):
		overlay.apply_from_save(_save)


func _should_show_quit_option() -> bool:
	if OS.has_feature("web") or OS.has_feature("android") or OS.has_feature("ios"):
		return false
	return _save.get_window_mode() in ["fullscreen", "exclusive_fullscreen"]


func _update_quit_button_visibility() -> void:
	if _main_menu == null:
		return
	var btn_quit: Button = _main_menu.get_node_or_null("ActionsBox/BtnQuit") as Button
	if btn_quit != null:
		btn_quit.visible = _should_show_quit_option()


func _apply_window_mode() -> void:
	var desired: String = _save.get_window_mode()
	_update_quit_button_visibility()
	if desired == _applied_window_mode:
		return
	_applied_window_mode = desired
	if OS.has_feature("android") or OS.has_feature("ios"):
		return
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_mode(int(WINDOW_MODE_DISPLAY.get(desired, DisplayServer.WINDOW_MODE_WINDOWED)))


func _mark_save_dirty() -> void:
	_save_dirty = true
	if _save_timer != null:
		_save_timer.start()
	else:
		_flush_save()


func _on_settings_changed(section: String) -> void:
	match section:
		"language":
			_apply_language()
		"gameplay":
			_apply_gameplay_settings()
		"video":
			_apply_video_settings()
		"window_mode":
			_apply_window_mode()
		"audio":
			_apply_audio_settings()
		"bindings":
			_save.apply_bindings()
		"accessibility":
			_apply_accessibility_settings()
	_mark_save_dirty()


func _apply_responsive_layout() -> void:
	var win: Window = get_window()
	var win_size: Vector2i = win.size if win != null and win.size.x > 0 and win.size.y > 0 else DisplayServer.window_get_size()
	if win_size.x <= 0 or win_size.y <= 0:
		return

	var is_portrait: bool = win_size.y > win_size.x
	var target_scale: float = 1.0
	if is_portrait:
		var aspect: float = float(win_size.x) / float(win_size.y)
		var target_w: float = 420.0 if aspect < 0.68 else 600.0
		target_scale = clampf(1152.0 / target_w, 1.0, 3.0)
	if win != null and not is_equal_approx(win.content_scale_factor, target_scale):
		win.content_scale_factor = target_scale

	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return

	var safe: Rect2i = DisplayServer.get_display_safe_area()
	var inset_top: int = 0
	var inset_bottom: int = 0
	var inset_left: int = 0
	var inset_right: int = 0
	if safe.size.x > 0 and safe.size.y > 0:
		var scale_x: float = vp_size.x / float(win_size.x)
		var scale_y: float = vp_size.y / float(win_size.y)
		inset_top = int(ceil(float(safe.position.y) * scale_y))
		inset_bottom = int(ceil(float(win_size.y - (safe.position.y + safe.size.y)) * scale_y))
		inset_left = int(ceil(float(safe.position.x) * scale_x))
		inset_right = int(ceil(float(win_size.x - (safe.position.x + safe.size.x)) * scale_x))

	_layout_main_menu(is_portrait, inset_top, inset_bottom)
	_layout_hud(is_portrait, inset_top, inset_bottom, inset_left, inset_right)
	_layout_level_select(is_portrait, inset_top, inset_bottom, inset_left, inset_right)
	_layout_overlays(vp_size)
	if _level_editor != null:
		_level_editor.update_layout(vp_size)


func _layout_main_menu(is_portrait: bool, inset_top: int, inset_bottom: int) -> void:
	var header: VBoxContainer = _main_menu.get_node_or_null("HeaderBox") as VBoxContainer
	var actions: VBoxContainer = _main_menu.get_node_or_null("ActionsBox") as VBoxContainer
	if header == null or actions == null:
		return
	var title: Label = header.get_node("Title") as Label
	var rule: ColorRect = header.get_node("AccentRule") as ColorRect
	var btn_cont: Button = actions.get_node("BtnContinue") as Button
	var btn_levels: Button = actions.get_node("BtnLevels") as Button
	var btn_editor: Button = actions.get_node_or_null("BtnEditor") as Button
	var btn_settings: Button = actions.get_node("BtnSettings") as Button
	var btn_quit: Button = actions.get_node("BtnQuit") as Button
	btn_quit.visible = _should_show_quit_option()

	if is_portrait:
		header.anchor_left = 0.0
		header.anchor_right = 1.0
		header.anchor_top = 0.0
		header.anchor_bottom = 0.0
		header.offset_left = 24.0
		header.offset_right = -24.0
		header.offset_top = float(maxi(44, inset_top + 32))
		header.offset_bottom = header.offset_top + 64.0
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.add_theme_font_size_override("font_size", 34)
		rule.size_flags_horizontal = Control.SIZE_SHRINK_CENTER

		actions.anchor_left = 0.0
		actions.anchor_right = 1.0
		actions.anchor_top = 1.0
		actions.anchor_bottom = 1.0
		actions.offset_left = 24.0
		actions.offset_right = -24.0
		var bot_pad: float = float(maxi(28, inset_bottom + 20))
		actions.offset_bottom = -bot_pad
		actions.offset_top = -bot_pad - 300.0
		actions.alignment = BoxContainer.ALIGNMENT_END
		actions.add_theme_constant_override("separation", 12)
		for btn in [btn_cont, btn_levels, btn_editor, btn_settings, btn_quit]:
			if btn == null:
				continue
			btn.custom_minimum_size.y = 52.0
			btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	else:
		header.anchor_left = 0.0
		header.anchor_right = 0.0
		header.anchor_top = 0.5
		header.anchor_bottom = 0.5
		header.offset_left = 48.0
		header.offset_right = 272.0
		header.offset_top = -124.0
		header.offset_bottom = -64.0
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		title.add_theme_font_size_override("font_size", 36)
		rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN

		actions.anchor_left = 0.0
		actions.anchor_right = 0.0
		actions.anchor_top = 0.5
		actions.anchor_bottom = 0.5
		actions.offset_left = 48.0
		actions.offset_right = 272.0
		actions.offset_top = -32.0
		actions.offset_bottom = 232.0
		actions.alignment = BoxContainer.ALIGNMENT_BEGIN
		actions.add_theme_constant_override("separation", 10)
		btn_cont.custom_minimum_size.y = 46.0
		btn_levels.custom_minimum_size.y = 46.0
		if btn_editor != null:
			btn_editor.custom_minimum_size.y = 44.0
		btn_settings.custom_minimum_size.y = 44.0
		btn_quit.custom_minimum_size.y = 44.0
		for btn in [btn_cont, btn_levels, btn_editor, btn_settings, btn_quit]:
			if btn == null:
				continue
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT


func _layout_hud(is_portrait: bool, inset_top: int, inset_bottom: int, inset_left: int, inset_right: int) -> void:
	var hud_margin: MarginContainer = _hud.get_node_or_null("SafeMargin") as MarginContainer
	if hud_margin != null:
		hud_margin.add_theme_constant_override("margin_top", maxi(12 if is_portrait else 14, inset_top))
		hud_margin.add_theme_constant_override("margin_bottom", maxi(16 if is_portrait else 14, inset_bottom))
		hud_margin.add_theme_constant_override("margin_left", maxi(14 if is_portrait else 18, inset_left))
		hud_margin.add_theme_constant_override("margin_right", maxi(14 if is_portrait else 18, inset_right))

	var btn_menu: Button = _hud.get_node_or_null("SafeMargin/OverlayRoot/TopLeft/BtnMenu") as Button
	if btn_menu != null:
		btn_menu.custom_minimum_size = Vector2(46, 46) if is_portrait else Vector2(40, 40)

	var more_menu: PanelContainer = _get_more_menu()
	if more_menu != null:
		var more_vbox: VBoxContainer = more_menu.get_node_or_null("VBox") as VBoxContainer
		if more_vbox != null:
			for child in more_vbox.get_children():
				if child is Button:
					(child as Button).custom_minimum_size.y = 40.0 if is_portrait else 32.0
		more_menu.anchor_left = 1.0
		more_menu.anchor_right = 1.0
		more_menu.anchor_top = 1.0
		more_menu.anchor_bottom = 1.0
		var menu_bottom: float = -64.0 if is_portrait else -54.0
		more_menu.offset_left = 0.0
		more_menu.offset_right = 0.0
		more_menu.offset_bottom = menu_bottom
		more_menu.offset_top = menu_bottom

	var toolbar: PanelContainer = _hud.get_node_or_null("SafeMargin/OverlayRoot/ToolbarPanel") as PanelContainer
	if toolbar != null:
		var hbox: HBoxContainer = toolbar.get_node("HBox") as HBoxContainer
		if is_portrait:
			toolbar.anchor_left = 0.0
			toolbar.anchor_right = 1.0
			toolbar.anchor_top = 1.0
			toolbar.anchor_bottom = 1.0
			toolbar.offset_left = 0.0
			toolbar.offset_right = 0.0
			toolbar.offset_top = -58.0
			toolbar.offset_bottom = 0.0
			for child in hbox.get_children():
				if child is Button:
					(child as Button).custom_minimum_size = Vector2(48, 48)
					(child as Button).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		else:
			toolbar.anchor_left = 1.0
			toolbar.anchor_right = 1.0
			toolbar.anchor_top = 1.0
			toolbar.anchor_bottom = 1.0
			toolbar.offset_left = -296.0
			toolbar.offset_right = 0.0
			toolbar.offset_top = -48.0
			toolbar.offset_bottom = 0.0
			for child in hbox.get_children():
				if child is Button:
					(child as Button).custom_minimum_size = Vector2(40, 40)
					(child as Button).size_flags_horizontal = Control.SIZE_SHRINK_CENTER

	var pb_panel: PanelContainer = _get_playback_panel()
	if pb_panel != null:
		if is_portrait:
			pb_panel.anchor_left = 0.0
			pb_panel.anchor_right = 1.0
			pb_panel.anchor_top = 1.0
			pb_panel.anchor_bottom = 1.0
			pb_panel.offset_left = 0.0
			pb_panel.offset_right = 0.0
			pb_panel.offset_top = -66.0
			pb_panel.offset_bottom = 0.0
		else:
			pb_panel.anchor_left = 1.0
			pb_panel.anchor_right = 1.0
			pb_panel.anchor_top = 1.0
			pb_panel.anchor_bottom = 1.0
			pb_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			pb_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
			pb_panel.offset_left = 0.0
			pb_panel.offset_right = 0.0
			pb_panel.offset_top = 0.0
			pb_panel.offset_bottom = 0.0
			pb_panel.reset_size()


func _layout_level_select(is_portrait: bool, inset_top: int, inset_bottom: int, inset_left: int, inset_right: int) -> void:
	var lvl_margin: MarginContainer = _level_select.get_node_or_null("Margin") as MarginContainer
	if lvl_margin != null:
		lvl_margin.add_theme_constant_override("margin_top", maxi(12 if is_portrait else 18, inset_top))
		lvl_margin.add_theme_constant_override("margin_bottom", maxi(14 if is_portrait else 18, inset_bottom))
		lvl_margin.add_theme_constant_override("margin_left", maxi(14 if is_portrait else 24, inset_left))
		lvl_margin.add_theme_constant_override("margin_right", maxi(14 if is_portrait else 24, inset_right))

	var diff_scroll: ScrollContainer = _level_select.get_node_or_null("Margin/VBox/DiffGroup/DiffScroll") as ScrollContainer
	if diff_scroll != null:
		diff_scroll.custom_minimum_size.y = 44.0 if is_portrait else 38.0
	for btn in _diff_buttons:
		btn.custom_minimum_size.y = 42.0 if is_portrait else 36.0
	if _custom_grid != null:
		var vp_w: float = get_viewport().get_visible_rect().size.x
		_custom_grid.columns = clampi(int((vp_w - 70.0) / 164.0), 2, 6)


func _layout_overlays(vp_size: Vector2) -> void:
	var victory_card: PanelContainer = _victory_overlay.get_node_or_null("Center/Card") as PanelContainer
	if victory_card != null:
		victory_card.custom_minimum_size.x = minf(340.0, vp_size.x - 32.0)
	if _settings_overlay != null:
		_settings_overlay.update_layout()
	if _solver_panel != null:
		_solver_panel.update_layout(vp_size)
	if _state_panel != null:
		_state_panel.update_layout(vp_size)


func _connect_world() -> void:
	_camera_rig.cell_clicked.connect(_on_cell_clicked)
	_camera_rig.cell_hovered.connect(_on_cell_hovered)
	_camera_rig.camera_moved.connect(_board_view.update_face_culling)
	_board_view.animation_finished.connect(_on_animation_finished)
	_board_view.crate_slide_started.connect(_sfx.play_crate_slide)
	_board_view.pusher_slide_started.connect(_sfx.play_pusher_slide)
	_board_view.edge_flip_started.connect(_sfx.play_edge_flip)
	_board_view.crate_stopped.connect(_sfx.play_impact_stop)
	_board_view.pusher_stopped.connect(_sfx.play_pusher_stop)
	_board_view.piston_exhausted.connect(_sfx.play_piston_exhaust)
	_board_view.deadlock_state_changed.connect(_on_deadlock_state_changed)
	_board_view.update_face_culling(_camera_rig.get_camera_world_position())


func _on_cell_hovered(face: int, row: int, col: int) -> void:
	if (
		_screen != Screen.GAMEPLAY or _victory_overlay.visible or _settings_overlay.visible
		or _solver_running or _solver_autoplay or _playback_active
	):
		_board_view.set_hovered_waypoint(Vector3i(-1, -1, -1))
		_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		return
	if face < 0 or _board_view.is_animating():
		_board_view.set_hovered_waypoint(Vector3i(-1, -1, -1))
		_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		return
	var hovered := Vector3i(face, row, col)
	if _waypoint_moves.has(hovered):
		_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		_board_view.set_hovered_waypoint(hovered)
		return
	_board_view.set_hovered_waypoint(Vector3i(-1, -1, -1))
	if _board.get_cell(face, row, col) == BoardState.CELL_CRATE:
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		_board_view.set_hovered_crate(hovered)
		return
	_board_view.set_hovered_crate(Vector3i(-1, -1, -1))
	var owner: Vector3i = _board.find_owner_pusher(face, row, col)
	_board_view.set_hovered_pusher(owner)


func _connect_ui() -> void:
	# Main Menu
	_main_menu.get_node("ActionsBox/BtnContinue").pressed.connect(_on_continue_pressed)
	_main_menu.get_node("ActionsBox/BtnLevels").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_current_mode = SaveManager.MODE_CHALLENGE
		_show_screen(Screen.LEVEL_SELECT)
	)
	_main_menu.get_node("ActionsBox/BtnEditor").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_open_editor_from_main()
	)
	_main_menu.get_node("ActionsBox/BtnSettings").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_open_settings()
	)
	_main_menu.get_node("ActionsBox/BtnQuit").pressed.connect(func() -> void:
		_sfx.play_ui_back()
		_quit_game()
	)

	# Level Select (Unified virtualized preview browser)
	_level_select.get_node("Margin/VBox/TopBar/BtnBack").pressed.connect(func() -> void:
		_sfx.play_ui_back()
		_show_screen(Screen.MAIN_MENU)
	)
	_build_difficulty_bar()
	_virtual_grid.level_selected.connect(func(lv_idx: int) -> void:
		_sfx.play_level_load()
		_load_level(_selected_diff, lv_idx, true)
		_show_screen(Screen.GAMEPLAY)
	)

	# Game HUD
	_hud.get_node("SafeMargin/OverlayRoot/TopLeft/BtnMenu").pressed.connect(_open_main_menu)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnPrev").pressed.connect(func() -> void:
		_sfx.play_level_load()
		_step_level(-1)
	)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnNext").pressed.connect(func() -> void:
		_sfx.play_level_load()
		_step_level(1)
	)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndo").pressed.connect(_do_undo)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnRedo").pressed.connect(_do_redo)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndoAll").pressed.connect(_do_undo_all)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnMore").pressed.connect(_on_more_pressed)
	_hud.get_node("SafeMargin/OverlayRoot/MoreMenu/VBox/BtnRedoAll").pressed.connect(_do_redo_all)
	_hud.get_node("SafeMargin/OverlayRoot/MoreMenu/VBox/BtnStates").pressed.connect(_on_more_states_pressed)
	_hud.get_node("SafeMargin/OverlayRoot/MoreMenu/VBox/BtnSolve").pressed.connect(_on_more_solve_pressed)
	_hud.get_node("MoreBackdrop").gui_input.connect(_on_more_backdrop_gui_input)
	_connect_playback_ui()

	# Victory Overlay
	_victory_overlay.get_node("Center/Card/VBox/BtnNext").pressed.connect(func() -> void:
		_sfx.play_level_load()
		_victory_overlay.visible = false
		_sync_camera_interaction()
		_step_level(1)
	)
	_victory_overlay.get_node("Center/Card/VBox/ButtonsRow/BtnReplay").pressed.connect(func() -> void:
		_victory_overlay.visible = false
		_sync_camera_interaction()
		_do_reset()
	)
	_victory_overlay.get_node("Center/Card/VBox/ButtonsRow/BtnLevels").pressed.connect(func() -> void:
		_sfx.play_ui_back()
		_victory_overlay.visible = false
		_show_screen(Screen.LEVEL_SELECT)
	)

	# Settings Overlay is self-contained in SettingsOverlay.


func _open_settings() -> void:
	_set_more_menu_open(false)
	_settings_overlay.sync_from_save()
	_settings_overlay.update_layout()
	_animate_overlay_in(_settings_overlay)
	_sync_camera_interaction()


func _close_settings() -> void:
	_save_dirty = false
	if _save_timer != null:
		_save_timer.stop()
	_save.save_to_disk()
	_settings_overlay.visible = false
	_sync_camera_interaction()


func _sync_camera_interaction() -> void:
	if _camera_rig != null:
		_camera_rig.interaction_enabled = (
			(_screen == Screen.GAMEPLAY or _screen == Screen.EDITOR)
			and not _victory_overlay.visible
			and not _settings_overlay.visible
			and not _more_menu_open
		)


func _animate_overlay_in(overlay: Control) -> void:
	overlay.visible = true
	overlay.modulate.a = 0.0
	var card: Control = overlay.get_node_or_null("Center/Card") as Control
	var tw: Tween = create_tween().set_parallel(true)
	tw.tween_property(overlay, "modulate:a", 1.0, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if card != null:
		card.pivot_offset = card.size * 0.5
		card.scale = Vector2(0.97, 0.97)
		tw.tween_property(card, "scale", Vector2.ONE, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _show_screen(scr: Screen) -> void:
	_stop_victory_chime_tween()
	_set_more_menu_open(false)
	var leaving_editor: bool = _screen == Screen.EDITOR and scr != Screen.EDITOR
	if scr != Screen.GAMEPLAY:
		_clear_crate_selection()
		_stop_solver()
		_solver_panel.close()
		_exit_playback()
		if _state_panel != null:
			_state_panel.close()
	if leaving_editor and _level_editor != null:
		_level_editor.deactivate()
		_restore_world_from_editor()
	_screen = scr
	_main_menu.visible = (scr == Screen.MAIN_MENU)
	_level_select.visible = (scr == Screen.LEVEL_SELECT)
	_hud.visible = (scr == Screen.GAMEPLAY)
	if _level_editor != null:
		_level_editor.visible = (scr == Screen.EDITOR)
	_victory_overlay.visible = false
	_settings_overlay.visible = false
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.disable_3d = (scr == Screen.LEVEL_SELECT)
	if scr == Screen.EDITOR and _level_editor != null:
		_level_editor.activate()
	_sync_camera_interaction()
	if scr != Screen.LEVEL_SELECT and _thumb_renderer != null:
		_thumb_renderer.cancel_all()

	match scr:
		Screen.MAIN_MENU:
			var btn_cont: Button = _main_menu.get_node("ActionsBox/BtnContinue")
			btn_cont.visible = _save.has_active_session()
		Screen.LEVEL_SELECT:
			_populate_level_browser(true)
		Screen.GAMEPLAY:
			_update_hud()
		Screen.EDITOR:
			pass
	_sync_deadlock_effect()


func _build_difficulty_bar() -> void:
	_diff_normal_style = DIFF_NORMAL_STYLE
	_diff_hover_style = DIFF_HOVER_STYLE
	_diff_active_style = DIFF_ACTIVE_STYLE

	_diff_buttons.clear()
	for diff in GameCatalog.get_difficulties():
		var btn: Button = Button.new()
		btn.text = GameCatalog.get_difficulty_label(diff)
		btn.custom_minimum_size = Vector2(0, 36)
		btn.mouse_filter = Control.MOUSE_FILTER_PASS
		btn.add_theme_font_size_override("font_size", 14)
		btn.add_theme_stylebox_override("normal", _diff_normal_style)
		btn.add_theme_stylebox_override("hover", _diff_hover_style)
		btn.add_theme_stylebox_override("pressed", _diff_active_style)
		btn.pressed.connect(func() -> void:
			if str(_selected_diff.get("pack", "")) == str(diff["pack"]):
				return
			_sfx.play_ui_click()
			_selected_diff = diff
			_populate_level_browser(false)
		)
		_diff_bar.add_child(btn)
		_diff_buttons.append(btn)


func _update_diff_bar_selection() -> void:
	var diffs: Array[Dictionary] = GameCatalog.get_difficulties()
	var sel_key: String = str(_selected_diff.get("pack", ""))
	for i in _diff_buttons.size():
		var btn: Button = _diff_buttons[i]
		var is_sel: bool = i < diffs.size() and str(diffs[i].get("pack", "")) == sel_key
		if is_sel:
			btn.add_theme_stylebox_override("normal", _diff_active_style)
			btn.add_theme_color_override("font_color", Color(0.91, 0.72, 0.29, 1.0))
		else:
			btn.add_theme_stylebox_override("normal", _diff_normal_style)
			btn.add_theme_color_override("font_color", Color(0.6, 0.64, 0.71, 1.0))


func _populate_level_browser(scroll_to_current: bool) -> void:
	var diff_group: Control = _level_select.get_node_or_null("Margin/VBox/DiffGroup") as Control
	if _custom_tab_btn != null:
		_custom_tab_btn.text = tr("UI_LEVELS_BUILTIN") if _show_custom_levels else tr("UI_LEVELS_CUSTOM")
	if _show_custom_levels:
		if diff_group != null:
			diff_group.visible = false
		_virtual_scroll.visible = false
		if _custom_scroll != null:
			_custom_scroll.visible = true
		if _thumb_renderer != null:
			_thumb_renderer.cancel_all()
		_populate_custom_levels()
		return
	if diff_group != null:
		diff_group.visible = true
	_virtual_scroll.visible = true
	if _custom_scroll != null:
		_custom_scroll.visible = false
	_update_diff_bar_selection()
	var prog: Dictionary = GameCatalog.get_difficulty_progress(_save, _selected_diff, _current_mode)
	var prog_label: Label = _level_select.get_node("Margin/VBox/TopBar/ProgressLabel")
	prog_label.text = "%d / %d" % [int(prog["done"]), int(prog["total"])]

	var previews: Array[Dictionary] = GameCatalog.get_pack_previews(_selected_diff)
	var active_id: String = ""
	if _save.has_active_session():
		active_id = str(_save.get_active_session().get("level_id", ""))
	_virtual_grid.setup(
		_virtual_scroll, previews, _save, int(_selected_diff.get("num", 0)), active_id, _thumb_renderer
	)

	if scroll_to_current and int(_selected_diff.get("num", 0)) == _loaded_diff_num:
		call_deferred("_deferred_scroll_to_current")
	else:
		_virtual_scroll.scroll_vertical = 0
		_virtual_grid.call_deferred("refresh_layout")


func _deferred_scroll_to_current() -> void:
	_virtual_grid.refresh_layout()
	_virtual_grid.scroll_to_level(_current_level_index)


func _on_continue_pressed() -> void:
	_sfx.play_level_load()
	var sess: Dictionary = _save.get_active_session()
	if sess.is_empty():
		return
	var parsed: Dictionary = GameCatalog.parse_level_id(str(sess.get("level_id", "")))
	if parsed.is_empty():
		return
	var mode: String = str(sess.get("mode", SaveManager.MODE_CHALLENGE))
	var moves_str: String = str(sess.get("moves", ""))
	var already_shown: bool = (
		_current_mode == mode
		and _loaded_diff_num == int(parsed["diff"]["num"])
		and _current_level_index == int(parsed["index"])
		and _board.level_id == str(sess.get("level_id", ""))
		and _board.get_moves_notation() == moves_str
	)
	_current_mode = mode
	_selected_diff = parsed["diff"]
	if not already_shown:
		_load_level(_selected_diff, int(parsed["index"]), false)
	_show_screen(Screen.GAMEPLAY)


func _load_level(diff: Dictionary, index_1based: int, save_meta: bool) -> void:
	_stop_victory_chime_tween()
	_set_more_menu_open(false)
	_clear_crate_selection()
	_stop_solver()
	_solver_panel.close()
	_exit_playback()
	if _state_panel != null:
		_state_panel.close()
	_playing_custom = false
	_custom_current_entry = {}
	if diff.is_empty():
		return
	var pack_name: String = str(diff.get("pack", ""))
	var path: String = str(diff.get("path", ""))
	if path.is_empty():
		path = GameCatalog.pack_file_path(pack_name)
	if path.is_empty():
		push_error("Failed to resolve level pack: %s" % pack_name)
		return
	var lv: Dictionary = CwlLoader.load_level_from_pack(path, index_1based)
	if not bool(lv.get("ok", false)):
		push_error("Failed to load %s #%d: %s" % [pack_name, index_1based, str(lv.get("error", ""))])
		return
	var previews: Array[Dictionary] = GameCatalog.get_pack_previews(diff)
	if index_1based >= 1 and index_1based <= previews.size():
		var effective_id: String = str(previews[index_1based - 1].get("id", ""))
		if not effective_id.is_empty():
			lv["id"] = effective_id
	_selected_diff = diff
	_loaded_diff_num = int(diff.get("num", 0))
	_current_level_index = index_1based
	_victory_shown = false

	_board.load_level(lv)
	var sess: Dictionary = _save.get_level_session(_board.level_id, _current_mode)
	var moves_str: String = str(sess.get("moves", ""))
	if not moves_str.is_empty() and not _board.replay_moves(moves_str):
		_board.reset()
		if save_meta:
			_save.clear_level_session(_board.level_id)
	_camera_rig.set_board_size(_board.size)
	_board_view.bind_board(_board)
	_prev_satisfied_count = _count_satisfied_targets()

	if save_meta:
		_save.set_last_played(_current_mode, pack_name, _board.level_id)
		_persist_session()
	_refresh_state_panel()
	_update_hud()


func _step_level(delta: int) -> void:
	_stop_victory_chime_tween()
	if _playing_custom and not _custom_play_list.is_empty():
		var cur_pos: int = 0
		for i in _custom_play_list.size():
			var e: Dictionary = _custom_play_list[i]
			if str(e.get("path", "")) == str(_custom_current_entry.get("path", "")) \
				and int(e.get("index", 0)) == int(_custom_current_entry.get("index", 0)):
				cur_pos = i
				break
		cur_pos = posmod(cur_pos + delta, _custom_play_list.size())
		_play_custom_entry(_custom_play_list[cur_pos], false)
		return
	var diffs: Array[Dictionary] = GameCatalog.get_difficulties()
	if diffs.is_empty():
		return
	var cur_pos: int = 0
	for i in diffs.size():
		if str(diffs[i].get("pack", "")) == str(_selected_diff.get("pack", "")):
			cur_pos = i
			break
	var pack_count: int = GameCatalog.get_pack_level_count(_selected_diff)
	var next_idx: int = _current_level_index + delta
	if delta > 0 and next_idx > pack_count:
		cur_pos = (cur_pos + 1) % diffs.size()
		_selected_diff = diffs[cur_pos]
		next_idx = 1
	elif delta < 0 and next_idx < 1:
		cur_pos = posmod(cur_pos - 1, diffs.size())
		_selected_diff = diffs[cur_pos]
		next_idx = maxi(1, GameCatalog.get_pack_level_count(_selected_diff))
	_load_level(_selected_diff, next_idx, true)
	_victory_overlay.visible = false
	_sync_camera_interaction()


func _process(_delta: float) -> void:
	if not _solver_running:
		return
	var outcome: Dictionary = AlgorithmBridge.poll_outcome(_solver.poll_solve())
	var status: String = str(outcome["status"])
	if status == "SEARCHING":
		_solver_panel.update_stats(int(outcome["expanded"]), int(outcome["generated"]))
		return
	_solver_running = false
	set_process(false)
	_stop_solve_pulse()
	_solver_panel.update_stats(int(outcome["expanded"]), int(outcome["generated"]))
	_solver_panel.finish(status)
	if status == "SOLVED":
		var elapsed_sec: float = maxf(0.0, float(Time.get_ticks_msec() - _solver_started_at_ms) / 1000.0)
		var meta: String = SolverPanel.format_duration(elapsed_sec)
		var sol_moves: Array = outcome.get("moves", [])
		var sol_str: String = str(outcome.get("solution", "")).strip_edges()
		if sol_str.is_empty() and not sol_moves.is_empty():
			var typed_sol: Array[Vector3i] = []
			for mv in sol_moves:
				if mv is Vector3i:
					typed_sol.append(mv as Vector3i)
			sol_str = CubeTopology.format_moves(typed_sol, _board.size)
		var prefix_str: String = _board.get_moves_notation().strip_edges()
		var full_str: String = sol_str if prefix_str.is_empty() else (
			prefix_str if sol_str.is_empty() else (prefix_str + " " + sol_str)
		)
		var total_steps: int = _board.moves_count + sol_moves.size()
		var saved_entry: Dictionary = {}
		if not _playing_custom and not _board.level_id.is_empty() and not full_str.is_empty():
			saved_entry = _save.add_saved_state(
				_board.level_id, full_str, maxi(1, total_steps), true, "solver", meta
			)
			_mark_save_dirty()
			_refresh_state_panel()
		elif not full_str.is_empty():
			saved_entry = {
				"id": -1,
				"moves": full_str,
				"steps": maxi(1, total_steps),
				"solved": true,
				"source": "solver",
				"meta": meta,
			}
		_sfx.play_solver_solved()
		if not saved_entry.is_empty():
			_start_playback(saved_entry)
	elif status == "NO_SOLUTION":
		_sfx.play_solver_fail()
		_flash_solve_button_error()
	elif status == "LIMIT_EXCEEDED" or status == "ERROR":
		_sfx.play_solver_fail()
	_update_hud()


func _on_solve_pressed() -> void:
	if _solver_running or _solver_autoplay:
		_sfx.play_ui_back()
		_stop_solver()
		return
	if (
		_screen != Screen.GAMEPLAY or _victory_overlay.visible or _settings_overlay.visible
		or _board.is_solved()
	):
		return
	_clear_crate_selection()
	_clear_click_queue()
	if _playback_active:
		_exit_playback()
	if _state_panel != null:
		_state_panel.close()
	var options: Dictionary = AlgorithmBridge.solve_options(_save)
	var started: Dictionary = _solver.start_solve(_board.size, _board.cells, _board.dest, options)
	_solver_panel.open(
		AlgorithmBridge.algorithm_label_key(options), AlgorithmBridge.strategy_label_key(options)
	)
	if bool(started.get("ok", false)):
		_sfx.play_solver_start()
		_solver_started_at_ms = Time.get_ticks_msec()
		_solver_running = true
		set_process(true)
		_start_solve_pulse()
	else:
		_sfx.play_solver_fail()
		_solver_panel.finish("ERROR")
	_update_hud()


func _stop_solver() -> void:
	var notify_panel: bool = _solver_running or (_solver_autoplay and _autoplay_from_solver)
	_solver_running = false
	set_process(false)
	if _solver.available:
		_solver.stop_solve()
	_finish_autoplay()
	_stop_solve_pulse()
	if notify_panel:
		_solver_panel.finish("IDLE")
	_update_hud()


func _start_autoplay(moves: Array, from_solver: bool = true) -> void:
	_finish_autoplay()
	_solver_autoplay = true
	_autoplay_from_solver = from_solver
	_autoplay_stepping = false
	_autoplay.start(moves)
	if not _autoplay.has_next() or _board.is_solved():
		_finish_autoplay()
		return
	_schedule_autoplay_step()


func _finish_autoplay() -> void:
	_autoplay.stop()
	_solver_autoplay = false
	_autoplay_from_solver = false
	_autoplay_step_pending = false
	_autoplay_stepping = false
	_stop_solve_pulse()
	_update_hud()


func _schedule_autoplay_step() -> void:
	if not _solver_autoplay or _autoplay_step_pending:
		return
	_autoplay_step_pending = true
	call_deferred("_autoplay_step", _autoplay.token())


func _autoplay_step(token: int) -> void:
	if not _autoplay.is_current(token):
		return
	_autoplay_step_pending = false
	if not _solver_autoplay or _autoplay_stepping:
		return
	if _screen != Screen.GAMEPLAY or _board.is_solved() or not _autoplay.has_next():
		_finish_autoplay()
		return
	if _board_view.is_animating():
		_schedule_autoplay_step()
		return
	var mv: Vector3i = _autoplay.next()
	_autoplay_stepping = true
	_try_activate(mv.x, mv.y, mv.z)
	_autoplay_stepping = false
	if not _solver_autoplay:
		return
	if _board.is_solved():
		if not _victory_shown and not _board_view.is_animating():
			_finish_autoplay()
			_on_level_solved()
		return
	if not _board_view.is_animating():
		_schedule_autoplay_step()


func _select_crate(crate_cell: Vector3i) -> void:
	_clear_crate_selection()
	if not _solver.available:
		return
	var result: Dictionary = _solver.crate_waypoints(
		_board.size, _board.cells, _board.dest, crate_cell, {"max_states": WAYPOINT_MAX_STATES}
	)
	if not bool(result.get("ok", false)):
		var err: String = str(result.get("error", ""))
		if err != "extension_unavailable":
			_sfx.play_blocked()
		return

	var parsed_waypoints: Dictionary = WaypointParser.parse(
		result.get("restorable", []), result.get("mutating", []), crate_cell
	)
	var restorable_cells: Array[Vector3i] = parsed_waypoints["restorable"]
	var mutating_cells: Array[Vector3i] = parsed_waypoints["mutating"]

	if restorable_cells.is_empty() and mutating_cells.is_empty():
		_sfx.play_blocked()
		return

	_waypoint_moves = parsed_waypoints["moves"]
	_waypoint_trajectories = parsed_waypoints["trajectories"]
	_selected_crate = crate_cell
	_board_view.set_selected_crate(crate_cell)
	_board_view.set_waypoints(restorable_cells, mutating_cells, _waypoint_trajectories)
	_sfx.play_waypoint_select()


func _clear_crate_selection() -> void:
	var had_selection: bool = _selected_crate.x >= 0 or not _waypoint_moves.is_empty()
	_selected_crate = Vector3i(-1, -1, -1)
	_waypoint_moves.clear()
	_waypoint_trajectories.clear()
	if had_selection and _board_view != null:
		_board_view.clear_crate_selection()


func _on_cell_clicked(face: int, row: int, col: int) -> void:
	if (
		_screen != Screen.GAMEPLAY or _victory_overlay.visible or _settings_overlay.visible
		or _solver_running or _solver_autoplay or _playback_active
	):
		return
	if _board_view.is_animating():
		_clear_crate_selection()
		if face >= 0:
			_camera_rig.enqueue_click(face, row, col)
		return
	if face < 0:
		_clear_crate_selection()
		return
	var clicked := Vector3i(face, row, col)
	if _waypoint_moves.has(clicked):
		var moves: Array = _waypoint_moves[clicked]
		_clear_crate_selection()
		_sfx.play_ui_click()
		_start_autoplay(moves, false)
		return
	if _board.get_cell(face, row, col) == BoardState.CELL_CRATE:
		if clicked == _selected_crate:
			_clear_crate_selection()
			_sfx.play_ui_back()
		else:
			_select_crate(clicked)
		return
	_clear_crate_selection()
	_try_activate(face, row, col)


func _on_animation_finished() -> void:
	if _autoplay_stepping or _pb_stepping:
		return
	if _playback_active:
		if _pb_step >= _pb_total:
			_set_pb_playing(false)
		elif _pb_playing:
			_schedule_pb_step()
		return
	if _board.is_solved() and not _victory_shown and _screen == Screen.GAMEPLAY:
		if _solver_autoplay:
			_finish_autoplay()
		_on_level_solved()
		return
	if _solver_autoplay:
		_schedule_autoplay_step()
		return
	var queued: Vector3i = _camera_rig.pop_queued_click()
	if queued.x >= 0:
		_try_activate(queued.x, queued.y, queued.z)
		if _board_view.is_animating():
			return
	_schedule_hover_refresh()


func _schedule_hover_refresh() -> void:
	if _hover_refresh_pending:
		return
	_hover_refresh_pending = true
	await get_tree().physics_frame
	_hover_refresh_pending = false
	if not is_inside_tree() or _board_view.is_animating():
		return
	_camera_rig.refresh_hover()


func _try_activate(face: int, row: int, col: int) -> void:
	var owner: Vector3i = _board.find_owner_pusher(face, row, col)
	if owner.x < 0:
		return
	var ev: Dictionary = _board.apply_move(owner.x, owner.y, owner.z)
	if not bool(ev.get("ok", false)):
		_sfx.play_blocked()
		return

	_play_move_sfx(ev)
	_persist_session()
	_update_hud()
	_board_view.play_move_event(ev)


func _play_move_sfx(ev: Dictionary) -> void:
	var ev_type: String = str(ev.get("type", ""))
	var length: int = int(ev.get("length", 1))
	if ev_type == "expand":
		_sfx.play_extend(length)
	else:
		_sfx.play_retract(length)

	var new_sat: int = _count_satisfied_targets()
	if new_sat > _prev_satisfied_count:
		if not _board.is_solved():
			_sfx.play_target_lock()
	elif new_sat < _prev_satisfied_count:
		_sfx.play_target_leave()
	_prev_satisfied_count = new_sat


func _on_level_solved() -> void:
	if _playback_active:
		return
	_set_more_menu_open(false)
	_clear_crate_selection()
	_victory_shown = true
	_sync_deadlock_effect()
	_sfx.play_level_complete()
	var title: Label = _victory_overlay.get_node("Center/Card/VBox/Title")
	var stars_row: HBoxContainer = _victory_overlay.get_node("Center/Card/VBox/StarsRow")
	var detail: Label = _victory_overlay.get_node("Center/Card/VBox/DetailLabel")

	if _playing_custom:
		if _board.par > 0:
			var c_stars: int = BoardState.compute_stars(_board.par, _board.moves_count)
			title.text = tr(BoardState.star_message_key(c_stars))
			stars_row.visible = true
			var sf: Texture2D = preload("res://assets/ui/icons/star_filled.svg")
			var se: Texture2D = preload("res://assets/ui/icons/star_empty.svg")
			for i in range(3):
				var st: TextureRect = stars_row.get_child(i) as TextureRect
				var fl: bool = (i + 1) <= c_stars
				st.texture = sf if fl else se
				st.modulate = Color(0.95, 0.78, 0.3, 1.0) if fl else Color(0.55, 0.59, 0.66, 0.75)
			detail.text = tr("UI_VICTORY_MOVES") % _board.moves_count
		else:
			title.text = tr("UI_VICTORY_EXCELLENT")
			stars_row.visible = false
			detail.text = tr("UI_VICTORY_MOVES") % _board.moves_count
	elif _current_mode == SaveManager.MODE_RELAX:
		_save.mark_relax_passed(str(_selected_diff["pack"]), _board.level_id)
		title.text = tr("UI_VICTORY_EXCELLENT")
		stars_row.visible = false
		detail.text = tr("UI_VICTORY_MOVES") % _board.moves_count
	else:
		var stars: int = BoardState.compute_stars(_board.par, _board.moves_count)
		var prev_best: int = _save.get_best_moves(_board.level_id)
		var is_improved_record: bool = _save.record_challenge_clear(_board.level_id, _board.moves_count) and prev_best > 0
		var hit_par: bool = _board.moves_count <= _board.par
		if hit_par or is_improved_record:
			_stop_victory_chime_tween()
			_victory_chime_tween = create_tween()
			if hit_par:
				_victory_chime_tween.tween_interval(0.28)
				_victory_chime_tween.tween_callback(_sfx.play_par_bonus)
			if is_improved_record:
				_victory_chime_tween.tween_interval(0.30 if hit_par else 0.28)
				_victory_chime_tween.tween_callback(_sfx.play_new_record)
		var best: int = _save.get_best_moves(_board.level_id)
		title.text = tr(BoardState.star_message_key(stars))
		stars_row.visible = true
		var star_filled: Texture2D = preload("res://assets/ui/icons/star_filled.svg")
		var star_empty: Texture2D = preload("res://assets/ui/icons/star_empty.svg")
		for i in range(3):
			var star_tex: TextureRect = stars_row.get_child(i) as TextureRect
			var filled: bool = (i + 1) <= stars
			star_tex.texture = star_filled if filled else star_empty
			star_tex.modulate = Color(0.95, 0.78, 0.3, 1.0) if filled else Color(0.55, 0.59, 0.66, 0.75)
		detail.text = tr("UI_VICTORY_DETAIL") % [_board.moves_count, _board.par, best]

	if not _playing_custom:
		if not _board.level_id.is_empty() and _board.moves_count > 0:
			_save.add_saved_state(
				_board.level_id, _board.get_moves_notation(), _board.moves_count, true, "player", ""
			)
			_refresh_state_panel()
		_save.clear_level_session(_board.level_id)
		_save.clear_active_session()
		_save.save_to_disk()
	_clear_crate_selection()
	_update_hud()
	_animate_overlay_in(_victory_overlay)
	_sync_camera_interaction()


func _do_undo() -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible or _playback_active:
		return
	_clear_crate_selection()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_clear_click_queue()
	if _board.undo():
		_sfx.play_undo()
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
		_persist_session()
		_update_hud()


func _do_redo() -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible or _playback_active:
		return
	_clear_crate_selection()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_clear_click_queue()
	if _board.redo():
		_sfx.play_redo()
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
		_persist_session()
		_update_hud()


func _do_undo_all() -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible or _playback_active:
		return
	_stop_victory_chime_tween()
	_set_more_menu_open(false)
	_clear_crate_selection()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_clear_click_queue()
	if _board.undo_all():
		_sfx.play_reset()
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
		_persist_session()
		_update_hud()


func _do_redo_all() -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible or _playback_active:
		return
	_set_more_menu_open(false)
	_clear_crate_selection()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_clear_click_queue()
	if _board.redo_all():
		_sfx.play_redo()
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
		_persist_session()
		_update_hud()


func _do_reset() -> void:
	if _screen != Screen.GAMEPLAY or _playback_active:
		return
	_stop_victory_chime_tween()
	_set_more_menu_open(false)
	_clear_crate_selection()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_clear_click_queue()
	_victory_shown = false
	_victory_overlay.visible = false
	_sync_camera_interaction()
	_board.reset()
	_sfx.play_reset()
	_board_view.rebuild_dynamic()
	_prev_satisfied_count = _count_satisfied_targets()
	_persist_session()
	_update_hud()


func _stop_victory_chime_tween() -> void:
	if _victory_chime_tween != null and _victory_chime_tween.is_valid():
		_victory_chime_tween.kill()
	_victory_chime_tween = null


func _clear_click_queue() -> void:
	while _camera_rig.pop_queued_click().x >= 0:
		pass


func _persist_session() -> void:
	if _playing_custom:
		return
	if _board.level_id.is_empty():
		return
	if _board.is_solved():
		_save.clear_level_session(_board.level_id)
		if str(_save.get_active_session().get("level_id", "")) == _board.level_id:
			_save.clear_active_session()
	else:
		_save.save_active_session(_current_mode, _board.level_id, _board.get_moves_notation())
	_mark_save_dirty()


func _update_hud() -> void:
	var lv_title: Label = _hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/TitleRow/LevelTitle")
	var stars_row: HBoxContainer = _hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/TitleRow/StarsRow")
	var relax_check: TextureRect = _hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/TitleRow/RelaxCheckIcon")
	var status: Label = _hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/StatusLabel")
	var btn_undo: Button = _hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndo")
	var btn_redo: Button = _hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnRedo")
	var btn_undo_all: Button = _hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndoAll")

	if _playing_custom:
		var c_title: String = str(_custom_current_entry.get("title", ""))
		if c_title.is_empty():
			c_title = str(_custom_current_entry.get("id", ""))
		if c_title.is_empty():
			c_title = tr("UI_LEVELS_CUSTOM")
		lv_title.text = c_title
		stars_row.visible = false
		relax_check.visible = false
		status.text = tr("UI_HUD_STATUS_UNSOLVED") % [_board.moves_count, _board.par]
		var custom_solver_busy: bool = _solver_running or _solver_autoplay
		btn_undo.disabled = custom_solver_busy or not _board.can_undo()
		btn_redo.disabled = custom_solver_busy or not _board.can_redo()
		btn_undo_all.disabled = custom_solver_busy or not _board.can_undo()
		_update_hud_more_tools(custom_solver_busy)
		if _state_panel != null:
			_state_panel.set_can_save_current(not _playback_active and _board.moves_count > 0)
		if _playback_active:
			_update_playback_ui()
		else:
			_set_toolbar_mode(false)
		return
	lv_title.text = "%s #%d" % [GameCatalog.get_difficulty_label(_selected_diff), _current_level_index]
	if _current_mode == SaveManager.MODE_RELAX:
		var passed: bool = _save.is_relax_passed(str(_selected_diff["pack"]), _board.level_id)
		stars_row.visible = false
		relax_check.visible = passed
		status.text = tr("UI_HUD_SOLVED") if passed else tr("UI_HUD_UNSOLVED")
	else:
		var best: int = _save.get_best_moves(_board.level_id)
		relax_check.visible = false
		if best > 0:
			var stars: int = _save.get_best_stars(_board.level_id, _board.par)
			stars_row.visible = stars > 0
			for i in range(3):
				var star_tex: TextureRect = stars_row.get_child(i) as TextureRect
				var filled: bool = (i + 1) <= stars
				star_tex.texture = TEX_STAR_FILLED if filled else TEX_STAR_EMPTY
				star_tex.modulate = COL_STAR_GOLD if filled else COL_STAR_EMPTY
			status.text = tr("UI_HUD_STATUS") % [_board.moves_count, _board.par, str(best)]
		else:
			stars_row.visible = false
			status.text = tr("UI_HUD_STATUS_UNSOLVED") % [_board.moves_count, _board.par]

	var solver_busy: bool = _solver_running or _solver_autoplay
	btn_undo.disabled = solver_busy or not _board.can_undo()
	btn_redo.disabled = solver_busy or not _board.can_redo()
	btn_undo_all.disabled = solver_busy or not _board.can_undo()
	_update_hud_more_tools(solver_busy)
	if _state_panel != null:
		_state_panel.set_can_save_current(not _playback_active and _board.moves_count > 0)
	if _playback_active:
		_update_playback_ui()
	else:
		_set_toolbar_mode(false)


func _update_hud_more_tools(solver_busy: bool) -> void:
	var btn_more: Button = _get_more_button()
	if btn_more != null:
		btn_more.tooltip_text = tr("UI_HUD_MORE")
	var btn_redo_all: Button = _get_redo_all_button()
	if btn_redo_all != null:
		btn_redo_all.disabled = solver_busy or not _board.can_redo()
	var btn_solve: Button = _get_solve_button()
	if btn_solve == null:
		return
	btn_solve.disabled = not solver_busy and (_board.is_solved() or _victory_shown)
	btn_solve.text = tr("UI_HUD_SOLVE_CANCEL") if solver_busy else tr("UI_HUD_SOLVE")
	btn_solve.tooltip_text = ""
	if solver_busy:
		var active_col := Color(0.5, 0.8, 1.0, 1.0)
		btn_solve.add_theme_color_override("font_color", active_col)
		btn_solve.add_theme_color_override("icon_normal_color", active_col)
	else:
		btn_solve.remove_theme_color_override("font_color")
		btn_solve.remove_theme_color_override("icon_normal_color")


func _get_more_button() -> Button:
	return _hud.get_node_or_null("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnMore") as Button


func _get_more_menu() -> PanelContainer:
	return _hud.get_node_or_null("SafeMargin/OverlayRoot/MoreMenu") as PanelContainer


func _get_more_backdrop() -> Control:
	return _hud.get_node_or_null("MoreBackdrop") as Control


func _get_redo_all_button() -> Button:
	return _hud.get_node_or_null("SafeMargin/OverlayRoot/MoreMenu/VBox/BtnRedoAll") as Button


func _get_solve_button() -> Button:
	return _hud.get_node_or_null("SafeMargin/OverlayRoot/MoreMenu/VBox/BtnSolve") as Button


func _on_more_pressed() -> void:
	if _more_menu_open:
		_sfx.play_ui_back()
		_set_more_menu_open(false)
	else:
		_sfx.play_ui_click()
		_set_more_menu_open(true)


func _on_more_solve_pressed() -> void:
	_set_more_menu_open(false)
	_on_solve_pressed()


func _on_more_states_pressed() -> void:
	_set_more_menu_open(false)
	if _state_panel == null:
		return
	if _state_panel.is_open():
		_sfx.play_ui_back()
		_state_panel.close()
	else:
		if _solver_panel != null:
			_solver_panel.close()
		_refresh_state_panel()
		_state_panel.set_can_save_current(not _playback_active and _board.moves_count > 0)
		_state_panel.open()


func _on_more_backdrop_gui_input(event: InputEvent) -> void:
	if not _more_menu_open:
		return
	var pressed: bool = false
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		pressed = mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT
	elif event is InputEventScreenTouch:
		pressed = (event as InputEventScreenTouch).pressed
	if pressed:
		_sfx.play_ui_back()
		_set_more_menu_open(false)
		var backdrop: Control = _get_more_backdrop()
		if backdrop != null:
			backdrop.accept_event()


func _set_more_menu_open(open: bool) -> void:
	if _more_menu_tween != null and _more_menu_tween.is_valid():
		_more_menu_tween.kill()
		_more_menu_tween = null
	_more_menu_open = open
	var menu: PanelContainer = _get_more_menu()
	var backdrop: Control = _get_more_backdrop()
	var btn_more: Button = _get_more_button()
	if btn_more != null:
		btn_more.set_pressed_no_signal(open)
	if backdrop != null:
		backdrop.visible = open
	if menu != null:
		if open:
			menu.visible = true
			if _save.get_animations_enabled() and DisplayServer.get_name() != "headless":
				menu.modulate.a = 0.0
				_more_menu_tween = create_tween()
				_more_menu_tween.tween_property(menu, "modulate:a", 1.0, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			else:
				menu.modulate.a = 1.0
		else:
			menu.visible = false
			menu.modulate.a = 1.0
	_sync_camera_interaction()


func _start_solve_pulse() -> void:
	_stop_solve_pulse()
	var btn: Button = _get_more_button()
	if btn == null:
		return
	_solve_tween = create_tween().set_loops()
	_solve_tween.tween_property(btn, "modulate", Color(0.5, 0.8, 1.0), 0.6).set_trans(Tween.TRANS_SINE)
	_solve_tween.tween_property(btn, "modulate", Color(0.0, 0.567, 0.823, 1.0), 0.6).set_trans(Tween.TRANS_SINE)


func _stop_solve_pulse() -> void:
	if _solve_tween != null and _solve_tween.is_valid():
		_solve_tween.kill()
	_solve_tween = null
	var btn: Button = _get_more_button()
	if btn != null:
		btn.modulate = Color.WHITE


func _flash_solve_button_error() -> void:
	_stop_solve_pulse()
	var btn: Button = _get_more_button()
	if btn == null:
		return
	btn.modulate = Color.RED
	_solve_tween = create_tween()
	_solve_tween.tween_property(btn, "modulate", Color.WHITE, 2.0).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _setup_deadlock_fx() -> void:
	if _deadlock_border != null:
		var mat: ShaderMaterial = _deadlock_border.material as ShaderMaterial
		if mat != null:
			_deadlock_border_mat = mat.duplicate() as ShaderMaterial
			_deadlock_border.material = null
			_deadlock_strips.clear()
			_deadlock_strip_mats.clear()
			for nm in ["Top", "Bottom", "Left", "Right"]:
				var strip := ColorRect.new()
				strip.name = nm
				strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
				var smat: ShaderMaterial = _deadlock_border_mat.duplicate() as ShaderMaterial
				strip.material = smat
				_deadlock_border.add_child(strip)
				_deadlock_strips.append(strip)
				_deadlock_strip_mats.append(smat)
		if not _deadlock_border.resized.is_connected(_sync_deadlock_border_size):
			_deadlock_border.resized.connect(_sync_deadlock_border_size)
		_sync_deadlock_border_size()
	_apply_deadlock_fx_amount(0.0)


func _sync_deadlock_border_size() -> void:
	if _deadlock_border == null or _deadlock_border_mat == null:
		return
	var sz: Vector2 = _deadlock_border.size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return
	var band: float = float(_deadlock_border_mat.get_shader_parameter("band_thickness"))
	var glow: float = float(_deadlock_border_mat.get_shader_parameter("glow_size"))
	var sw: float = maxf(4.0, band + glow + 2.0)
	var mid_h: float = maxf(0.0, sz.y - sw * 2.0)
	var rects: Array[Rect2] = [
		Rect2(0.0, 0.0, sz.x, minf(sw, sz.y)),
		Rect2(0.0, maxf(0.0, sz.y - sw), sz.x, minf(sw, sz.y)),
		Rect2(0.0, minf(sw, sz.y), minf(sw, sz.x), mid_h),
		Rect2(maxf(0.0, sz.x - sw), minf(sw, sz.y), minf(sw, sz.x), mid_h),
	]
	for i in mini(_deadlock_strips.size(), 4):
		var r: Rect2 = rects[i]
		var strip: ColorRect = _deadlock_strips[i]
		strip.position = r.position
		strip.size = r.size
		strip.visible = r.size.x > 0.0 and r.size.y > 0.0
		var smat: ShaderMaterial = _deadlock_strip_mats[i]
		smat.set_shader_parameter("rect_size", sz)
		smat.set_shader_parameter("strip_offset", r.position)
		smat.set_shader_parameter("strip_size", r.size)


func _on_deadlock_state_changed(deadlocked: bool) -> void:
	_is_deadlocked = deadlocked
	var editor_playtest: bool = (
		_screen == Screen.EDITOR and _level_editor != null and _level_editor.is_playtesting()
	)
	if deadlocked and not _victory_shown and (_screen == Screen.GAMEPLAY or editor_playtest):
		_sfx.play_deadlock_warn()
	_sync_deadlock_effect()


func _sync_deadlock_effect() -> void:
	var editor_playtest: bool = (
		_screen == Screen.EDITOR and _level_editor != null and _level_editor.is_playtesting()
	)
	var should_show: bool = (
		_is_deadlocked and (_screen == Screen.GAMEPLAY or editor_playtest) and not _victory_shown
	)
	if should_show == _deadlock_fx_target:
		if not _save.get_animations_enabled() or DisplayServer.get_name() == "headless":
			_apply_deadlock_fx_amount(1.0 if should_show else 0.0)
		return
	_deadlock_fx_target = should_show
	if _deadlock_fx_tween != null and _deadlock_fx_tween.is_valid():
		_deadlock_fx_tween.kill()
		_deadlock_fx_tween = null
	var target_val: float = 1.0 if should_show else 0.0
	if not _save.get_animations_enabled() or DisplayServer.get_name() == "headless":
		_apply_deadlock_fx_amount(target_val)
		return
	var dur: float = DEADLOCK_FX_IN_SEC if should_show else DEADLOCK_FX_OUT_SEC
	var ease_mode: int = Tween.EASE_OUT if should_show else Tween.EASE_IN
	_deadlock_fx_tween = create_tween()
	_deadlock_fx_tween.tween_method(
		_apply_deadlock_fx_amount, _deadlock_fx_amount, target_val, dur
	).set_trans(Tween.TRANS_CUBIC).set_ease(ease_mode)


func _apply_deadlock_fx_amount(t: float) -> void:
	var clamped: float = clampf(t, 0.0, 1.0)
	_deadlock_fx_amount = clamped
	if _deadlock_border != null:
		_deadlock_border.visible = clamped > 0.001
	if _deadlock_border_mat != null:
		_sync_deadlock_border_size()
		_deadlock_border_mat.set_shader_parameter("progress", clamped)
		for smat in _deadlock_strip_mats:
			smat.set_shader_parameter("progress", clamped)


func _count_satisfied_targets() -> int:
	var cnt: int = 0
	for i in _board.dest.size():
		if _board.dest[i] == 1 and _board.cells[i] == BoardState.CELL_CRATE:
			cnt += 1
	return cnt


func _open_main_menu() -> void:
	_sfx.play_ui_back()
	_persist_session()
	_show_screen(Screen.MAIN_MENU)


func _quit_game() -> void:
	_stop_solver()
	_flush_save()
	get_tree().quit()


func _toggle_fullscreen() -> void:
	var mode: int = DisplayServer.window_get_mode()
	var is_fs: bool = (
		mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	)
	_save.set_window_mode("windowed" if is_fs else "fullscreen")
	_apply_window_mode()
	_mark_save_dirty()
	if _settings_overlay.visible:
		_settings_overlay.sync_from_save()


func _input(event: InputEvent) -> void:
	if (
		_screen == Screen.GAMEPLAY and _state_panel != null and _state_panel.is_editing()
		and event.is_action_pressed("open_menu")
	):
		_sfx.play_ui_back()
		_state_panel.cancel_edit()
		get_viewport().set_input_as_handled()
	elif _screen == Screen.GAMEPLAY and _more_menu_open and event.is_action_pressed("open_menu"):
		_sfx.play_ui_back()
		_set_more_menu_open(false)
		get_viewport().set_input_as_handled()
	elif _screen == Screen.GAMEPLAY and _playback_active and event.is_action_pressed("open_menu"):
		_sfx.play_ui_back()
		_exit_playback()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_fullscreen"):
		_toggle_fullscreen()
		get_viewport().set_input_as_handled()


# --- Editor and custom-level integration ---

func _setup_editor_integration() -> void:
	_custom_store = CustomLevelStore.new()
	if _level_editor == null:
		return
	_level_editor.setup(_save, _sfx, _camera_rig, _board_view, _solver_panel)
	if not _level_editor.close_requested.is_connected(_on_editor_close_requested):
		_level_editor.close_requested.connect(_on_editor_close_requested)


func _open_editor_from_main() -> void:
	_editor_return_screen = Screen.MAIN_MENU
	_show_screen(Screen.EDITOR)


func _open_editor_with_entry(entry: Dictionary) -> void:
	_editor_return_screen = Screen.LEVEL_SELECT
	_show_screen(Screen.EDITOR)
	_level_editor.open_custom_entry(entry)


func _on_editor_close_requested() -> void:
	_show_screen(_editor_return_screen)


func _restore_world_from_editor() -> void:
	if _camera_rig == null or _board_view == null:
		return
	_camera_rig.lmb_orbit_enabled = true
	_camera_rig.lmb_click_enabled = true
	_camera_rig.rmb_orbit_enabled = false
	_camera_rig.mmb_orbit_enabled = false
	_camera_rig.hover_include_empty = false
	_camera_rig.context_click_enabled = false
	_camera_rig.touch_orbit_enabled = true
	_camera_rig.interaction_enabled = true
	_board_view.deadlock_warning_enabled = true
	_camera_rig.set_board_size(_board.size)
	_board_view.bind_board(_board)
	_board_view.update_face_culling(_camera_rig.get_camera_world_position())
	_sync_deadlock_effect()


func _build_custom_tab_ui() -> void:
	if _level_select == null:
		return
	_custom_tab_btn.pressed.connect(_on_custom_tab_pressed)
	if _thumb_renderer != null:
		_thumb_renderer.thumbnail_ready.connect(_on_custom_thumbnail_ready)


func _on_custom_tab_pressed() -> void:
	_show_custom_levels = not _show_custom_levels
	_sfx.play_ui_toggle()
	_populate_level_browser(false)


func _on_custom_thumbnail_ready(key: String, tex: Texture2D) -> void:
	if _custom_card_by_key.has(key):
		var card: LevelPreviewCard = _custom_card_by_key[key]
		if is_instance_valid(card) and card.get_cache_key() == key:
			card.set_thumbnail(tex)


func _populate_custom_levels() -> void:
	if _custom_grid == null:
		return
	for c in _custom_grid.get_children():
		if c != _custom_empty_label:
			c.queue_free()
	_custom_cards.clear()
	_custom_card_by_key.clear()
	_custom_entries_by_idx.clear()
	var entries: Array[Dictionary] = _custom_store.list_custom_levels() if _custom_store != null else []
	_custom_play_list = entries
	var progress: Label = _level_select.get_node_or_null("Margin/VBox/TopBar/ProgressLabel") as Label
	if progress != null:
		progress.text = str(entries.size())
	if entries.is_empty():
		_custom_empty_label.text = tr("UI_LEVELS_CUSTOM_EMPTY")
		_custom_empty_label.visible = true
		return
	_custom_empty_label.visible = false
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var key: String = "custom:%s#%d" % [str(entry.get("path", "")), int(entry.get("index", 0))]
		var wrapper: VBoxContainer = CUSTOM_LEVEL_CARD_SCENE.instantiate() as VBoxContainer
		var card: LevelPreviewCard = wrapper.get_node("Card") as LevelPreviewCard
		var title_lbl: Label = wrapper.get_node("TitleLabel") as Label
		var edit_btn: Button = wrapper.get_node("EditButton") as Button
		var cached_tex: Texture2D = _thumb_renderer.get_cached(key) if _thumb_renderer != null else null
		card.bind(i + 1, key, int(entry.get("par", 0)), 0, false, cached_tex)
		card.level_selected.connect(_on_custom_card_selected)
		_custom_cards.append(card)
		_custom_card_by_key[key] = card
		_custom_entries_by_idx[i + 1] = entry
		var title_text: String = str(entry.get("title", ""))
		if title_text.is_empty():
			title_text = str(entry.get("id", "Untitled"))
		title_lbl.text = title_text
		edit_btn.text = tr("UI_LEVELS_EDIT")
		edit_btn.pressed.connect(func() -> void:
			_sfx.play_ui_click()
			_open_editor_with_entry(entry)
		)
		_custom_grid.add_child(wrapper)
		if _thumb_renderer != null and cached_tex == null:
			_thumb_renderer.request(key, str(entry.get("grid", "")))


func _on_custom_card_selected(lv_idx: int) -> void:
	if not _custom_entries_by_idx.has(lv_idx):
		return
	var entry: Dictionary = _custom_entries_by_idx[lv_idx]
	_sfx.play_level_load()
	_play_custom_entry(entry, true)


func _play_custom_entry(entry: Dictionary, show_screen: bool) -> void:
	var lv: Dictionary = entry.get("level", {})
	if not bool(lv.get("ok", false)):
		return
	if not _board.load_level(lv):
		return
	_playing_custom = true
	_custom_current_entry = entry.duplicate()
	_victory_shown = false
	_set_more_menu_open(false)
	_clear_crate_selection()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_victory_overlay.visible = false
	_camera_rig.set_board_size(_board.size)
	_board_view.bind_board(_board)
	_prev_satisfied_count = _count_satisfied_targets()
	_prev_satisfied_count = _count_satisfied_targets()
	_refresh_state_panel()
	if show_screen:
		_show_screen(Screen.GAMEPLAY)
	else:
		_update_hud()


# --- Saved States & Read-Only Playback Engine ---

func _get_toolbar_panel() -> PanelContainer:
	return _hud.get_node_or_null("SafeMargin/OverlayRoot/ToolbarPanel") as PanelContainer


func _get_playback_panel() -> PanelContainer:
	return _hud.get_node_or_null("SafeMargin/OverlayRoot/PlaybackPanel") as PanelContainer


func _connect_playback_ui() -> void:
	var pb: PanelContainer = _get_playback_panel()
	if pb == null:
		return
	var scrubber: HSlider = pb.get_node("VBox/PbScrubber") as HSlider
	var hbox: HBoxContainer = pb.get_node("VBox/HBox") as HBoxContainer
	scrubber.value_changed.connect(_on_pb_scrubber_changed)
	(hbox.get_node("BtnPbStart") as Button).pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_set_pb_playing(false)
		_pb_seek_to(0)
	)
	(hbox.get_node("BtnPbPrev") as Button).pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_set_pb_playing(false)
		_pb_seek_to(_pb_step - 1)
	)
	(hbox.get_node("BtnPbPlayPause") as Button).pressed.connect(_on_pb_play_pause)
	(hbox.get_node("BtnPbNext") as Button).pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_set_pb_playing(false)
		if _pb_step >= _pb_total:
			return
		if _board_view.is_animating():
			_pb_seek_to(_pb_step + 1)
		else:
			_pb_advance_one_animated()
	)
	(hbox.get_node("BtnPbEnd") as Button).pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_set_pb_playing(false)
		_pb_seek_to(_pb_total)
	)
	(hbox.get_node("BtnPbSpeed") as Button).pressed.connect(_on_pb_speed_cycle)
	(hbox.get_node("BtnPbExit") as Button).pressed.connect(func() -> void:
		_sfx.play_ui_back()
		_exit_playback()
	)


func _set_toolbar_mode(playback: bool) -> void:
	var toolbar: PanelContainer = _get_toolbar_panel()
	var pb: PanelContainer = _get_playback_panel()
	if toolbar != null:
		toolbar.visible = not playback
	if pb != null:
		pb.visible = playback


func _refresh_state_panel() -> void:
	if _state_panel == null:
		return
	if _playing_custom or _board.level_id.is_empty():
		_state_panel.set_entries([])
		return
	_state_panel.set_entries(_save.get_saved_states(_board.level_id))


func _validate_moves_sequence(moves_str: String) -> Array[Vector3i]:
	var parsed: Array[Vector3i] = CubeTopology.parse_moves(moves_str, _board.size)
	if parsed.is_empty() or _board.initial_cells.is_empty() or _board.dest.is_empty():
		return []
	var scratch := BoardState.new()
	var loaded: bool = scratch.load_level({
		"ok": true,
		"id": _board.level_id,
		"size": _board.size,
		"par": _board.par,
		"cells": _board.initial_cells,
		"dest": _board.dest,
	})
	if not loaded:
		return []
	for mv in parsed:
		var ev: Dictionary = scratch.apply_move(mv.x, mv.y, mv.z, false)
		if not bool(ev.get("ok", false)):
			return []
	return parsed


func _apply_playback_speed_to_view() -> void:
	if not _playback_active:
		return
	var anim_on: bool = _save.get_animations_enabled()
	_board_view.animations_enabled = anim_on
	if anim_on:
		var spd: float = PB_SPEEDS[_pb_speed_idx]
		_board_view.step_duration = clampf(
			BASE_STEP_DURATION * _save.get_animation_duration_scale() / spd, 0.01, 1.0
		)


func _on_state_save_requested() -> void:
	if _state_panel == null or _playback_active or _board.moves_count <= 0:
		return
	if _playing_custom or _board.level_id.is_empty():
		return
	var solved: bool = _board.is_solved()
	var source: String = "player" if solved else "draft"
	var moves_str: String = _board.get_moves_notation()
	var existed: bool = _save.has_saved_state(_board.level_id, moves_str)
	_save.add_saved_state(
		_board.level_id, moves_str, _board.moves_count, solved, source, ""
	)
	if not existed:
		_mark_save_dirty()
		_refresh_state_panel()


func _on_state_copy_requested(entry: Dictionary) -> void:
	var moves_str: String = str(entry.get("moves", "")).strip_edges()
	if moves_str.is_empty():
		return
	DisplayServer.clipboard_set(moves_str)


func _on_state_import_requested() -> void:
	var raw: String = DisplayServer.clipboard_get().strip_edges()
	_import_state_text(raw)


func _import_state_text(raw: String) -> Dictionary:
	if raw.is_empty():
		return {}
	if _playing_custom or _board.level_id.is_empty() or _board.initial_cells.is_empty() or _board.dest.is_empty():
		return {}
	var normalized: String = raw.replace("\r", " ").replace("\n", " ").replace("\t", " ")
	var tokens: PackedStringArray = normalized.split(" ", false)
	if tokens.is_empty():
		return {}
	var parsed: Array[Vector3i] = []
	for tok in tokens:
		var mv: Vector3i = CubeTopology.parse_move(tok, _board.size)
		if mv.x < 0:
			return {}
		parsed.append(mv)
	var scratch := BoardState.new()
	var loaded: bool = scratch.load_level({
		"ok": true,
		"id": _board.level_id,
		"size": _board.size,
		"par": _board.par,
		"cells": _board.initial_cells,
		"dest": _board.dest,
	})
	if not loaded:
		return {}
	for mv in parsed:
		var ev: Dictionary = scratch.apply_move(mv.x, mv.y, mv.z, false)
		if not bool(ev.get("ok", false)):
			return {}
	var solved: bool = scratch.is_solved()
	var canonical_moves: String = CubeTopology.format_moves(parsed, _board.size)
	var existed: bool = _save.has_saved_state(_board.level_id, canonical_moves)
	var entry: Dictionary = _save.add_saved_state(
		_board.level_id, canonical_moves, parsed.size(), solved, "player" if solved else "draft", ""
	)
	if not existed:
		_mark_save_dirty()
		_refresh_state_panel()
	return entry


func _on_state_rename_requested(entry_id: int, new_name: String) -> void:
	if _playing_custom or _board.level_id.is_empty():
		return
	if _save.rename_saved_state(_board.level_id, entry_id, new_name):
		_mark_save_dirty()
		if _playback_active and int(_pb_entry.get("id", -1)) == entry_id:
			_pb_entry["name"] = new_name.strip_edges()
			_update_playback_ui()
		_refresh_state_panel()


func _on_state_delete_requested(entry_id: int) -> void:
	if _playing_custom or _board.level_id.is_empty():
		return
	if _save.remove_saved_state(_board.level_id, entry_id):
		_mark_save_dirty()
		if _playback_active and int(_pb_entry.get("id", -1)) == entry_id:
			if _state_panel != null:
				_state_panel.set_active_play_id(-1)
		_refresh_state_panel()


func _on_state_load_requested(entry: Dictionary) -> void:
	var moves_str: String = str(entry.get("moves", ""))
	var validated: Array[Vector3i] = _validate_moves_sequence(moves_str)
	if validated.is_empty():
		return
	if _playback_active:
		_playback_active = false
		_pb_playing = false
		_pb_generation += 1
		_pb_step_pending = false
		_pb_entry = {}
		_pb_moves.clear()
		_apply_gameplay_settings()
		if _state_panel != null:
			_state_panel.set_active_play_id(-1)
		_set_toolbar_mode(false)
	_clear_crate_selection()
	_clear_click_queue()
	if _solver_running or _solver_autoplay:
		_stop_solver()
	_victory_shown = false
	_victory_overlay.visible = false
	_board.replay_moves(moves_str)
	_board_view.rebuild_dynamic()
	_prev_satisfied_count = _count_satisfied_targets()
	_persist_session()
	_update_hud()


func _on_state_play_requested(entry: Dictionary) -> void:
	_start_playback(entry)


func _start_playback(entry: Dictionary) -> bool:
	var moves_str: String = str(entry.get("moves", ""))
	var validated: Array[Vector3i] = _validate_moves_sequence(moves_str)
	if validated.is_empty():
		return false
	_clear_crate_selection()
	_clear_click_queue()
	_set_more_menu_open(false)
	if _solver_running or _solver_autoplay:
		_stop_solver()
	if not _playback_active:
		_pb_restore_moves = _board.get_moves_notation()
	_victory_overlay.visible = false
	_playback_active = true
	_pb_entry = entry.duplicate()
	_pb_moves = validated
	_pb_total = _pb_moves.size()
	_pb_step = 0
	_pb_generation += 1
	_pb_step_pending = false
	_pb_stepping = false
	_board.reset()
	_board_view.rebuild_dynamic()
	_prev_satisfied_count = _count_satisfied_targets()
	_apply_playback_speed_to_view()
	if _state_panel != null:
		_state_panel.set_active_play_id(int(entry.get("id", -1)))
	_set_toolbar_mode(true)
	_set_pb_playing(false)
	_update_hud()
	return true


func _exit_playback() -> void:
	if not _playback_active:
		return
	_playback_active = false
	_pb_playing = false
	_pb_generation += 1
	_pb_step_pending = false
	_pb_stepping = false
	_pb_entry = {}
	_pb_moves.clear()
	_pb_total = 0
	_pb_step = 0
	_apply_gameplay_settings()
	if _pb_restore_moves.is_empty() or not _board.replay_moves(_pb_restore_moves):
		_board.reset()
	_pb_restore_moves = ""
	_board_view.rebuild_dynamic()
	_prev_satisfied_count = _count_satisfied_targets()
	if _state_panel != null:
		_state_panel.set_active_play_id(-1)
	_set_toolbar_mode(false)
	_update_hud()


func _set_pb_playing(playing: bool) -> void:
	_pb_playing = playing and _playback_active
	if _pb_playing:
		if _pb_step >= _pb_total:
			_pb_seek_to(0)
		if not _board_view.is_animating():
			_schedule_pb_step()
	else:
		_pb_generation += 1
		_pb_step_pending = false
	_update_playback_ui()


func _schedule_pb_step() -> void:
	if not _playback_active or not _pb_playing or _pb_step_pending:
		return
	_pb_step_pending = true
	call_deferred("_pb_step_tick", _pb_generation)


func _pb_step_tick(gen: int) -> void:
	if gen != _pb_generation:
		return
	_pb_step_pending = false
	if not _playback_active or not _pb_playing or _pb_stepping:
		return
	if _screen != Screen.GAMEPLAY or _pb_step >= _pb_total:
		_set_pb_playing(false)
		return
	if _board_view.is_animating():
		return
	_pb_advance_one_animated()
	if not _playback_active:
		return
	if _pb_step >= _pb_total:
		if not _board_view.is_animating():
			_set_pb_playing(false)
		return
	if not _board_view.is_animating():
		_schedule_pb_step()


func _pb_advance_one_animated() -> void:
	if not _playback_active or _pb_step >= _pb_total:
		return
	var mv: Vector3i = _pb_moves[_pb_step]
	_pb_stepping = true
	var ev: Dictionary = _board.apply_move(mv.x, mv.y, mv.z, true)
	if bool(ev.get("ok", false)):
		_pb_step += 1
		_play_move_sfx(ev)
		_board_view.play_move_event(ev)
	else:
		_pb_playing = false
	_pb_stepping = false
	_update_playback_ui()


func _pb_seek_to(target: int) -> void:
	if not _playback_active:
		return
	var clamped: int = clampi(target, 0, _pb_total)
	if clamped == _board.moves_count and not _board_view.is_animating():
		_pb_step = clamped
		_update_playback_ui()
		return
	if clamped == 0:
		if _board.moves_count > 0:
			_board.undo_all()
	elif clamped < _board.moves_count:
		while _board.moves_count > clamped and _board.undo():
			pass
	else:
		for i in range(_board.moves_count, clamped):
			var mv: Vector3i = _pb_moves[i]
			var ev: Dictionary = _board.apply_move(mv.x, mv.y, mv.z, true)
			if not bool(ev.get("ok", false)):
				break
	_pb_step = _board.moves_count
	_board_view.rebuild_dynamic()
	_prev_satisfied_count = _count_satisfied_targets()
	_update_playback_ui()


func _on_pb_play_pause() -> void:
	_sfx.play_ui_click()
	if _pb_playing:
		_set_pb_playing(false)
	else:
		if _pb_step >= _pb_total:
			_pb_seek_to(0)
		_set_pb_playing(true)


func _on_pb_speed_cycle() -> void:
	_sfx.play_ui_click()
	_pb_speed_idx = (_pb_speed_idx + 1) % PB_SPEEDS.size()
	_apply_playback_speed_to_view()
	_update_playback_ui()


func _on_pb_scrubber_changed(val: float) -> void:
	if not _playback_active:
		return
	var next_step: int = clampi(int(round(val)), 0, _pb_total)
	if next_step == _pb_step:
		return
	_set_pb_playing(false)
	_pb_seek_to(next_step)


func _update_playback_ui() -> void:
	if not _playback_active:
		return
	_set_toolbar_mode(true)
	var pb: PanelContainer = _get_playback_panel()
	if pb != null:
		var scrubber: HSlider = pb.get_node("VBox/PbScrubber") as HSlider
		scrubber.max_value = float(maxi(1, _pb_total))
		scrubber.set_value_no_signal(float(_pb_step))
		var hbox: HBoxContainer = pb.get_node("VBox/HBox") as HBoxContainer
		(hbox.get_node("BtnPbStart") as Button).disabled = _pb_step <= 0
		(hbox.get_node("BtnPbPrev") as Button).disabled = _pb_step <= 0
		(hbox.get_node("BtnPbNext") as Button).disabled = _pb_step >= _pb_total
		(hbox.get_node("BtnPbEnd") as Button).disabled = _pb_step >= _pb_total
		var btn_pp: Button = hbox.get_node("BtnPbPlayPause") as Button
		btn_pp.icon = TEX_PB_PAUSE if _pb_playing else TEX_PB_PLAY
		btn_pp.tooltip_text = tr("UI_PB_PAUSE") if _pb_playing else tr("UI_PB_PLAY")
		(hbox.get_node("PbStepLabel") as Label).text = "%d / %d" % [_pb_step, _pb_total]
		var spd: float = PB_SPEEDS[_pb_speed_idx]
		var spd_text: String = "%dx" % int(spd) if is_equal_approx(spd, floor(spd)) else "%.1fx" % spd
		(hbox.get_node("BtnPbSpeed") as Button).text = spd_text
	var status: Label = _hud.get_node_or_null("SafeMargin/OverlayRoot/TopLeft/Info/StatusLabel") as Label
	if status != null and _state_panel != null:
		var title: String = _state_panel.format_entry_title(_pb_entry)
		var meta: String = str(_pb_entry.get("meta", ""))
		var steps: int = int(_pb_entry.get("steps", _pb_total))
		if not meta.is_empty():
			status.text = tr("UI_PB_STATUS_TIME") % [title, steps, meta]
		else:
			status.text = tr("UI_PB_STATUS") % [title, steps]
