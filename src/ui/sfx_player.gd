class_name SfxPlayer
extends Node
## Lightweight SFX player pool using QOA/PCM WAV for short low-latency SFX
## and OGG Vorbis for long stereo chimes.

const SFX_UI_CLICK: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_ui_click.wav")
const SFX_UI_BACK: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_ui_back.wav")
const SFX_UI_HOVER: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_ui_hover.wav")
const SFX_PISTON_EXTEND: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_piston_extend.wav")
const SFX_PISTON_RETRACT: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_piston_retract.wav")
const SFX_PISTON_BLOCKED: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_piston_blocked.wav")
const SFX_CRATE_SLIDE: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_crate_slide.wav")
const SFX_PUSHER_SLIDE: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_pusher_slide.wav")
const SFX_EDGE_FLIP: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_edge_flip.wav")
const SFX_IMPACT_STOP: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_impact_stop.wav")
const SFX_PUSHER_STOP: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_pusher_stop.wav")
const SFX_PISTON_EXHAUST: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_piston_exhaust.wav")
const SFX_TARGET_LOCK: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_target_lock.wav")
const SFX_TARGET_LEAVE: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_target_leave.wav")
const SFX_UNDO: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_undo.wav")
const SFX_REDO: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_redo.wav")
const SFX_RESET: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_reset.wav")
const SFX_LEVEL_LOAD: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_level_load.wav")
const SFX_LEVEL_COMPLETE: AudioStream = preload("res://assets/audio/sfx/sfx_level_complete.ogg")
const SFX_PAR_BONUS: AudioStream = preload("res://assets/audio/sfx/sfx_par_bonus.ogg")
const SFX_NEW_RECORD: AudioStream = preload("res://assets/audio/sfx/sfx_new_record.ogg")
const SFX_SOLVER_START: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_solver_start.wav")
const SFX_SOLVER_SOLVED: AudioStream = preload("res://assets/audio/sfx/sfx_solver_solved.ogg")
const SFX_SOLVER_FAIL: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_solver_fail.wav")
const SFX_UI_TOGGLE: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_ui_toggle.wav")
const SFX_UI_ERROR: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_ui_error.wav")
const SFX_DEADLOCK_WARN: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_deadlock_warn.wav")
const SFX_WAYPOINT_SELECT: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_waypoint_select.wav")
const SFX_EDITOR_PLACE: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_editor_place.wav")
const SFX_EDITOR_ERASE: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_editor_erase.wav")
const SFX_EDITOR_RESIZE_EXPAND: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_editor_resize_expand.wav")
const SFX_EDITOR_RESIZE_SHRINK: AudioStream = preload("res://assets/audio/sfx_pcm/sfx_editor_resize_shrink.wav")
const ALL_SFX: Array[AudioStream] = [
	SFX_UI_CLICK, SFX_UI_BACK, SFX_UI_HOVER, SFX_UI_TOGGLE, SFX_UI_ERROR,
	SFX_PISTON_EXTEND, SFX_PISTON_RETRACT, SFX_PISTON_BLOCKED, SFX_PISTON_EXHAUST,
	SFX_CRATE_SLIDE, SFX_PUSHER_SLIDE, SFX_EDGE_FLIP, SFX_IMPACT_STOP, SFX_PUSHER_STOP,
	SFX_TARGET_LOCK, SFX_TARGET_LEAVE, SFX_UNDO, SFX_REDO, SFX_RESET,
	SFX_LEVEL_LOAD, SFX_LEVEL_COMPLETE, SFX_PAR_BONUS, SFX_NEW_RECORD,
	SFX_SOLVER_START, SFX_SOLVER_SOLVED, SFX_SOLVER_FAIL,
	SFX_DEADLOCK_WARN, SFX_WAYPOINT_SELECT,
	SFX_EDITOR_PLACE, SFX_EDITOR_ERASE, SFX_EDITOR_RESIZE_EXPAND, SFX_EDITOR_RESIZE_SHRINK,
]

var animations_enabled: bool = true

var _pool: Array[AudioStreamPlayer] = []
var _next_idx: int = 0
var _master_bus: int = 0
var _sfx_bus: int = 1


func _ready() -> void:
	if OS.has_feature("web") and AudioServer.has_method("register_stream_as_sample"):
		for s in ALL_SFX:
			if s != null:
				AudioServer.call("register_stream_as_sample", s)
	_master_bus = AudioServer.get_bus_index("Master")
	_sfx_bus = AudioServer.get_bus_index("SFX")
	_pool.clear()
	for child in get_children():
		if child is AudioStreamPlayer:
			_pool.append(child as AudioStreamPlayer)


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
	if stream == null or _pool.is_empty():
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
	_play(SFX_UI_BACK, 1.0, -1.0)


func play_ui_hover() -> void:
	_play(SFX_UI_HOVER, 1.0, -7.0)


func play_ui_toggle() -> void:
	_play(SFX_UI_TOGGLE, 1.0, -5.0)


func play_ui_error() -> void:
	_play(SFX_UI_ERROR, 1.0, -5.0)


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


func play_pusher_slide() -> void:
	if not animations_enabled:
		return
	_play(SFX_PUSHER_SLIDE, randf_range(0.96, 1.04), -6.0)


func play_edge_flip() -> void:
	if not animations_enabled:
		return
	_play(SFX_EDGE_FLIP, randf_range(0.96, 1.04), -5.0)


func play_impact_stop() -> void:
	if not animations_enabled:
		return
	_play(SFX_IMPACT_STOP, randf_range(0.95, 1.05), -4.0)


func play_pusher_stop() -> void:
	if not animations_enabled:
		return
	_play(SFX_PUSHER_STOP, randf_range(0.95, 1.05), -7.0)


func play_piston_exhaust() -> void:
	if not animations_enabled:
		return
	_play(SFX_PISTON_EXHAUST, randf_range(0.94, 1.06), -4.0)


func play_target_lock() -> void:
	_play(SFX_TARGET_LOCK, 1.0, -2.0)


func play_target_leave() -> void:
	_play(SFX_TARGET_LEAVE, 1.0, 0.0)


func play_par_bonus() -> void:
	_play(SFX_PAR_BONUS, 1.0, -3.0)


func play_undo() -> void:
	_play(SFX_UNDO, 1.0, -4.0)


func play_redo() -> void:
	_play(SFX_REDO, 1.0, -4.0)


func play_reset() -> void:
	_play(SFX_RESET, 1.0, -3.0)


func play_level_load() -> void:
	_play(SFX_LEVEL_LOAD, 1.0, -4.0)


func play_level_complete() -> void:
	_play(SFX_LEVEL_COMPLETE, 1.0, -1.0)


func play_new_record() -> void:
	_play(SFX_NEW_RECORD, 1.0, -6.0)


func play_solver_start() -> void:
	_play(SFX_SOLVER_START, 1.0, -4.0)


func play_solver_solved() -> void:
	_play(SFX_SOLVER_SOLVED, 1.0, -7.0)


func play_solver_fail() -> void:
	_play(SFX_SOLVER_FAIL, 1.0, -2.0)


func play_deadlock_warn() -> void:
	_play(SFX_DEADLOCK_WARN, 1.0, -3.0)


func play_waypoint_select() -> void:
	_play(SFX_WAYPOINT_SELECT, randf_range(0.98, 1.02), -4.0)


func play_editor_place() -> void:
	_play(SFX_EDITOR_PLACE, randf_range(0.96, 1.04), -5.0)


func play_editor_erase() -> void:
	_play(SFX_EDITOR_ERASE, randf_range(0.96, 1.04), -5.0)


func play_editor_resize_expand() -> void:
	_play(SFX_EDITOR_RESIZE_EXPAND, 1.0, -4.0)


func play_editor_resize_shrink() -> void:
	_play(SFX_EDITOR_RESIZE_SHRINK, 1.0, -4.0)
