extends Node
## Root game controller connecting BoardState, BoardView3D, OrbitCameraRig,
## SaveManager, SfxPlayer, and all native .tscn UI views.

enum Screen {
	MAIN_MENU,
	LEVEL_SELECT,
	GAMEPLAY,
}

var _save: SaveManager = SaveManager.new()
var _board: BoardState = BoardState.new()
var _current_mode: String = SaveManager.MODE_CHALLENGE
var _selected_diff: Dictionary = GameCatalog.DIFFICULTIES[0]
var _loaded_diff_num: int = 1
var _current_level_index: int = 1
var _screen: Screen = Screen.MAIN_MENU
var _prev_satisfied_count: int = 0
var _victory_shown: bool = false
var _diff_buttons: Array[Button] = []
var _diff_normal_style: StyleBoxFlat = null
var _diff_hover_style: StyleBoxFlat = null
var _diff_active_style: StyleBoxFlat = null

const SAVE_DEBOUNCE_SEC: float = 1.5
const LANGUAGE_VALUES: Array[String] = ["auto", "en", "zh_CN"]
const QUALITY_VALUES: Array[String] = ["auto", "low", "medium", "high"]
const QUALITY_KEYS: Array[String] = ["UI_QUALITY_AUTO", "UI_QUALITY_LOW", "UI_QUALITY_MEDIUM", "UI_QUALITY_HIGH"]
const SHADOWS_VALUES: Array[String] = ["auto", "on", "off"]
const SHADOWS_KEYS: Array[String] = ["UI_FOLLOW_QUALITY", "UI_ON", "UI_OFF"]
const AMBIENT_VALUES: Array[String] = ["auto", "sky", "color"]
const AMBIENT_KEYS: Array[String] = ["UI_FOLLOW_QUALITY", "UI_AMBIENT_SKY", "UI_AMBIENT_COLOR"]

var _save_timer: Timer = null
var _save_dirty: bool = false
var _web_flush_cb: Variant = null
var _hover_refresh_pending: bool = false

@onready var _camera_rig: OrbitCameraRig = $World/OrbitCameraRig
@onready var _board_view: BoardView3D = $World/BoardView3D
@onready var _sfx: SfxPlayer = $SfxPlayer

@onready var _main_menu: Control = $UI/MainMenu
@onready var _level_select: Control = $UI/LevelSelect
@onready var _diff_bar: HBoxContainer = $UI/LevelSelect/Margin/VBox/DiffGroup/DiffScroll/DiffBar
@onready var _virtual_scroll: ScrollContainer = $UI/LevelSelect/Margin/VBox/VirtualScroll
@onready var _virtual_grid: VirtualLevelGrid = $UI/LevelSelect/Margin/VBox/VirtualScroll/VirtualContent
@onready var _thumb_renderer: LevelThumbnailRenderer = $UI/LevelSelect/ThumbnailRenderer
@onready var _hud: Control = $UI/Hud
@onready var _victory_overlay: Control = $UI/VictoryOverlay
@onready var _settings_overlay: Control = $UI/SettingsOverlay


func _ready() -> void:
	_setup_save_debounce()
	_apply_settings()
	_connect_world()
	_connect_ui()
	_apply_responsive_layout()
	get_viewport().size_changed.connect(_apply_responsive_layout)

	# Show a live 3D puzzle behind the main menu
	var last_diff: Dictionary = GameCatalog.get_difficulty_by_pack(_save.get_last_pack())
	_selected_diff = last_diff
	_current_mode = _save.get_last_mode()
	var parsed: Dictionary = GameCatalog.parse_level_id(_save.get_last_level_id())
	var init_idx: int = int(parsed.get("index", 1))
	_load_level(last_diff, init_idx, false)

	_show_screen(Screen.MAIN_MENU)


func _setup_save_debounce() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = SAVE_DEBOUNCE_SEC
	_save_timer.timeout.connect(_flush_save)
	add_child(_save_timer)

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
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_flush_save()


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
	var tabs: TabContainer = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs") as TabContainer
	if tabs != null and tabs.get_tab_count() >= 3:
		tabs.set_tab_title(0, tr("UI_TAB_GAMEPLAY"))
		tabs.set_tab_title(1, tr("UI_TAB_AUDIO"))
		tabs.set_tab_title(2, tr("UI_TAB_VIDEO"))

	var lang_opt: OptionButton = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Gameplay/VBox/LanguageRow/LanguageOption") as OptionButton
	if lang_opt != null and lang_opt.item_count >= 3:
		lang_opt.set_item_text(0, tr("UI_LANG_AUTO"))
		lang_opt.set_item_text(1, "English")
		lang_opt.set_item_text(2, "简体中文")

	var quality_opt: OptionButton = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Video/VBox/QualityRow/QualityOption") as OptionButton
	if quality_opt != null and quality_opt.item_count == QUALITY_KEYS.size():
		for i in QUALITY_KEYS.size():
			quality_opt.set_item_text(i, tr(QUALITY_KEYS[i]))

	var shadows_opt: OptionButton = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Video/VBox/ShadowsRow/ShadowsOption") as OptionButton
	if shadows_opt != null and shadows_opt.item_count == SHADOWS_KEYS.size():
		for i in SHADOWS_KEYS.size():
			shadows_opt.set_item_text(i, tr(SHADOWS_KEYS[i]))

	var ambient_opt: OptionButton = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Video/VBox/AmbientRow/AmbientOption") as OptionButton
	if ambient_opt != null and ambient_opt.item_count == AMBIENT_KEYS.size():
		for i in AMBIENT_KEYS.size():
			ambient_opt.set_item_text(i, tr(AMBIENT_KEYS[i]))

	for i in _diff_buttons.size():
		if i < GameCatalog.DIFFICULTIES.size():
			_diff_buttons[i].text = GameCatalog.get_difficulty_label(GameCatalog.DIFFICULTIES[i])

	if _virtual_grid != null:
		_virtual_grid.refresh_translations()

	if _board != null and not _board.level_id.is_empty():
		_update_hud()


func _apply_settings() -> void:
	_apply_language()
	_sfx.sound_enabled = _save.get_sound_enabled()
	_sfx.animations_enabled = _save.get_animations_enabled()
	_board_view.animations_enabled = _save.get_animations_enabled()
	_board_view.wall_fade_enabled = _save.get_wall_fade_enabled()
	_camera_rig.orbit_sensitivity = _save.get_orbit_sensitivity()
	var env_node: WorldEnvironment = get_node_or_null("World/WorldEnvironment") as WorldEnvironment
	var key_light: DirectionalLight3D = get_node_or_null("World/OrbitCameraRig/KeyLight") as DirectionalLight3D
	var env_res: Environment = env_node.environment if env_node != null else null
	QualityManager.apply_to_scene(_save, env_res, key_light, get_viewport())
	if _thumb_renderer != null:
		_thumb_renderer.apply_quality_tier(QualityManager.get_effective_tier(_save))
	if OS.has_feature("android") or OS.has_feature("web"):
		Engine.max_fps = 60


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


func _layout_main_menu(is_portrait: bool, inset_top: int, inset_bottom: int) -> void:
	var header: VBoxContainer = _main_menu.get_node_or_null("HeaderBox") as VBoxContainer
	var actions: VBoxContainer = _main_menu.get_node_or_null("ActionsBox") as VBoxContainer
	if header == null or actions == null:
		return
	var title: Label = header.get_node("Title") as Label
	var rule: ColorRect = header.get_node("AccentRule") as ColorRect
	var btn_cont: Button = actions.get_node("BtnContinue") as Button
	var btn_levels: Button = actions.get_node("BtnLevels") as Button
	var btn_settings: Button = actions.get_node("BtnSettings") as Button
	var btn_quit: Button = actions.get_node("BtnQuit") as Button
	btn_quit.visible = not OS.has_feature("web")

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
		actions.offset_top = -bot_pad - 244.0
		actions.alignment = BoxContainer.ALIGNMENT_END
		actions.add_theme_constant_override("separation", 12)
		for btn in [btn_cont, btn_levels, btn_settings, btn_quit]:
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
		actions.offset_bottom = 178.0
		actions.alignment = BoxContainer.ALIGNMENT_BEGIN
		actions.add_theme_constant_override("separation", 10)
		btn_cont.custom_minimum_size.y = 46.0
		btn_levels.custom_minimum_size.y = 46.0
		btn_settings.custom_minimum_size.y = 44.0
		btn_quit.custom_minimum_size.y = 44.0
		for btn in [btn_cont, btn_levels, btn_settings, btn_quit]:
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
			toolbar.offset_left = -252.0
			toolbar.offset_right = 0.0
			toolbar.offset_top = -48.0
			toolbar.offset_bottom = 0.0
			for child in hbox.get_children():
				if child is Button:
					(child as Button).custom_minimum_size = Vector2(40, 40)
					(child as Button).size_flags_horizontal = Control.SIZE_SHRINK_CENTER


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


func _layout_overlays(vp_size: Vector2) -> void:
	var settings_card: PanelContainer = _settings_overlay.get_node_or_null("Center/Card") as PanelContainer
	if settings_card != null:
		settings_card.custom_minimum_size.x = minf(480.0, vp_size.x - 28.0)
	var victory_card: PanelContainer = _victory_overlay.get_node_or_null("Center/Card") as PanelContainer
	if victory_card != null:
		victory_card.custom_minimum_size.x = minf(340.0, vp_size.x - 32.0)

	var is_mobile_os: bool = OS.has_feature("android") or OS.has_feature("ios")
	var fs_row: Control = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Video/VBox/FullscreenRow") as Control
	var fs_sep: Control = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Video/VBox/Sep1") as Control
	if fs_row != null:
		fs_row.visible = not is_mobile_os
	if fs_sep != null:
		fs_sep.visible = not is_mobile_os


func _connect_world() -> void:
	_camera_rig.cell_clicked.connect(_on_cell_clicked)
	_camera_rig.cell_hovered.connect(_on_cell_hovered)
	_camera_rig.camera_moved.connect(_board_view.update_face_culling)
	_board_view.animation_finished.connect(_on_animation_finished)
	_board_view.update_face_culling(_camera_rig.get_camera_world_position())


func _on_cell_hovered(face: int, row: int, col: int) -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible or _settings_overlay.visible:
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		return
	if face < 0 or _board_view.is_animating():
		_board_view.set_hovered_pusher(Vector3i(-1, -1, -1))
		return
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
		_sfx.play_ui_click()
		_load_level(_selected_diff, lv_idx, true)
		_show_screen(Screen.GAMEPLAY)
	)

	# Game HUD
	_hud.get_node("SafeMargin/OverlayRoot/TopLeft/BtnMenu").pressed.connect(_open_main_menu)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnPrev").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_step_level(-1)
	)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnNext").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_step_level(1)
	)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndo").pressed.connect(_do_undo)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnRedo").pressed.connect(_do_redo)
	_hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnReset").pressed.connect(_do_reset)

	# Victory Overlay
	_victory_overlay.get_node("Center/Card/VBox/BtnNext").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_victory_overlay.visible = false
		_sync_camera_interaction()
		_step_level(1)
	)
	_victory_overlay.get_node("Center/Card/VBox/ButtonsRow/BtnReplay").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_victory_overlay.visible = false
		_sync_camera_interaction()
		_do_reset()
	)
	_victory_overlay.get_node("Center/Card/VBox/ButtonsRow/BtnLevels").pressed.connect(func() -> void:
		_sfx.play_ui_back()
		_victory_overlay.visible = false
		_show_screen(Screen.LEVEL_SELECT)
	)

	# Settings Overlay
	var anim_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/AnimRow/AnimToggle")
	var wall_fade_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/WallFadeRow/WallFadeToggle")
	var lang_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/LanguageRow/LanguageOption")
	var sens_slider: HSlider = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/SensRow/SensSlider")
	var sens_label: Label = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/SensRow/Header/SensValue")
	var sound_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Audio/VBox/SoundRow/SoundToggle")
	var quality_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/QualityRow/QualityOption")
	var shadows_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/ShadowsRow/ShadowsOption")
	var ambient_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/AmbientRow/AmbientOption")
	var ssao_row: Control = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/SsaoRow")
	var ssao_sep: Control = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/SsaoSep")
	var ssao_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/SsaoRow/SsaoToggle")
	var fs_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/FullscreenRow/FullscreenToggle")

	lang_opt.add_item(tr("UI_LANG_AUTO"))
	lang_opt.add_item("English")
	lang_opt.add_item("简体中文")
	for key in QUALITY_KEYS:
		quality_opt.add_item(tr(key))
	for key in SHADOWS_KEYS:
		shadows_opt.add_item(tr(key))
	for key in AMBIENT_KEYS:
		ambient_opt.add_item(tr(key))
	_refresh_localized_ui()

	var show_ssao: bool = QualityManager.is_forward_plus()
	ssao_row.visible = show_ssao
	ssao_sep.visible = show_ssao

	sound_toggle.toggled.connect(func(on: bool) -> void:
		_save.set_sound_enabled(on)
		_apply_settings()
		_sfx.play_ui_click()
	)
	anim_toggle.toggled.connect(func(on: bool) -> void:
		_save.set_animations_enabled(on)
		_apply_settings()
		_sfx.play_ui_click()
	)
	wall_fade_toggle.toggled.connect(func(on: bool) -> void:
		_save.set_wall_fade_enabled(on)
		_apply_settings()
		_sfx.play_ui_click()
	)
	lang_opt.item_selected.connect(func(idx: int) -> void:
		_save.set_language(LANGUAGE_VALUES[idx])
		_apply_language()
		_sfx.play_ui_click()
	)
	sens_slider.value_changed.connect(func(v: float) -> void:
		_save.set_orbit_sensitivity(v)
		_camera_rig.orbit_sensitivity = v
		sens_label.text = "%d%%" % int(round(v * 100.0))
	)
	quality_opt.item_selected.connect(func(idx: int) -> void:
		_save.set_quality_tier(QUALITY_VALUES[idx])
		_apply_settings()
		_sfx.play_ui_click()
	)
	shadows_opt.item_selected.connect(func(idx: int) -> void:
		_save.set_shadows_mode(SHADOWS_VALUES[idx])
		_apply_settings()
		_sfx.play_ui_click()
	)
	ambient_opt.item_selected.connect(func(idx: int) -> void:
		_save.set_ambient_mode(AMBIENT_VALUES[idx])
		_apply_settings()
		_sfx.play_ui_click()
	)
	ssao_toggle.toggled.connect(func(on: bool) -> void:
		_save.set_ssao_enabled(on)
		_apply_settings()
		_sfx.play_ui_click()
	)
	fs_toggle.toggled.connect(func(on: bool) -> void:
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED
		)
		_sfx.play_ui_click()
	)
	_settings_overlay.get_node("Center/Card/VBox/Footer/BtnDefaults").pressed.connect(func() -> void:
		_sfx.play_ui_click()
		_save.set_sound_enabled(true)
		_save.set_animations_enabled(true)
		_save.set_wall_fade_enabled(true)
		_save.set_language("auto")
		_save.set_orbit_sensitivity(1.0)
		_save.set_quality_tier("auto")
		_save.set_shadows_mode("auto")
		_save.set_ambient_mode("auto")
		_save.set_ssao_enabled(true)
		_apply_settings()
		_sync_settings_ui()
	)
	_settings_overlay.get_node("Center/Card/VBox/Footer/BtnClose").pressed.connect(func() -> void:
		_sfx.play_ui_back()
		_save_dirty = false
		if _save_timer != null:
			_save_timer.stop()
		_save.save_to_disk()
		_settings_overlay.visible = false
		_sync_camera_interaction()
	)


func _sync_settings_ui() -> void:
	var anim_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/AnimRow/AnimToggle")
	var wall_fade_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/WallFadeRow/WallFadeToggle")
	var lang_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/LanguageRow/LanguageOption")
	var sens_slider: HSlider = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/SensRow/SensSlider")
	var sens_label: Label = _settings_overlay.get_node("Center/Card/VBox/Tabs/Gameplay/VBox/SensRow/Header/SensValue")
	var sound_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Audio/VBox/SoundRow/SoundToggle")
	var quality_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/QualityRow/QualityOption")
	var shadows_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/ShadowsRow/ShadowsOption")
	var ambient_opt: OptionButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/AmbientRow/AmbientOption")
	var ssao_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/SsaoRow/SsaoToggle")
	var fs_toggle: CheckButton = _settings_overlay.get_node("Center/Card/VBox/Tabs/Video/VBox/FullscreenRow/FullscreenToggle")
	sound_toggle.set_pressed_no_signal(_save.get_sound_enabled())
	anim_toggle.set_pressed_no_signal(_save.get_animations_enabled())
	wall_fade_toggle.set_pressed_no_signal(_save.get_wall_fade_enabled())
	lang_opt.select(maxi(0, LANGUAGE_VALUES.find(_save.get_language())))
	sens_slider.set_value_no_signal(_save.get_orbit_sensitivity())
	sens_label.text = "%d%%" % int(round(_save.get_orbit_sensitivity() * 100.0))
	quality_opt.select(maxi(0, QUALITY_VALUES.find(_save.get_quality_tier())))
	shadows_opt.select(maxi(0, SHADOWS_VALUES.find(_save.get_shadows_mode())))
	ambient_opt.select(maxi(0, AMBIENT_VALUES.find(_save.get_ambient_mode())))
	ssao_toggle.set_pressed_no_signal(_save.get_ssao_enabled())
	fs_toggle.set_pressed_no_signal(DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN)


func _open_settings() -> void:
	_sync_settings_ui()
	_animate_overlay_in(_settings_overlay)
	_sync_camera_interaction()


func _sync_camera_interaction() -> void:
	if _camera_rig != null:
		_camera_rig.interaction_enabled = (
			_screen == Screen.GAMEPLAY
			and not _victory_overlay.visible
			and not _settings_overlay.visible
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
	_screen = scr
	_main_menu.visible = (scr == Screen.MAIN_MENU)
	_level_select.visible = (scr == Screen.LEVEL_SELECT)
	_hud.visible = (scr == Screen.GAMEPLAY)
	_victory_overlay.visible = false
	_settings_overlay.visible = false
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.disable_3d = (scr == Screen.LEVEL_SELECT)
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


func _build_difficulty_bar() -> void:
	_diff_normal_style = StyleBoxFlat.new()
	_diff_normal_style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	_diff_normal_style.border_color = Color(0.0, 0.0, 0.0, 0.0)
	_diff_normal_style.border_width_bottom = 2
	_diff_normal_style.content_margin_left = 12.0
	_diff_normal_style.content_margin_right = 12.0
	_diff_normal_style.content_margin_top = 6.0
	_diff_normal_style.content_margin_bottom = 6.0

	_diff_hover_style = _diff_normal_style.duplicate() as StyleBoxFlat
	_diff_hover_style.bg_color = Color(1.0, 1.0, 1.0, 0.04)
	_diff_hover_style.border_color = Color(0.91, 0.72, 0.29, 0.4)

	_diff_active_style = _diff_normal_style.duplicate() as StyleBoxFlat
	_diff_active_style.border_color = Color(0.91, 0.72, 0.29, 1.0)

	_diff_buttons.clear()
	for diff in GameCatalog.DIFFICULTIES:
		var btn: Button = Button.new()
		btn.text = GameCatalog.get_difficulty_label(diff)
		btn.custom_minimum_size = Vector2(0, 36)
		btn.mouse_filter = Control.MOUSE_FILTER_PASS
		btn.add_theme_font_size_override("font_size", 14)
		btn.add_theme_stylebox_override("normal", _diff_normal_style)
		btn.add_theme_stylebox_override("hover", _diff_hover_style)
		btn.add_theme_stylebox_override("pressed", _diff_active_style)
		btn.pressed.connect(func() -> void:
			if int(_selected_diff["num"]) == int(diff["num"]):
				return
			_sfx.play_ui_click()
			_selected_diff = diff
			_populate_level_browser(false)
		)
		_diff_bar.add_child(btn)
		_diff_buttons.append(btn)


func _update_diff_bar_selection() -> void:
	var sel_num: int = int(_selected_diff["num"])
	for i in _diff_buttons.size():
		var btn: Button = _diff_buttons[i]
		var is_sel: bool = (int(GameCatalog.DIFFICULTIES[i]["num"]) == sel_num)
		if is_sel:
			btn.add_theme_stylebox_override("normal", _diff_active_style)
			btn.add_theme_color_override("font_color", Color(0.91, 0.72, 0.29, 1.0))
		else:
			btn.add_theme_stylebox_override("normal", _diff_normal_style)
			btn.add_theme_color_override("font_color", Color(0.6, 0.64, 0.71, 1.0))


func _populate_level_browser(scroll_to_current: bool) -> void:
	_update_diff_bar_selection()
	var prog: Dictionary = GameCatalog.get_difficulty_progress(_save, _selected_diff, _current_mode)
	var prog_label: Label = _level_select.get_node("Margin/VBox/TopBar/ProgressLabel")
	prog_label.text = "%d / %d" % [int(prog["done"]), int(prog["total"])]

	var pack_name: String = str(_selected_diff["pack"])
	var previews: Array[Dictionary] = CwlLoader.load_pack_previews(GameCatalog.pack_file_path(pack_name))
	var active_id: String = ""
	if _save.has_active_session():
		active_id = str(_save.get_active_session().get("level_id", ""))
	_virtual_grid.setup(_virtual_scroll, previews, _save, int(_selected_diff["num"]), active_id, _thumb_renderer)

	if scroll_to_current and int(_selected_diff["num"]) == _loaded_diff_num:
		call_deferred("_deferred_scroll_to_current")
	else:
		_virtual_scroll.scroll_vertical = 0
		_virtual_grid.call_deferred("refresh_layout")


func _deferred_scroll_to_current() -> void:
	_virtual_grid.refresh_layout()
	_virtual_grid.scroll_to_level(_current_level_index)


func _on_continue_pressed() -> void:
	_sfx.play_ui_click()
	var sess: Dictionary = _save.get_active_session()
	if sess.is_empty():
		return
	var parsed: Dictionary = GameCatalog.parse_level_id(str(sess.get("level_id", "")))
	if parsed.is_empty():
		return
	_current_mode = str(sess.get("mode", SaveManager.MODE_CHALLENGE))
	_selected_diff = parsed["diff"]
	_load_level(_selected_diff, int(parsed["index"]), false)
	var moves_str: String = str(sess.get("moves", ""))
	if not moves_str.is_empty():
		_board.replay_moves(moves_str)
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
	_show_screen(Screen.GAMEPLAY)


func _load_level(diff: Dictionary, index_1based: int, save_meta: bool) -> void:
	var pack_name: String = str(diff["pack"])
	var path: String = GameCatalog.pack_file_path(pack_name)
	var lv: Dictionary = CwlLoader.load_level_from_pack(path, index_1based)
	if not bool(lv.get("ok", false)):
		push_error("Failed to load %s #%d: %s" % [pack_name, index_1based, str(lv.get("error", ""))])
		return
	_selected_diff = diff
	_loaded_diff_num = int(diff["num"])
	_current_level_index = index_1based
	_victory_shown = false

	_board.load_level(lv)
	_camera_rig.set_board_size(_board.size)
	_board_view.bind_board(_board)
	if save_meta:
		var sess: Dictionary = _save.get_level_session(_board.level_id, _current_mode)
		var moves_str: String = str(sess.get("moves", ""))
		if not moves_str.is_empty():
			if _board.replay_moves(moves_str):
				_board_view.rebuild_dynamic()
			else:
				_board.reset()
				_board_view.rebuild_dynamic()
				_save.clear_level_session(_board.level_id)
	_prev_satisfied_count = _count_satisfied_targets()

	if save_meta:
		_save.set_last_played(_current_mode, pack_name, _board.level_id)
		_persist_session()
	_update_hud()


func _step_level(delta: int) -> void:
	var next_idx: int = _current_level_index + delta
	if next_idx > GameCatalog.LEVELS_PER_PACK * GameCatalog.PACKS_PER_DIFF:
		var next_diff_idx: int = int(_selected_diff["num"]) % GameCatalog.DIFFICULTIES.size()
		_selected_diff = GameCatalog.DIFFICULTIES[next_diff_idx]
		next_idx = 1
	elif next_idx < 1:
		var prev_diff_idx: int = posmod(int(_selected_diff["num"]) - 2, GameCatalog.DIFFICULTIES.size())
		_selected_diff = GameCatalog.DIFFICULTIES[prev_diff_idx]
		next_idx = GameCatalog.LEVELS_PER_DIFF
	_load_level(_selected_diff, next_idx, true)
	_victory_overlay.visible = false
	_sync_camera_interaction()


func _on_cell_clicked(face: int, row: int, col: int) -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible or _settings_overlay.visible:
		return
	if _board_view.is_animating():
		_camera_rig.enqueue_click(face, row, col)
		return
	_try_activate(face, row, col)


func _on_animation_finished() -> void:
	if _board.is_solved() and not _victory_shown and _screen == Screen.GAMEPLAY:
		_on_level_solved()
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

	var ev_type: String = str(ev.get("type", ""))
	var length: int = int(ev.get("length", 1))
	if ev_type == "expand":
		_sfx.play_extend(length)
	else:
		_sfx.play_retract(length)

	var new_sat: int = _count_satisfied_targets()
	if new_sat > _prev_satisfied_count and not _board.is_solved():
		_sfx.play_target_lock()
	_prev_satisfied_count = new_sat

	_persist_session()
	_update_hud()
	_board_view.play_move_event(ev)


func _on_level_solved() -> void:
	_victory_shown = true
	_sfx.play_level_complete()
	var title: Label = _victory_overlay.get_node("Center/Card/VBox/Title")
	var stars_row: HBoxContainer = _victory_overlay.get_node("Center/Card/VBox/StarsRow")
	var detail: Label = _victory_overlay.get_node("Center/Card/VBox/DetailLabel")

	if _current_mode == SaveManager.MODE_RELAX:
		_save.mark_relax_passed(str(_selected_diff["pack"]), _board.level_id)
		title.text = tr("UI_VICTORY_EXCELLENT")
		stars_row.visible = false
		detail.text = tr("UI_VICTORY_MOVES") % _board.moves_count
	else:
		var stars: int = BoardState.compute_stars(_board.par, _board.moves_count)
		_save.record_challenge_clear(_board.level_id, _board.moves_count)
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

	_save.clear_level_session(_board.level_id)
	_save.clear_active_session()
	_save.save_to_disk()
	_update_hud()
	_animate_overlay_in(_victory_overlay)
	_sync_camera_interaction()


func _do_undo() -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible:
		return
	_clear_click_queue()
	if _board.undo():
		_sfx.play_undo()
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
		_persist_session()
		_update_hud()


func _do_redo() -> void:
	if _screen != Screen.GAMEPLAY or _victory_overlay.visible:
		return
	_clear_click_queue()
	if _board.redo():
		_sfx.play_redo()
		_board_view.rebuild_dynamic()
		_prev_satisfied_count = _count_satisfied_targets()
		_persist_session()
		_update_hud()


func _do_reset() -> void:
	if _screen != Screen.GAMEPLAY:
		return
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


func _clear_click_queue() -> void:
	while _camera_rig.pop_queued_click().x >= 0:
		pass


func _persist_session() -> void:
	if _board.level_id.is_empty():
		return
	if _board.is_solved():
		_save.clear_level_session(_board.level_id)
		if str(_save.get_active_session().get("level_id", "")) == _board.level_id:
			_save.clear_active_session()
	else:
		_save.save_active_session(_current_mode, _board.level_id, _board.get_moves_notation())
	_save_dirty = true
	if _save_timer != null:
		_save_timer.start()
	else:
		_flush_save()


func _update_hud() -> void:
	var lv_title: Label = _hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/LevelTitle")
	var status: Label = _hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/StatusLabel")
	var btn_undo: Button = _hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndo")
	var btn_redo: Button = _hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnRedo")

	lv_title.text = "%s #%d" % [GameCatalog.get_difficulty_label(_selected_diff), _current_level_index]
	if _current_mode == SaveManager.MODE_RELAX:
		var passed: bool = _save.is_relax_passed(str(_selected_diff["pack"]), _board.level_id)
		status.text = tr("UI_HUD_SOLVED") if passed else tr("UI_HUD_UNSOLVED")
	else:
		var best: int = _save.get_best_moves(_board.level_id)
		var best_str: String = str(best) if best > 0 else "-"
		status.text = tr("UI_HUD_STATUS") % [_board.moves_count, _board.par, best_str]

	btn_undo.disabled = not _board.can_undo()
	btn_redo.disabled = not _board.can_redo()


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
	_flush_save()
	get_tree().quit()


func _toggle_fullscreen() -> void:
	var is_fs: bool = (DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN)
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_WINDOWED if is_fs else DisplayServer.WINDOW_MODE_FULLSCREEN
	)
	if _settings_overlay.visible:
		var fs_toggle: CheckButton = _settings_overlay.get_node_or_null("Center/Card/VBox/Tabs/Video/VBox/FullscreenRow/FullscreenToggle") as CheckButton
		if fs_toggle != null:
			fs_toggle.set_pressed_no_signal(not is_fs)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("open_menu"):
		if _screen == Screen.GAMEPLAY and not _victory_overlay.visible and not _settings_overlay.visible:
			_open_main_menu()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("toggle_fullscreen"):
		_toggle_fullscreen()
		get_viewport().set_input_as_handled()
		return
	if _screen != Screen.GAMEPLAY:
		return
	if event.is_action_pressed("undo"):
		_do_undo()
	elif event.is_action_pressed("redo"):
		_do_redo()
	elif event.is_action_pressed("reset"):
		_do_reset()
