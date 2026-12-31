extends SceneTree
## Headless verification for SettingsOverlay interactions.
## Run: godot --headless --path . --script res://tests/test_settings_ui.gd --quit

var _checks: int = 0
var _failures: int = 0


func _init() -> void:
	call_deferred("_run")


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _run() -> void:
	await process_frame
	var path: String = "user://test_clockwork_settings_ui.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var sm: SaveManager = SaveManager.new(path)
	var sfx: SfxPlayer = SfxPlayer.new()
	get_root().add_child(sfx)
	var scene: PackedScene = load("res://scenes/ui/settings_overlay.tscn")
	var overlay: SettingsOverlay = scene.instantiate() as SettingsOverlay
	get_root().add_child(overlay)
	overlay.setup(sm, sfx)
	await process_frame

	for loc in ["en", "zh_CN"]:
		TranslationServer.set_locale(loc)
		overlay.refresh_translations()
		await process_frame
		_assert_colorblind_text_fits(overlay, "landscape %s" % loc)
	TranslationServer.set_locale("en")
	overlay.refresh_translations()
	await process_frame

	_assert(overlay._tabs.get_tab_count() == 4, "expected 4 settings tabs")
	_assert(overlay._binding_buttons.size() == SaveManager.BINDABLE_ACTIONS.size(), "binding rows mismatch")

	var sections: Array[String] = []
	overlay.settings_changed.connect(func(section: String) -> void:
		sections.append(section)
	)

	# Gameplay controls
	overlay._opt_animation.select(2)
	overlay._opt_animation.item_selected.emit(2)
	_assert(sm.get_animation_speed() == "fast", "animation option did not save")
	_assert(sections.back() == "gameplay", "animation option should emit gameplay")
	overlay._slider_sensitivity.value = 2.0
	_assert(is_equal_approx(sm.get_orbit_sensitivity(), 2.0), "sensitivity slider did not save")
	overlay._sw_wall_fade.button_pressed = false
	_assert(not sm.get_wall_fade_enabled(), "wall fade switch did not save")
	overlay._sw_hover.button_pressed = false
	_assert(not sm.get_hover_highlight_enabled(), "hover switch did not save")
	overlay._opt_algorithm.select(2)
	overlay._opt_algorithm.item_selected.emit(2)
	_assert(sm.get_solver_algorithm() == "idastar", "algorithm option did not save")
	overlay._opt_strategy.select(0)
	overlay._opt_strategy.item_selected.emit(0)
	_assert(sm.get_solver_strategy() == "optimal", "strategy option did not save")
	_assert(sections.back() == "gameplay", "solver options should emit gameplay")
	_assert(overlay._opt_language.selected == 0, "language option sync mismatch")

	# Gameplay reset
	overlay._tabs.current_tab = 0
	overlay._restore_active_tab_defaults()
	_assert(sm.get_animation_speed() == "normal", "gameplay reset animation mismatch")
	_assert(is_equal_approx(sm.get_orbit_sensitivity(), 1.0), "gameplay reset sensitivity mismatch")
	_assert(sm.get_wall_fade_enabled() and sm.get_hover_highlight_enabled(), "gameplay reset switches mismatch")
	_assert(overlay._opt_animation.selected == 1, "gameplay reset did not sync controls")
	_assert(overlay._sw_wall_fade.button_pressed, "gameplay reset did not sync wall fade switch")
	_assert(
		sm.get_solver_algorithm() == "astar" and sm.get_solver_strategy() == "optimal",
		"gameplay reset solver defaults mismatch"
	)
	_assert(
		overlay._opt_algorithm.selected == SaveManager.SOLVER_ALGORITHMS.find("astar")
		and overlay._opt_strategy.selected == SaveManager.SOLVER_STRATEGIES.find("optimal"),
		"gameplay reset did not sync solver options"
	)

	# Video controls
	overlay._tabs.current_tab = 1
	_assert(
		overlay._opt_shadows.item_count == 2 and overlay._opt_ambient.item_count == 2,
		"follow quality option should be removed"
	)
	overlay._opt_shadows.select(1)
	overlay._opt_shadows.item_selected.emit(1)
	overlay._opt_ambient.select(1)
	overlay._opt_ambient.item_selected.emit(1)
	_assert(sm.get_shadows_mode() == "off", "shadows option did not save")
	_assert(sm.get_ambient_mode() == "color", "ambient option did not save")
	overlay._opt_msaa.select(3)
	overlay._opt_msaa.item_selected.emit(3)
	_assert(not overlay._sliders["fps"]["slider"].editable, "fps slider should be disabled while vsync is on")
	overlay._sw_vsync.button_pressed = false
	_assert(overlay._sliders["fps"]["slider"].editable, "fps slider should enable when vsync is off")
	overlay._slider_fps.value = 120.0
	_assert(sm.get_msaa() == "8x", "msaa option did not save")
	_assert(not sm.get_vsync_enabled(), "vsync switch did not save")
	_assert(sm.get_frame_rate_limit() == 120, "fps slider did not save")
	overlay._slider_fps.value = 241.0
	_assert(sm.get_frame_rate_limit() == 0, "fps unlimited did not save")
	overlay._tabs.current_tab = 1
	overlay._restore_active_tab_defaults()
	_assert(sm.get_msaa() == "off", "video reset graphics mismatch")
	_assert(
		sm.get_shadows_mode() in ["on", "off"] and sm.get_ambient_mode() in ["sky", "color"],
		"video reset shadows/ambient mismatch"
	)
	_assert(
		overlay._opt_shadows.selected == SettingsOverlay.SHADOWS_VALUES.find(sm.get_shadows_mode())
		and overlay._opt_ambient.selected == SettingsOverlay.AMBIENT_VALUES.find(sm.get_ambient_mode()),
		"video reset shadows/ambient sync mismatch"
	)
	_assert(sm.get_vsync_enabled() and sm.get_frame_rate_limit() == 0, "video reset display mismatch")
	_assert(overlay._opt_window_mode.selected == SaveManager.WINDOW_MODES.find(sm.get_window_mode()), "video reset window mode sync mismatch")

	# Colorblind accessibility controls
	_assert(
		overlay._opt_colorblind.item_count == 4
		and overlay._opt_colorblind.selected == 0
		and is_equal_approx(overlay._slider_colorblind.value, 1.0),
		"colorblind controls should default to off at 100%"
	)
	_assert(
		not overlay._sliders["colorblind"]["slider"].editable,
		"colorblind slider should be disabled while off"
	)
	overlay._opt_colorblind.select(2)
	overlay._opt_colorblind.item_selected.emit(2)
	_assert(sm.get_colorblind_mode() == "deuteranopia", "colorblind mode did not save")
	_assert(sections.back() == "accessibility", "colorblind mode should emit accessibility")
	_assert(
		overlay._sliders["colorblind"]["slider"].editable,
		"colorblind slider should enable when a mode is selected"
	)
	overlay._slider_colorblind.value = 0.65
	_assert(is_equal_approx(sm.get_colorblind_intensity(), 0.65), "colorblind intensity did not save")
	_assert(sections.back() == "accessibility", "colorblind intensity should emit accessibility")
	_assert(overlay._sliders["colorblind"]["label"].text == "65%", "colorblind intensity label mismatch")
	overlay._tabs.current_tab = 1
	overlay._restore_active_tab_defaults()
	_assert(
		sm.get_colorblind_mode() == "off" and is_equal_approx(sm.get_colorblind_intensity(), 1.0),
		"video reset should reset colorblind settings"
	)
	_assert(
		overlay._opt_colorblind.selected == 0
		and not overlay._sliders["colorblind"]["slider"].editable,
		"colorblind reset did not sync controls"
	)

	# Audio controls
	overlay._tabs.current_tab = 2
	overlay._slider_master.value = 0.4
	overlay._slider_sfx.value = 0.25
	overlay._sw_sound.button_pressed = false
	overlay._sw_mute.button_pressed = false
	_assert(is_equal_approx(sm.get_master_volume(), 0.4), "master volume did not save")
	_assert(is_equal_approx(sm.get_sfx_volume(), 0.25), "sfx volume did not save")
	_assert(not sm.get_sound_enabled() and not sm.get_mute_on_unfocused(), "audio switches did not save")
	overlay._tabs.current_tab = 2
	overlay._restore_active_tab_defaults()
	_assert(is_equal_approx(sm.get_master_volume(), 1.0), "audio reset master mismatch")
	_assert(is_equal_approx(sm.get_sfx_volume(), 1.0), "audio reset sfx mismatch")
	_assert(sm.get_sound_enabled() and sm.get_mute_on_unfocused(), "audio reset switches mismatch")

	# Key rebinding
	overlay._tabs.current_tab = 3
	overlay._open_binding_popup("undo")
	_assert(overlay._popup.visible, "binding popup did not open")
	_assert(overlay._bind_confirm.disabled, "binding confirm should start disabled")
	_send_key(overlay, KEY_Q, false)
	_assert(overlay._pending_event != null, "key press was not captured")
	_assert(not overlay._bind_confirm.disabled, "valid key should enable confirm")
	overlay._on_bind_confirm()
	_assert(not overlay._popup.visible, "popup should close after confirm")
	var undo_events: Array[InputEvent] = sm.get_binding_events("undo")
	_assert(
		undo_events.size() == 1 and (undo_events[0] as InputEventKey).physical_keycode == KEY_Q,
		"undo binding not saved"
	)
	_assert(overlay._binding_buttons["undo"].text == "Q", "binding button label mismatch")

	# Conflict detection and cancel
	overlay._open_binding_popup("undo")
	_send_key(overlay, KEY_R, false)
	_assert(overlay._bind_confirm.disabled, "conflicting key should disable confirm")
	_assert(not overlay._bind_hint_label.text.is_empty(), "conflict hint should be shown")
	_send_key(overlay, KEY_ESCAPE, false)
	_assert(not overlay._popup.visible, "escape should cancel binding popup")
	_assert(sm.get_binding_events("undo").size() == 1, "cancel must not modify bindings")

	# Clear binding
	overlay._open_binding_popup("undo")
	overlay._on_bind_clear()
	_assert(not overlay._bind_confirm.disabled, "clear should allow confirming unbind")
	overlay._on_bind_confirm()
	_assert(sm.has_binding("undo") and sm.get_binding_events("undo").is_empty(), "cleared binding not stored")
	_assert(overlay._binding_buttons["undo"].text == tr("UI_BIND_NONE"), "cleared button label mismatch")

	# Controls reset
	overlay._tabs.current_tab = 3
	overlay._restore_active_tab_defaults()
	_assert(not sm.has_binding("undo"), "controls reset did not clear saved bindings")
	var default_undo: Array[InputEvent] = InputMap.action_get_events("undo")
	_assert(
		default_undo.size() == 1 and (default_undo[0] as InputEventKey).physical_keycode == KEY_Z
		and (default_undo[0] as InputEventKey).ctrl_pressed
		and not (default_undo[0] as InputEventKey).shift_pressed,
		"controls reset did not restore default undo key"
	)
	_assert(
		overlay._binding_buttons["undo"].text == "Ctrl+Z",
		"controls reset button label mismatch"
	)
	var default_redo: Array[InputEvent] = InputMap.action_get_events("redo")
	_assert(
		default_redo.size() == 1 and (default_redo[0] as InputEventKey).physical_keycode == KEY_Z
		and (default_redo[0] as InputEventKey).ctrl_pressed
		and (default_redo[0] as InputEventKey).shift_pressed,
		"controls reset did not restore default redo key"
	)
	_assert(
		overlay._binding_buttons["redo"].text == "Ctrl+Shift+Z",
		"controls reset redo button label mismatch"
	)

	# Layout switches to compact mode in portrait
	get_root().size = Vector2i(420, 760)
	get_root().content_scale_factor = 2.74
	await process_frame
	overlay.update_layout()
	var portrait_size: Vector2 = overlay.get_viewport().get_visible_rect().size
	_assert(overlay._card.custom_minimum_size.x <= portrait_size.x - 8.0, "portrait card should fit viewport")
	for loc in ["en", "zh_CN"]:
		TranslationServer.set_locale(loc)
		overlay.refresh_translations()
		overlay.update_layout()
		await process_frame
		_assert_colorblind_text_fits(overlay, "portrait %s" % loc)
	get_root().content_scale_factor = 1.0
	get_root().size = Vector2i(1152, 648)
	TranslationServer.set_locale("en")
	overlay.refresh_translations()
	await process_frame
	overlay.update_layout()
	await process_frame
	var landscape_size: Vector2 = overlay.get_viewport().get_visible_rect().size
	_assert(overlay._card.custom_minimum_size.x <= landscape_size.x - 12.0, "landscape card should fit viewport")

	# Simplified UI: hint label and tooltip panel are removed from the scene
	_assert(
		overlay.get_node_or_null("Center/Card/VBox/Footer/HintLabel") == null,
		"HintLabel should be removed"
	)
	_assert(
		overlay.get_node_or_null("Center/Card/VBox/Body/TooltipPanel") == null,
		"TooltipPanel should be removed"
	)
	_assert(
		overlay.get_node_or_null("Center/Card/VBox/Body/Tabs/Video/Rows/QualityRow") == null,
		"QualityRow should be removed"
	)

	# Translation refresh keeps values and updates labels
	TranslationServer.set_locale("zh_CN")
	overlay.refresh_translations()
	_assert(overlay._title_label.text == "设置", "zh_CN settings title mismatch")
	_assert(overlay._tabs.get_tab_title(0) == "玩法", "zh_CN tab title mismatch")
	_assert(overlay._opt_colorblind.get_item_text(1) == "红色弱 / 盲矫正", "zh_CN colorblind option mismatch")
	_assert(overlay._opt_animation.selected == 1, "translation refresh should not change option selection")
	TranslationServer.set_locale("en")
	overlay.refresh_translations()
	_assert(overlay._title_label.text == "SETTINGS", "en settings title mismatch")

	# Colorblind settings persist across SaveManager reloads
	sm.set_colorblind_mode("tritanopia")
	sm.set_colorblind_intensity(0.4)
	sm.save_to_disk()
	var reloaded: SaveManager = SaveManager.new(path)
	_assert(
		reloaded.get_colorblind_mode() == "tritanopia"
		and is_equal_approx(reloaded.get_colorblind_intensity(), 0.4),
		"colorblind settings did not persist"
	)

	InputMap.load_from_project_settings()
	get_root().remove_child(overlay)
	overlay.free()
	get_root().remove_child(sfx)
	sfx.free()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	if _failures == 0:
		print("SETTINGS UI TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("SETTINGS UI TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _assert_colorblind_text_fits(overlay: SettingsOverlay, label: String) -> void:
	var opt: OptionButton = overlay._opt_colorblind
	var font: Font = opt.get_theme_font("font")
	var sb: StyleBox = opt.get_theme_stylebox("normal")
	var arrow: Texture2D = opt.get_theme_icon("arrow")
	var overhead: float = opt.get_theme_constant("arrow_margin")
	if sb != null:
		overhead += sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	if arrow != null:
		overhead += arrow.get_width()
	for i in opt.item_count:
		var text: String = opt.get_item_text(i)
		var text_w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		_assert(
			text_w + overhead <= opt.size.x + 0.5,
			"%s colorblind option %d does not fit (%.1f + %.1f > %.1f): %s" % [
				label, i, text_w, overhead, opt.size.x, text,
			]
		)


func _send_key(overlay: SettingsOverlay, keycode: int, shift: bool) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = keycode
	ev.keycode = keycode
	ev.pressed = true
	ev.shift_pressed = shift
	overlay._handle_popup_input(ev)
