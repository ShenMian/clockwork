class_name SettingsOverlay
extends Control
## Binds the scene-defined settings UI to SaveManager, handles hover tooltips,
## per-tab defaults and key rebinding.

signal settings_changed(section: String)
signal close_requested

const QualityPolicy = preload("res://src/core/quality_manager.gd")

const ACCENT: Color = Color(0.91, 0.72, 0.29, 1.0)
const MUTED: Color = Color(0.64, 0.68, 0.75, 1.0)
const WARN: Color = Color(0.96, 0.68, 0.45, 1.0)

const LANGUAGE_VALUES: Array[String] = ["auto", "en", "zh_CN"]
const LANGUAGE_KEYS: Array[String] = ["UI_LANG_AUTO", "English", "简体中文"]
const SHADOWS_VALUES: Array[String] = ["on", "off"]
const SHADOWS_KEYS: Array[String] = ["UI_ON", "UI_OFF"]
const AMBIENT_VALUES: Array[String] = ["sky", "color"]
const AMBIENT_KEYS: Array[String] = ["UI_AMBIENT_SKY", "UI_AMBIENT_COLOR"]
const ANIM_VALUES: Array[String] = ["slow", "normal", "fast", "instant"]
const ANIM_KEYS: Array[String] = ["UI_ANIM_SLOW", "UI_ANIM_NORMAL", "UI_ANIM_FAST", "UI_ANIM_INSTANT"]
const ALGORITHM_KEYS: Array[String] = ["UI_ALGO_BFS", "UI_ALGO_ASTAR", "UI_ALGO_IDASTAR"]
const STRATEGY_KEYS: Array[String] = ["UI_STRATEGY_OPTIMAL", "UI_STRATEGY_QUICK"]
const WINDOW_MODE_VALUES: Array[String] = ["windowed", "maximized", "fullscreen", "exclusive_fullscreen"]
const WINDOW_MODE_KEYS: Array[String] = ["UI_WINDOWED", "UI_MAXIMIZED", "UI_BORDERLESS_FULLSCREEN", "UI_EXCLUSIVE_FULLSCREEN"]
const QUALITY_VALUES: Array[String] = ["auto", "low", "medium", "high", "custom"]
const QUALITY_KEYS: Array[String] = [
	"UI_QUALITY_AUTO", "UI_QUALITY_LOW", "UI_QUALITY_MEDIUM", "UI_QUALITY_HIGH", "UI_QUALITY_CUSTOM",
]
const SSAO_QUALITY_VALUES: Array[String] = ["very_low", "low", "medium", "high", "ultra"]
const SSAO_QUALITY_KEYS: Array[String] = [
	"UI_SSAO_VERY_LOW", "UI_SSAO_LOW", "UI_SSAO_MEDIUM", "UI_SSAO_HIGH", "UI_SSAO_ULTRA",
]
const AA_MODE_KEY_MAP: Dictionary = {
	"off": "UI_OFF",
	"fxaa": "UI_AA_FXAA",
	"smaa": "UI_AA_SMAA",
	"taa": "UI_AA_TAA",
	"msaa_2x": "UI_AA_MSAA_2X",
	"msaa_4x": "UI_AA_MSAA_4X",
	"msaa_8x": "UI_AA_MSAA_8X",
}
const COLORBLIND_VALUES: Array[String] = ["off", "protanopia", "deuteranopia", "tritanopia"]
const COLORBLIND_KEYS: Array[String] = [
	"UI_COLORBLIND_OFF", "UI_COLORBLIND_PROTANOPIA", "UI_COLORBLIND_DEUTERANOPIA", "UI_COLORBLIND_TRITANOPIA",
]
const TAB_KEYS: Array[String] = ["UI_TAB_GAMEPLAY", "UI_TAB_VIDEO", "UI_TAB_AUDIO", "UI_TAB_CONTROLS"]
const MODIFIER_KEYS: Array[int] = [
	KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK, KEY_NUMLOCK, KEY_SCROLLLOCK, KEY_UNKNOWN,
]

const ROW_DEFS: Array[Dictionary] = [
	{"tab": 0, "path": "Gameplay/Rows/LanguageRow", "title": "UI_SETTINGS_LANGUAGE"},
	{"tab": 0, "path": "Gameplay/Rows/AnimationRow", "title": "UI_SETTINGS_ANIMATION_SPEED"},
	{"tab": 0, "path": "Gameplay/Rows/SensitivityRow", "title": "UI_SETTINGS_SENSITIVITY"},
	{"tab": 0, "path": "Gameplay/Rows/WallFadeRow", "title": "UI_SETTINGS_WALL_FADE"},
	{"tab": 0, "path": "Gameplay/Rows/HoverRow", "title": "UI_SETTINGS_HOVER_HIGHLIGHT"},
	{"tab": 0, "path": "Gameplay/Rows/AlgorithmRow", "title": "UI_SETTINGS_SOLVER_ALGORITHM"},
	{"tab": 0, "path": "Gameplay/Rows/StrategyRow", "title": "UI_SETTINGS_SOLVER_STRATEGY"},
	{"tab": 1, "path": "Video/Rows/WindowModeRow", "title": "UI_SETTINGS_WINDOW_MODE"},
	{"tab": 1, "path": "Video/Rows/VsyncRow", "title": "UI_SETTINGS_VSYNC"},
	{"tab": 1, "path": "Video/Rows/FpsRow", "title": "UI_SETTINGS_FPS_LIMIT"},
	{"tab": 1, "path": "Video/Rows/QualityRow", "title": "UI_SETTINGS_QUALITY"},
	{"tab": 1, "path": "Video/Rows/ShadowsRow", "title": "UI_SETTINGS_SHADOWS"},
	{"tab": 1, "path": "Video/Rows/AmbientRow", "title": "UI_SETTINGS_AMBIENT"},
	{"tab": 1, "path": "Video/Rows/SsaoRow", "title": "UI_SETTINGS_SSAO"},
	{"tab": 1, "path": "Video/Rows/SsaoQualityRow", "title": "UI_SETTINGS_SSAO_QUALITY"},
	{"tab": 1, "path": "Video/Rows/AaModeRow", "title": "UI_SETTINGS_AA"},
	{"tab": 1, "path": "Video/Rows/ColorblindModeRow", "title": "UI_SETTINGS_COLORBLIND_MODE"},
	{"tab": 1, "path": "Video/Rows/ColorblindIntensityRow", "title": "UI_SETTINGS_COLORBLIND_INTENSITY"},
	{"tab": 2, "path": "Audio/Rows/MasterRow", "title": "UI_SETTINGS_MASTER_VOLUME"},
	{"tab": 2, "path": "Audio/Rows/SfxRow", "title": "UI_SETTINGS_SFX_VOLUME"},
	{"tab": 2, "path": "Audio/Rows/MuteRow", "title": "UI_SETTINGS_MUTE_UNFOCUSED"},
	{"tab": 3, "path": "Controls/Rows/UndoRow", "title": "UI_ACTION_UNDO"},
	{"tab": 3, "path": "Controls/Rows/RedoRow", "title": "UI_ACTION_REDO"},
	{"tab": 3, "path": "Controls/Rows/ResetRow", "title": "UI_ACTION_RESET"},
	{"tab": 3, "path": "Controls/Rows/OpenMenuRow", "title": "UI_ACTION_OPEN_MENU"},
	{"tab": 3, "path": "Controls/Rows/ToggleFullscreenRow", "title": "UI_ACTION_TOGGLE_FULLSCREEN"},
]
const SECTION_DEFS: Array[Dictionary] = [
	{"path": "Gameplay/Rows/GeneralSection/GeneralLabel", "key": "UI_SETTINGS_SEC_GENERAL"},
	{"path": "Gameplay/Rows/BoardSection/BoardLabel", "key": "UI_SETTINGS_SEC_BOARD"},
	{"path": "Gameplay/Rows/SolverSection/SolverLabel", "key": "UI_SETTINGS_SEC_SOLVER"},
	{"path": "Video/Rows/DisplaySection/DisplayLabel", "key": "UI_SETTINGS_SEC_DISPLAY"},
	{"path": "Video/Rows/GraphicsSection/GraphicsLabel", "key": "UI_SETTINGS_SEC_GRAPHICS"},
	{"path": "Video/Rows/AccessibilitySection/AccessibilityLabel", "key": "UI_SETTINGS_SEC_ACCESSIBILITY"},
	{"path": "Audio/Rows/AudioSection/AudioLabel", "key": "UI_SETTINGS_SEC_AUDIO"},
	{"path": "Audio/Rows/OutputSection/OutputLabel", "key": "UI_SETTINGS_SEC_OUTPUT"},
	{"path": "Controls/Rows/ControlsSection/ControlsLabel", "key": "UI_SETTINGS_SEC_CONTROLS"},
]
const BINDING_BUTTON_PATHS: Dictionary = {
	"undo": "Controls/Rows/UndoRow/RowBox/UndoButton",
	"redo": "Controls/Rows/RedoRow/RowBox/RedoButton",
	"reset": "Controls/Rows/ResetRow/RowBox/ResetButton",
	"open_menu": "Controls/Rows/OpenMenuRow/RowBox/OpenMenuButton",
	"toggle_fullscreen": "Controls/Rows/ToggleFullscreenRow/RowBox/ToggleFullscreenButton",
}
const TABS_ROOT: String = "Center/Card/VBox/Body/Tabs"

var _save: SaveManager = null
var _sfx: SfxPlayer = null
var _connected: bool = false

@onready var _card: PanelContainer = $Center/Card
@onready var _title_label: Label = $Center/Card/VBox/Header/TitleBox/TitleLabel
@onready var _body: HSplitContainer = $Center/Card/VBox/Body
@onready var _tabs: TabContainer = $Center/Card/VBox/Body/Tabs
@onready var _btn_defaults: Button = $Center/Card/VBox/Footer/BtnDefaults
@onready var _btn_close: Button = $Center/Card/VBox/Footer/BtnClose

@onready var _opt_language: OptionButton = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/LanguageRow/RowBox/LanguageOption
@onready var _opt_animation: OptionButton = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/AnimationRow/RowBox/AnimationOption
@onready var _slider_sensitivity: HSlider = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/SensitivityRow/RowBox/SensSlider
@onready var _sw_wall_fade: CheckButton = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/WallFadeRow/RowBox/WallFadeToggle
@onready var _sw_hover: CheckButton = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/HoverRow/RowBox/HoverToggle
@onready var _opt_algorithm: OptionButton = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/AlgorithmRow/RowBox/AlgorithmOption
@onready var _opt_strategy: OptionButton = $Center/Card/VBox/Body/Tabs/Gameplay/Rows/StrategyRow/RowBox/StrategyOption
@onready var _row_window_mode: Control = $Center/Card/VBox/Body/Tabs/Video/Rows/WindowModeRow
@onready var _opt_window_mode: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/WindowModeRow/RowBox/WindowModeOption
@onready var _sw_vsync: CheckButton = $Center/Card/VBox/Body/Tabs/Video/Rows/VsyncRow/RowBox/VsyncToggle
@onready var _slider_fps: HSlider = $Center/Card/VBox/Body/Tabs/Video/Rows/FpsRow/RowBox/FpsSlider
@onready var _opt_quality: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/QualityRow/RowBox/QualityOption
@onready var _opt_shadows: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/ShadowsRow/RowBox/ShadowsOption
@onready var _opt_ambient: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/AmbientRow/RowBox/AmbientOption
@onready var _row_ssao: Control = $Center/Card/VBox/Body/Tabs/Video/Rows/SsaoRow
@onready var _sw_ssao: CheckButton = $Center/Card/VBox/Body/Tabs/Video/Rows/SsaoRow/RowBox/SsaoToggle
@onready var _row_ssao_quality: Control = $Center/Card/VBox/Body/Tabs/Video/Rows/SsaoQualityRow
@onready var _opt_ssao_quality: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/SsaoQualityRow/RowBox/SsaoQualityOption
@onready var _opt_aa_mode: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/AaModeRow/RowBox/AaModeOption
@onready var _opt_colorblind: OptionButton = $Center/Card/VBox/Body/Tabs/Video/Rows/ColorblindModeRow/RowBox/ColorblindOption
@onready var _slider_colorblind: HSlider = $Center/Card/VBox/Body/Tabs/Video/Rows/ColorblindIntensityRow/RowBox/ColorblindSlider
@onready var _slider_master: HSlider = $Center/Card/VBox/Body/Tabs/Audio/Rows/MasterRow/RowBox/MasterSlider
@onready var _slider_sfx: HSlider = $Center/Card/VBox/Body/Tabs/Audio/Rows/SfxRow/RowBox/SfxSlider
@onready var _sw_mute: CheckButton = $Center/Card/VBox/Body/Tabs/Audio/Rows/MuteRow/RowBox/MuteToggle

@onready var _popup: Control = $BindingPopup
@onready var _bind_title: Label = $BindingPopup/PopupCenter/PopupCard/PopupVBox/BindTitle
@onready var _bind_action_label: Label = $BindingPopup/PopupCenter/PopupCard/PopupVBox/BindActionLabel
@onready var _bind_key_label: Label = $BindingPopup/PopupCenter/PopupCard/PopupVBox/KeyBox/BindKeyLabel
@onready var _bind_hint_label: Label = $BindingPopup/PopupCenter/PopupCard/PopupVBox/BindHintLabel
@onready var _bind_cancel: Button = $BindingPopup/PopupCenter/PopupCard/PopupVBox/PopupButtons/BindCancel
@onready var _bind_clear: Button = $BindingPopup/PopupCenter/PopupCard/PopupVBox/PopupButtons/BindClear
@onready var _bind_confirm: Button = $BindingPopup/PopupCenter/PopupCard/PopupVBox/PopupButtons/BindConfirm

var _tab_rows: Array = [[], [], [], []]
var _section_labels: Array = []
var _option_controls: Array = []
var _sliders: Dictionary = {}
var _binding_buttons: Dictionary = {}
var _row_hover_style: StyleBoxFlat = null
var _aa_values: Array[String] = []

var _hovered_row: Dictionary = {}
var _bind_action: String = ""
var _bind_cleared: bool = false
var _pending_event: InputEventKey = null


func setup(save: SaveManager, sfx: SfxPlayer) -> void:
	_save = save
	_sfx = sfx
	if not _connected:
		_connected = true
		_setup_rows()
		_setup_options()
		_setup_sliders()
		_connect_controls()
		_update_platform_visibility()
	refresh_translations()
	sync_from_save()


func sync_from_save() -> void:
	if _save == null:
		return
	_opt_language.select(maxi(0, LANGUAGE_VALUES.find(_save.get_language())))
	_opt_animation.select(maxi(0, ANIM_VALUES.find(_save.get_animation_speed())))
	_set_slider_value("sensitivity", clampf(_save.get_orbit_sensitivity(), 0.25, 3.0))
	_sw_wall_fade.set_pressed_no_signal(_save.get_wall_fade_enabled())
	_sw_hover.set_pressed_no_signal(_save.get_hover_highlight_enabled())
	_opt_algorithm.select(maxi(0, SaveManager.SOLVER_ALGORITHMS.find(_save.get_solver_algorithm())))
	_opt_strategy.select(maxi(0, SaveManager.SOLVER_STRATEGIES.find(_save.get_solver_strategy())))
	_opt_window_mode.select(maxi(0, WINDOW_MODE_VALUES.find(_save.get_window_mode())))
	_sw_vsync.set_pressed_no_signal(_save.get_vsync_enabled())
	var fps_limit: int = _save.get_frame_rate_limit()
	_set_slider_value("fps", 241.0 if fps_limit <= 0 else float(clampi(fps_limit, 30, 240)))
	_opt_quality.select(maxi(0, QUALITY_VALUES.find(_save.get_quality_preset())))
	_opt_shadows.select(maxi(0, SHADOWS_VALUES.find(_save.get_shadows_mode())))
	_opt_ambient.select(maxi(0, AMBIENT_VALUES.find(_save.get_ambient_mode())))
	_sw_ssao.set_pressed_no_signal(_save.get_ssao_enabled())
	_opt_ssao_quality.select(maxi(0, SSAO_QUALITY_VALUES.find(_save.get_ssao_quality())))
	var resolved_aa: String = QualityPolicy.resolve_aa_mode(_save.get_aa_mode())
	_opt_aa_mode.select(maxi(0, _aa_values.find(resolved_aa)))
	_opt_colorblind.select(maxi(0, COLORBLIND_VALUES.find(_save.get_colorblind_mode())))
	_set_slider_value("colorblind", _save.get_colorblind_intensity())
	_set_slider_value("master", _save.get_master_volume())
	_set_slider_value("sfx", _save.get_sfx_volume())
	_sw_mute.set_pressed_no_signal(_save.get_mute_on_unfocused())
	for action in _binding_buttons.keys():
		_update_binding_button(str(action))
	_update_dependent_controls()


func refresh_translations() -> void:
	if not _connected:
		return
	_title_label.text = tr("UI_SETTINGS_TITLE")
	for i in TAB_KEYS.size():
		if i < _tabs.get_tab_count():
			_tabs.set_tab_title(i, tr(TAB_KEYS[i]))
	for entry in _section_labels:
		var section_label: Label = entry["label"]
		section_label.text = tr(str(entry["key"]))
	for tab_rows in _tab_rows:
		for row in tab_rows:
			(row["label"] as Label).text = tr(str(row["title_key"]))
	for opt in _option_controls:
		var option := opt as OptionButton
		var keys: Array = option.get_meta("option_keys")
		for i in keys.size():
			if i < option.item_count:
				option.set_item_text(i, tr(str(keys[i])))
	for id in _sliders.keys():
		_refresh_slider_visual(str(id))
	_btn_defaults.text = tr("UI_SETTINGS_DEFAULTS")
	_btn_close.text = tr("UI_SETTINGS_DONE")
	_bind_title.text = tr("UI_BIND_TITLE")
	_bind_cancel.text = tr("UI_BIND_CANCEL")
	_bind_clear.text = tr("UI_BIND_CLEAR")
	_bind_confirm.text = tr("UI_BIND_CONFIRM")
	for action in _binding_buttons.keys():
		_update_binding_button(str(action))
	if _popup.visible and not _bind_action.is_empty():
		_bind_action_label.text = tr(_action_title_key(_bind_action))
		_refresh_binding_popup()


func update_layout() -> void:
	_layout()


func _setup_rows() -> void:
	_tab_rows = [[], [], [], []]
	for def in ROW_DEFS:
		var tab_idx: int = int(def["tab"])
		var panel: PanelContainer = get_node("%s/%s" % [TABS_ROOT, str(def["path"])]) as PanelContainer
		var label: Label = panel.get_node("RowBox/RowLabel") as Label
		var normal_style: StyleBox = panel.get_theme_stylebox("panel")
		(_tab_rows[tab_idx] as Array).append({
			"panel": panel,
			"label": label,
			"title_key": str(def["title"]),
			"normal_style": normal_style,
			"tab": tab_idx,
		})
	_section_labels = []
	for def in SECTION_DEFS:
		var section_label: Label = get_node("%s/%s" % [TABS_ROOT, str(def["path"])]) as Label
		_section_labels.append({"label": section_label, "key": str(def["key"])})
	_setup_hover_style()
	for action in BINDING_BUTTON_PATHS.keys():
		var button: Button = get_node("%s/%s" % [TABS_ROOT, str(BINDING_BUTTON_PATHS[action])]) as Button
		_binding_buttons[str(action)] = button


func _setup_hover_style() -> void:
	_row_hover_style = null
	if _tab_rows.is_empty() or (_tab_rows[0] as Array).is_empty():
		return
	var first_panel: Control = _tab_rows[0][0]["panel"]
	var base: StyleBox = first_panel.get_theme_stylebox("panel")
	if base is StyleBoxFlat:
		_row_hover_style = (base as StyleBoxFlat).duplicate() as StyleBoxFlat
		_row_hover_style.bg_color = Color(0.19, 0.215, 0.26, 0.96)
		_row_hover_style.border_color = Color(0.91, 0.72, 0.29, 0.65)


func _setup_options() -> void:
	_option_controls = [
		_opt_language, _opt_animation, _opt_algorithm, _opt_strategy,
		_opt_window_mode, _opt_quality, _opt_shadows, _opt_ambient,
		_opt_ssao_quality, _opt_aa_mode, _opt_colorblind,
	]
	var key_lists: Array = [
		LANGUAGE_KEYS, ANIM_KEYS, ALGORITHM_KEYS, STRATEGY_KEYS,
		WINDOW_MODE_KEYS, QUALITY_KEYS, SHADOWS_KEYS, AMBIENT_KEYS,
		SSAO_QUALITY_KEYS, [], COLORBLIND_KEYS,
	]
	for i in _option_controls.size():
		var option := _option_controls[i] as OptionButton
		var keys: Array = key_lists[i]
		option.clear()
		for key in keys:
			option.add_item(tr(str(key)))
		option.set_meta("option_keys", keys)
	rebuild_aa_options()


func rebuild_aa_options(method: String = "") -> void:
	_aa_values = QualityPolicy.get_supported_aa_modes(method)
	var keys: Array = []
	_opt_aa_mode.clear()
	for mode in _aa_values:
		var key: String = str(AA_MODE_KEY_MAP.get(mode, "UI_OFF"))
		keys.append(key)
		_opt_aa_mode.add_item(tr(key))
	_opt_aa_mode.set_meta("option_keys", keys)
	if _save != null:
		var resolved_aa: String = QualityPolicy.resolve_aa_mode(_save.get_aa_mode(), method)
		_opt_aa_mode.select(maxi(0, _aa_values.find(resolved_aa)))


func _setup_sliders() -> void:
	_sliders = {}
	_setup_slider("sensitivity", _slider_sensitivity, func(v: float) -> String:
		return "%d%%" % int(round(v * 100.0))
	)
	_setup_slider("fps", _slider_fps, func(v: float) -> String:
		if v >= 240.5:
			return tr("UI_FPS_UNLIMITED")
		return "%d" % int(round(v))
	)
	_setup_slider("colorblind", _slider_colorblind, func(v: float) -> String:
		return "%d%%" % int(round(v * 100.0))
	)
	_setup_slider("master", _slider_master, func(v: float) -> String:
		return "%d%%" % int(round(v * 100.0))
	)
	_setup_slider("sfx", _slider_sfx, func(v: float) -> String:
		return "%d%%" % int(round(v * 100.0))
	)


func _setup_slider(id: String, slider: HSlider, format: Callable) -> void:
	var bar: ProgressBar = slider.get_node("ProgressBar") as ProgressBar
	var label: Label = bar.get_node("ValueLabel") as Label
	_sliders[id] = {"slider": slider, "bar": bar, "label": label, "format": format}
	slider.value_changed.connect(func(v: float) -> void:
		bar.value = v
		label.text = str(format.call(v))
	)
	slider.drag_ended.connect(func(_changed: bool) -> void:
		_play_click()
	)
	_refresh_slider_visual(id)


func _connect_controls() -> void:
	_tabs.tab_changed.connect(_on_tab_changed)
	if not get_viewport().size_changed.is_connected(_layout):
		get_viewport().size_changed.connect(_layout)

	_opt_language.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_language(LANGUAGE_VALUES[idx])
		settings_changed.emit("language")
	)
	_opt_animation.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_animation_speed(ANIM_VALUES[idx])
		settings_changed.emit("gameplay")
	)
	_slider_sensitivity.value_changed.connect(func(v: float) -> void:
		if _save == null:
			return
		_save.set_orbit_sensitivity(v)
		settings_changed.emit("gameplay")
	)
	_sw_wall_fade.toggled.connect(func(on: bool) -> void:
		_play_toggle()
		if _save == null:
			return
		_save.set_wall_fade_enabled(on)
		settings_changed.emit("gameplay")
	)
	_sw_hover.toggled.connect(func(on: bool) -> void:
		_play_toggle()
		if _save == null:
			return
		_save.set_hover_highlight_enabled(on)
		settings_changed.emit("gameplay")
	)
	_opt_algorithm.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_solver_algorithm(SaveManager.SOLVER_ALGORITHMS[idx])
		settings_changed.emit("gameplay")
	)
	_opt_strategy.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_solver_strategy(SaveManager.SOLVER_STRATEGIES[idx])
		settings_changed.emit("gameplay")
	)

	_opt_window_mode.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_window_mode(WINDOW_MODE_VALUES[idx])
		settings_changed.emit("window_mode")
	)
	_sw_vsync.toggled.connect(func(on: bool) -> void:
		_play_toggle()
		if _save == null:
			return
		_save.set_vsync_enabled(on)
		_update_dependent_controls()
		settings_changed.emit("video")
	)
	_slider_fps.value_changed.connect(func(v: float) -> void:
		if _save == null:
			return
		_save.set_frame_rate_limit(0 if v >= 240.5 else int(round(v)))
		settings_changed.emit("video")
	)
	_opt_quality.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		var preset: String = QUALITY_VALUES[idx]
		QualityPolicy.apply_preset_to_save(_save, preset)
		sync_from_save()
		settings_changed.emit("video")
	)
	_opt_shadows.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_shadows_mode(SHADOWS_VALUES[idx])
		_mark_quality_custom()
		settings_changed.emit("video")
	)
	_opt_ambient.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_ambient_mode(AMBIENT_VALUES[idx])
		_mark_quality_custom()
		settings_changed.emit("video")
	)
	_sw_ssao.toggled.connect(func(on: bool) -> void:
		_play_toggle()
		if _save == null:
			return
		_save.set_ssao_enabled(on)
		_mark_quality_custom()
		_update_dependent_controls()
		settings_changed.emit("video")
	)
	_opt_ssao_quality.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_ssao_quality(SSAO_QUALITY_VALUES[idx])
		_mark_quality_custom()
		settings_changed.emit("video")
	)
	_opt_aa_mode.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null or idx < 0 or idx >= _aa_values.size():
			return
		_save.set_aa_mode(_aa_values[idx])
		_mark_quality_custom()
		settings_changed.emit("video")
	)
	_opt_colorblind.item_selected.connect(func(idx: int) -> void:
		_play_click()
		if _save == null:
			return
		_save.set_colorblind_mode(COLORBLIND_VALUES[idx])
		_update_dependent_controls()
		settings_changed.emit("accessibility")
	)
	_slider_colorblind.value_changed.connect(func(v: float) -> void:
		if _save == null:
			return
		_save.set_colorblind_intensity(v)
		settings_changed.emit("accessibility")
	)

	_slider_master.value_changed.connect(func(v: float) -> void:
		if _save == null:
			return
		_save.set_master_volume(v)
		settings_changed.emit("audio")
	)
	_slider_sfx.value_changed.connect(func(v: float) -> void:
		if _save == null:
			return
		_save.set_sfx_volume(v)
		settings_changed.emit("audio")
	)
	_sw_mute.toggled.connect(func(on: bool) -> void:
		_play_toggle()
		if _save == null:
			return
		_save.set_mute_on_unfocused(on)
		settings_changed.emit("audio")
	)

	for action in _binding_buttons.keys():
		var button: Button = _binding_buttons[action]
		button.pressed.connect(_on_binding_button_pressed.bind(str(action)))
	_btn_defaults.pressed.connect(_restore_active_tab_defaults)
	_btn_close.pressed.connect(_on_close_pressed)
	_bind_cancel.pressed.connect(_on_bind_cancel)
	_bind_clear.pressed.connect(_on_bind_clear)
	_bind_confirm.pressed.connect(_on_bind_confirm)
	_layout()


func _is_mobile() -> bool:
	return OS.has_feature("android") or OS.has_feature("ios")


func _mark_quality_custom() -> void:
	if _save == null:
		return
	if _save.get_quality_preset() != "custom":
		_save.set_quality_preset("custom")
		_opt_quality.select(maxi(0, QUALITY_VALUES.find("custom")))


func _update_platform_visibility() -> void:
	var is_mobile: bool = _is_mobile()
	_row_window_mode.visible = not is_mobile
	var fp: bool = QualityPolicy.is_forward_plus()
	_row_ssao.visible = fp
	_row_ssao_quality.visible = fp
	_layout()


func _update_dependent_controls() -> void:
	if _save == null or not _connected:
		return
	_set_slider_disabled("fps", _save.get_vsync_enabled())
	_set_slider_disabled("colorblind", _save.get_colorblind_mode() == "off")
	var ssao_on: bool = _save.get_ssao_enabled()
	_opt_ssao_quality.disabled = not ssao_on
	_opt_ssao_quality.modulate = Color(1.0, 1.0, 1.0, 0.55) if not ssao_on else Color.WHITE


func _set_slider_disabled(id: String, disabled: bool) -> void:
	if not _sliders.has(id):
		return
	var entry: Dictionary = _sliders[id]
	var slider: HSlider = entry["slider"]
	slider.editable = not disabled
	var bar: ProgressBar = entry["bar"]
	bar.modulate = Color(1.0, 1.0, 1.0, 0.45) if disabled else Color.WHITE


func _set_slider_value(id: String, value: float) -> void:
	if not _sliders.has(id):
		return
	var slider: HSlider = (_sliders[id] as Dictionary)["slider"]
	slider.set_value_no_signal(value)
	_refresh_slider_visual(id)


func _refresh_slider_visual(id: String) -> void:
	if not _sliders.has(id):
		return
	var entry: Dictionary = _sliders[id]
	var slider: HSlider = entry["slider"]
	var bar: ProgressBar = entry["bar"]
	bar.min_value = slider.min_value
	bar.max_value = slider.max_value
	bar.step = slider.step
	bar.value = slider.value
	var fmt: Callable = entry["format"]
	(entry["label"] as Label).text = str(fmt.call(slider.value))


func _layout() -> void:
	if not _connected:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var size: Vector2 = vp.get_visible_rect().size
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var landscape: bool = size.x >= 700.0 and size.x >= size.y * 0.95
	var card_w: float = minf(900.0, size.x - 24.0) if landscape else minf(560.0, size.x - 16.0)
	var card_h: float = minf(590.0, size.y - 24.0) if landscape else minf(660.0, size.y - 16.0)
	_card.custom_minimum_size = Vector2(maxf(300.0, card_w), maxf(320.0, card_h))
	var slider_w: float = 190.0 if landscape else 150.0
	for entry in _sliders.values():
		var slider: HSlider = (entry as Dictionary)["slider"]
		slider.custom_minimum_size = Vector2(slider_w, 28.0)
	var option_w: float = 184.0 if landscape else 168.0
	for opt in _option_controls:
		var option := opt as OptionButton
		option.custom_minimum_size = Vector2(option_w, 0.0)
	for btn in _binding_buttons.values():
		(btn as Control).custom_minimum_size = Vector2(slider_w, 0.0)
	for tab_rows in _tab_rows:
		for row in tab_rows:
			var lbl: Label = row["label"]
			if landscape:
				lbl.clip_text = true
				lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
				lbl.remove_theme_font_size_override("font_size")
			else:
				lbl.clip_text = false
				lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				lbl.add_theme_font_size_override("font_size", 14)


func _input(event: InputEvent) -> void:
	if not visible or not _connected:
		return
	if _popup != null and _popup.visible:
		_handle_popup_input(event)
		return
	if event is InputEventMouseMotion:
		_update_hover()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not _connected or _popup.visible:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if (
			ke.pressed and not ke.echo and not ke.ctrl_pressed and not ke.alt_pressed
			and not ke.meta_pressed and not ke.shift_pressed
		):
			if ke.physical_keycode == KEY_R or ke.keycode == KEY_R:
				get_viewport().set_input_as_handled()
				_restore_active_tab_defaults()


func _on_tab_changed(_index: int) -> void:
	_play_toggle()
	_clear_hover()


func _on_close_pressed() -> void:
	_play_back()
	close_requested.emit()


func _restore_active_tab_defaults() -> void:
	if _save == null or _tabs == null:
		return
	_play_click()
	match _tabs.current_tab:
		0:
			_save.reset_settings_section("gameplay")
			sync_from_save()
			settings_changed.emit("language")
			settings_changed.emit("gameplay")
		1:
			_save.reset_settings_section("video")
			QualityPolicy.apply_preset_to_save(_save, "auto")
			sync_from_save()
			settings_changed.emit("window_mode")
			settings_changed.emit("video")
			settings_changed.emit("accessibility")
		2:
			_save.reset_settings_section("audio")
			sync_from_save()
			settings_changed.emit("audio")
		3:
			_save.reset_settings_section("controls")
			InputMap.load_from_project_settings()
			sync_from_save()
			settings_changed.emit("bindings")


func _update_hover() -> void:
	if not _connected or _popup.visible:
		return
	var mouse: Vector2 = get_global_mouse_position()
	var found: Dictionary = {}
	var tab_idx: int = _tabs.current_tab
	if tab_idx >= 0 and tab_idx < _tab_rows.size():
		for row in _tab_rows[tab_idx]:
			var panel: Control = row["panel"]
			if panel.is_visible_in_tree() and panel.get_global_rect().has_point(mouse):
				found = row
				break
	if found.get("panel") == _hovered_row.get("panel"):
		return
	if not _hovered_row.is_empty():
		(_hovered_row["panel"] as Control).add_theme_stylebox_override("panel", _hovered_row["normal_style"])
	_hovered_row = found
	if not _hovered_row.is_empty():
		if _row_hover_style != null:
			(_hovered_row["panel"] as Control).add_theme_stylebox_override("panel", _row_hover_style)
		if _sfx != null:
			_sfx.play_ui_hover()


func _clear_hover() -> void:
	if not _hovered_row.is_empty():
		(_hovered_row["panel"] as Control).add_theme_stylebox_override("panel", _hovered_row["normal_style"])
	_hovered_row = {}


func _action_title_key(action: String) -> String:
	return "UI_ACTION_" + action.to_upper()


func _current_events(action: String) -> Array[InputEvent]:
	if _save != null and _save.has_binding(action):
		return _save.get_binding_events(action)
	return InputMap.action_get_events(action)


func _format_event(event: InputEventKey) -> String:
	if event == null:
		return ""
	var parts: PackedStringArray = PackedStringArray()
	if event.ctrl_pressed:
		parts.append("Ctrl")
	if event.shift_pressed:
		parts.append("Shift")
	if event.alt_pressed:
		parts.append("Alt")
	if event.meta_pressed:
		parts.append("Meta")
	var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
	var key_name: String = OS.get_keycode_string(code)
	if key_name.is_empty():
		return ""
	parts.append(key_name)
	return "+".join(parts)


func _format_action_binding(action: String) -> String:
	var labels: PackedStringArray = PackedStringArray()
	for ev in _current_events(action):
		if ev is InputEventKey:
			var text: String = _format_event(ev as InputEventKey)
			if not text.is_empty():
				labels.append(text)
	return " / ".join(labels)


func _update_binding_button(action: String) -> void:
	var btn: Button = _binding_buttons.get(action) as Button
	if btn == null:
		return
	var text: String = _format_action_binding(action)
	if text.is_empty():
		text = tr("UI_BIND_NONE")
	btn.text = text
	btn.tooltip_text = text


func _on_binding_button_pressed(action: String) -> void:
	_play_click()
	_open_binding_popup(action)


func _open_binding_popup(action: String) -> void:
	_bind_action = action
	_bind_cleared = false
	_pending_event = null
	_bind_action_label.text = tr(_action_title_key(action))
	_refresh_binding_popup()
	_popup.visible = true
	_popup.modulate.a = 0.0
	var tw: Tween = create_tween()
	tw.tween_property(_popup, "modulate:a", 1.0, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_clear_hover()


func _close_binding_popup() -> void:
	_popup.visible = false
	_bind_action = ""
	_bind_cleared = false
	_pending_event = null


func _set_bind_hint(text: String, is_error: bool) -> void:
	_bind_hint_label.text = text
	_bind_hint_label.add_theme_color_override("font_color", WARN if is_error else MUTED)


func _refresh_binding_popup() -> void:
	_bind_confirm.disabled = true
	_set_bind_hint("", false)
	if _pending_event == null:
		if _bind_cleared:
			_bind_key_label.text = tr("UI_BIND_NONE")
			_bind_confirm.disabled = false
		else:
			var current: String = _format_action_binding(_bind_action)
			_bind_key_label.text = current if not current.is_empty() else tr("UI_BIND_NONE")
			_set_bind_hint(tr("UI_BIND_HINT"), false)
		return
	_bind_key_label.text = _format_event(_pending_event)
	var conflict: String = _find_conflict_action(_bind_action, _pending_event)
	if conflict == _bind_action:
		_set_bind_hint(tr("UI_BIND_UNCHANGED"), true)
	elif not conflict.is_empty():
		_set_bind_hint(tr("UI_BIND_CONFLICT") % tr(_action_title_key(conflict)), true)
	else:
		_bind_confirm.disabled = false


func _find_conflict_action(action: String, candidate: InputEventKey) -> String:
	for ev in _current_events(action):
		if ev is InputEventKey and _events_match(candidate, ev as InputEventKey):
			return action
	for other in SaveManager.BINDABLE_ACTIONS:
		if other == action:
			continue
		for ev in _current_events(other):
			if ev is InputEventKey and _events_match(candidate, ev as InputEventKey):
				return other
	return ""


func _events_match(a: InputEventKey, b: InputEventKey) -> bool:
	var a_code: int = a.physical_keycode if a.physical_keycode != 0 else a.keycode
	var b_code: int = b.physical_keycode if b.physical_keycode != 0 else b.keycode
	return (
		a_code == b_code
		and a.ctrl_pressed == b.ctrl_pressed
		and a.shift_pressed == b.shift_pressed
		and a.alt_pressed == b.alt_pressed
		and a.meta_pressed == b.meta_pressed
	)


func _handle_popup_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	var code: int = ke.physical_keycode if ke.physical_keycode != 0 else ke.keycode
	if (
		code == KEY_ESCAPE and not ke.ctrl_pressed and not ke.alt_pressed
		and not ke.shift_pressed and not ke.meta_pressed
	):
		get_viewport().set_input_as_handled()
		_on_bind_cancel()
		return
	if code == 0 or code in MODIFIER_KEYS:
		return
	var candidate := InputEventKey.new()
	candidate.physical_keycode = code
	candidate.keycode = 0
	candidate.ctrl_pressed = ke.ctrl_pressed
	candidate.shift_pressed = ke.shift_pressed
	candidate.alt_pressed = ke.alt_pressed
	candidate.meta_pressed = ke.meta_pressed
	candidate.pressed = false
	_pending_event = candidate
	_bind_cleared = false
	_refresh_binding_popup()
	if _bind_confirm.disabled:
		_play_error()
	get_viewport().set_input_as_handled()


func _on_bind_cancel() -> void:
	_play_back()
	_close_binding_popup()


func _on_bind_clear() -> void:
	_play_click()
	_pending_event = null
	_bind_cleared = true
	_refresh_binding_popup()


func _on_bind_confirm() -> void:
	if _bind_action.is_empty() or _save == null:
		return
	var events: Array[InputEvent] = []
	if _pending_event != null:
		events.append(_pending_event)
	_save.set_binding_events(_bind_action, events)
	var action: String = _bind_action
	_play_click()
	_close_binding_popup()
	_update_binding_button(action)
	settings_changed.emit("bindings")


func _play_click() -> void:
	if _sfx != null:
		_sfx.play_ui_click()


func _play_back() -> void:
	if _sfx != null:
		_sfx.play_ui_back()


func _play_toggle() -> void:
	if _sfx != null:
		_sfx.play_ui_toggle()


func _play_error() -> void:
	if _sfx != null:
		_sfx.play_ui_error()
