class_name SfxPlayer
extends Node
## Lightweight SFX player pool reusing assets/audio/sfx/*.ogg.

const SFX_UI_CLICK: AudioStream = preload("res://assets/audio/sfx/sfx_ui_click.ogg")
const SFX_UI_BACK: AudioStream = preload("res://assets/audio/sfx/sfx_ui_back.ogg")
const SFX_UI_HOVER: AudioStream = preload("res://assets/audio/sfx/sfx_ui_hover.ogg")
const SFX_PISTON_EXTEND: AudioStream = preload("res://assets/audio/sfx/sfx_piston_extend.ogg")
const SFX_PISTON_RETRACT: AudioStream = preload("res://assets/audio/sfx/sfx_piston_retract.ogg")
const SFX_PISTON_BLOCKED: AudioStream = preload("res://assets/audio/sfx/sfx_piston_blocked.ogg")
const SFX_CRATE_SLIDE: AudioStream = preload("res://assets/audio/sfx/sfx_crate_slide.ogg")
const SFX_EDGE_FLIP: AudioStream = preload("res://assets/audio/sfx/sfx_edge_flip.ogg")
const SFX_IMPACT_STOP: AudioStream = preload("res://assets/audio/sfx/sfx_impact_stop.ogg")
const SFX_TARGET_LOCK: AudioStream = preload("res://assets/audio/sfx/sfx_target_lock.ogg")
const SFX_TARGET_LEAVE: AudioStream = preload("res://assets/audio/sfx/sfx_target_leave.ogg")
const SFX_UNDO: AudioStream = preload("res://assets/audio/sfx/sfx_undo.ogg")
const SFX_REDO: AudioStream = preload("res://assets/audio/sfx/sfx_redo.ogg")
const SFX_RESET: AudioStream = preload("res://assets/audio/sfx/sfx_reset.ogg")
const SFX_LEVEL_COMPLETE: AudioStream = preload("res://assets/audio/sfx/sfx_level_complete.ogg")
const SFX_PAR_BONUS: AudioStream = preload("res://assets/audio/sfx/sfx_par_bonus.ogg")

var sound_enabled: bool = true
var animations_enabled: bool = true

var _pool: Array[AudioStreamPlayer] = []
var _next_idx: int = 0
var _master_bus: int = 0
var _sfx_bus: int = 1


func _ready() -> void:
	if OS.has_feature("web") and AudioServer.has_method("register_stream_as_sample"):
		for s in [
			SFX_UI_CLICK, SFX_UI_BACK, SFX_UI_HOVER, SFX_PISTON_EXTEND, SFX_PISTON_RETRACT,
			SFX_PISTON_BLOCKED, SFX_CRATE_SLIDE, SFX_EDGE_FLIP, SFX_IMPACT_STOP,
			SFX_TARGET_LOCK, SFX_TARGET_LEAVE, SFX_UNDO, SFX_REDO,
			SFX_RESET, SFX_LEVEL_COMPLETE, SFX_PAR_BONUS,
		]:
			if s != null:
				AudioServer.call("register_stream_as_sample", s)
	_master_bus = AudioServer.get_bus_index("Master")
	_sfx_bus = AudioServer.get_bus_index("SFX")
	if _sfx_bus < 0:
		_sfx_bus = AudioServer.bus_count
		AudioServer.add_bus(_sfx_bus)
		AudioServer.set_bus_name(_sfx_bus, "SFX")
		AudioServer.set_bus_send(_sfx_bus, "Master")
	for i in 10:
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_pool.append(p)


func apply_audio_settings(master_volume: float, sfx_volume: float) -> void:
	if _master_bus >= 0:
		AudioServer.set_bus_volume_db(_master_bus, _volume_to_db(master_volume))
	if _sfx_bus >= 0 and _sfx_bus < AudioServer.bus_count:
		AudioServer.set_bus_volume_db(_sfx_bus, _volume_to_db(sfx_volume))


func _volume_to_db(volume: float) -> float:
	if volume <= 0.001:
		return -80.0
	return linear_to_db(volume)


func _play(stream: AudioStream, pitch: float = 1.0, volume_db: float = 0.0) -> void:
	if not sound_enabled or stream == null or _pool.is_empty():
		return
	var p: AudioStreamPlayer = _pool[_next_idx]
	_next_idx = (_next_idx + 1) % _pool.size()
	p.stream = stream
	p.pitch_scale = pitch
	p.volume_db = volume_db
	p.play()


func play_ui_click() -> void:
	_play(SFX_UI_CLICK, 1.0, -4.0)


func play_ui_back() -> void:
	_play(SFX_UI_BACK, 1.0, -4.0)


func play_ui_hover() -> void:
	_play(SFX_UI_HOVER, 1.0, -14.0)


## Original PM3D pitch formula: ((L - 4.0) / 12.0 + 1.0) * 1.1
## Muted when animations are disabled.
func play_extend(length: int) -> void:
	if not animations_enabled:
		return
	var pitch: float = ((float(length) - 4.0) / 12.0 + 1.0) * 1.1
	_play(SFX_PISTON_EXTEND, clampf(pitch, 0.7, 1.6), -3.0)


func play_retract(length: int) -> void:
	if not animations_enabled:
		return
	var pitch: float = ((float(length) - 4.0) / 12.0 + 1.0) * 1.05
	_play(SFX_PISTON_RETRACT, clampf(pitch, 0.7, 1.5), -3.0)


func play_blocked() -> void:
	_play(SFX_PISTON_BLOCKED, randf_range(0.95, 1.05), -5.0)


func play_crate_slide() -> void:
	if not animations_enabled:
		return
	_play(SFX_CRATE_SLIDE, randf_range(0.96, 1.04), -5.0)


func play_edge_flip() -> void:
	if not animations_enabled:
		return
	_play(SFX_EDGE_FLIP, randf_range(0.96, 1.04), -5.0)


func play_impact_stop() -> void:
	if not animations_enabled:
		return
	_play(SFX_IMPACT_STOP, randf_range(0.95, 1.05), -4.0)


func play_target_lock() -> void:
	_play(SFX_TARGET_LOCK, 1.0, -2.0)


func play_target_leave() -> void:
	_play(SFX_TARGET_LEAVE, 1.0, -6.0)


func play_par_bonus() -> void:
	_play(SFX_PAR_BONUS, 1.0, -3.0)


func play_undo() -> void:
	_play(SFX_UNDO, 1.0, -4.0)


func play_redo() -> void:
	_play(SFX_REDO, 1.0, -4.0)


func play_reset() -> void:
	_play(SFX_RESET, 1.0, -3.0)


func play_level_complete() -> void:
	_play(SFX_LEVEL_COMPLETE, 1.0, -1.0)
