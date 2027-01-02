extends SceneTree
## Headless unit tests and PM3D differential oracle verifier for src/core/*.gd.
##
## Run:
##   godot --headless --path . --script res://tests/test_core.gd

var _failures: int = 0
var _checks: int = 0


func _init() -> void:
	_test_topology()
	_test_cwl_loader()
	_test_single_object_push_and_pipes()
	_test_undo_and_stars()
	_test_six_face_loops_and_rotations()
	_test_save_manager()
	_test_settings_manager()
	_test_oracle_if_present()

	if _failures == 0:
		print("ALL TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _test_topology() -> void:
	var n: int = 4
	# Every step(f, r, c, d) must be strictly reversible via opp_dir
	for f in CubeTopology.FACE_COUNT:
		for r in n:
			for c in n:
				for d in 4:
					var nxt: Vector4i = CubeTopology.step(f, r, c, d, n)
					var back: Vector4i = CubeTopology.step(
						nxt.x, nxt.y, nxt.z, CubeTopology.opp_dir(nxt.w), n
					)
					_assert(
						back.x == f and back.y == r and back.z == c and CubeTopology.opp_dir(back.w) == d,
						"topology invertibility failed at (%d,%d,%d,d=%d) -> %s -> %s" % [f, r, c, d, nxt, back]
					)

	# Algebraic notation round-trip for size 4 and size 12
	var m4: String = CubeTopology.format_move(CubeTopology.FACE_R, 3, 2, 4)
	_assert(m4 == "R43", "expected R43, got %s" % m4)
	var p4: Vector3i = CubeTopology.parse_move("R43", 4)
	_assert(p4 == Vector3i(CubeTopology.FACE_R, 3, 2), "parse R43 failed: %s" % p4)

	var m12: String = CubeTopology.format_move(CubeTopology.FACE_B, 9, 11, 12)
	_assert(m12 == "B10,12", "expected B10,12, got %s" % m12)
	var p12: Vector3i = CubeTopology.parse_move("B10,12", 12)
	_assert(p12 == Vector3i(CubeTopology.FACE_B, 9, 11), "parse B10,12 failed: %s" % p12)


func _test_cwl_loader() -> void:
	# Targeted single-level load from 900-level pack
	var imp1: Dictionary = CwlLoader.load_level_from_pack("res://levels/pm3d_packs/12_impossible.cwl", 1)
	_assert(bool(imp1.get("ok", false)), "load impossible #1 failed: %s" % imp1.get("error", ""))
	_assert(str(imp1.get("id", "")) == "pm3d-12-001", "impossible #1 id mismatch")
	_assert(int(imp1.get("par", 0)) == 81, "impossible #1 par mismatch")
	var b: BoardState = BoardState.new()
	_assert(b.load_level(imp1), "BoardState load impossible #1 failed")
	_assert(b.get_cell(CubeTopology.FACE_U, 0, 0) == CwlLoader.CELL_PUSHER_BASE + CubeTopology.DIR_R, "U11 should be r")
	_assert(b.get_cell(CubeTopology.FACE_U, 0, 2) == CwlLoader.CELL_CRATE and b.is_dest(CubeTopology.FACE_U, 0, 2), "U13 should be *")
	_assert(b.get_cell(CubeTopology.FACE_L, 0, 0) == CwlLoader.CELL_WALL, "default_face wall failed on L")

	# Net mode with anchor tags, pipes, and declarative extended
	var net_cwl: String = """
format = "cwl/1"
id = "test-net-01"
size = 4
par = 2
extended = ["F11:2"]

net = \"\"\"
            [U]
            _ _ _ _
            _ _ _ _
            _ _ _ _
            _ _ _ _
[L]         [F]         [R]         [B]
_ _ _ _  |  r _ _ _  |  _ _ _ _  |  _ _ _ _
_ _ _ _  |  _ $ _ _  |  _ _ _ _  |  _ _ _ _
_ _ _ _  |  _ _ _ _  |  _ _ _ _  |  _ _ _ _
_ _ _ _  |  _ _ _ _  |  _ _ _ _  |  _ _ _ _
            [D]
            _ . _ _
            _ _ _ _
            _ _ _ _
            _ _ _ _
\"\"\"
"""
	var parsed: Dictionary = CwlLoader.parse_single(net_cwl)
	_assert(bool(parsed.get("ok", false)), "net parse failed: %s" % parsed.get("error", ""))
	var bn: BoardState = BoardState.new()
	bn.load_level(parsed)
	_assert(bn.is_expanded(CubeTopology.FACE_F, 0, 0), "F11 should be initially expanded")
	_assert(bn.get_cell(CubeTopology.FACE_F, 0, 1) == CwlLoader.CELL_PIPE_BASE + CubeTopology.DIR_R, "pipe 1 missing")
	_assert(bn.get_cell(CubeTopology.FACE_F, 0, 2) == CwlLoader.CELL_PIPE_BASE + CubeTopology.DIR_R, "pipe 2 missing")
	_assert(bn.find_owner_pusher(CubeTopology.FACE_F, 0, 2) == Vector3i(CubeTopology.FACE_F, 0, 0), "owner trace failed")


func _test_single_object_push_and_pipes() -> void:
	# Two adjacent crates right in front of pusher -> cannot push either (L == 0)
	var double_crate: String = """
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = \"\"\"
r $ $ _
. . # #
# # # #
# # # #
\"\"\"
"""
	var b: BoardState = BoardState.new()
	b.load_level(CwlLoader.parse_single(double_crate))
	var ev_fail: Dictionary = b.apply_move(CubeTopology.FACE_F, 0, 0)
	_assert(not bool(ev_fail.get("ok", true)), "double crate push must be blocked (L==0)")
	_assert(b.moves_count == 0, "ignored L==0 click must not increment moves_count")

	# Two facing pushers: left pusher extends into empty cells, right pusher must NOT be treated as expanded
	var facing: String = """
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = \"\"\"
r _ _ l
# # # #
# # # #
# # # #
\"\"\"
"""
	var bf: BoardState = BoardState.new()
	bf.load_level(CwlLoader.parse_single(facing))
	var ev_r: Dictionary = bf.apply_move(CubeTopology.FACE_F, 0, 0)
	_assert(bool(ev_r.get("ok", false)) and int(ev_r.get("length", 0)) == 2, "left pusher should extend 2")
	_assert(not bf.is_expanded(CubeTopology.FACE_F, 0, 3), "opposite pipe must NOT mark right pusher expanded")
	var ev_l: Dictionary = bf.apply_move(CubeTopology.FACE_F, 0, 3)
	_assert(not bool(ev_l.get("ok", true)), "right pusher blocked by opposite pipe must return ok=false")

	# Contract does not pull pushed crate back
	var single_push: String = """
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = \"\"\"
r $ _ .
# # # #
# # # #
# # # #
\"\"\"
"""
	var bs: BoardState = BoardState.new()
	bs.load_level(CwlLoader.parse_single(single_push))
	var ev1: Dictionary = bs.apply_move(CubeTopology.FACE_F, 0, 0)
	_assert(bool(ev1.get("ok", false)) and int(ev1.get("length", 0)) == 2, "push crate should extend 2")
	_assert(bs.is_solved(), "crate should land on F14 target")
	var ev2: Dictionary = bs.apply_move(CubeTopology.FACE_F, 0, 0)
	_assert(bool(ev2.get("ok", false)) and str(ev2.get("type", "")) == "contract", "second click should contract")
	_assert(bs.is_solved(), "contract must leave crate on target")


func _test_undo_and_stars() -> void:
	var cwl: String = """
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
F = \"\"\"
r _ _ _
_ _ _ _
$ . # #
# # # #
\"\"\"
"""
	var b: BoardState = BoardState.new()
	b.load_level(CwlLoader.parse_single(cwl))
	# Make 6 valid moves (toggle extend/contract)
	for _i in 6:
		_assert(bool(b.apply_move(CubeTopology.FACE_F, 0, 0).get("ok", false)), "toggle move failed")
	_assert(b.moves_count == 6, "moves_count should be 6")
	for _i in 6:
		_assert(b.undo(), "unlimited undo failed")
	_assert(b.moves_count == 0, "moves_count should be 0 after 6 undos")
	_assert(not b.can_undo(), "no undo should be available at start")
	_assert(b.redo(), "redo should succeed")
	_assert(b.moves_count == 1, "moves_count should be 1 after redo")
	_assert(b.redo(), "second redo should succeed")
	_assert(b.moves_count == 2, "moves_count should be 2 after second redo")
	for _i in 4:
		_assert(b.redo(), "remaining redo failed")
	_assert(b.moves_count == 6, "moves_count should be 6 after all redos")
	_assert(not b.redo(), "redo should stop at latest move")

	# Undo all rewinds to start without clearing redo history
	_assert(b.undo_all(), "undo_all should succeed when moves exist")
	_assert(b.moves_count == 0, "moves_count should be 0 after undo_all")
	_assert(not b.can_undo(), "can_undo should be false after undo_all")
	_assert(not b.undo_all(), "undo_all should return false at start")
	_assert(b.can_redo(), "can_redo should remain true after undo_all")
	for _i in 6:
		_assert(b.redo(), "redo should succeed after undo_all")
	_assert(b.moves_count == 6, "moves_count should be restored after redoing all")
	_assert(not b.can_redo(), "can_redo should be false at latest move")

	# Redo all advances from start back to latest move
	_assert(not b.redo_all(), "redo_all should return false at latest move")
	_assert(b.undo_all(), "undo_all should succeed before redo_all")
	var start_cells: PackedByteArray = b.cells.duplicate()
	_assert(b.redo_all(), "redo_all should succeed when redo history exists")
	_assert(b.moves_count == 6, "moves_count should be 6 after redo_all")
	_assert(b.can_undo() and not b.can_redo(), "redo_all should leave cursor at latest move")
	_assert(not b.redo_all(), "redo_all should return false after reaching latest move")
	_assert(b.undo_all() and b.cells == start_cells, "undo_all should match initial state after redo_all")

	# Star calculation (3D float thresholds: >=0.9 -> 3, >=0.5 -> 2, else 1)
	_assert(BoardState.compute_stars(9, 10) == 3, "9/10 should be 3 stars")
	_assert(BoardState.compute_stars(8, 10) == 2, "8/10 should be 2 stars")
	_assert(BoardState.compute_stars(5, 10) == 2, "5/10 should be 2 stars")
	_assert(BoardState.compute_stars(4, 10) == 1, "4/10 should be 1 star")


func _test_six_face_loops_and_rotations() -> void:
	# 1. Empty 6-face ring (size 4 -> circumference 16): max extend = 4N - 1 = 15
	var ring_empty: String = """
format = "cwl/1"
size = 4
default_face = "empty"
[faces]
F = \"\"\"
r _ _ _
_ _ _ _
_ _ _ _
_ _ _ _
\"\"\"
"""
	var be: BoardState = BoardState.new()
	be.load_level(CwlLoader.parse_single(ring_empty))
	var ev_ring: Dictionary = be.apply_move(CubeTopology.FACE_F, 0, 0)
	_assert(bool(ev_ring.get("ok", false)), "empty ring extend failed")
	_assert(int(ev_ring.get("length", 0)) == 15, "empty 4x4 ring should extend 15, got %s" % ev_ring.get("length", -1))
	_assert(be.get_cell(CubeTopology.FACE_F, 0, 0) == CwlLoader.CELL_PUSHER_BASE + CubeTopology.DIR_R, "own base intact")

	# 2. Ring with 1 crate: crate stops immediately behind own base, max extend = 4N - 2 = 14
	var ring_crate: String = """
format = "cwl/1"
size = 4
default_face = "empty"
[faces]
F = \"\"\"
r _ $ _
_ _ _ _
_ _ _ _
_ _ _ .
\"\"\"
"""
	var bc: BoardState = BoardState.new()
	bc.load_level(CwlLoader.parse_single(ring_crate))
	var ev_rc: Dictionary = bc.apply_move(CubeTopology.FACE_F, 0, 0)
	_assert(int(ev_rc.get("length", 0)) == 14, "crate ring should extend 14, got %s" % ev_rc.get("length", -1))
	_assert(bc.get_cell(CubeTopology.FACE_L, 0, 3) == CwlLoader.CELL_CRATE, "crate should stop at L(1,4)")

	# 3. 180° edge transition U -> B: pusher pointing UP pushes another pusher pointing UP
	#    over U->B; pushed pusher rotates 180° to point DOWN on B.
	var flip_180: String = """
format = "cwl/1"
size = 4
default_face = "wall"
[faces]
U = \"\"\"
u _ _ _
u _ _ _
_ _ _ _
_ _ _ _
\"\"\"
B = \"\"\"
_ _ _ _
_ _ _ _
_ _ _ _
_ _ _ _
\"\"\"
"""
	var bf: BoardState = BoardState.new()
	bf.load_level(CwlLoader.parse_single(flip_180))
	var ev_180: Dictionary = bf.apply_move(CubeTopology.FACE_U, 1, 0)
	_assert(bool(ev_180.get("ok", false)), "U->B push failed")
	# U(0,0) pushed across U->B lands at B(3, 3) with 180° rotated dir (u -> d)
	_assert(
		bf.get_cell(CubeTopology.FACE_B, 3, 3) == CwlLoader.CELL_PUSHER_BASE + CubeTopology.DIR_D,
		"pushed pusher should land at B(4,4) pointing DOWN, got %d" % bf.get_cell(CubeTopology.FACE_B, 3, 3)
	)
	_assert(bf.find_owner_pusher(CubeTopology.FACE_B, 2, 3) == Vector3i(CubeTopology.FACE_U, 1, 0), "180° owner trace failed")


func _test_save_manager() -> void:
	var path: String = "user://test_clockwork_progress.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var sm: SaveManager = SaveManager.new(path)
	sm.set_sfx_volume(0.0)
	sm.set_animations_enabled(false)
	_assert(sm.record_challenge_clear("pm3d-01-001", 5), "first clear should be record")
	_assert(not sm.record_challenge_clear("pm3d-01-001", 6), "worse clear should not overwrite")
	_assert(sm.record_challenge_clear("pm3d-01-001", 4), "better clear should overwrite")
	sm.mark_relax_passed("01_practice", "pm3d-01-002")
	sm.save_active_session(SaveManager.MODE_CHALLENGE, "pm3d-12-001", "U12 U12")
	_assert(sm.save_to_disk() == OK, "save_to_disk failed")

	var sm2: SaveManager = SaveManager.new(path)
	_assert(is_equal_approx(sm2.get_sfx_volume(), 0.0), "sfx_volume reload mismatch")
	_assert(not sm2.get_animations_enabled(), "animations_enabled reload mismatch")
	_assert(sm2.get_best_moves("pm3d-01-001") == 4, "best moves reload mismatch")
	_assert(sm2.is_relax_passed("01_practice", "pm3d-01-002"), "relax passed reload mismatch")
	_assert(not sm2.is_relax_passed("01_practice", "pm3d-01-001"), "challenge/relax isolation failed")
	var sess: Dictionary = sm2.get_active_session()
	_assert(str(sess.get("moves", "")) == "U12 U12", "active session mismatch")

	# Replay restoration into BoardState
	var lv: Dictionary = CwlLoader.load_level_from_pack("res://levels/pm3d_packs/12_impossible.cwl", 1)
	var b: BoardState = BoardState.new()
	b.load_level(lv)
	_assert(b.replay_moves(str(sess["moves"])), "replay_moves failed")
	_assert(b.moves_count == 2, "replayed moves mismatch")

	# Saved states: append/coexist, dedup identical moves, reload, remove, clear
	_assert(sm2.get_saved_states("pm3d-01-001").is_empty(), "saved states should start empty")
	var e1: Dictionary = sm2.add_saved_state("pm3d-01-001", "U12 U12", 2, false, "draft")
	var e_dup: Dictionary = sm2.add_saved_state("pm3d-01-001", "U12 U12", 2, true, "solver", "12ms")
	_assert(not e1.is_empty() and int(e_dup["id"]) == int(e1["id"]), "identical moves should deduplicate and return existing entry")
	_assert(sm2.has_saved_state("pm3d-01-001", "U12 U12"), "has_saved_state should detect existing moves")
	_assert(sm2.get_saved_states("pm3d-01-001").size() == 1, "dedup should keep only one identical entry")
	var e2: Dictionary = sm2.add_saved_state("pm3d-01-001", "U12 F22", 2, true, "solver", "12ms")
	_assert(not e2.is_empty() and int(e2["id"]) != int(e1["id"]), "distinct moves should coexist with distinct ids")
	_assert(sm2.add_saved_state("pm3d-01-001", "  ", 1, false, "draft").is_empty(), "empty moves should be rejected")
	_assert(sm2.add_saved_state("pm3d-01-001", "U12", 0, false, "draft").is_empty(), "zero steps should be rejected")
	_assert(sm2.save_to_disk() == OK, "saved states save_to_disk failed")
	var sm3: SaveManager = SaveManager.new(path)
	var loaded_states: Array[Dictionary] = sm3.get_saved_states("pm3d-01-001")
	_assert(loaded_states.size() == 2, "saved states reload count mismatch")
	_assert(str(loaded_states[0]["source"]) == "draft" and not bool(loaded_states[0]["solved"]), "first saved state mismatch")
	_assert(str(loaded_states[1]["source"]) == "solver" and str(loaded_states[1]["meta"]) == "12ms", "second saved state mismatch")
	_assert(str(loaded_states[0]["name"]) == "", "default saved state name should be empty")
	_assert(sm3.rename_saved_state("pm3d-01-001", int(e1["id"]), "  My Route  "), "rename_saved_state should succeed")
	_assert(not sm3.rename_saved_state("pm3d-01-001", int(e1["id"]), "My Route"), "renaming to same name should return false")
	_assert(not sm3.rename_saved_state("pm3d-01-001", 9999, "Ghost"), "renaming missing id should return false")
	_assert(sm3.save_to_disk() == OK, "renamed saved state save_to_disk failed")
	var sm4: SaveManager = SaveManager.new(path)
	var renamed_states: Array[Dictionary] = sm4.get_saved_states("pm3d-01-001")
	_assert(str(renamed_states[0]["name"]) == "My Route", "renamed state should trim and persist")
	_assert(sm4.rename_saved_state("pm3d-01-001", int(e1["id"]), "   "), "clearing name should succeed")
	_assert(str(sm4.get_saved_states("pm3d-01-001")[0]["name"]) == "", "blank rename should clear custom name")
	_assert(sm4.remove_saved_state("pm3d-01-001", int(e1["id"])), "remove_saved_state should succeed")
	_assert(not sm4.remove_saved_state("pm3d-01-001", int(e1["id"])), "removing missing id should return false")
	_assert(sm4.get_saved_states("pm3d-01-001").size() == 1, "one saved state should remain after remove")
	sm4.clear_saved_states("pm3d-01-001")
	_assert(sm4.get_saved_states("pm3d-01-001").is_empty(), "clear_saved_states should empty list")

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_settings_manager() -> void:
	var path: String = "user://test_clockwork_settings.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

	var low_end: bool = OS.has_feature("android") and RenderingServer.get_current_rendering_method() == "gl_compatibility"
	var expected_shadows: String = "off" if low_end else "on"
	var expected_ambient: String = "color" if low_end else "sky"
	var sm: SaveManager = SaveManager.new(path)
	_assert(FileAccess.file_exists(path), "first launch should persist default settings")
	_assert(sm.get_shadows_mode() == expected_shadows, "device default shadows mismatch")
	_assert(sm.get_ambient_mode() == expected_ambient, "device default ambient mismatch")
	_assert(sm.get_animation_speed() == "normal", "default animation speed mismatch")
	_assert(sm.get_animations_enabled(), "default animations_enabled mismatch")
	sm.set_animations_enabled(false)
	_assert(sm.get_animation_speed() == "instant", "animations off should map to instant speed")
	_assert(not sm.get_animations_enabled(), "instant speed should disable animations")
	sm.set_animation_speed("fast")
	_assert(sm.get_animations_enabled(), "fast speed should enable animations")
	_assert(is_equal_approx(sm.get_animation_duration_scale(), 0.55), "fast duration scale mismatch")
	sm.set_master_volume(0.35)
	sm.set_sfx_volume(1.7)
	_assert(is_equal_approx(sm.get_master_volume(), 0.35), "master volume mismatch")
	_assert(is_equal_approx(sm.get_sfx_volume(), 1.0), "sfx volume clamp mismatch")
	sm.set_frame_rate_limit(-5)
	_assert(sm.get_frame_rate_limit() == 0, "negative fps limit should clamp to unlimited")
	sm.set_frame_rate_limit(144)
	sm.set_msaa("4x")
	sm.set_window_mode("maximized")
	sm.set_shadows_mode("off")
	sm.set_ambient_mode("color")
	sm.set_shadows_mode("auto")
	sm.set_ambient_mode("auto")
	sm.set_vsync_enabled(false)
	sm.set_mute_on_unfocused(false)
	sm.set_hover_highlight_enabled(false)
	sm.set_solver_algorithm("idastar")
	sm.set_solver_strategy("optimal")
	sm.set_orbit_sensitivity(9.0)
	_assert(is_equal_approx(sm.get_orbit_sensitivity(), 3.0), "sensitivity clamp mismatch")
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_Q
	var arr: Array[InputEvent] = [ev]
	sm.set_binding_events("undo", arr)
	_assert(sm.has_binding("undo") and sm.get_binding_events("undo").size() == 1, "binding store mismatch")
	_assert(sm.save_to_disk() == OK, "settings save_to_disk failed")

	var sm2: SaveManager = SaveManager.new(path)
	_assert(sm2.get_animation_speed() == "fast", "animation speed reload mismatch")
	_assert(is_equal_approx(sm2.get_master_volume(), 0.35), "master volume reload mismatch")
	_assert(sm2.get_frame_rate_limit() == 144, "fps limit reload mismatch")
	_assert(sm2.get_msaa() == "4x", "msaa reload mismatch")
	_assert(sm2.get_window_mode() == "maximized", "window mode reload mismatch")
	_assert(sm2.get_shadows_mode() == "off", "shadows reload mismatch")
	_assert(sm2.get_ambient_mode() == "color", "ambient reload mismatch")
	_assert(not sm2.get_vsync_enabled(), "vsync reload mismatch")
	_assert(not sm2.get_mute_on_unfocused(), "mute_on_unfocused reload mismatch")
	_assert(not sm2.get_hover_highlight_enabled(), "hover highlight reload mismatch")
	_assert(sm2.get_solver_algorithm() == "idastar", "solver algorithm reload mismatch")
	_assert(sm2.get_solver_strategy() == "optimal", "solver strategy reload mismatch")
	var loaded: Array[InputEvent] = sm2.get_binding_events("undo")
	_assert(
		loaded.size() == 1 and loaded[0] is InputEventKey
		and (loaded[0] as InputEventKey).physical_keycode == KEY_Q,
		"binding reload mismatch"
	)
	sm2.apply_bindings()
	var undo_events: Array[InputEvent] = InputMap.action_get_events("undo")
	_assert(
		undo_events.size() == 1 and undo_events[0] is InputEventKey
		and (undo_events[0] as InputEventKey).physical_keycode == KEY_Q,
		"apply_bindings mismatch"
	)
	sm2.reset_settings_section("gameplay")
	_assert(
		sm2.get_animation_speed() == "normal" and sm2.get_language() == "auto"
		and is_equal_approx(sm2.get_orbit_sensitivity(), 1.0) and sm2.get_hover_highlight_enabled()
		and sm2.get_solver_algorithm() == "astar" and sm2.get_solver_strategy() == "optimal",
		"gameplay reset mismatch"
	)
	sm2.reset_settings_section("audio")
	_assert(
		is_equal_approx(sm2.get_master_volume(), 1.0) and is_equal_approx(sm2.get_sfx_volume(), 1.0)
		and sm2.get_mute_on_unfocused(),
		"audio reset mismatch"
	)
	sm2.reset_settings_section("video")
	_assert(
		sm2.get_msaa() == "off" and sm2.get_vsync_enabled()
		and sm2.get_shadows_mode() == expected_shadows
		and sm2.get_ambient_mode() == expected_ambient,
		"video reset mismatch"
	)
	sm2.reset_settings_section("controls")
	_assert(not sm2.has_binding("undo"), "controls reset mismatch")
	InputMap.load_from_project_settings()

	var legacy_path: String = "user://test_clockwork_settings_legacy.cfg"
	if FileAccess.file_exists(legacy_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(legacy_path))
	var legacy_cfg := ConfigFile.new()
	legacy_cfg.set_value("settings", "shadows_mode", "auto")
	legacy_cfg.set_value("settings", "ambient_mode", "auto")
	legacy_cfg.set_value("settings", "sound_enabled", false)
	legacy_cfg.set_value("settings", "sfx_volume", 0.7)
	legacy_cfg.save(legacy_path)
	var legacy_sm: SaveManager = SaveManager.new(legacy_path)
	_assert(
		legacy_sm.get_shadows_mode() == expected_shadows
		and legacy_sm.get_ambient_mode() == expected_ambient,
		"legacy auto shadows/ambient migration mismatch"
	)
	_assert(
		is_equal_approx(legacy_sm.get_sfx_volume(), 0.0),
		"legacy sound_enabled false should migrate to zero sfx volume"
	)
	var migrated_cfg := ConfigFile.new()
	_assert(migrated_cfg.load(legacy_path) == OK, "migrated settings file reload failed")
	_assert(
		str(migrated_cfg.get_value("settings", "shadows_mode", "")) == expected_shadows
		and str(migrated_cfg.get_value("settings", "ambient_mode", "")) == expected_ambient
		and not migrated_cfg.has_section_key("settings", "sound_enabled"),
		"migrated settings were not persisted"
	)

	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if FileAccess.file_exists(legacy_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(legacy_path))


func _test_oracle_if_present() -> void:
	var oracle_path: String = "res://tests/pm3d_oracle_traces.json"
	if not FileAccess.file_exists(oracle_path):
		return
	var text: String = FileAccess.get_file_as_string(oracle_path)
	var data: Variant = JSON.parse_string(text)
	if not (data is Array):
		_assert(false, "oracle JSON invalid")
		return

	var traces: Array = data
	var step_count: int = 0
	var pack_cache: Dictionary = {}

	for entry in traces:
		var pack_file: String = "res://levels/pm3d_packs/%s.cwl" % str(entry["pack"])
		if not pack_cache.has(pack_file):
			pack_cache[pack_file] = CwlLoader.load_pack_file(pack_file)
		var pack_levels: Array = pack_cache[pack_file]
		var idx: int = int(entry["index"]) - 1
		var lv: Dictionary = pack_levels[idx]
		var b: BoardState = BoardState.new()
		_assert(b.load_level(lv), "oracle load failed for %s #%d" % [entry["pack"], idx + 1])

		for step_data in entry["steps"]:
			var head: Array = step_data["head"]
			var ev: Dictionary = b.apply_move(int(head[0]), int(head[1]), int(head[2]))
			var expected_ok: bool = bool(step_data["ok"])
			_assert(bool(ev.get("ok", false)) == expected_ok,
				"oracle ok mismatch %s#%d step %d: got %s expected %s" % [entry["pack"], idx + 1, step_count, ev.get("ok", false), expected_ok])
			if expected_ok:
				var exp_cells: Array = step_data["cells"]
				var ok_cells: bool = true
				for f in [CubeTopology.FACE_U, CubeTopology.FACE_F, CubeTopology.FACE_R]:
					for r in 4:
						for c in 4:
							var k: int = (f * 4 + r) * 4 + c
							var got_v: int = b.get_cell(f, r, c)
							var exp_v: int = int(exp_cells[k])
							if got_v != exp_v:
								ok_cells = false
								_assert(false,
									"oracle cell mismatch %s#%d step %d at (%d,%d,%d): got %d expected %d" % [
										entry["pack"], idx + 1, step_count, f, r, c, got_v, exp_v
									])
								break
						if not ok_cells:
							break
					if not ok_cells:
						break
				_assert(b.is_solved() == bool(step_data["solved"]),
					"oracle solved mismatch %s#%d step %d" % [entry["pack"], idx + 1, step_count])
			step_count += 1
	print("Oracle differential check complete: %d traces, %d steps" % [traces.size(), step_count])
