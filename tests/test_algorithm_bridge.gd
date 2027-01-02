extends SceneTree

var _failures: int = 0
var _checks: int = 0


func _init() -> void:
	var bridge := AlgorithmBridge.new()
	if not bridge.available:
		if OS.get_environment("CLOCKWORK_REQUIRE_GDEXTENSION") == "1":
			printerr("FAIL: ClockworkBridge GDExtension not available")
			quit(1)
			return
		print("SKIP: ClockworkBridge GDExtension not available")
		quit(0)
		return
	_test_available(bridge)
	_test_migrated_core(bridge)
	_test_analyze_and_solve(bridge)
	_test_board_dead_crate_integration(bridge)
	_test_waypoints(bridge)
	_test_invalid_options(bridge)
	_test_async_solve(bridge)
	if _failures == 0:
		print("ALGORITHM BRIDGE TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("ALGORITHM BRIDGE TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _load_state() -> Dictionary:
	var lv: Dictionary = CwlLoader.load_level_from_pack(
		"res://levels/pm3d_packs/01_practice.cwl", 1
	)
	var board := BoardState.new()
	board.load_level(lv)
	return {"lv": lv, "board": board}


func _test_available(bridge: AlgorithmBridge) -> void:
	_assert(bridge.available, "extension bridge should be available")
	_assert(ClassDB.class_exists("ClockworkBridge"), "ClockworkBridge class should be registered")


func _test_migrated_core(bridge: AlgorithmBridge) -> void:
	_assert(ClassDB.class_exists("ClockworkSession"), "ClockworkSession class should be registered")
	var tiny_cwl: String = """
format = "cwl/1"
id = "tiny"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
r $ _ .
# # # #
# # # #
# # # #
\"\"\"
"""
	var parsed: Dictionary = bridge.parse_level(tiny_cwl)
	_assert(bool(parsed.get("ok", false)), "parse_level should succeed: %s" % str(parsed))
	_assert(str(parsed.get("id", "")) == "tiny", "parse_level metadata")
	_assert(parsed.get("cells", PackedByteArray()).size() == 96, "parse_level cells size")
	_assert(parsed.get("dest", PackedByteArray()).size() == 96, "parse_level dest size")
	var invalid: Dictionary = bridge.parse_level("format = \"cwl/2\"")
	_assert(not bool(invalid.get("ok", true)), "parse_level should report invalid format")
	var pack_text: String = FileAccess.get_file_as_string(
		"res://levels/pm3d_packs/01_practice.cwl"
	)
	var previews: Array = bridge.pack_previews(pack_text)
	_assert(previews.size() == 900, "pack_previews should return 900 entries")
	_assert(int(previews[0].get("par", 0)) == 4, "pack_previews par")
	_assert(str(previews[0].get("grid", "")).length() == 48, "pack_previews grid length")
	var level1: Dictionary = bridge.parse_level_from_pack(pack_text, 1)
	_assert(bool(level1.get("ok", false)), "parse_level_from_pack should succeed")
	_assert(str(level1.get("id", "")) == "pm3d-01-001", "parse_level_from_pack id")
	_assert(
		not bool(bridge.parse_level_from_pack(pack_text, 901).get("ok", true)),
		"parse_level_from_pack missing index should fail"
	)
	var pack_levels: Array = bridge.parse_pack(pack_text)
	_assert(pack_levels.size() == 900, "parse_pack should return 900 levels")
	_assert(bool(pack_levels[0].get("ok", false)), "parse_pack first level ok")

	var step: Vector4i = bridge.step_topology(
		CubeTopology.FACE_U, 3, 1, CubeTopology.DIR_D, 4
	)
	_assert(
		step == Vector4i(CubeTopology.FACE_F, 0, 1, CubeTopology.DIR_D),
		"step_topology U(3,1) down -> F(0,1): %s" % step
	)
	_assert(
		bridge.transition_delta_cw(CubeTopology.DIR_D, CubeTopology.DIR_L) == 1,
		"transition_delta_cw"
	)
	_assert(bridge.format_move(CubeTopology.FACE_R, 3, 2, 4) == "R43", "format_move")
	_assert(
		bridge.parse_move("R43", 4) == Vector3i(CubeTopology.FACE_R, 3, 2),
		"parse_move"
	)
	var moves: Array = bridge.parse_moves("R43 bad B10,12", 12)
	_assert(
		moves == [Vector3i(CubeTopology.FACE_R, 3, 2), Vector3i(CubeTopology.FACE_B, 9, 11)],
		"parse_moves lossy behavior"
	)
	_assert(
		bridge.format_moves(
			[Vector3i(CubeTopology.FACE_R, 3, 2), Vector3i(CubeTopology.FACE_B, 9, 11)], 12
		) == "R4,3 B10,12",
		"format_moves"
	)
	_assert(bridge.compute_stars(9, 10) == 3, "compute_stars 9/10")
	_assert(bridge.compute_stars(4, 10) == 1, "compute_stars 4/10")
	_assert(str(bridge.star_message_key(3)) == "UI_VICTORY_PERFECT", "star_message_key")

	var session: Variant = ClassDB.instantiate("ClockworkSession")
	_assert(session != null, "ClockworkSession should instantiate")
	var loaded: bool = bool(
		session.load_level(int(parsed["size"]), parsed["cells"], parsed["dest"])
	)
	_assert(loaded, "native session load_level")
	var move: Dictionary = session.apply_move(CubeTopology.FACE_F, 0, 0, true)
	_assert(bool(move.get("ok", false)), "native session apply_move: %s" % str(move))
	_assert(int(move.get("length", 0)) == 2, "native session move length")
	_assert(bool(move.get("solved", false)), "native session move solved")
	_assert(
		move.get("pipes", []) == [
			Vector4i(CubeTopology.FACE_F, 0, 1, CubeTopology.DIR_R),
			Vector4i(CubeTopology.FACE_F, 0, 2, CubeTopology.DIR_R),
		],
		"native session pipes event format"
	)
	var pushed: Dictionary = move.get("pushed", {})
	_assert(
		pushed.get("from", Vector3i(-1, -1, -1)) == Vector3i(CubeTopology.FACE_F, 0, 1),
		"native session pushed from"
	)
	_assert(
		pushed.get("to", Vector3i(-1, -1, -1)) == Vector3i(CubeTopology.FACE_F, 0, 3),
		"native session pushed to"
	)
	_assert(int(session.moves_count()) == 1, "native session moves_count")
	_assert(str(session.moves_notation()) == "F11", "native session notation")
	_assert(bool(session.undo()), "native session undo")
	_assert(int(session.moves_count()) == 0 and not bool(session.is_solved()), "native session undo state")
	_assert(bool(session.can_redo()), "native session can_redo")
	_assert(bool(session.redo()), "native session redo")
	_assert(bool(session.is_solved()), "native session redo state")
	_assert(bool(session.replay_moves("F11")), "native session replay_moves")
	_assert(str(session.moves_notation()) == "F11", "native session replay notation")
	_assert(
		bool(session.replay_moves("F11 F11 F11 F11 F11 F11")),
		"native session replay repeated moves"
	)
	_assert(int(session.moves_count()) == 6, "native session six moves")
	for _i in 6:
		_assert(bool(session.undo()), "native session unlimited undo")
	_assert(
		int(session.moves_count()) == 0 and not bool(session.can_undo()),
		"native session undo reaches start"
	)

	var check_board := BoardState.new()
	check_board.load_level(parsed)
	_assert(bool(check_board.apply_move(CubeTopology.FACE_F, 0, 0).get("ok", false)), "BoardState native path apply")
	_assert(check_board.is_solved() and check_board.moves_count == 1, "BoardState native path state")
	_assert(check_board.undo() and check_board.moves_count == 0, "BoardState native path undo")
	_assert(check_board.redo() and check_board.is_solved(), "BoardState native path redo")
	_assert(check_board.undo_all() and check_board.moves_count == 0 and not check_board.is_solved(), "BoardState native path undo_all")
	_assert(check_board.can_redo() and check_board.redo() and check_board.is_solved(), "BoardState native path redo after undo_all")
	_assert(check_board.undo_all() and check_board.redo_all() and check_board.is_solved() and not check_board.can_redo(), "BoardState native path redo_all")
	_assert(not check_board.redo_all(), "BoardState native path redo_all at latest move")


func _test_analyze_and_solve(bridge: AlgorithmBridge) -> void:
	var data := _load_state()
	var board: BoardState = data["board"]
	var level_analysis: Dictionary = bridge.dead_cells(
		board.size, board.initial_cells, board.dest
	)
	_assert(
		bool(level_analysis.get("ok", false)),
		"dead_cells should succeed: %s" % str(level_analysis)
	)
	_assert(
		int(level_analysis.get("dead_cells", PackedByteArray()).size()) == 96,
		"dead_cells size should be 96"
	)
	_assert(
		not level_analysis.has("active_pushers") and not level_analysis.has("dead_crates"),
		"dead_cells should only contain level-scoped data"
	)
	var dead_cells: PackedByteArray = level_analysis.get("dead_cells", PackedByteArray())
	var crate_analysis: Dictionary = bridge.dead_crates(
		board.size, board.cells, board.dest, dead_cells
	)
	_assert(
		bool(crate_analysis.get("ok", false)),
		"dead_crates should succeed: %s" % str(crate_analysis)
	)
	_assert(crate_analysis.get("dead_crates", []) is Array, "dead_crates should be an array")
	_assert(
		not crate_analysis.has("dead_cells") and not crate_analysis.has("active_pushers"),
		"dead_crates should only contain state-scoped dead crates"
	)
	var bad_state: Dictionary = bridge.dead_crates(
		board.size, board.cells, board.dest, PackedByteArray()
	)
	_assert(
		not bool(bad_state.get("ok", true)) and str(bad_state.get("error", "")) == "invalid_dead_cells",
		"dead_crates should reject missing dead_cells"
	)
	var active: Dictionary = bridge.active_pushers(board.size, board.cells, board.dest)
	_assert(bool(active.get("ok", false)), "active_pushers should succeed: %s" % str(active))
	_assert(
		active.get("active_pushers", []) == [Vector3i(2, 0, 0), Vector3i(2, 1, 0)],
		"active pushers should match expected practice #1 values"
	)

	var solved: Dictionary = bridge.solve_from_state(board.size, board.cells, board.dest, {})
	_assert(bool(solved.get("ok", false)), "solve_from_state should succeed: %s" % str(solved))
	_assert(bool(solved.get("optimal", false)), "practice #1 solve should be optimal")
	_assert(int(solved.get("moves", []).size()) == 4, "practice #1 solution should have 4 moves")
	var check_board := BoardState.new()
	check_board.load_level(data["lv"])
	_assert(check_board.replay_moves(str(solved.get("solution", ""))), "returned solution should replay")
	_assert(check_board.is_solved(), "replayed solution should solve the level")


func _test_board_dead_crate_integration(bridge: AlgorithmBridge) -> void:
	var dead_cwl: String = """
format = "cwl/1"
id = "dead-crate"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
# # # #
# $ # .
# # # _
r # # _
\"\"\"
"""
	var parsed: Dictionary = bridge.parse_level(dead_cwl)
	_assert(bool(parsed.get("ok", false)), "dead-crate level should parse: %s" % str(parsed))
	var board := BoardState.new()
	_assert(board.load_level(parsed), "dead-crate level should load")
	_assert(
		board.dead_crates() == [Vector3i(CubeTopology.FACE_F, 1, 1)],
		"BoardState should report the dead crate"
	)
	board.reset()
	_assert(board.dead_crates().size() == 1, "dead crate persists across reset")

	var live_cwl: String = """
format = "cwl/1"
id = "live-crate"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
r $ _ .
# # # #
# # # #
# # # #
\"\"\"
"""
	var live: Dictionary = bridge.parse_level(live_cwl)
	_assert(board.load_level(live), "live-crate level should load")
	_assert(board.dead_crates().is_empty(), "live crate should not be reported dead")
	var live_report: Dictionary = board.deadlock_report()
	_assert(bool(live_report.get("ok", false)), "deadlock_report should succeed")
	_assert(not bool(live_report.get("deadlocked", true)), "live level should not be deadlocked")
	_assert(live_report.get("frozen_crates", []).is_empty(), "live level has no frozen crates")
	_assert(live_report.get("stranded_crates", []).is_empty(), "live level has no stranded crates")

	# Mutually blocked corridor pair (missed by static dead_cells, caught by frozen_crates/deadlock_report)
	var pair_cwl: String = """
format = "cwl/1"
id = "frozen-pair"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
# # # #
r $ $ .
# # # #
. # # #
\"\"\"
"""
	var pair_lv: Dictionary = bridge.parse_level(pair_cwl)
	_assert(board.load_level(pair_lv), "frozen-pair level should load")
	_assert(board.dead_crates().is_empty(), "corridor pair is not a static dead cell")
	var expected_pair := [
		Vector3i(CubeTopology.FACE_F, 1, 1),
		Vector3i(CubeTopology.FACE_F, 1, 2),
	]
	_assert(board.frozen_crates() == expected_pair, "frozen_crates should detect mutually blocked pair")
	var pair_report: Dictionary = board.deadlock_report()
	_assert(bool(pair_report.get("ok", false)), "pair deadlock_report should succeed")
	_assert(bool(pair_report.get("deadlocked", false)), "pair should be deadlocked")
	_assert(pair_report.get("frozen_crates", []) == expected_pair, "pair report frozen_crates")
	_assert(pair_report.get("stranded_crates", []) == expected_pair, "pair report stranded_crates")

	# Dynamic stranded (movable) crate behind a frozen wall-locked pair + no-pusher deadlock
	var no_pusher_cwl: String = """
format = "cwl/1"
id = "no-pusher"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
# # # #
_ $ _ .
# # # #
# # # #
\"\"\"
"""
	var no_pusher_lv: Dictionary = bridge.parse_level(no_pusher_cwl)
	_assert(board.load_level(no_pusher_lv), "no-pusher level should load")
	var np_report: Dictionary = board.deadlock_report()
	_assert(bool(np_report.get("deadlocked", false)), "no-pusher unsolved state should be deadlocked")
	_assert(np_report.get("frozen_crates", []).is_empty(), "no-pusher crate is not frozen")
	_assert(np_report.get("stranded_crates", []).is_empty(), "no-pusher crate is not stranded")


func _test_waypoints(bridge: AlgorithmBridge) -> void:
	var data := _load_state()
	var board: BoardState = data["board"]
	var crate_cell := Vector3i(CubeTopology.FACE_F, 0, 3)
	var result: Dictionary = bridge.crate_waypoints(board.size, board.cells, board.dest, crate_cell, {})
	_assert(bool(result.get("ok", false)), "crate_waypoints should succeed: %s" % str(result))
	_assert(result.get("restorable", []).size() == 2, "practice #1 should have 2 restorable waypoints")
	_assert(result.get("mutating", []).size() == 1, "practice #1 should have 1 mutating waypoint")
	var limited: Dictionary = bridge.crate_waypoints(
		board.size, board.cells, board.dest, crate_cell, {"max_depth": 0}
	)
	_assert(not bool(limited.get("ok", true)), "waypoint limit should fail")
	_assert(str(limited.get("error", "")) == "limit_exceeded", "waypoint limit error key")


func _test_invalid_options(bridge: AlgorithmBridge) -> void:
	var data := _load_state()
	var board: BoardState = data["board"]
	var bad_type: Dictionary = bridge.solve_from_state(
		board.size, board.cells, board.dest, {"algorithm": "astar"}
	)
	_assert(not bool(bad_type.get("ok", true)), "string algorithm should be rejected")
	_assert(
		str(bad_type.get("error", "")).begins_with("invalid_option: algorithm"),
		"string algorithm error key"
	)
	var bad_enum: Dictionary = bridge.solve_from_state(
		board.size, board.cells, board.dest, {"algorithm": 99}
	)
	_assert(not bool(bad_enum.get("ok", true)), "unknown algorithm enum should be rejected")
	_assert(
		str(bad_enum.get("error", "")).begins_with("invalid_option: algorithm"),
		"unknown algorithm error key"
	)
	var bad_limit: Dictionary = bridge.solve_from_state(
		board.size, board.cells, board.dest, {"max_nodes": -1}
	)
	_assert(not bool(bad_limit.get("ok", true)), "negative max_nodes should be rejected")
	_assert(
		str(bad_limit.get("error", "")).begins_with("invalid_option: max_nodes"),
		"negative max_nodes error key"
	)
	var crate_cell := Vector3i(CubeTopology.FACE_F, 0, 3)
	var bad_waypoint: Dictionary = bridge.crate_waypoints(
		board.size, board.cells, board.dest, crate_cell, {"max_states": -1}
	)
	_assert(not bool(bad_waypoint.get("ok", true)), "negative max_states should be rejected")
	_assert(
		str(bad_waypoint.get("error", "")).begins_with("invalid_option: max_states"),
		"negative max_states error key"
	)


func _test_async_solve(bridge: AlgorithmBridge) -> void:
	var data := _load_state()
	var board: BoardState = data["board"]
	var started: Dictionary = bridge.start_solve(board.size, board.cells, board.dest, {})
	_assert(bool(started.get("ok", false)), "start_solve should succeed")
	var final_state: Dictionary = {}
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		var poll: Dictionary = bridge.poll_solve()
		if str(poll.get("state", "")) == "done":
			final_state = poll
			break
		OS.delay_msec(2)
	_assert(str(final_state.get("state", "")) == "done", "async solve should finish")
	_assert(bool(final_state.get("ok", false)), "async solve should succeed: %s" % str(final_state))
	_assert(int(final_state.get("moves", []).size()) == 4, "async solve move count")
	var check_board := BoardState.new()
	check_board.load_level(data["lv"])
	_assert(check_board.replay_moves(str(final_state.get("solution", ""))), "async solution should replay")
	_assert(check_board.is_solved(), "async solution should solve the level")
	var idle: Dictionary = bridge.poll_solve()
	_assert(str(idle.get("state", "")) == "idle", "poll after completion should be idle")
	var restart: Dictionary = bridge.start_solve(board.size, board.cells, board.dest, {})
	_assert(bool(restart.get("ok", false)), "restart async solve should succeed")
	bridge.stop_solve()
	var stopped: Dictionary = bridge.poll_solve()
	_assert(str(stopped.get("state", "")) == "idle", "stop_solve should clear worker")
	var immediate: Dictionary = bridge.start_solve(board.size, board.cells, board.dest, {})
	_assert(bool(immediate.get("ok", false)), "immediate restart after cancel should succeed")
	var restarted_state: Dictionary = {}
	var restart_deadline: int = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < restart_deadline:
		var poll: Dictionary = bridge.poll_solve()
		if str(poll.get("state", "")) == "done":
			restarted_state = poll
			break
		OS.delay_msec(2)
	_assert(
		str(restarted_state.get("state", "")) == "done"
			and bool(restarted_state.get("ok", false)),
		"restarted async solve should complete after cancel: %s" % str(restarted_state)
	)
	if bool(restarted_state.get("ok", false)):
		var restarted_board := BoardState.new()
		restarted_board.load_level(data["lv"])
		_assert(
			restarted_board.replay_moves(str(restarted_state.get("solution", "")))
				and restarted_board.is_solved(),
			"restarted async solution should replay"
		)
	_assert(str(bridge.poll_solve().get("state", "")) == "idle",
		"poll after restarted completion should return idle")
