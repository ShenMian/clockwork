class_name SaveManager
extends RefCounted
## Persistent progress, settings, and algebraic-notation active session storage.
## Backed by Godot's native C++ ConfigFile at `user://progress.cfg`.

const DEFAULT_PATH: String = "user://progress.cfg"
const SAVE_FORMAT: String = "clockwork-save/1"

const MODE_CHALLENGE: String = "challenge"
const MODE_RELAX: String = "relax"

var file_path: String = DEFAULT_PATH
var _cfg: ConfigFile = ConfigFile.new()


func _init(custom_path: String = DEFAULT_PATH) -> void:
	file_path = custom_path
	load_from_disk()


func load_from_disk() -> void:
	_cfg = ConfigFile.new()
	if FileAccess.file_exists(file_path):
		var err: Error = _cfg.load(file_path)
		if err != OK:
			_cfg = ConfigFile.new()
	if not _cfg.has_section_key("meta", "format"):
		_cfg.set_value("meta", "format", SAVE_FORMAT)
	_migrate_legacy_session()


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
	return str(_cfg.get_value("meta", "last_pack", "01_practice"))


func get_last_level_id() -> String:
	return str(_cfg.get_value("meta", "last_level_id", "pm3d-01-001"))


func set_last_played(mode: String, pack_name: String, level_id: String) -> void:
	_cfg.set_value("meta", "last_mode", mode)
	_cfg.set_value("meta", "last_pack", pack_name)
	_cfg.set_value("meta", "last_level_id", level_id)


# --- Settings ---

func get_sound_enabled() -> bool:
	return bool(_cfg.get_value("settings", "sound_enabled", true))


func set_sound_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "sound_enabled", enabled)


func get_animations_enabled() -> bool:
	return bool(_cfg.get_value("settings", "animations_enabled", true))


func set_animations_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "animations_enabled", enabled)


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


func get_ssao_enabled() -> bool:
	return bool(_cfg.get_value("settings", "ssao_enabled", true))


func set_ssao_enabled(enabled: bool) -> void:
	_cfg.set_value("settings", "ssao_enabled", enabled)


func get_quality_tier() -> String:
	return str(_cfg.get_value("settings", "quality_tier", "auto"))


func set_quality_tier(tier: String) -> void:
	if tier in ["auto", "low", "medium", "high"]:
		_cfg.set_value("settings", "quality_tier", tier)


func get_shadows_mode() -> String:
	return str(_cfg.get_value("settings", "shadows_mode", "auto"))


func set_shadows_mode(mode: String) -> void:
	if mode in ["auto", "on", "off"]:
		_cfg.set_value("settings", "shadows_mode", mode)


func get_ambient_mode() -> String:
	return str(_cfg.get_value("settings", "ambient_mode", "auto"))


func set_ambient_mode(mode: String) -> void:
	if mode in ["auto", "sky", "color"]:
		_cfg.set_value("settings", "ambient_mode", mode)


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
