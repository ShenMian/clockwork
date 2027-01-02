extends Node
## Reusable standalone performance benchmark runner for Clockwork.
##
## Usage example (does NOT modify game files or user://progress.cfg):
##   godot --path . --resolution 1280x720 res://tools/perf/bench_standalone.tscn -- --output=user://perf_bench_1280x720.json --trials=3 --warmup=90 --frames=240
##
## Optional flags:
##   --output=<path>          JSON report path (default: user://perf_bench.json)
##   --trials=<int>           Number of measured trials per scenario (default: 3)
##   --warmup=<int>           Warmup frames before each scenario (default: 90)
##   --frames=<int>           Measured frames per trial (default: 240)
##   --default-cap            Keep project default VSync + low_processor_mode instead of uncapping
##   --skip-ab                Skip diagnostic A/B toggle tests
##   --skip-micro             Skip one-shot CPU micro-benchmarks
##   --skip-level-select      Skip level_select cold/warm thumbnail burst test
##   --levels=L1_small,L4_max_par   Comma-separated subset of level keys

const BenchCommon = preload("res://tools/perf/bench_common.gd")

var _output_path: String = "user://perf_bench.json"
var _trials: int = 3
var _warmup_frames: int = 90
var _measure_frames: int = 240
var _default_cap: bool = false
var _skip_ab: bool = false
var _skip_micro: bool = false
var _skip_level_select: bool = false
var _level_filter: PackedStringArray = PackedStringArray()

var _main: Node = null


func _ready() -> void:
	_parse_args()
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	# Let Main._ready() settle and redirect SaveManager immediately
	await get_tree().process_frame
	await get_tree().process_frame
	_main._save.file_path = "user://perf_bench_temp.cfg"
	_main._save_dirty = false
	if _main._save_timer != null:
		_main._save_timer.stop()
	# Disable audio output errors / noise cleanly by muting Master bus in memory
	var master_idx: int = AudioServer.get_bus_index("Master")
	if master_idx >= 0:
		AudioServer.set_bus_mute(master_idx, true)

	if not _default_cap:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		OS.low_processor_usage_mode = false

	# Enable RenderingServer GPU/CPU frame timing measurement (same API as DebugMenu)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)

	# Warm up engine shaders & pipeline
	await _wait_frames(60)

	var report: Dictionary = {
		"meta": {
			"runner": "bench_standalone.gd",
			"timestamp_utc": Time.get_datetime_string_from_system(true),
			"default_cap": _default_cap,
			"trials": _trials,
			"warmup_frames": _warmup_frames,
			"measure_frames": _measure_frames,
			"env": BenchCommon.collect_env_info(_main),
		},
		"screens": {},
		"levels": {},
		"ab_diagnostics": {},
		"microbenchmarks": {},
	}

	# 1. Main Menu screen (live 3D puzzle behind UI)
	print("[BENCH] Screen: main_menu")
	_main._show_screen(_main.Screen.MAIN_MENU)
	report["screens"]["main_menu"] = await _measure_scenario("main_menu", Callable(), _trials)

	# 2. Level Select screen (cold thumbnail burst + warm steady state)
	if not _skip_level_select:
		print("[BENCH] Screen: level_select (cold + warm)")
		if _main._thumb_renderer != null:
			_main._thumb_renderer.clear_cache() if _main._thumb_renderer.has_method("clear_cache") else null
		_main._show_screen(_main.Screen.LEVEL_SELECT)
		var cold_res: Dictionary = await _sample_frames(180, Callable())
		var warm_res: Dictionary = await _measure_scenario("level_select_warm", Callable(), 2)
		report["screens"]["level_select_cold_180f"] = cold_res
		report["screens"]["level_select_warm"] = warm_res

	# 3. Representative Levels x Scenarios
	var target_levels: Array[Dictionary] = []
	for entry in BenchCommon.LEVELS:
		if _level_filter.is_empty() or str(entry["key"]) in _level_filter:
			target_levels.append(entry)

	for entry in target_levels:
		var lkey: String = str(entry["key"])
		print("[BENCH] Level: %s (%s)" % [lkey, entry["label"]])
		var loaded: Dictionary = BenchCommon.load_level_into_main(_main, entry)
		if not bool(loaded.get("ok", false)):
			report["levels"][lkey] = {"error": loaded.get("error", "load_failed")}
			continue

		var level_data: Dictionary = {
			"meta": entry,
			"board": loaded["board"],
			"scenarios": {},
		}

		# 3a. Idle (default ISO camera)
		_main._clear_crate_selection()
		_main._camera_rig.set_view_preset("ISO", false)
		_main._board_view.update_face_culling(_main._camera_rig.get_camera_world_position())
		level_data["scenarios"]["idle"] = await _measure_scenario("%s/idle" % lkey, Callable(), _trials)

		# 3b. Camera Orbit (sweeps all 6 faces, exercises wall_dither + sky_rotation)
		var orbit_t := [0.0]
		var orbit_cb := func(delta: float) -> void:
			orbit_t[0] += delta
			var ang: Vector2 = BenchCommon.compute_orbit_angles(orbit_t[0])
			_main._camera_rig._target_yaw = ang.x
			_main._camera_rig._target_pitch = ang.y
			_main._camera_rig._yaw = ang.x
			_main._camera_rig._pitch = ang.y
			_main._camera_rig._apply_transform()
		level_data["scenarios"]["camera_orbit"] = await _measure_scenario("%s/camera_orbit" % lkey, orbit_cb, _trials)
		_main._camera_rig.set_view_preset("ISO", false)
		_main._board_view.update_face_culling(_main._camera_rig.get_camera_world_position())

		# 3c. Waypoint Display (crate selected + markers + path preview + ScreenSpaceOutline active)
		var wp_info: Dictionary = {}
		if bool(entry.get("synthetic", false)):
			wp_info = BenchCommon.activate_synthetic_waypoints(_main)
		else:
			var t0_wp := Time.get_ticks_usec()
			wp_info = BenchCommon.find_best_waypoint_crate(_main)
			var wp_ms := float(Time.get_ticks_usec() - t0_wp) * 0.001
			if bool(wp_info.get("ok", false)):
				_main._select_crate(wp_info["crate"])
				_main._board_view.set_hovered_waypoint(wp_info["waypoint"])
			wp_info["search_ms"] = snappedf(wp_ms, 0.001)
		level_data["waypoint_info"] = _sanitize_for_json(wp_info)
		if bool(wp_info.get("ok", false)):
			level_data["scenarios"]["waypoint_display"] = await _measure_scenario("%s/waypoint_display" % lkey, Callable(), _trials)
			orbit_t[0] = 0.0
			level_data["scenarios"]["waypoint_orbit"] = await _measure_scenario("%s/waypoint_orbit" % lkey, orbit_cb, _trials)
		_main._clear_crate_selection()
		_main._camera_rig.set_view_preset("ISO", false)
		_main._board_view.update_face_culling(_main._camera_rig.get_camera_world_position())

		# 3d. Mechanical Motion (real piston extend/retract/push loop with animations ON)
		_main._board_view.animations_enabled = true
		_main._board_view.step_duration = 0.09
		var pushers: Array[Vector3i] = BenchCommon.find_movable_pushers(_main._board, 4)
		var move_cursor := [0]
		var motion_cb := func(_delta: float) -> void:
			if pushers.is_empty():
				return
			if _main._board_view.is_animating():
				return
			var p: Vector3i = pushers[move_cursor[0] % pushers.size()]
			move_cursor[0] += 1
			var ev: Dictionary = _main._board.apply_move(p.x, p.y, p.z)
			if bool(ev.get("ok", false)):
				_main._board_view.play_move_event(ev)
			else:
				_main._board.reset()
				_main._board_view.rebuild_dynamic()
		if not pushers.is_empty():
			level_data["scenarios"]["mechanical_motion"] = await _measure_scenario("%s/mechanical_motion" % lkey, motion_cb, _trials)
		_main._board.reset()
		_main._board_view.rebuild_dynamic()

		report["levels"][lkey] = level_data

	# 4. Diagnostic A/B Toggles on L4_max_par (or last available level)
	if not _skip_ab and not target_levels.is_empty():
		var ab_entry: Dictionary = target_levels[0]
		for e in target_levels:
			if str(e["key"]) == "L4_max_par":
				ab_entry = e
				break
		print("[BENCH] A/B diagnostics on %s" % ab_entry["key"])
		BenchCommon.load_level_into_main(_main, ab_entry)
		var vp: Viewport = get_viewport()
		var env: Environment = _main.get_node("World/WorldEnvironment").environment
		var key_light: SpotLight3D = _main.get_node("World/OrbitCameraRig/KeyLight")
		var dust: Node3D = _main.get_node("World/AmbientDust")
		var outline: Node = _main.get_node("ScreenSpaceOutline")
		var ab := {}

		ab["baseline_idle"] = await _measure_scenario("ab/baseline_idle", Callable(), 2)

		env.ssao_enabled = false
		ab["no_ssao_idle"] = await _measure_scenario("ab/no_ssao_idle", Callable(), 2)
		env.ssao_enabled = true

		key_light.shadow_enabled = false
		ab["no_shadows_idle"] = await _measure_scenario("ab/no_shadows_idle", Callable(), 2)
		key_light.shadow_enabled = true

		var prev_aa: int = vp.screen_space_aa
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		ab["no_smaa_idle"] = await _measure_scenario("ab/no_smaa_idle", Callable(), 2)
		vp.screen_space_aa = prev_aa

		dust.visible = false
		ab["no_dust_idle"] = await _measure_scenario("ab/no_dust_idle", Callable(), 2)
		dust.visible = true

		# Outline forced active (with no mesh on layer 20 vs 1 crate on layer 20)
		outline.call("set_active", true)
		ab["outline_active_empty_idle"] = await _measure_scenario("ab/outline_active_empty_idle", Callable(), 2)
		var crate_cell := Vector3i(-1, -1, -1)
		for i in _main._board.cells.size():
			if _main._board.cells[i] == BoardState.CELL_CRATE:
				crate_cell = CubeTopology.index_to_coord(i, _main._board.size)
				break
		if crate_cell.x >= 0:
			_main._board_view.set_selected_crate(crate_cell)
			ab["outline_active_1crate_idle"] = await _measure_scenario("ab/outline_active_1crate_idle", Callable(), 2)
			_main._board_view.set_selected_crate(Vector3i(-1, -1, -1))
		outline.call("set_active", false)

		# Wall fade ON vs OFF during orbit
		var ot := [0.0]
		var orbit_ab := func(delta: float) -> void:
			ot[0] += delta
			var ang: Vector2 = BenchCommon.compute_orbit_angles(ot[0])
			_main._camera_rig._target_yaw = ang.x
			_main._camera_rig._target_pitch = ang.y
			_main._camera_rig._yaw = ang.x
			_main._camera_rig._pitch = ang.y
			_main._camera_rig._apply_transform()
		_main._board_view.wall_fade_enabled = true
		ab["orbit_wall_fade_on"] = await _measure_scenario("ab/orbit_wall_fade_on", orbit_ab, 2)
		_main._board_view.wall_fade_enabled = false
		ot[0] = 0.0
		ab["orbit_wall_fade_off"] = await _measure_scenario("ab/orbit_wall_fade_off", orbit_ab, 2)
		_main._board_view.wall_fade_enabled = true

		# Deadlock border overlay ON vs OFF at fixed ISO angle (shows full-screen shader cost)
		_main._camera_rig.set_view_preset("ISO", false)
		_main._board_view.update_face_culling(_main._camera_rig.get_camera_world_position())
		_main._apply_deadlock_fx_amount(1.0)
		ab["deadlock_border_on_idle"] = await _measure_scenario("ab/deadlock_border_on_idle", Callable(), 2)
		_main._apply_deadlock_fx_amount(0.0)

		report["ab_diagnostics"] = ab

	# 5. One-shot CPU Micro-benchmarks
	if not _skip_micro:
		print("[BENCH] CPU micro-benchmarks")
		report["microbenchmarks"] = _run_microbenchmarks(target_levels)

	_write_report(report)
	print("[BENCH] Done! Saved to %s" % _output_path)
	# Remove temp save file if accidentally created
	if FileAccess.file_exists("user://perf_bench_temp.cfg"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://perf_bench_temp.cfg"))
	get_tree().quit(0)


func _measure_scenario(label: String, step_cb: Callable, trials: int) -> Dictionary:
	await _wait_frames(_warmup_frames)
	var all_wall: Array[float] = []
	var all_cpu: Array[float] = []
	var all_gpu: Array[float] = []
	var trial_summaries: Array[Dictionary] = []
	var last_monitors: Dictionary = {}

	for t in trials:
		var res: Dictionary = await _sample_frames(_measure_frames, step_cb)
		trial_summaries.append({
			"trial": t + 1,
			"frame_wall_ms": res["frame_wall_ms"],
			"render_cpu_ms": res["render_cpu_ms"],
			"render_gpu_ms": res["render_gpu_ms"],
		})
		for v in res["_raw_wall"]:
			all_wall.append(v)
		for v in res["_raw_cpu"]:
			all_cpu.append(v)
		for v in res["_raw_gpu"]:
			all_gpu.append(v)
		last_monitors = res["monitors"]

	var summary := {
		"label": label,
		"trials_count": trials,
		"frames_total": all_wall.size(),
		"frame_wall_ms": BenchCommon.calc_stats(all_wall),
		"render_cpu_ms": BenchCommon.calc_stats(all_cpu),
		"render_gpu_ms": BenchCommon.calc_stats(all_gpu),
		"monitors": last_monitors,
		"trials": trial_summaries,
	}
	print("  [%s] wall avg=%.3fms p50=%.3f p95=%.3f p99=%.3f max=%.3f | rCPU=%.3fms rGPU=%.3fms | dc=%d prims=%d" % [
		label,
		summary["frame_wall_ms"]["avg"],
		summary["frame_wall_ms"]["p50"],
		summary["frame_wall_ms"]["p95"],
		summary["frame_wall_ms"]["p99"],
		summary["frame_wall_ms"]["max"],
		summary["render_cpu_ms"]["avg"],
		summary["render_gpu_ms"]["avg"],
		int(last_monitors.get("draw_calls", 0)),
		int(last_monitors.get("primitives_in_frame", 0)),
	])
	return summary


func _sample_frames(count: int, step_cb: Callable) -> Dictionary:
	var vp_rid: RID = get_viewport().get_viewport_rid()
	var wall_arr: Array[float] = []
	var cpu_arr: Array[float] = []
	var gpu_arr: Array[float] = []
	wall_arr.resize(count)
	cpu_arr.resize(count)
	gpu_arr.resize(count)

	await get_tree().process_frame
	var prev_us: int = Time.get_ticks_usec()
	for i in count:
		if step_cb.is_valid():
			step_cb.call(get_process_delta_time())
		await get_tree().process_frame
		var now_us: int = Time.get_ticks_usec()
		wall_arr[i] = float(now_us - prev_us) * 0.001
		prev_us = now_us
		cpu_arr[i] = RenderingServer.viewport_get_measured_render_time_cpu(vp_rid) + RenderingServer.get_frame_setup_time_cpu()
		gpu_arr[i] = RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)

	return {
		"frame_wall_ms": BenchCommon.calc_stats(wall_arr),
		"render_cpu_ms": BenchCommon.calc_stats(cpu_arr),
		"render_gpu_ms": BenchCommon.calc_stats(gpu_arr),
		"monitors": BenchCommon.collect_perf_monitors(),
		"_raw_wall": wall_arr,
		"_raw_cpu": cpu_arr,
		"_raw_gpu": gpu_arr,
	}


func _run_microbenchmarks(target_levels: Array[Dictionary]) -> Dictionary:
	var out := {}
	# CwlLoader single-level streaming parse cost by pack index
	var cwl_times := {}
	for spec in [
		["01_practice#1", "res://levels/pm3d_packs/01_practice.cwl", 1],
		["04_average#12", "res://levels/pm3d_packs/04_average.cwl", 12],
		["10_ultimate#575", "res://levels/pm3d_packs/10_ultimate.cwl", 575],
		["12_impossible#618", "res://levels/pm3d_packs/12_impossible.cwl", 618],
		["12_impossible#900", "res://levels/pm3d_packs/12_impossible.cwl", 900],
	]:
		var samples: Array[float] = []
		for _i in 5:
			var t0 := Time.get_ticks_usec()
			CwlLoader.load_level_from_pack(str(spec[1]), int(spec[2]))
			samples.append(float(Time.get_ticks_usec() - t0) * 0.001)
		cwl_times[str(spec[0])] = BenchCommon.calc_stats(samples)
	out["cwl_load_level_ms"] = cwl_times

	# Pack preview parse (cold)
	CwlLoader.clear_preview_cache()
	var t0_prev := Time.get_ticks_usec()
	CwlLoader.load_pack_previews("res://levels/pm3d_packs/12_impossible.cwl")
	out["cwl_pack_previews_cold_ms"] = snappedf(float(Time.get_ticks_usec() - t0_prev) * 0.001, 0.001)

	# Per-level view & GDExtension timings
	var per_level := {}
	for entry in target_levels:
		var lkey: String = str(entry["key"])
		var lv: Dictionary = BenchCommon.load_level_dict(entry)
		if not bool(lv.get("ok", false)):
			continue
		var board := BoardState.new()
		board.load_level(lv)

		var bind_samples: Array[float] = []
		for _i in 5:
			var t0 := Time.get_ticks_usec()
			_main._board_view.bind_board(board)
			bind_samples.append(float(Time.get_ticks_usec() - t0) * 0.001)

		var reb_samples: Array[float] = []
		for _i in 10:
			var t0 := Time.get_ticks_usec()
			_main._board_view.rebuild_dynamic()
			reb_samples.append(float(Time.get_ticks_usec() - t0) * 0.001)

		var ap_samples: Array[float] = []
		var dl_samples: Array[float] = []
		if _main._solver.available and not bool(entry.get("synthetic", false)):
			for _i in 20:
				var t0 := Time.get_ticks_usec()
				_main._solver.active_pushers(board.size, board.cells, board.dest)
				ap_samples.append(float(Time.get_ticks_usec() - t0) * 0.001)
			for _i in 20:
				var t0 := Time.get_ticks_usec()
				_main._solver.deadlock_report(board.size, board.cells, board.dest)
				dl_samples.append(float(Time.get_ticks_usec() - t0) * 0.001)

		var wp_samples: Array[float] = []
		if _main._solver.available and not bool(entry.get("synthetic", false)):
			for i in board.cells.size():
				if board.cells[i] == BoardState.CELL_CRATE:
					var cell: Vector3i = CubeTopology.index_to_coord(i, board.size)
					var t0 := Time.get_ticks_usec()
					_main._solver.crate_waypoints(board.size, board.cells, board.dest, cell, {"max_states": 50000})
					wp_samples.append(float(Time.get_ticks_usec() - t0) * 0.001)

		per_level[lkey] = {
			"bind_board_ms": BenchCommon.calc_stats(bind_samples),
			"rebuild_dynamic_ms": BenchCommon.calc_stats(reb_samples),
			"active_pushers_ms": BenchCommon.calc_stats(ap_samples),
			"deadlock_report_ms": BenchCommon.calc_stats(dl_samples),
			"crate_waypoints_ms": BenchCommon.calc_stats(wp_samples),
		}
	out["per_level"] = per_level

	# WaypointPathPreview ImmediateMesh ribbon build cost
	var straight_traj: Array[Vector3i] = [Vector3i(0, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, 2), Vector3i(0, 0, 3)]
	var wrap_traj: Array[Vector3i] = [
		Vector3i(0, 3, 1), Vector3i(0, 3, 2), Vector3i(0, 3, 3),
		Vector3i(2, 0, 3), Vector3i(2, 1, 3), Vector3i(2, 1, 2),
		Vector3i(2, 1, 3), Vector3i(2, 2, 3),
	]
	var rib_straight: Array[float] = []
	var rib_wrap: Array[float] = []
	for _i in 30:
		var t0 := Time.get_ticks_usec()
		WaypointPathPreview.build_ribbon_mesh(straight_traj, 4)
		rib_straight.append(float(Time.get_ticks_usec() - t0) * 0.001)
		var t1 := Time.get_ticks_usec()
		WaypointPathPreview.build_ribbon_mesh(wrap_traj, 4)
		rib_wrap.append(float(Time.get_ticks_usec() - t1) * 0.001)
	out["waypoint_ribbon_build_ms"] = {
		"straight_4cell": BenchCommon.calc_stats(rib_straight),
		"wrap_uturn_8cell": BenchCommon.calc_stats(rib_wrap),
	}
	return out


func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _sanitize_for_json(v: Variant) -> Variant:
	if v is Vector3i:
		return [v.x, v.y, v.z]
	if v is Vector2i:
		return [v.x, v.y]
	if v is Dictionary:
		var d := {}
		for k in v.keys():
			d[str(k)] = _sanitize_for_json(v[k])
		return d
	if v is Array:
		var a := []
		for item in v:
			a.append(_sanitize_for_json(item))
		return a
	return v


func _write_report(report: Dictionary) -> void:
	var abs_path: String = ProjectSettings.globalize_path(_output_path) if _output_path.begins_with("res://") or _output_path.begins_with("user://") else _output_path
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var f: FileAccess = FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		push_error("Failed to write report: %s" % abs_path)
		return
	f.store_string(JSON.stringify(report, "\t"))
	f.close()


func _parse_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--output="):
			_output_path = a.substr(9)
		elif a.begins_with("--trials="):
			_trials = maxi(1, a.substr(9).to_int())
		elif a.begins_with("--warmup="):
			_warmup_frames = maxi(0, a.substr(9).to_int())
		elif a.begins_with("--frames="):
			_measure_frames = maxi(10, a.substr(9).to_int())
		elif a == "--default-cap":
			_default_cap = true
		elif a == "--skip-ab":
			_skip_ab = true
		elif a == "--skip-micro":
			_skip_micro = true
		elif a == "--skip-level-select":
			_skip_level_select = true
		elif a.begins_with("--levels="):
			_level_filter = a.substr(9).split(",", false)
