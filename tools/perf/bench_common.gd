class_name ClockworkBenchCommon
extends RefCounted
## Shared helpers for Clockwork performance benchmarking.
## Keeps game implementation untouched; operates purely at runtime on Main.

const LEVELS: Array[Dictionary] = [
	{
		"key": "L1_small",
		"label": "Small (Practice #1)",
		"pack": "01_practice",
		"pack_path": "res://levels/pm3d_packs/01_practice.cwl",
		"index": 1,
		"expected_id": "pm3d-01-001",
		"synthetic": false,
	},
	{
		"key": "L2_medium",
		"label": "Medium (Average #12)",
		"pack": "04_average",
		"pack_path": "res://levels/pm3d_packs/04_average.cwl",
		"index": 12,
		"expected_id": "pm3d-04-012",
		"synthetic": false,
	},
	{
		"key": "L3_dense_ent",
		"label": "Dense Entities (Ultimate #575)",
		"pack": "10_ultimate",
		"pack_path": "res://levels/pm3d_packs/10_ultimate.cwl",
		"index": 575,
		"expected_id": "pm3d-10-575",
		"synthetic": false,
	},
	{
		"key": "L4_max_par",
		"label": "Max Par & High Walls (Impossible #618)",
		"pack": "12_impossible",
		"pack_path": "res://levels/pm3d_packs/12_impossible.cwl",
		"index": 618,
		"expected_id": "pm3d-12-618",
		"synthetic": false,
	},
	{
		"key": "L5_synth_8x8",
		"label": "Synthetic 8x8 Stress (Editor Scale)",
		"pack": "synthetic",
		"pack_path": "",
		"index": 0,
		"expected_id": "synth-8x8-stress",
		"synthetic": true,
	},
]


static func build_synthetic_8x8_level() -> Dictionary:
	var n: int = 8
	var total: int = CubeTopology.FACE_COUNT * n * n
	var cells := PackedByteArray()
	cells.resize(total)
	cells.fill(BoardState.CELL_EMPTY)
	var dest := PackedByteArray()
	dest.resize(total)
	dest.fill(0)

	# Deterministic sparse wall border & interior pillars (~160 walls)
	var wall_count := 0
	for f in CubeTopology.FACE_COUNT:
		for r in n:
			for c in n:
				var is_corner_pillar: bool = (
					(r == 0 or r == n - 1) and (c == 0 or c == n - 1)
				)
				var is_mid_wall: bool = (
					((r == 2 or r == 5) and (c == 2 or c == 5))
					or ((r + c + f) % 5 == 0 and r > 0 and r < n - 1 and c > 0 and c < n - 1)
				)
				if is_corner_pillar or is_mid_wall:
					var idx: int = CubeTopology.cell_index(f, r, c, n)
					cells[idx] = BoardState.CELL_WALL
					wall_count += 1

	# Place 10 crates + 10 targets
	var crate_coords: Array[Vector3i] = [
		Vector3i(0, 3, 2), Vector3i(0, 4, 5),
		Vector3i(1, 3, 3), Vector3i(1, 4, 4),
		Vector3i(2, 2, 4), Vector3i(2, 5, 3),
		Vector3i(3, 3, 2), Vector3i(3, 4, 5),
		Vector3i(4, 3, 4), Vector3i(5, 3, 3),
	]
	var target_coords: Array[Vector3i] = [
		Vector3i(0, 1, 3), Vector3i(0, 6, 4),
		Vector3i(1, 1, 4), Vector3i(1, 6, 3),
		Vector3i(2, 1, 2), Vector3i(2, 6, 5),
		Vector3i(3, 1, 5), Vector3i(3, 6, 2),
		Vector3i(4, 1, 3), Vector3i(5, 6, 4),
	]
	for cc in crate_coords:
		var idx: int = CubeTopology.cell_index(cc.x, cc.y, cc.z, n)
		cells[idx] = BoardState.CELL_CRATE
	for tc in target_coords:
		var idx: int = CubeTopology.cell_index(tc.x, tc.y, tc.z, n)
		if cells[idx] == BoardState.CELL_WALL:
			cells[idx] = BoardState.CELL_EMPTY
		dest[idx] = 1

	# Place 10 pushers (2 with extended pipes of length 3 for visual richness)
	var pusher_specs: Array[Array] = [
		[0, 3, 1, CubeTopology.DIR_R],
		[0, 4, 6, CubeTopology.DIR_L],
		[1, 3, 1, CubeTopology.DIR_R],
		[1, 4, 6, CubeTopology.DIR_L],
		[2, 2, 1, CubeTopology.DIR_R],
		[2, 5, 6, CubeTopology.DIR_L],
		[3, 3, 1, CubeTopology.DIR_R],
		[3, 4, 6, CubeTopology.DIR_L],
		[4, 3, 1, CubeTopology.DIR_R],
		[5, 3, 1, CubeTopology.DIR_R],
	]
	for ps in pusher_specs:
		var idx: int = CubeTopology.cell_index(int(ps[0]), int(ps[1]), int(ps[2]), n)
		cells[idx] = BoardState.CELL_PUSHER_BASE + int(ps[3])

	# Add 2 deterministic extended pipes along open cells
	var ext_specs: Array[Array] = [
		[4, 3, 1, CubeTopology.DIR_R, 2],
		[5, 3, 1, CubeTopology.DIR_R, 2],
	]
	for es in ext_specs:
		var cf: int = int(es[0])
		var cr: int = int(es[1])
		var cc: int = int(es[2])
		var cd: int = int(es[3])
		for _step in int(es[4]):
			var nxt: Vector4i = CubeTopology.step(cf, cr, cc, cd, n)
			var pidx: int = CubeTopology.cell_index(nxt.x, nxt.y, nxt.z, n)
			if cells[pidx] == BoardState.CELL_EMPTY:
				cells[pidx] = BoardState.CELL_PIPE_BASE + nxt.w
				cf = nxt.x
				cr = nxt.y
				cc = nxt.z
				cd = nxt.w
			else:
				break

	return {
		"ok": true,
		"error": "",
		"format": "cwl/1",
		"id": "synth-8x8-stress",
		"title": "Synthetic 8x8 Stress",
		"pack": "synthetic",
		"difficulty": "Stress",
		"size": n,
		"par": 0,
		"default_face": "empty",
		"extended": [],
		"solution": "",
		"cells": cells,
		"dest": dest,
	}


static func load_level_dict(entry: Dictionary) -> Dictionary:
	if bool(entry.get("synthetic", false)):
		return build_synthetic_8x8_level()
	return CwlLoader.load_level_from_pack(str(entry["pack_path"]), int(entry["index"]))


static func describe_board(board: BoardState) -> Dictionary:
	var crates := 0
	var pushers := 0
	var walls := 0
	var pipes := 0
	var empty := 0
	var targets := 0
	for i in board.cells.size():
		var v: int = board.cells[i]
		if v == BoardState.CELL_CRATE:
			crates += 1
		elif BoardState.is_pusher_value(v):
			pushers += 1
		elif v == BoardState.CELL_WALL:
			walls += 1
		elif BoardState.is_pipe_value(v):
			pipes += 1
		else:
			empty += 1
		if board.dest[i] == 1:
			targets += 1
	return {
		"id": board.level_id,
		"size": board.size,
		"total_cells": board.cells.size(),
		"crates": crates,
		"pushers": pushers,
		"walls": walls,
		"pipes": pipes,
		"empty": empty,
		"targets": targets,
		"par": board.par,
	}


static func load_level_into_main(main: Node, entry: Dictionary) -> Dictionary:
	main._stop_victory_chime_tween()
	main._clear_crate_selection()
	main._stop_solver()
	if main._solver_panel != null:
		main._solver_panel.close()
	# Redirect save file to avoid ever touching the user's real progress.cfg
	main._save.file_path = "user://perf_bench_temp.cfg"
	main._save_dirty = false
	if main._save_timer != null:
		main._save_timer.stop()

	var lv: Dictionary = load_level_dict(entry)
	if not bool(lv.get("ok", false)):
		return {"ok": false, "error": str(lv.get("error", "load failed"))}

	main._playing_custom = bool(entry.get("synthetic", false))
	main._custom_current_entry = entry.duplicate() if main._playing_custom else {}
	if not bool(entry.get("synthetic", false)):
		var diff: Dictionary = GameCatalog.get_difficulty_by_pack(str(entry["pack"]))
		if not diff.is_empty():
			main._selected_diff = diff
			main._loaded_diff_num = int(diff.get("num", 0))
			main._current_level_index = int(entry["index"])
	main._victory_shown = false
	main._board.load_level(lv)
	main._camera_rig.set_board_size(main._board.size)
	main._board_view.bind_board(main._board)
	main._prev_satisfied_count = main._count_satisfied_targets()
	main._show_screen(main.Screen.GAMEPLAY)
	main._camera_rig.set_view_preset("ISO", false)
	main._board_view.update_face_culling(main._camera_rig.get_camera_world_position())
	return {"ok": true, "board": describe_board(main._board)}


static func find_best_waypoint_crate(main: Node) -> Dictionary:
	if main._solver == null or not main._solver.available:
		return {"ok": false, "error": "extension_unavailable"}
	var board: BoardState = main._board
	var best_crate := Vector3i(-1, -1, -1)
	var best_wp := Vector3i(-1, -1, -1)
	var best_traj_len := -1
	var best_wp_count := 0
	var n: int = board.size
	for i in board.cells.size():
		if board.cells[i] != BoardState.CELL_CRATE:
			continue
		var cell: Vector3i = CubeTopology.index_to_coord(i, n)
		var res: Dictionary = main._solver.crate_waypoints(
			n, board.cells, board.dest, cell, {"max_states": 50000}
		)
		if not bool(res.get("ok", false)):
			continue
		var parsed: Dictionary = WaypointParser.parse(
			res.get("restorable", []), res.get("mutating", []), cell
		)
		var wps: Array[Vector3i] = []
		wps.append_array(parsed["restorable"])
		wps.append_array(parsed["mutating"])
		if wps.is_empty():
			continue
		var trajs: Dictionary = parsed["trajectories"]
		var local_best_wp: Vector3i = wps[0]
		var local_best_len := 0
		for w in wps:
			var t_arr: Array = trajs.get(w, [])
			if t_arr.size() > local_best_len:
				local_best_len = t_arr.size()
				local_best_wp = w
		if wps.size() > best_wp_count or (wps.size() == best_wp_count and local_best_len > best_traj_len):
			best_wp_count = wps.size()
			best_traj_len = local_best_len
			best_crate = cell
			best_wp = local_best_wp
	if best_crate.x < 0:
		return {"ok": false, "error": "no_waypoints"}
	return {
		"ok": true,
		"crate": best_crate,
		"waypoint": best_wp,
		"wp_count": best_wp_count,
		"traj_len": best_traj_len,
	}


static func activate_synthetic_waypoints(main: Node) -> Dictionary:
	# Fallback for synthetic 8x8 where solver might be slow or disabled
	var board: BoardState = main._board
	var n: int = board.size
	var crate := Vector3i(-1, -1, -1)
	for i in board.cells.size():
		if board.cells[i] == BoardState.CELL_CRATE:
			crate = CubeTopology.index_to_coord(i, n)
			break
	if crate.x < 0:
		return {"ok": false}
	var restorable: Array[Vector3i] = []
	var mutating: Array[Vector3i] = []
	var trajectories: Dictionary = {}
	var f: int = crate.x
	for dr in range(-2, 3):
		for dc in range(-2, 3):
			if dr == 0 and dc == 0:
				continue
			var r: int = clampi(crate.y + dr, 0, n - 1)
			var c: int = clampi(crate.z + dc, 0, n - 1)
			if Vector3i(f, r, c) == crate:
				continue
			if board.get_cell(f, r, c) != BoardState.CELL_EMPTY:
				continue
			var wp := Vector3i(f, r, c)
			var traj: Array[Vector3i] = [crate]
			var cr := crate.y
			var cc := crate.z
			while cr != r:
				cr += 1 if r > cr else -1
				traj.append(Vector3i(f, cr, cc))
			while cc != c:
				cc += 1 if c > cc else -1
				traj.append(Vector3i(f, cr, cc))
			trajectories[wp] = traj
			if (abs(dr) + abs(dc)) % 2 == 0:
				restorable.append(wp)
			else:
				mutating.append(wp)
			if restorable.size() + mutating.size() >= 8:
				break
		if restorable.size() + mutating.size() >= 8:
			break
	if restorable.is_empty() and mutating.is_empty():
		return {"ok": false}
	var first_wp: Vector3i = restorable[0] if not restorable.is_empty() else mutating[0]
	main._board_view.set_selected_crate(crate)
	main._board_view.set_waypoints(restorable, mutating, trajectories)
	main._board_view.set_hovered_waypoint(first_wp)
	return {"ok": true, "crate": crate, "waypoint": first_wp, "wp_count": restorable.size() + mutating.size(), "synthetic": true}


static func compute_orbit_angles(t_sec: float) -> Vector2:
	# Deterministic continuous sweep exercising all 6 faces & wall fade transitions
	var yaw: float = deg_to_rad(45.0) + t_sec * 1.4
	var pitch: float = deg_to_rad(-25.0) + sin(t_sec * 1.1) * deg_to_rad(45.0)
	return Vector2(yaw, clampf(pitch, deg_to_rad(-78.0), deg_to_rad(78.0)))


static func find_movable_pushers(board: BoardState, max_count: int = 4) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var n: int = board.size
	for i in board.cells.size():
		if not BoardState.is_pusher_value(board.cells[i]):
			continue
		var c: Vector3i = CubeTopology.index_to_coord(i, n)
		# Check if at least one step ahead is empty or crate
		var d: int = board.cells[i] - BoardState.CELL_PUSHER_BASE
		var nxt: Vector4i = CubeTopology.step(c.x, c.y, c.z, d, n)
		var v: int = board.get_cell(nxt.x, nxt.y, nxt.z)
		if v == BoardState.CELL_EMPTY or v == BoardState.CELL_CRATE:
			out.append(c)
			if out.size() >= max_count:
				break
	return out


static func calc_stats(values: Array) -> Dictionary:
	if values.is_empty():
		return {"count": 0, "avg": 0.0, "std": 0.0, "min": 0.0, "p50": 0.0, "p90": 0.0, "p95": 0.0, "p99": 0.0, "max": 0.0}
	var sorted_v: Array[float] = []
	sorted_v.resize(values.size())
	var s: float = 0.0
	for i in values.size():
		var fv: float = float(values[i])
		sorted_v[i] = fv
		s += fv
	sorted_v.sort()
	var cnt: int = sorted_v.size()
	var mean: float = s / float(cnt)
	var var_sum: float = 0.0
	for v in sorted_v:
		var d: float = v - mean
		var_sum += d * d
	var std_v: float = sqrt(var_sum / float(cnt))
	return {
		"count": cnt,
		"avg": snappedf(mean, 0.0001),
		"std": snappedf(std_v, 0.0001),
		"min": snappedf(sorted_v[0], 0.0001),
		"p50": snappedf(percentile(sorted_v, 0.50), 0.0001),
		"p90": snappedf(percentile(sorted_v, 0.90), 0.0001),
		"p95": snappedf(percentile(sorted_v, 0.95), 0.0001),
		"p99": snappedf(percentile(sorted_v, 0.99), 0.0001),
		"max": snappedf(sorted_v[cnt - 1], 0.0001),
	}


static func percentile(sorted_vals: Array[float], q: float) -> float:
	if sorted_vals.is_empty():
		return 0.0
	var idx: float = clampf(q, 0.0, 1.0) * float(sorted_vals.size() - 1)
	var lo: int = int(floor(idx))
	var hi: int = int(ceil(idx))
	if lo == hi:
		return sorted_vals[lo]
	return lerpf(sorted_vals[lo], sorted_vals[hi], idx - float(lo))


static func collect_env_info(main: Node) -> Dictionary:
	var vp: Viewport = main.get_viewport()
	var win: Window = main.get_window()
	var env_node: WorldEnvironment = main.get_node_or_null("World/WorldEnvironment") as WorldEnvironment
	var env: Environment = env_node.environment if env_node != null else null
	var key_light: SpotLight3D = main.get_node_or_null("World/OrbitCameraRig/KeyLight") as SpotLight3D
	return {
		"godot_version": Engine.get_version_info()["string"],
		"os_name": OS.get_name(),
		"cpu": OS.get_processor_name(),
		"cpu_threads": OS.get_processor_count(),
		"adapter_name": RenderingServer.get_video_adapter_name(),
		"adapter_vendor": RenderingServer.get_video_adapter_vendor(),
		"adapter_api": RenderingServer.get_video_adapter_api_version(),
		"driver_info": OS.get_video_adapter_driver_info(),
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"display_server": DisplayServer.get_name(),
		"window_size": [win.size.x, win.size.y],
		"viewport_size": [vp.size.x, vp.size.y],
		"visible_rect": [vp.get_visible_rect().size.x, vp.get_visible_rect().size.y],
		"window_mode": DisplayServer.window_get_mode(),
		"vsync_mode": DisplayServer.window_get_vsync_mode(),
		"max_fps": Engine.max_fps,
		"low_processor_mode": OS.low_processor_usage_mode,
		"low_processor_sleep_usec": OS.low_processor_usage_mode_sleep_usec,
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"screen_refresh_rate": DisplayServer.screen_get_refresh_rate(),
		"scaling_3d_mode": vp.scaling_3d_mode,
		"scaling_3d_scale": vp.scaling_3d_scale,
		"msaa_3d": vp.msaa_3d,
		"screen_space_aa": vp.screen_space_aa,
		"use_taa": vp.use_taa,
		"mesh_lod_threshold": vp.mesh_lod_threshold,
		"shadow_atlas_size": vp.positional_shadow_atlas_size,
		"shadow_atlas_16bit": vp.positional_shadow_atlas_16_bits,
		"ssao_enabled": env.ssao_enabled if env != null else null,
		"ambient_source": env.ambient_light_source if env != null else null,
		"reflected_source": env.reflected_light_source if env != null else null,
		"sky_radiance_size": env.sky.radiance_size if (env != null and env.sky != null) else null,
		"sky_process_mode": env.sky.process_mode if (env != null and env.sky != null) else null,
		"key_shadow_enabled": key_light.shadow_enabled if key_light != null else null,
		"os_debug_build": OS.is_debug_build(),
		"debugger_active": EngineDebugger.is_active(),
		"gdextension_available": main._solver.available if main != null else false,
	}


static func collect_perf_monitors() -> Dictionary:
	return {
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"physics_ms": Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"objects_in_frame": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"primitives_in_frame": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"video_mem_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / (1024.0 * 1024.0),
		"texture_mem_mb": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / (1024.0 * 1024.0),
		"buffer_mem_mb": Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / (1024.0 * 1024.0),
		"static_mem_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / (1024.0 * 1024.0),
		"static_mem_max_mb": Performance.get_monitor(Performance.MEMORY_STATIC_MAX) / (1024.0 * 1024.0),
		"object_count": Performance.get_monitor(Performance.OBJECT_COUNT),
		"node_count": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"orphan_node_count": Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
		"resource_count": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
	}
