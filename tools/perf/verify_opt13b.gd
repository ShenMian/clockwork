extends SceneTree
## Verifies OPT-13b incremental _commit_animated_move() matches full rebuild_dynamic()
## across expand, contract, cross-edge pushes, pusher-pushing, and deadlock states.

const CwlLoader = preload("res://src/core/cwl_loader.gd")
const BoardState = preload("res://src/core/board_state.gd")
const CubeTopology = preload("res://src/core/cube_topology.gd")
const AlgorithmBridge = preload("res://src/core/algorithm_bridge.gd")

var _pass: int = 0
var _fail: int = 0

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		printerr("FAIL: " + msg)

func _snapshot_view(view: Node) -> Dictionary:
	var ents := {}
	for idx in view._entity_nodes.keys():
		var n: Node3D = view._entity_nodes[idx] as Node3D
		var area: Area3D = n.get_node_or_null("ClickArea") as Area3D
		var hp: Node3D = n.get_node_or_null("HeadPivot") as Node3D
		ents[idx] = {
			"xf": n.transform,
			"vis": n.visible,
			"meta": area.get_meta("cell") if (area != null and area.has_meta("cell")) else null,
			"layer": area.collision_layer if area != null else -1,
			"hp_xf": hp.global_transform if hp != null else Transform3D.IDENTITY,
			"has_hp": hp != null,
			"overlay": view._get_cached_node_info(n)["overlay"],
			"outlined": bool(view._get_cached_node_info(n)["outlined"]),
		}
	var pipes := {}
	for hidx in view._pusher_pipes.keys():
		var list: Array = []
		for seg in view._pusher_pipes[hidx]:
			var s: Node3D = seg as Node3D
			var area: Area3D = s.get_node_or_null("ClickArea") as Area3D
			list.append({
				"name": s.scene_file_path.get_file(),
				"xf": s.transform,
				"vis": s.visible,
				"meta": area.get_meta("cell") if (area != null and area.has_meta("cell")) else null,
				"layer": area.collision_layer if area != null else -1,
				"scale": s.scale,
			})
		pipes[hidx] = list
	return {
		"entities": ents,
		"pipes": pipes,
		"pipe_nodes_count": view._pipe_nodes.size(),
		"active_crates": view._active_crates.size(),
		"active_pistons": view._active_pistons.size(),
		"active_straight": view._active_straight_pipes.size(),
		"active_elbow": view._active_elbow_pipes.size(),
	}

func _xf_close(a: Transform3D, b: Transform3D, eps: float = 1e-3) -> bool:
	return (
		a.origin.distance_to(b.origin) < eps
		and a.basis.x.distance_to(b.basis.x) < eps
		and a.basis.y.distance_to(b.basis.y) < eps
		and a.basis.z.distance_to(b.basis.z) < eps
	)

func _compare_snapshots(label: String, inc: Dictionary, full: Dictionary) -> void:
	_check(inc["active_crates"] == full["active_crates"], "%s active_crates %d != %d" % [label, inc["active_crates"], full["active_crates"]])
	_check(inc["active_pistons"] == full["active_pistons"], "%s active_pistons %d != %d" % [label, inc["active_pistons"], full["active_pistons"]])
	_check(inc["active_straight"] == full["active_straight"], "%s active_straight %d != %d" % [label, inc["active_straight"], full["active_straight"]])
	_check(inc["active_elbow"] == full["active_elbow"], "%s active_elbow %d != %d" % [label, inc["active_elbow"], full["active_elbow"]])
	_check(inc["pipe_nodes_count"] == full["pipe_nodes_count"], "%s pipe_nodes %d != %d" % [label, inc["pipe_nodes_count"], full["pipe_nodes_count"]])

	var ie: Dictionary = inc["entities"]
	var fe: Dictionary = full["entities"]
	_check(ie.size() == fe.size(), "%s entity count %d != %d" % [label, ie.size(), fe.size()])
	for idx in fe.keys():
		if not ie.has(idx):
			_check(false, "%s missing entity idx=%d" % [label, idx])
			continue
		var a: Dictionary = ie[idx]
		var b: Dictionary = fe[idx]
		_check(_xf_close(a["xf"], b["xf"]), "%s entity %d xf mismatch: %s vs %s" % [label, idx, str(a["xf"]), str(b["xf"])])
		_check(a["vis"] == b["vis"], "%s entity %d vis mismatch" % [label, idx])
		_check(a["meta"] == b["meta"], "%s entity %d meta mismatch: %s vs %s" % [label, idx, str(a["meta"]), str(b["meta"])])
		_check(a["layer"] == b["layer"], "%s entity %d layer mismatch" % [label, idx])
		_check(a["overlay"] == b["overlay"], "%s entity %d overlay mismatch" % [label, idx])
		_check(a["outlined"] == b["outlined"], "%s entity %d outlined mismatch" % [label, idx])
		if b["has_hp"]:
			_check(_xf_close(a["hp_xf"], b["hp_xf"]), "%s entity %d head_pivot xf mismatch: %s vs %s" % [label, idx, str(a["hp_xf"].origin), str(b["hp_xf"].origin)])

	var ip: Dictionary = inc["pipes"]
	var fp: Dictionary = full["pipes"]
	_check(ip.size() == fp.size(), "%s pusher_pipes keys %d != %d" % [label, ip.size(), fp.size()])
	for hidx in fp.keys():
		if not ip.has(hidx):
			_check(false, "%s missing pusher_pipes %d" % [label, hidx])
			continue
		var ia: Array = ip[hidx]
		var fa: Array = fp[hidx]
		_check(ia.size() == fa.size(), "%s pusher_pipes[%d] size %d != %d" % [label, hidx, ia.size(), fa.size()])
		if ia.size() != fa.size():
			continue
		for i in fa.size():
			var sa: Dictionary = ia[i]
			var sb: Dictionary = fa[i]
			_check(sa["name"] == sb["name"], "%s pipe[%d][%d] scene mismatch %s vs %s" % [label, hidx, i, sa["name"], sb["name"]])
			_check(_xf_close(sa["xf"], sb["xf"]), "%s pipe[%d][%d] xf mismatch" % [label, hidx, i])
			_check(sa["vis"] == sb["vis"], "%s pipe[%d][%d] vis mismatch" % [label, hidx, i])
			_check(sa["meta"] == sb["meta"], "%s pipe[%d][%d] meta mismatch" % [label, hidx, i])
			_check(sa["layer"] == sb["layer"], "%s pipe[%d][%d] layer mismatch" % [label, hidx, i])
			_check(sa["scale"].distance_to(sb["scale"]) < 1e-3, "%s pipe[%d][%d] scale mismatch" % [label, hidx, i])

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	main._save.file_path = "user://perf_bench_temp.cfg"
	main._save_dirty = false
	if main._save_timer != null:
		main._save_timer.stop()
	var view: Node = main._board_view
	view.animations_enabled = true
	view.step_duration = 0.045
	view.deadlock_warning_enabled = true

	var bridge := AlgorithmBridge.new()
	var levels := [
		["res://levels/pm3d_packs/01_practice.cwl", 1],
		["res://levels/pm3d_packs/04_average.cwl", 12],
		["res://levels/pm3d_packs/10_ultimate.cwl", 575],
		["res://levels/pm3d_packs/12_impossible.cwl", 618],
	]

	var total_moves: int = 0
	var cross_edge_moves: int = 0
	var deadlock_moves: int = 0
	for pair in levels:
		var pack_path: String = pair[0]
		var idx: int = pair[1]
		var lvl: Dictionary = CwlLoader.load_level_from_pack(pack_path, idx)
		var b := BoardState.new()
		_check(b.load_level(lvl), "load %s#%d" % [pack_path.get_file(), idx])
		view.bind_board(b)
		await process_frame

		var moves: Array = []
		if bridge.available:
			var sol: Dictionary = bridge.solve_from_state(b.size, b.initial_cells, b.dest, {"strategy": "quick", "time_limit_ms": 1500})
			if bool(sol.get("solved", false)):
				moves = sol.get("moves", [])
		var label_prefix: String = "%s#%d" % [pack_path.get_file(), idx]
		if moves.is_empty():
			# Try expanding/contracting all pushers that have valid moves (covering cross-edge)
			var sim := BoardState.new()
			sim.load_level(lvl)
			for _k in 12:
				var picked := Vector3i(-1, -1, -1)
				for f in CubeTopology.FACE_COUNT:
					for r in sim.size:
						for c in sim.size:
							var v: int = sim.get_cell(f, r, c)
							if BoardState.is_pusher_value(v):
								var test_b := BoardState.new()
								test_b.load_level({"ok": true, "size": sim.size, "cells": sim.cells, "dest": sim.dest})
								var ev_t: Dictionary = test_b.apply_move(f, r, c)
								if bool(ev_t.get("ok", false)):
									picked = Vector3i(f, r, c)
									break
						if picked.x >= 0: break
					if picked.x >= 0: break
				if picked.x < 0: break
				sim.apply_move(picked.x, picked.y, picked.z)
				moves.append(picked)

		var step_limit: int = mini(moves.size(), 16)
		for si in step_limit:
			var mv = moves[si]
			var cell: Vector3i = mv if mv is Vector3i else Vector3i(mv["face"], mv["row"], mv["col"])
			var ev: Dictionary = b.apply_move(cell.x, cell.y, cell.z)
			if not bool(ev.get("ok", false)):
				continue
			total_moves += 1
			var pipes: Array = ev.get("pipes", [])
			var prev_f: int = cell.x
			for p in pipes:
				if p.x != prev_f:
					cross_edge_moves += 1
					break
				prev_f = p.x
			view.play_move_event(ev)
			while view._is_animating:
				await process_frame
			var dr: Dictionary = b.deadlock_report()
			if bool(dr.get("deadlocked", false)) or not (dr.get("stranded_crates", []) as Array).is_empty():
				deadlock_moves += 1
			var inc_snap := _snapshot_view(view)
			view.rebuild_dynamic()
			var full_snap := _snapshot_view(view)
			_compare_snapshots("%s_m%d_%s" % [label_prefix, si, str(ev.get("type", ""))], inc_snap, full_snap)

		if b.undo():
			view.rebuild_dynamic()
			var after_undo := _snapshot_view(view)
			view.rebuild_dynamic()
			_compare_snapshots("%s_undo" % label_prefix, after_undo, _snapshot_view(view))

	# Dedicated cross-edge pusher-pushing test (face 0 -> face 2 rotating orientation)
	var n: int = 4
	var total: int = CubeTopology.FACE_COUNT * n * n
	var cells := PackedByteArray()
	cells.resize(total)
	cells.fill(BoardState.CELL_EMPTY)
	var dest := PackedByteArray()
	dest.resize(total)
	dest.fill(0)
	cells[CubeTopology.cell_index(0, 1, 2, n)] = BoardState.CELL_PUSHER_BASE + CubeTopology.DIR_R
	cells[CubeTopology.cell_index(0, 1, 3, n)] = BoardState.CELL_PUSHER_BASE + CubeTopology.DIR_U
	cells[CubeTopology.cell_index(0, 0, 0, n)] = BoardState.CELL_CRATE
	dest[CubeTopology.cell_index(0, 0, 1, n)] = 1
	var edge_board := BoardState.new()
	_check(edge_board.load_level({"ok": true, "id": "test-edge", "size": n, "cells": cells, "dest": dest}), "edge board load")
	view.bind_board(edge_board)
	await process_frame
	for step_i in 2:
		var ev_p: Dictionary = edge_board.apply_move(0, 1, 2)
		_check(bool(ev_p.get("ok", false)), "edge pusher move %d ok" % step_i)
		if bool(ev_p.get("ok", false)):
			view.play_move_event(ev_p)
			while view._is_animating:
				await process_frame
			var s_inc := _snapshot_view(view)
			view.rebuild_dynamic()
			_compare_snapshots("edge_pusher_%d_%s" % [step_i, ev_p.get("type", "")], s_inc, _snapshot_view(view))
			total_moves += 1

	# Also test pushing a crate into a wall-corner deadlock then contracting and clearing overlay
	var cells2 := PackedByteArray()
	cells2.resize(total)
	cells2.fill(BoardState.CELL_EMPTY)
	var dest2 := PackedByteArray()
	dest2.resize(total)
	dest2.fill(0)
	cells2[CubeTopology.cell_index(1, 2, 0, n)] = BoardState.CELL_PUSHER_BASE + CubeTopology.DIR_R
	cells2[CubeTopology.cell_index(1, 2, 1, n)] = BoardState.CELL_CRATE
	cells2[CubeTopology.cell_index(1, 2, 3, n)] = BoardState.CELL_WALL
	cells2[CubeTopology.cell_index(1, 1, 2, n)] = BoardState.CELL_WALL
	dest2[CubeTopology.cell_index(1, 0, 0, n)] = 1
	var dl_board := BoardState.new()
	_check(dl_board.load_level({"ok": true, "id": "test-dl", "size": n, "cells": cells2, "dest": dest2}), "dl board load")
	view.bind_board(dl_board)
	await process_frame
	for step_i in 2:
		var ev_d: Dictionary = dl_board.apply_move(1, 2, 0)
		_check(bool(ev_d.get("ok", false)), "dl move %d ok" % step_i)
		if bool(ev_d.get("ok", false)):
			view.play_move_event(ev_d)
			while view._is_animating:
				await process_frame
			var s_inc2 := _snapshot_view(view)
			view.rebuild_dynamic()
			_compare_snapshots("dl_test_%d_%s" % [step_i, ev_d.get("type", "")], s_inc2, _snapshot_view(view))
			total_moves += 1

	print("VERIFY_OPT13B moves=%d cross_edge=%d deadlock=%d pass=%d fail=%d" % [total_moves, cross_edge_moves, deadlock_moves, _pass, _fail])
	main.queue_free()
	await process_frame
	quit(0 if _fail == 0 else 1)
