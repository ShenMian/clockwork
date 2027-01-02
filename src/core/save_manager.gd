class_name SaveManager
extends RefCounted
## Persistent progress, settings, and algebraic-notation active session storage.
## Backed by Godot's native C++ ConfigFile at `user://progress.cfg`.

const DEFAULT_PATH: String = "user://progress.cfg"
const SAVE_FORMAT: String = "clockwork-save/1"

const MODE_CHALLENGE: String = "challenge"
const MODE_RELAX: String = "relax"

const ANIMATION_SPEEDS: Array[String] = ["slow", "normal", "fast", "instant"]
const SOLVER_ALGORITHMS: Array[String] = ["bfs", "astar", "idastar"]
const SOLVER_STRATEGIES: Array[String] = ["optimal", "quick"]
const WINDOW_MODES: Array[String] = ["windowed", "maximized", "fullscreen", "exclusive_fullscreen"]
const QUALITY_PRESETS: Array[String] = ["auto", "low", "medium", "high", "custom"]
const SSAO_QUALITIES: Array[String] = ["very_low", "low", "medium", "high", "ultra"]
const DEFAULT_SSAO_QUALITY: String = "very_low"
const AA_MODES: Array[String] = ["off", "fxaa", "smaa", "taa", "msaa_2x", "msaa_4x", "msaa_8x"]
const MSAA_MODES: Array[String] = ["off", "2x", "4x", "8x"]
const COLORBLIND_MODES: Array[String] = ["off", "protanopia", "deuteranopia", "tritanopia"]
const DEFAULT_COLORBLIND_INTENSITY: float = 1.0
const BINDABLE_ACTIONS: Array[String] = ["undo", "redo", "reset", "open_menu", "toggle_fullscreen"]

var file_path: String = DEFAULT_PATH
var _cfg: ConfigFile = ConfigFile.new()


func _init(custom_path: String = DEFAULT_PATH) -> void:
	file_path = custom_path
	load_from_disk()


func load_from_disk() -> void:
	_cfg = ConfigFile.new()
	var existed: bool = FileAccess.file_exists(file_path)
	if existed:
		var err: Error = _cfg.load(file_path)
		if err != OK:
			_cfg = ConfigFile.new()
	if not _cfg.has_section_key("meta", "format"):
		_cfg.set_value("meta", "format", SAVE_FORMAT)
	_migrate_legacy_session()
	var settings_migrated: bool = _migrate_device_defaults()
	if not existed or settings_migrated:
		save_to_disk()


func _migrate_device_defaults() -> bool:
	var changed: bool = false
	var shadows: String = str(_cfg.get_value("settings", "shadows_mode", ""))
	if shadows not in ["on", "off"]:
		_cfg.set_value("settings", "shadows_mode", _default_shadows_mode())
		changed = true
	var ambient: String = str(_cfg.get_value("settings", "ambient_mode", ""))
	if ambient not in ["sky", "color"]:
		_cfg.set_value("settings", "ambient_mode", _default_ambient_mode())
		changed = true
	var ssao_quality: String = str(_cfg.get_value("settings", "ssao_quality", ""))
	if ssao_quality not in SSAO_QUALITIES:
		_cfg.set_value("settings", "ssao_quality", DEFAULT_SSAO_QUALITY)
		changed = true
	var aa_mode: String = str(_cfg.get_value("settings", "aa_mode", ""))
	if aa_mode not in AA_MODES:
		var legacy_msaa: String = str(_cfg.get_value("settings", "msaa", "off"))
		if legacy_msaa in ["2x", "4x", "8x"]:
			_cfg.set_value("settings", "aa_mode", "msaa_" + legacy_msaa)
		else:
			_cfg.set_value("settings", "aa_mode", _default_aa_mode())
		changed = true
	var preset: String = str(_cfg.get_value("settings", "quality_preset", ""))
	if preset not in QUALITY_PRESETS:
		var matches_auto: bool = (
			get_shadows_mode() == _default_shadows_mode()
			and get_ambient_mode() == _default_ambient_mode()
			and get_ssao_enabled() == _default_ssao_enabled()
			and get_ssao_quality() == DEFAULT_SSAO_QUALITY
			and get_aa_mode() == _default_aa_mode()
		)
		_cfg.set_value("settings", "quality_preset", "auto" if matches_auto else "custom")
		changed = true
	if _cfg.has_section_key("settings", "sound_enabled"):
		if not bool(_cfg.get_value("settings", "sound_enabled", true)):
			_cfg.set_value("settings", "sfx_volume", 0.0)
		_cfg.erase_section_key("settings", "sound_enabled")
		changed = true
	return changed


func _is_low_end_device() -> bool:
	return OS.has_feature("android") and RenderingServer.get_current_rendering_method() == "gl_compatibility"


func _default_shadows_mode() -> String:
	return "off" if _is_low_end_device() else "on"


func _default_ambient_mode() -> String:
	return "color" if _is_low_end_device() else "sky"


func _default_ssao_enabled() -> bool:
	return (
		not _is_low_end_device()
		and not OS.has_feature("web")
		and not OS.has_feature("android")
	)


func _default_aa_mode() -> String:
	return "off" if RenderingServer.get_current_rendering_method() == "gl_compatibility" else "fxaa"


func _migrate_legacy_session() -> void:
	if not has_active_session():
		return
	var sess: Dictionary = get_active_session()
	var lid: String = str(sess.get("level_id", ""))
	var moves: String = str(sess.get("moves", ""))
	if lid.is_empty() or moves.is_empty():
		return
	if not _cfg.has_section_key("level_sessions", lid):
		_cfg.set_value("level_sessions", lid, {
			"mode": str(sess.get("mode", MODE_CHALLENGE)),
			"moves": moves,
		})


func save_to_disk() -> Error:
	_cfg.set_value("meta", "format", SAVE_FORMAT)
	return _cfg.save(file_path)


# --- Meta ---

func get_last_mode() -> String:
	return str(_cfg.get_value("meta", "last_mode", MODE_CHALLENGE))


func get_last_pack() -> String:
	return str(_cfg.get_value("meta", "last_pack", ""))


func get_last_level_id() -> String:
	return str(_cfg.get_value("meta", "last_level_id", ""))


func set_last_played(mode: String, pack_name: String, level_id: String) -> void:
	_cfg.set_value("meta", "last_mode", mode)
	_cfg.set_value("meta", "last_pack", pack_name)
	_cfg.set_value("meta", "last_level_id", level_id)


# --- Settings ---

func get_animations_enabled() -> bool:
	return get_animation_speed() != "instant"


func set_animations_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "animations_enabled", enabled)
	_cfg.set_value("settings", "animation_speed", "normal" if enabled else "instant")


func get_animation_speed() -> String:
	var speed: String = str(_cfg.get_value("settings", "animation_speed", ""))
	if speed in ANIMATION_SPEEDS:
		return speed
	if not bool(_cfg.get_value("settings", "animations_enabled", true)):
		return "instant"
	return "normal"


func set_animation_speed(speed: String) -> void:
	if speed in ANIMATION_SPEEDS:
		_cfg.set_value("settings", "animation_speed", speed)
		_cfg.set_value("settings", "animations_enabled", speed != "instant")


func get_animation_duration_scale() -> float:
	match get_animation_speed():
		"slow": return 1.6
		"fast": return 0.55
		"instant": return 0.0
		_: return 1.0


func get_hover_highlight_enabled() -> bool:
	return bool(_cfg.get_value("settings", "hover_highlight_enabled", true))


func set_hover_highlight_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "hover_highlight_enabled", enabled)


func get_solver_algorithm() -> String:
	var algorithm: String = str(_cfg.get_value("settings", "solver_algorithm", "astar"))
	if algorithm in SOLVER_ALGORITHMS:
		return algorithm
	return "astar"


func set_solver_algorithm(algorithm: String) -> void:
	if algorithm in SOLVER_ALGORITHMS:
		_cfg.set_value("settings", "solver_algorithm", algorithm)


func get_solver_strategy() -> String:
	var strategy: String = str(_cfg.get_value("settings", "solver_strategy", "optimal"))
	if strategy in SOLVER_STRATEGIES:
		return strategy
	return "optimal"


func set_solver_strategy(strategy: String) -> void:
	if strategy in SOLVER_STRATEGIES:
		_cfg.set_value("settings", "solver_strategy", strategy)


func get_wall_fade_enabled() -> bool:
	return bool(_cfg.get_value("settings", "wall_fade_enabled", true))


func set_wall_fade_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "wall_fade_enabled", enabled)


func get_language() -> String:
	var lang: String = str(_cfg.get_value("settings", "language", "auto"))
	if lang in ["auto", "en", "zh_CN"]:
		return lang
	return "auto"


func set_language(lang: String) -> void:
	if lang in ["auto", "en", "zh_CN"]:
		_cfg.set_value("settings", "language", lang)


func get_orbit_sensitivity() -> float:
	return float(_cfg.get_value("settings", "orbit_sensitivity", 1.0))


func set_orbit_sensitivity(value: float) -> void:
	_cfg.set_value("settings", "orbit_sensitivity", clampf(value, 0.25, 3.0))


func get_quality_preset() -> String:
	var preset: String = str(_cfg.get_value("settings", "quality_preset", "auto"))
	if preset in QUALITY_PRESETS:
		return preset
	return "auto"


func set_quality_preset(preset: String) -> void:
	if preset in QUALITY_PRESETS:
		_cfg.set_value("settings", "quality_preset", preset)


func get_ssao_enabled() -> bool:
	return bool(_cfg.get_value("settings", "ssao_enabled", _default_ssao_enabled()))


func set_ssao_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "ssao_enabled", enabled)


func get_ssao_quality() -> String:
	var quality: String = str(_cfg.get_value("settings", "ssao_quality", DEFAULT_SSAO_QUALITY))
	if quality in SSAO_QUALITIES:
		return quality
	return DEFAULT_SSAO_QUALITY


func set_ssao_quality(quality: String) -> void:
	if quality in SSAO_QUALITIES:
		_cfg.set_value("settings", "ssao_quality", quality)


func get_shadows_mode() -> String:
	var mode: String = str(_cfg.get_value("settings", "shadows_mode", _default_shadows_mode()))
	if mode in ["on", "off"]:
		return mode
	return _default_shadows_mode()


func set_shadows_mode(mode: String) -> void:
	if mode in ["on", "off"]:
		_cfg.set_value("settings", "shadows_mode", mode)


func get_ambient_mode() -> String:
	var mode: String = str(_cfg.get_value("settings", "ambient_mode", _default_ambient_mode()))
	if mode in ["sky", "color"]:
		return mode
	return _default_ambient_mode()


func set_ambient_mode(mode: String) -> void:
	if mode in ["sky", "color"]:
		_cfg.set_value("settings", "ambient_mode", mode)


func get_aa_mode() -> String:
	var mode: String = str(_cfg.get_value("settings", "aa_mode", _default_aa_mode()))
	if mode in AA_MODES:
		return mode
	return _default_aa_mode()


func set_aa_mode(mode: String) -> void:
	if mode in AA_MODES:
		_cfg.set_value("settings", "aa_mode", mode)
		if mode.begins_with("msaa_"):
			_cfg.set_value("settings", "msaa", mode.trim_prefix("msaa_"))
		else:
			_cfg.set_value("settings", "msaa", "off")


func get_msaa() -> String:
	var aa: String = get_aa_mode()
	if aa.begins_with("msaa_"):
		return aa.trim_prefix("msaa_")
	return "off"


func set_msaa(mode: String) -> void:
	if mode in ["2x", "4x", "8x"]:
		set_aa_mode("msaa_" + mode)
	elif mode == "off" and get_aa_mode().begins_with("msaa_"):
		set_aa_mode("off")


func get_colorblind_mode() -> String:
	var mode: String = str(_cfg.get_value("settings", "colorblind_mode", "off"))
	if mode in COLORBLIND_MODES:
		return mode
	return "off"


func set_colorblind_mode(mode: String) -> void:
	if mode in COLORBLIND_MODES:
		_cfg.set_value("settings", "colorblind_mode", mode)


func get_colorblind_intensity() -> float:
	return clampf(
		float(_cfg.get_value("settings", "colorblind_intensity", DEFAULT_COLORBLIND_INTENSITY)),
		0.0,
		1.0
	)


func set_colorblind_intensity(value: float) -> void:
	_cfg.set_value("settings", "colorblind_intensity", clampf(value, 0.0, 1.0))


func get_window_mode() -> String:
	var mode: String = str(_cfg.get_value("settings", "window_mode", ""))
	if mode in WINDOW_MODES:
		return mode
	return "fullscreen" if _is_mobile() else "windowed"


func set_window_mode(mode: String) -> void:
	if mode in WINDOW_MODES:
		_cfg.set_value("settings", "window_mode", mode)


func get_vsync_enabled() -> bool:
	return bool(_cfg.get_value("settings", "vsync_enabled", true))


func set_vsync_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "vsync_enabled", enabled)


func get_frame_rate_limit() -> int:
	return maxi(0, int(_cfg.get_value("settings", "frame_rate_limit", _default_frame_rate_limit())))


func set_frame_rate_limit(limit: int) -> void:
	_cfg.set_value("settings", "frame_rate_limit", maxi(0, limit))


func get_master_volume() -> float:
	return clampf(float(_cfg.get_value("settings", "master_volume", 1.0)), 0.0, 1.0)


func set_master_volume(volume: float) -> void:
	_cfg.set_value("settings", "master_volume", clampf(volume, 0.0, 1.0))


func get_sfx_volume() -> float:
	return clampf(float(_cfg.get_value("settings", "sfx_volume", 1.0)), 0.0, 1.0)


func set_sfx_volume(volume: float) -> void:
	_cfg.set_value("settings", "sfx_volume", clampf(volume, 0.0, 1.0))


func get_mute_on_unfocused() -> bool:
	return bool(_cfg.get_value("settings", "mute_on_unfocused", true))


func set_mute_on_unfocused(enabled: bool) -> void:
	_cfg.set_value("settings", "mute_on_unfocused", enabled)


func reset_settings_section(section: String) -> void:
	match section:
		"gameplay":
			set_language("auto")
			set_animation_speed("normal")
			set_wall_fade_enabled(true)
			set_orbit_sensitivity(1.0)
			set_hover_highlight_enabled(true)
			set_solver_algorithm("astar")
			set_solver_strategy("optimal")
		"video":
			set_quality_preset("auto")
			set_shadows_mode(_default_shadows_mode())
			set_ambient_mode(_default_ambient_mode())
			set_ssao_enabled(_default_ssao_enabled())
			set_ssao_quality(DEFAULT_SSAO_QUALITY)
			set_aa_mode(_default_aa_mode())
			set_colorblind_mode("off")
			set_colorblind_intensity(DEFAULT_COLORBLIND_INTENSITY)
			set_vsync_enabled(true)
			set_frame_rate_limit(_default_frame_rate_limit())
			set_window_mode("fullscreen" if _is_mobile() else "windowed")
		"audio":
			set_master_volume(1.0)
			set_sfx_volume(1.0)
			set_mute_on_unfocused(true)
		"controls":
			reset_bindings()


# --- Input Bindings ---

func get_binding_events(action: String) -> Array[InputEvent]:
	var out: Array[InputEvent] = []
	var raw: Variant = _cfg.get_value("bindings", action, [])
	if raw is Array:
		for ev in raw:
			if ev is InputEvent:
				out.append(ev)
	return out


func set_binding_events(action: String, events: Array[InputEvent]) -> void:
	var stored: Array = []
	for ev in events:
		if ev != null:
			stored.append(ev)
	_cfg.set_value("bindings", action, stored)


func has_binding(action: String) -> bool:
	return _cfg.has_section_key("bindings", action)


func reset_bindings() -> void:
	if _cfg.has_section("bindings"):
		_cfg.erase_section("bindings")


func apply_bindings() -> void:
	if not _cfg.has_section("bindings"):
		return
	for action in _cfg.get_section_keys("bindings"):
		if not InputMap.has_action(action):
			continue
		var events: Array[InputEvent] = get_binding_events(action)
		InputMap.action_erase_events(action)
		for ev in events:
			InputMap.action_add_event(action, ev)


func _is_mobile() -> bool:
	return OS.has_feature("android") or OS.has_feature("ios")


func _default_frame_rate_limit() -> int:
	return 60 if (OS.has_feature("android") or OS.has_feature("web")) else 0


# --- Challenge Mode Records ---

func get_best_moves(level_id: String) -> int:
	return int(_cfg.get_value("records_challenge", level_id, 0))


func get_best_stars(level_id: String, par_moves: int) -> int:
	var best: int = get_best_moves(level_id)
	if best <= 0:
		return 0
	return BoardState.compute_stars(par_moves, best)


## Records a Challenge completion if it improves the best moves count.
## Returns true if a new record was set.
func record_challenge_clear(level_id: String, moves: int) -> bool:
	if moves <= 0:
		return false
	var prev: int = get_best_moves(level_id)
	if prev == 0 or moves < prev:
		_cfg.set_value("records_challenge", level_id, moves)
		return true
	return false


# --- Relax Mode Progress ---

func get_relax_passed(pack_name: String) -> PackedStringArray:
	var v: Variant = _cfg.get_value("passed_relax", pack_name, PackedStringArray())
	if v is PackedStringArray:
		return v
	var out: PackedStringArray = PackedStringArray()
	if v is Array:
		for item in v:
			out.append(str(item))
	return out


func is_relax_passed(pack_name: String, level_id: String) -> bool:
	return level_id in get_relax_passed(pack_name)


func mark_relax_passed(pack_name: String, level_id: String) -> void:
	var arr: PackedStringArray = get_relax_passed(pack_name)
	if not (level_id in arr):
		arr.append(level_id)
		_cfg.set_value("passed_relax", pack_name, arr)


# --- Active Session (Algebraic Replay) ---

func save_level_session(mode: String, level_id: String, moves: String) -> void:
	if level_id.is_empty():
		return
	if moves.is_empty():
		if _cfg.has_section_key("level_sessions", level_id):
			_cfg.erase_section_key("level_sessions", level_id)
		return
	_cfg.set_value("level_sessions", level_id, {"mode": mode, "moves": moves})


func get_level_session(level_id: String, mode: String = "") -> Dictionary:
	if level_id.is_empty():
		return {}
	var v: Variant = _cfg.get_value("level_sessions", level_id, {})
	if v is Dictionary and not (v as Dictionary).is_empty():
		var sess: Dictionary = v
		var sess_mode: String = str(sess.get("mode", MODE_CHALLENGE))
		if mode.is_empty() or sess_mode == mode:
			return {
				"mode": sess_mode,
				"level_id": level_id,
				"moves": str(sess.get("moves", "")),
			}
	if has_active_session():
		var active: Dictionary = get_active_session()
		if str(active.get("level_id", "")) == level_id and not str(active.get("moves", "")).is_empty():
			var active_mode: String = str(active.get("mode", MODE_CHALLENGE))
			if mode.is_empty() or active_mode == mode:
				return active
	return {}


func clear_level_session(level_id: String) -> void:
	if not level_id.is_empty() and _cfg.has_section_key("level_sessions", level_id):
		_cfg.erase_section_key("level_sessions", level_id)


func save_active_session(mode: String, level_id: String, moves: String) -> void:
	_cfg.set_value("active_session", "mode", mode)
	_cfg.set_value("active_session", "level_id", level_id)
	_cfg.set_value("active_session", "moves", moves)
	save_level_session(mode, level_id, moves)


func has_active_session() -> bool:
	return _cfg.has_section_key("active_session", "level_id") and not str(
		_cfg.get_value("active_session", "level_id", "")
	).is_empty()


func get_active_session() -> Dictionary:
	if not has_active_session():
		return {}
	return {
		"mode": str(_cfg.get_value("active_session", "mode", MODE_CHALLENGE)),
		"level_id": str(_cfg.get_value("active_session", "level_id", "")),
		"moves": str(_cfg.get_value("active_session", "moves", "")),
	}


func clear_active_session() -> void:
	if _cfg.has_section("active_session"):
		_cfg.erase_section("active_session")


# --- Saved States (Solved Answers & Drafts, Coexistence Allowed) ---

func get_saved_states(level_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if level_id.is_empty():
		return out
	var raw: Variant = _cfg.get_value("saved_states", level_id, [])
	if not (raw is Array):
		return out
	for item in raw:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var moves: String = str(d.get("moves", "")).strip_edges()
		var steps: int = int(d.get("steps", 0))
		if moves.is_empty() or steps <= 0:
			continue
		out.append({
			"id": int(d.get("id", 0)),
			"moves": moves,
			"steps": steps,
			"solved": bool(d.get("solved", false)),
			"source": str(d.get("source", "draft")),
			"meta": str(d.get("meta", "")),
			"name": str(d.get("name", "")).strip_edges(),
		})
	return out


func has_saved_state(level_id: String, moves: String) -> bool:
	var clean_moves: String = moves.strip_edges()
	if level_id.is_empty() or clean_moves.is_empty():
		return false
	for existing in get_saved_states(level_id):
		if str(existing.get("moves", "")) == clean_moves:
			return true
	return false


func add_saved_state(
	level_id: String,
	moves: String,
	steps: int,
	solved: bool,
	source: String,
	meta: String = ""
) -> Dictionary:
	var clean_moves: String = moves.strip_edges()
	if level_id.is_empty() or clean_moves.is_empty() or steps <= 0:
		return {}
	var items: Array[Dictionary] = get_saved_states(level_id)
	for existing in items:
		if str(existing.get("moves", "")) == clean_moves:
			return existing.duplicate()
	var next_id: int = 1
	for existing in items:
		next_id = maxi(next_id, int(existing.get("id", 0)) + 1)
	var entry: Dictionary = {
		"id": next_id,
		"moves": clean_moves,
		"steps": steps,
		"solved": solved,
		"source": source,
		"meta": meta,
		"name": "",
	}
	items.append(entry)
	var stored: Array = []
	for it in items:
		stored.append(it)
	_cfg.set_value("saved_states", level_id, stored)
	return entry.duplicate()


func rename_saved_state(level_id: String, entry_id: int, new_name: String) -> bool:
	if level_id.is_empty():
		return false
	var clean_name: String = new_name.strip_edges()
	var items: Array[Dictionary] = get_saved_states(level_id)
	var found: bool = false
	var changed: bool = false
	var stored: Array = []
	for it in items:
		if int(it.get("id", -1)) == entry_id:
			found = true
			if str(it.get("name", "")) != clean_name:
				it["name"] = clean_name
				changed = true
		stored.append(it)
	if not found or not changed:
		return false
	_cfg.set_value("saved_states", level_id, stored)
	return true


func remove_saved_state(level_id: String, entry_id: int) -> bool:
	if level_id.is_empty():
		return false
	var items: Array[Dictionary] = get_saved_states(level_id)
	var removed: bool = false
	var kept: Array = []
	for it in items:
		if not removed and int(it.get("id", -1)) == entry_id:
			removed = true
			continue
		kept.append(it)
	if not removed:
		return false
	if kept.is_empty():
		if _cfg.has_section_key("saved_states", level_id):
			_cfg.erase_section_key("saved_states", level_id)
	else:
		_cfg.set_value("saved_states", level_id, kept)
	return true


func clear_saved_states(level_id: String) -> void:
	if not level_id.is_empty() and _cfg.has_section_key("saved_states", level_id):
		_cfg.erase_section_key("saved_states", level_id)
