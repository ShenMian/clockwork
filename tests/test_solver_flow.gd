extends SceneTree
## Headless verification for the solver panel and solve-to-autoplay flow.
## Run: godot --headless --path . --script res://tests/test_solver_flow.gd --quit

const OutlineLayer = preload("res://src/view/outline_layer.gd")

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
	_test_waypoint_parser()
	await _test_panel()
	await _test_controller_flow()
	if _failures == 0:
		print("SOLVER FLOW TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("SOLVER FLOW TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _test_waypoint_parser() -> void:
	var crate := Vector3i(CubeTopology.FACE_F, 0, 1)
	var restorable_target := Vector3i(CubeTopology.FACE_F, 0, 3)
	var mutating_target := Vector3i(CubeTopology.FACE_U, 1, 2)
	var push_move := Vector3i(CubeTopology.FACE_F, 0, 0)
	var second_move := Vector3i(CubeTopology.FACE_U, 0, 1)
	var restorable: Array = [
		{"cell": restorable_target, "moves": [push_move], "trajectory": [crate, Vector3i(CubeTopology.FACE_F, 0, 2), restorable_target]},
		{"cell": crate, "moves": [push_move]},
		{"cell": "bad", "moves": [push_move]},
		{"cell": Vector3i(CubeTopology.FACE_F, 1, 1), "moves": []},
		{"cell": Vector3i(CubeTopology.FACE_F, 1, 2), "moves": ["not-a-move"]},
		{"cell": Vector3i(CubeTopology.FACE_F, 1, 3), "moves": "not-an-array"},
		42,
	]
	var mutating: Array = [
		{
			"cell": mutating_target,
			"moves": [push_move, second_move],
			"trajectory": [crate],
		},
		{"cell": Vector3i(CubeTopology.FACE_R, 0, 0), "moves": [second_move]},
	]
	var parsed: Dictionary = WaypointParser.parse(restorable, mutating, crate)
	var restorable_cells: Array[Vector3i] = parsed["restorable"]
	var mutating_cells: Array[Vector3i] = parsed["mutating"]
	var moves: Dictionary = parsed["moves"]
	var trajectories: Dictionary = parsed["trajectories"]
	_assert(restorable_cells == [restorable_target], "parser should drop invalid restorable entries")
	_assert(mutating_cells.size() == 2 and mutating_cells[0] == mutating_target,
		"parser should keep valid mutating cells in order")
	_assert(moves.get(restorable_target, []) == [push_move], "parser should type restorable moves")
	_assert(moves.get(mutating_target, []) == [push_move, second_move],
		"parser should keep full mutating move sequence")
	_assert(
		trajectories.get(restorable_target, []).size() == 3,
		"parser should keep a full restorable trajectory"
	)
	_assert(not trajectories.has(mutating_target), "parser should ignore one-cell trajectory")
	_assert(trajectories.size() == 1, "parser should not retain invalid trajectories")


func _test_panel() -> void:
	var save := SaveManager.new("user://test_solver_flow_options.cfg")
	save.set_solver_algorithm("idastar")
	save.set_solver_strategy("quick")
	var options: Dictionary = AlgorithmBridge.solve_options(save)
	_assert(options == {"algorithm": 2, "strategy": 1}, "solver options should encode saved mode")
	_assert(AlgorithmBridge.algorithm_label_key(options) == "UI_ALGO_IDASTAR",
		"solver algorithm label key")
	_assert(AlgorithmBridge.strategy_label_key(options) == "UI_STRATEGY_QUICK",
		"solver strategy label key")
	var move := Vector3i(CubeTopology.FACE_F, 0, 0)
	_assert(
		AlgorithmBridge.poll_outcome({"state": "running", "expanded": 7, "generated": 9}).get("status")
			== "SEARCHING",
		"running poll should map to searching"
	)
	var solved_poll: Dictionary = AlgorithmBridge.poll_outcome({
		"state": "done", "ok": true, "moves": [move, "bad"], "solution": "F00", "expanded": 3
	})
	_assert(
		solved_poll.get("status") == "SOLVED" and solved_poll.get("moves") == [move]
			and solved_poll.get("solution") == "F00",
		"solved poll should expose typed moves"
	)
	_assert(
		AlgorithmBridge.poll_outcome({"state": "done", "ok": false, "error": "no_solution"}).get("status")
			== "NO_SOLUTION",
		"no solution should map to no_solution status"
	)
	_assert(
		AlgorithmBridge.poll_outcome({"state": "done", "ok": false, "error": "limit_exceeded"}).get("status")
			== "LIMIT_EXCEEDED",
		"limit exceeded should map to limit_exceeded status"
	)
	_assert(
		AlgorithmBridge.poll_outcome({"state": "done", "ok": false, "error": "interrupted"}).get("status")
			== "IDLE",
		"interrupted solve should map to idle status"
	)
	_assert(
		AlgorithmBridge.poll_outcome({"state": "done", "ok": false, "error": "weird"}).get("status")
			== "ERROR",
		"unknown solve error should map to error status"
	)
	_assert(AlgorithmBridge.poll_outcome({"state": "idle"}).get("status") == "IDLE",
		"idle poll should map to idle status")

	_assert(SolverPanel.format_count(999) == "999", "format_count small")
	_assert(SolverPanel.format_count(1500) == "1.5k", "format_count thousands")
	_assert(SolverPanel.format_duration(0.25) == "250ms", "format_duration millis")
	_assert(not SolverPanel.format_duration(2.5).is_empty(), "format_duration seconds")

	var scene: PackedScene = load("res://scenes/ui/solver_panel.tscn")
	var panel: SolverPanel = scene.instantiate() as SolverPanel
	get_root().add_child(panel)
	await process_frame
	_assert(not panel.visible, "solver panel should start hidden")
	_assert(panel.status == "IDLE", "solver panel should start idle")
	panel.open("UI_ALGO_ASTAR", "UI_STRATEGY_OPTIMAL")
	_assert(panel.visible and panel.status == "SEARCHING", "solver panel should show searching")
	panel.update_stats(1234, 4321)
	_assert(panel._expanded == 1234 and panel._generated == 4321, "solver stats update")
	panel.finish("SOLVED")
	_assert(panel.status == "SOLVED", "solver panel should show solved")
	panel.suspend()
	_assert(not panel.visible, "suspend should hide open panel")
	panel.resume()
	_assert(panel.visible, "resume should restore open panel")
	panel.update_layout(Vector2(1152, 648))
	await process_frame
	var start_pos: Vector2 = panel.global_position
	var close_btn: Button = panel.get_node("%CloseButton") as Button
	var close_pt: Vector2 = close_btn.global_position + close_btn.size * 0.5
	var mb_down := InputEventMouseButton.new()
	mb_down.button_index = MOUSE_BUTTON_LEFT
	mb_down.pressed = true
	mb_down.position = close_pt
	panel.call("_input", mb_down)
	_assert(not panel._dragging, "pressing CloseButton inside header must not start drag")
	var mb_up := InputEventMouseButton.new()
	mb_up.button_index = MOUSE_BUTTON_LEFT
	mb_up.pressed = false
	mb_up.position = close_pt
	panel.call("_input", mb_up)
	var title_lbl: Label = panel.get_node("%TitleLabel") as Label
	var drag_pt: Vector2 = title_lbl.global_position + Vector2(12, 8)
	mb_down.position = drag_pt
	panel.call("_input", mb_down)
	var mm := InputEventMouseMotion.new()
	mm.position = drag_pt + Vector2(-80, 40)
	panel.call("_input", mm)
	mb_up.position = mm.position
	panel.call("_input", mb_up)
	await process_frame
	_assert(panel.is_floating() and panel.global_position.is_equal_approx(start_pos + Vector2(-80, 40)),
		"dragging SolverPanel header should detach anchors and move panel")
	var resize_pos: Vector2 = panel.global_position
	var resize_sz: Vector2 = panel.size
	var grip_pt: Vector2 = panel.global_position + panel.size - Vector2(4, 4)
	mb_down.position = grip_pt
	panel.call("_input", mb_down)
	mm.position = grip_pt + Vector2(60, 40)
	panel.call("_input", mm)
	mb_up.position = mm.position
	panel.call("_input", mb_up)
	await process_frame
	_assert(panel.global_position.is_equal_approx(resize_pos),
		"resizing SolverPanel from bottom-right must keep top-left pinned")
	_assert(is_equal_approx(panel.size.x, resize_sz.x + 60.0) and is_equal_approx(panel.size.y, resize_sz.y + 40.0),
		"resizing SolverPanel from bottom-right should update width and height")
	panel.update_layout(Vector2(1152, 648))
	await process_frame
	_assert(panel.global_position.is_equal_approx(resize_pos),
		"update_layout should preserve floating SolverPanel position")
	panel.close()
	_assert(not panel.visible, "close should hide panel")
	get_root().remove_child(panel)
	panel.free()


func _test_controller_flow() -> void:
	var path: String = "user://test_clockwork_solver_flow.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var sm: SaveManager = SaveManager.new(path)
	sm.set_sfx_volume(0.0)
	sm.set_animation_speed("instant")
	sm.set_solver_algorithm("astar")
	sm.set_solver_strategy("optimal")

	var main_scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = main_scene.instantiate()
	main.set("_save", sm)
	get_root().add_child(main)
	await process_frame
	main.call("_show_screen", 2)
	await process_frame
	var loaded_board: BoardState = main.get("_board")
	_assert(not loaded_board.level_id.is_empty(), "main should load a level")

	main.call("_on_solve_pressed")
	_assert(bool(main.get("_solver_running")), "solve button should start the solver")
	var pb_entered: bool = false
	for _i in 600:
		if bool(main.get("_playback_active")):
			pb_entered = true
			break
		await process_frame
	_assert(pb_entered, "solver completion should automatically enter playback mode")
	_assert(not bool(main.get("_pb_playing")) and int(main.get("_pb_step")) == 0,
		"playback mode should default to paused at step 0")
	_assert(not bool(main.get("_solver_running")), "solver should stop after completion")
	_assert(not bool(main.get("_victory_shown")), "solver playback must not trigger victory overlay")
	var panel: SolverPanel = main.get_node("UI/SolverPanel") as SolverPanel
	_assert(panel.visible and panel.status == "SOLVED", "SolverPanel should stay open showing SOLVED after solver finishes")
	var board: BoardState = main.get("_board")
	var saved_after_solve: Array[Dictionary] = sm.get_saved_states(board.level_id)
	_assert(
		saved_after_solve.size() == 1 and str(saved_after_solve[0]["source"]) == "solver"
			and bool(saved_after_solve[0]["solved"]),
		"solver should save its solution automatically"
	)
	main.call("_on_pb_play_pause")
	var pb_done: bool = false
	for _i in 600:
		if not bool(main.get("_pb_playing")) and int(main.get("_pb_step")) == int(main.get("_pb_total")):
			pb_done = true
			break
		await process_frame
	_assert(pb_done, "pressing play should advance solver playback to the final step")
	_assert(board.is_solved(), "board should show solved state at end of playback")
	main.call("_exit_playback")
	await process_frame
	_assert(not bool(main.get("_playback_active")) and not board.is_solved(), "exiting playback should restore pre-solve board")

	main.call("_step_level", 1)
	await process_frame
	main.call("_on_solve_pressed")
	_assert(bool(main.get("_solver_running")), "second solve should start")
	main.call("_on_solve_pressed")
	await process_frame
	_assert(not bool(main.get("_solver_running")), "second press should cancel the solver")
	_assert(panel.status == "IDLE", "cancelled solve should show idle")

	main.call("_on_solve_pressed")
	main.call("_on_solve_pressed")
	_assert(not bool(main.get("_solver_running")), "cancelled solve should stop before restart")
	main.call("_on_solve_pressed")
	_assert(bool(main.get("_solver_running")), "restart immediately after cancel should run")
	var entered_after_restart: bool = false
	for _i in 600:
		if bool(main.get("_playback_active")):
			entered_after_restart = true
			break
		await process_frame
	_assert(entered_after_restart and not bool(main.get("_pb_playing")),
		"restarted solve should finish and enter paused playback mode")
	main.call("_exit_playback")
	await process_frame

	# Solving from a mid-game state (after 1 move) must prepend prefix and still enter playback
	var mid_fixture: Dictionary = _practice_level_and_moves()
	board.load_level(mid_fixture["lv"])
	(main.get("_board_view") as BoardView3D).bind_board(board)
	var mid_first: Vector3i = (mid_fixture["moves"] as Array)[0]
	board.apply_move(mid_first.x, mid_first.y, mid_first.z)
	sm.clear_saved_states(board.level_id)
	main.call("_on_solve_pressed")
	var mid_entered: bool = false
	for _i in 600:
		if bool(main.get("_playback_active")):
			mid_entered = true
			break
		await process_frame
	_assert(mid_entered, "solving from mid-game state must enter playback mode with full move sequence")
	var mid_saved: Array[Dictionary] = sm.get_saved_states(board.level_id)
	_assert(mid_saved.size() == 1 and int(mid_saved[0]["steps"]) == 4,
		"mid-game solve should save complete sequence from initial state")
	main.call("_exit_playback")
	await process_frame
	_assert(board.moves_count == 1, "exiting mid-game solver playback should restore the 1-move board")

	main.call("_step_level", 1)
	await process_frame
	var switched_board: BoardState = main.get("_board") as BoardState
	var switched_level_id: String = switched_board.level_id
	main.call("_on_solve_pressed")
	_assert(bool(main.get("_solver_running")), "solve should start before switching levels")
	main.call("_step_level", 1)
	await process_frame
	for _i in 5:
		await process_frame
	_assert(switched_board.level_id != switched_level_id, "level switch should load a new board")
	_assert(
		not bool(main.get("_solver_running")) and not bool(main.get("_solver_autoplay"))
			and not bool(main.get("_playback_active")) and not switched_board.is_solved(),
		"switching levels while solving must not apply the old result"
	)

	await _test_hud_more_menu(main)
	await _test_state_panel_and_playback(main, sm)
	await _test_dead_crate_feedback(main, sm)
	await _test_crate_waypoints_flow(main)
	await _test_autoplay_playback(main, sm)

	get_root().remove_child(main)
	main.free()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_state_panel_and_playback(main: Node, sm: SaveManager) -> void:
	var hud: Control = main.get_node("UI/Hud") as Control
	var more_menu: PanelContainer = hud.get_node("SafeMargin/OverlayRoot/MoreMenu") as PanelContainer
	var btn_more: Button = hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnMore") as Button
	var btn_states: Button = more_menu.get_node("VBox/BtnStates") as Button
	var toolbar: PanelContainer = hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel") as PanelContainer
	var pb_panel: PanelContainer = hud.get_node("SafeMargin/OverlayRoot/PlaybackPanel") as PanelContainer
	var state_panel: StatePanel = main.get_node("UI/StatePanel") as StatePanel
	var board: BoardState = main.get("_board") as BoardState

	var fixture: Dictionary = _practice_level_and_moves()
	var lv: Dictionary = fixture["lv"]
	var moves: Array = fixture["moves"]
	board.load_level(lv)
	(main.get("_board_view") as BoardView3D).bind_board(board)
	main.set("_victory_shown", false)
	sm.clear_saved_states(board.level_id)
	main.call("_refresh_state_panel")
	main.call("_update_hud")

	# Make 1 move -> save draft -> save same draft again (deduplicated)
	var first_mv: Vector3i = moves[0]
	board.apply_move(first_mv.x, first_mv.y, first_mv.z)
	main.call("_persist_session")
	main.call("_update_hud")
	btn_more.pressed.emit()
	await process_frame
	btn_states.pressed.emit()
	await process_frame
	_assert(state_panel.visible and state_panel.is_open(), "BtnStates should open StatePanel")
	var save_btn: Button = state_panel.get_node("%SaveCurrentButton") as Button
	_assert(not save_btn.disabled, "SaveCurrentButton should enable after moving")
	save_btn.pressed.emit()
	save_btn.pressed.emit()
	await process_frame
	var saved: Array[Dictionary] = sm.get_saved_states(board.level_id)
	_assert(saved.size() == 1 and not bool(saved[0]["solved"]), "saving identical draft twice should deduplicate to 1 entry")

	# Reset board, load saved draft, verify restored
	main.call("_do_reset")
	await process_frame
	_assert(board.moves_count == 0, "reset should bring board back to 0 moves")
	main.call("_on_state_load_requested", saved[0])
	await process_frame
	_assert(board.moves_count == 1, "loading draft should restore board to 1 move")

	# Save full solved sequence manually, play back from in-progress draft (1 move), verify seek & restore
	var full_str: String = CubeTopology.format_moves(
		[moves[0], moves[1], moves[2], moves[3]], board.size
	)
	var full_entry: Dictionary = sm.add_saved_state(board.level_id, full_str, 4, true, "solver", "9ms")
	main.call("_refresh_state_panel")
	main.call("_on_state_play_requested", full_entry)
	await process_frame
	_assert(bool(main.get("_playback_active")) and pb_panel.visible and not toolbar.visible,
		"playing entry should swap ToolbarPanel for PlaybackPanel")
	var pb_hbox: HBoxContainer = pb_panel.get_node("VBox/HBox") as HBoxContainer
	var btn_end: Button = pb_hbox.get_node("BtnPbEnd") as Button
	var btn_prev: Button = pb_hbox.get_node("BtnPbPrev") as Button
	var btn_start: Button = pb_hbox.get_node("BtnPbStart") as Button
	var pb_step_lbl: Label = pb_hbox.get_node("PbStepLabel") as Label
	_assert(not bool(main.get("_pb_playing")) and pb_step_lbl.text == "0 / 4",
		"manual state playback should start paused at 0 / 4")
	btn_end.pressed.emit()
	await process_frame
	_assert(board.is_solved() and pb_step_lbl.text == "4 / 4" and not bool(main.get("_victory_shown")),
		"jumping to playback end should show solved board without victory overlay")
	btn_prev.pressed.emit()
	await process_frame
	_assert(not board.is_solved() and pb_step_lbl.text == "3 / 4", "prev step should rewind to 3 / 4")
	btn_start.pressed.emit()
	await process_frame
	_assert(board.moves_count == 0 and pb_step_lbl.text == "0 / 4", "start button should rewind to 0 / 4")
	var esc_ev := InputEventAction.new()
	esc_ev.action = &"open_menu"
	esc_ev.pressed = true
	main.call("_input", esc_ev)
	await process_frame
	_assert(not bool(main.get("_playback_active")) and toolbar.visible and not pb_panel.visible,
		"Esc should exit playback and restore ToolbarPanel")
	_assert(board.moves_count == 1 and not board.is_solved(),
		"exiting playback should restore player's 1-move draft without overwriting session")

	# Delete saved state removes it from SaveManager
	main.call("_on_state_delete_requested", int(full_entry["id"]))
	await process_frame
	_assert(sm.get_saved_states(board.level_id).size() == 1, "delete should remove entry from SaveManager")

	# Double-click state name to rename inline (no-op, commit, Esc cancel, playback sync, clear)
	var list_box: VBoxContainer = state_panel.get_node("%ListBox") as VBoxContainer
	var first_card: PanelContainer = list_box.get_child(1) as PanelContainer
	var first_row: HBoxContainer = first_card.get_child(0) as HBoxContainer
	var first_title: Label = first_row.get_child(0) as Label
	var draft_id: int = int(saved[0]["id"])
	var dbl := InputEventMouseButton.new()
	dbl.button_index = MOUSE_BUTTON_LEFT
	dbl.pressed = true
	dbl.double_click = true
	first_title.gui_input.emit(dbl)
	await process_frame
	_assert(state_panel.is_editing(), "double-clicking state title should enter inline edit mode")
	var edit_card: PanelContainer = list_box.get_child(1) as PanelContainer
	var edit_row: HBoxContainer = edit_card.get_child(0) as HBoxContainer
	var edit_box: LineEdit = edit_row.get_child(0) as LineEdit
	var edit_meta: Label = edit_row.get_child(1) as Label
	_assert(edit_box != null and not edit_meta.visible, "inline edit should replace title with LineEdit and hide step count")

	# Submitting unchanged default label must NOT freeze it as a custom name
	edit_box.text_submitted.emit(edit_box.text)
	await process_frame
	_assert(not state_panel.is_editing(), "submitting edit should exit edit mode")
	_assert(str(sm.get_saved_states(board.level_id)[0]["name"]) == "", "unchanged default label should remain unnamed")

	# Start editing via double-click again, type new name, press Esc -> cancelled
	var title_retry: Label = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as Label
	title_retry.gui_input.emit(dbl)
	await process_frame
	var edit_esc: LineEdit = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as LineEdit
	edit_esc.text = "Should Cancel"
	var esc_rename := InputEventAction.new()
	esc_rename.action = &"open_menu"
	esc_rename.pressed = true
	main.call("_input", esc_rename)
	await process_frame
	_assert(not state_panel.is_editing(), "Esc should cancel inline rename")
	_assert(str(sm.get_saved_states(board.level_id)[0]["name"]) == "", "Esc cancel must not save new name")

	# Rename while playing should update both SaveManager and playback status bar
	main.call("_on_state_play_requested", sm.get_saved_states(board.level_id)[0])
	await process_frame
	var title_play: Label = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as Label
	title_play.gui_input.emit(dbl)
	await process_frame
	var edit_ok: LineEdit = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as LineEdit
	edit_ok.text = "  Best Opening  "
	edit_ok.text_submitted.emit(edit_ok.text)
	await process_frame
	var after_rename: Array[Dictionary] = sm.get_saved_states(board.level_id)
	_assert(str(after_rename[0]["name"]) == "Best Opening" and int(after_rename[0]["id"]) == draft_id,
		"submitting inline edit should persist trimmed custom name")
	var pb_status_lbl: Label = hud.get_node("SafeMargin/OverlayRoot/TopLeft/Info/StatusLabel") as Label
	_assert(pb_status_lbl.text.contains("Best Opening"), "renaming actively playing state should update playback status")
	# Esc during rename while in playback must cancel rename without exiting playback
	var title_in_pb: Label = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as Label
	title_in_pb.gui_input.emit(dbl)
	await process_frame
	main.call("_input", esc_rename)
	await process_frame
	_assert(not state_panel.is_editing() and bool(main.get("_playback_active")),
		"Esc during rename in playback should cancel rename without exiting playback")
	# Clearing name restores default label
	var title_clear: Label = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as Label
	title_clear.gui_input.emit(dbl)
	await process_frame
	var edit_clear: LineEdit = ((list_box.get_child(1) as PanelContainer).get_child(0) as HBoxContainer).get_child(0) as LineEdit
	edit_clear.text = "   "
	edit_clear.text_submitted.emit(edit_clear.text)
	await process_frame
	_assert(str(sm.get_saved_states(board.level_id)[0]["name"]) == "", "clearing inline edit should restore default unnamed state")
	main.call("_exit_playback")
	await process_frame

	# Import from text (strict validation + solved/draft detection + dedup)
	var imp_empty: Dictionary = main.call("_import_state_text", "   ")
	_assert(imp_empty.is_empty(), "empty clipboard import should be rejected")
	var imp_bad: Dictionary = main.call("_import_state_text", "not_a_move " + full_str)
	_assert(imp_bad.is_empty(), "mixed invalid token import should be rejected")
	var imp_illegal: Dictionary = main.call("_import_state_text", "F11 F11")
	_assert(imp_illegal.is_empty() or sm.get_saved_states(board.level_id).size() <= 2, "import should validate legality cleanly")
	var imp_ok: Dictionary = main.call("_import_state_text", full_str.to_lower().replace(" ", "  "))
	_assert(not imp_ok.is_empty() and bool(imp_ok.get("solved", false)) and int(imp_ok.get("steps", 0)) == 4,
		"valid lowercase/extra-space solution should import as solved canonical state")
	_assert(str(imp_ok.get("moves", "")) == full_str, "imported moves should be normalized")
	var count_before_dup: int = sm.get_saved_states(board.level_id).size()
	var imp_dup: Dictionary = main.call("_import_state_text", full_str)
	_assert(int(imp_dup.get("id", -1)) == int(imp_ok.get("id", -2)) and sm.get_saved_states(board.level_id).size() == count_before_dup,
		"importing identical solution should deduplicate")
	var draft_tok: String = CubeTopology.format_move(first_mv.x, first_mv.y, first_mv.z, board.size)
	var imp_draft: Dictionary = main.call("_import_state_text", draft_tok)
	_assert(int(imp_draft.get("id", -1)) == int(saved[0]["id"]) and sm.get_saved_states(board.level_id).size() == count_before_dup,
		"importing existing draft sequence should deduplicate")
	var copy_btn_present: bool = state_panel.get_node_or_null("%ImportButton") != null
	_assert(copy_btn_present, "StatePanel should include ImportButton")

	# Dragging and bottom-right resizing on StatePanel
	var sp_scroll: ScrollContainer = state_panel.get_node("%ListScroll") as ScrollContainer
	var sp_scroll_h0: float = sp_scroll.size.y
	var sp_pos0: Vector2 = state_panel.global_position
	var sp_title: Label = state_panel.get_node("%TitleLabel") as Label
	var sp_drag_pt: Vector2 = sp_title.global_position + Vector2(12, 8)
	var sp_down := InputEventMouseButton.new()
	sp_down.button_index = MOUSE_BUTTON_LEFT
	sp_down.pressed = true
	sp_down.position = sp_drag_pt
	state_panel.call("_input", sp_down)
	var sp_mm := InputEventMouseMotion.new()
	sp_mm.position = sp_drag_pt + Vector2(-90, 60)
	state_panel.call("_input", sp_mm)
	var sp_up := InputEventMouseButton.new()
	sp_up.button_index = MOUSE_BUTTON_LEFT
	sp_up.pressed = false
	sp_up.position = sp_mm.position
	state_panel.call("_input", sp_up)
	await process_frame
	_assert(state_panel.is_floating() and state_panel.global_position.is_equal_approx(sp_pos0 + Vector2(-90, 60)),
		"dragging StatePanel header should move panel")
	var sp_pos_before_resize: Vector2 = state_panel.global_position
	var sp_grip_pt: Vector2 = state_panel.global_position + state_panel.size - Vector2(4, 4)
	sp_down.position = sp_grip_pt
	state_panel.call("_input", sp_down)
	sp_mm.position = sp_grip_pt + Vector2(50, 80)
	state_panel.call("_input", sp_mm)
	sp_up.position = sp_mm.position
	state_panel.call("_input", sp_up)
	await process_frame
	_assert(state_panel.global_position.is_equal_approx(sp_pos_before_resize),
		"resizing StatePanel from bottom-right must keep top-left pinned")
	_assert(sp_scroll.size.y > sp_scroll_h0 + 70.0,
		"resizing StatePanel taller should expand ListScroll vertically")

	state_panel.close()
	sm.clear_saved_states(board.level_id)


func _test_hud_more_menu(main: Node) -> void:
	var hud: Control = main.get_node("UI/Hud") as Control
	var toolbar_hbox: HBoxContainer = hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox") as HBoxContainer
	var more_menu: PanelContainer = hud.get_node("SafeMargin/OverlayRoot/MoreMenu") as PanelContainer
	var backdrop: Control = hud.get_node("MoreBackdrop") as Control
	var btn_more: Button = toolbar_hbox.get_node_or_null("BtnMore") as Button
	var btn_solve_old: Node = toolbar_hbox.get_node_or_null("BtnSolve")
	var btn_redo_all: Button = more_menu.get_node_or_null("VBox/BtnRedoAll") as Button
	var btn_solve: Button = more_menu.get_node_or_null("VBox/BtnSolve") as Button
	var rig: OrbitCameraRig = main.get("_camera_rig") as OrbitCameraRig

	_assert(btn_more != null, "toolbar should contain BtnMore")
	_assert(btn_solve_old == null, "BtnSolve should be moved out of ToolbarPanel/HBox")
	_assert(btn_redo_all != null, "MoreMenu/VBox should contain BtnRedoAll")
	_assert(btn_solve != null, "MoreMenu/VBox should contain BtnSolve")
	_assert(not more_menu.visible and not backdrop.visible, "MoreMenu should start closed")
	_assert(not btn_more.button_pressed, "BtnMore should start unpressed")

	# Opening via BtnMore shows menu + backdrop and pauses camera interaction
	btn_more.pressed.emit()
	await process_frame
	_assert(more_menu.visible and backdrop.visible, "pressing BtnMore should open MoreMenu and backdrop")
	_assert(btn_more.button_pressed, "BtnMore should reflect open state")
	_assert(not rig.interaction_enabled, "camera interaction should pause while MoreMenu is open")
	var toolbar: PanelContainer = hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel") as PanelContainer
	var tb_mat: ShaderMaterial = toolbar.material as ShaderMaterial
	var mm_mat: ShaderMaterial = more_menu.material as ShaderMaterial
	_assert(
		is_equal_approx(float(mm_mat.get_shader_parameter("tint_amount")), float(tb_mat.get_shader_parameter("tint_amount")))
			and mm_mat.get_shader_parameter("tint_color") == tb_mat.get_shader_parameter("tint_color")
			and mm_mat.get_shader_parameter("border_color") == tb_mat.get_shader_parameter("border_color"),
		"MoreMenu glass color and border should match ToolbarPanel"
	)
	_assert(
		not btn_redo_all.expand_icon and btn_redo_all.icon != null and btn_redo_all.size.x >= 70.0,
		"BtnRedoAll should reserve width for its icon (size=%.1fx%.1f)" % [btn_redo_all.size.x, btn_redo_all.size.y]
	)
	_assert(
		not btn_solve.expand_icon and btn_solve.icon != null and btn_solve.size.x >= 70.0,
		"BtnSolve should reserve width for its icon (size=%.1fx%.1f)" % [btn_solve.size.x, btn_solve.size.y]
	)
	_assert(more_menu.size.x <= 140.0, "MoreMenu should shrink-wrap compactly around its items (got %.1f)" % more_menu.size.x)

	# Pressing BtnMore again closes it and restores camera interaction
	btn_more.pressed.emit()
	await process_frame
	_assert(not more_menu.visible and not backdrop.visible, "pressing BtnMore again should close MoreMenu")
	_assert(not btn_more.button_pressed, "BtnMore should reflect closed state")
	_assert(rig.interaction_enabled, "camera interaction should resume when MoreMenu closes")

	# Backdrop left-click dismisses menu
	btn_more.pressed.emit()
	await process_frame
	var click_ev := InputEventMouseButton.new()
	click_ev.button_index = MOUSE_BUTTON_LEFT
	click_ev.pressed = true
	backdrop.gui_input.emit(click_ev)
	await process_frame
	_assert(not more_menu.visible and not backdrop.visible, "clicking MoreBackdrop should close MoreMenu")

	# open_menu (Esc) closes MoreMenu without leaving gameplay
	btn_more.pressed.emit()
	await process_frame
	var esc_ev := InputEventAction.new()
	esc_ev.action = &"open_menu"
	esc_ev.pressed = true
	main.call("_input", esc_ev)
	await process_frame
	_assert(not more_menu.visible and hud.visible, "Esc should close MoreMenu while staying in gameplay")

	# Clicking BtnSolve inside MoreMenu closes menu and starts solver
	var board: BoardState = main.get("_board") as BoardState
	main.call("_do_reset")
	await process_frame
	btn_more.pressed.emit()
	await process_frame
	btn_solve.pressed.emit()
	_assert(not more_menu.visible, "clicking BtnSolve should close MoreMenu")
	_assert(bool(main.get("_solver_running")), "clicking BtnSolve in MoreMenu should start solver")
	_assert(btn_solve.text == main.tr("UI_HUD_SOLVE_CANCEL"), "BtnSolve label should switch to Stop Solver while busy")
	main.call("_stop_solver")
	await process_frame
	_assert(btn_solve.text == main.tr("UI_HUD_SOLVE"), "BtnSolve label should restore after stop")
	_assert(not board.is_solved(), "stopping solver should leave level unsolved")
	main.call("_do_reset")
	await process_frame

	# Toolbar BtnUndoAll rewinds to start without clearing redo history
	var btn_undo_all: Button = hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnUndoAll") as Button
	var btn_redo: Button = hud.get_node("SafeMargin/OverlayRoot/ToolbarPanel/HBox/BtnRedo") as Button
	_assert(btn_undo_all != null and btn_undo_all.disabled, "BtnUndoAll should be disabled at start")
	var mv_cell := Vector3i(-1, -1, -1)
	for f in 6:
		for r in board.size:
			for c in board.size:
				if BoardState.is_pusher_value(board.get_cell(f, r, c)):
					var ev: Dictionary = board.apply_move(f, r, c)
					if bool(ev.get("ok", false)):
						mv_cell = Vector3i(f, r, c)
						break
			if mv_cell.x >= 0:
				break
		if mv_cell.x >= 0:
			break
	if mv_cell.x >= 0:
		board.apply_move(mv_cell.x, mv_cell.y, mv_cell.z)
		main.call("_update_hud")
		_assert(not btn_undo_all.disabled, "BtnUndoAll should enable after moves")
		_assert(btn_redo_all.disabled, "BtnRedoAll should stay disabled at latest move")
		btn_undo_all.pressed.emit()
		await process_frame
		_assert(
			board.moves_count == 0 and board.can_redo()
			and btn_undo_all.disabled and not btn_redo.disabled and not btn_redo_all.disabled,
			"BtnUndoAll should rewind to start and preserve redo history"
		)
		btn_more.pressed.emit()
		await process_frame
		btn_redo_all.pressed.emit()
		await process_frame
		_assert(not more_menu.visible, "clicking BtnRedoAll should close MoreMenu")
		_assert(
			board.moves_count == 2 and not board.can_redo()
			and not btn_undo_all.disabled and btn_redo.disabled and btn_redo_all.disabled,
			"BtnRedoAll should restore all undone moves and disable redo buttons"
		)
		main.call("_do_reset")
		await process_frame


func _get_overlay_material(node: Node) -> Material:
	if node is MeshInstance3D and (node as MeshInstance3D).material_overlay != null:
		return (node as MeshInstance3D).material_overlay
	for child in node.get_children():
		var mat: Material = _get_overlay_material(child)
		if mat != null:
			return mat
	return null


func _has_overlay_material(node: Node) -> bool:
	return _get_overlay_material(node) != null


func _test_dead_crate_feedback(main: Node, _sm: SaveManager) -> void:
	var bridge := AlgorithmBridge.new()
	_assert(bridge.available, "dead-crate feedback test needs the bridge")
	if not bridge.available:
		return
	var dead_cwl: String = """
format = "cwl/1"
id = "dead-feedback"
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
	_assert(bool(parsed.get("ok", false)), "dead feedback level should parse")
	var board: BoardState = main.get("_board") as BoardState
	_assert(board.load_level(parsed), "dead feedback level should load")
	var view: BoardView3D = main.get("_board_view") as BoardView3D
	view.bind_board(board)
	var crate_idx: int = CubeTopology.cell_index(CubeTopology.FACE_F, 1, 1, board.size)
	var entities: Dictionary = view.get("_entity_nodes") as Dictionary
	var dead_crate: Node3D = entities.get(crate_idx) as Node3D
	_assert(
		dead_crate != null and _has_overlay_material(dead_crate),
		"dead crate should render the hazard overlay shader"
	)

	var live: Dictionary = bridge.parse_level("""
format = "cwl/1"
id = "live-feedback"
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
""")
	_assert(board.load_level(live), "live feedback level should load")
	view.bind_board(board)
	main.call("_update_hud")
	var live_idx: int = CubeTopology.cell_index(CubeTopology.FACE_F, 0, 1, board.size)
	var live_entities: Dictionary = view.get("_entity_nodes") as Dictionary
	var live_crate: Node3D = live_entities.get(live_idx) as Node3D
	_assert(
		live_crate != null and not _has_overlay_material(live_crate),
		"pooled crate should clear the hazard overlay"
	)
	var deadlock_label: Node = main.get_node_or_null(
		"UI/Hud/SafeMargin/OverlayRoot/TopLeft/Info/DeadlockLabel"
	)
	_assert(deadlock_label == null, "HUD should not add a deadlock label")
	var border: Control = main.get_node("UI/DeadlockBorder") as Control
	var border_mat: ShaderMaterial = border.get_node("Top").material as ShaderMaterial
	_assert(not view.is_deadlocked(), "live level should not be deadlocked")
	_assert(not border.visible, "live level should hide deadlock border")
	_assert(
		is_equal_approx(float(border_mat.get_shader_parameter("progress")), 0.0),
		"live level border progress should be 0"
	)

	# Dynamic deadlock: mutually blocked corridor pair + frozen-on-target stays clean
	var dyn_cwl: String = """
format = "cwl/1"
id = "dyn-deadlock-feedback"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
# # # #
r $ $ .
# # * #
. # # #
\"\"\"
"""
	var dyn_lv: Dictionary = bridge.parse_level(dyn_cwl)
	_assert(bool(dyn_lv.get("ok", false)), "dynamic deadlock level should parse")
	_assert(board.load_level(dyn_lv), "dynamic deadlock level should load")
	view.bind_board(board)
	main.call("_update_hud")
	var dyn_entities: Dictionary = view.get("_entity_nodes") as Dictionary
	var frozen_a: Node3D = dyn_entities.get(
		CubeTopology.cell_index(CubeTopology.FACE_F, 1, 1, board.size)
	) as Node3D
	var frozen_b: Node3D = dyn_entities.get(
		CubeTopology.cell_index(CubeTopology.FACE_F, 1, 2, board.size)
	) as Node3D
	var frozen_on_target: Node3D = dyn_entities.get(
		CubeTopology.cell_index(CubeTopology.FACE_F, 2, 2, board.size)
	) as Node3D
	_assert(
		frozen_a != null and _has_overlay_material(frozen_a),
		"frozen corridor crate A should show hazard overlay"
	)
	_assert(
		frozen_b != null and _has_overlay_material(frozen_b),
		"frozen corridor crate B should show hazard overlay"
	)
	_assert(
		frozen_on_target != null and not _has_overlay_material(frozen_on_target),
		"frozen crate sitting on a target should NOT show hazard overlay"
	)
	_assert(view.is_deadlocked(), "dynamic deadlock should set board view deadlocked")
	_assert(border.visible, "deadlocked state should show global deadlock border")
	_assert(
		is_equal_approx(float(border_mat.get_shader_parameter("progress")), 1.0),
		"deadlocked border progress should reach 1"
	)

	# Non-frozen stranded crate should use the same red deadlock overlay
	var stranded_cwl: String = """
format = "cwl/1"
id = "stranded-feedback"
size = 4
par = 1
default_face = "wall"
[faces]
F = \"\"\"
# # # #
_ $ _ #
# # # #
. # # #
\"\"\"
"""
	var stranded_lv: Dictionary = bridge.parse_level(stranded_cwl)
	_assert(bool(stranded_lv.get("ok", false)), "stranded level should parse")
	_assert(board.load_level(stranded_lv), "stranded level should load")
	view.bind_board(board)
	main.call("_update_hud")
	var str_report: Dictionary = board.deadlock_report()
	_assert(bool(str_report.get("ok", false)), "stranded deadlock_report should succeed")
	_assert(str_report.get("frozen_crates", []).is_empty(), "stranded crate should not be frozen")
	_assert(
		str_report.get("stranded_crates", []) == [Vector3i(CubeTopology.FACE_F, 1, 1)],
		"stranded crate should be reported in stranded_crates"
	)
	var str_crate: Node3D = (view.get("_entity_nodes") as Dictionary).get(
		CubeTopology.cell_index(CubeTopology.FACE_F, 1, 1, board.size)
	) as Node3D
	var haz_mat: ShaderMaterial = view.call("_get_hazard_material") as ShaderMaterial
	_assert(haz_mat != null, "hazard material should exist")
	_assert(
		str_crate != null and _get_overlay_material(str_crate) == haz_mat,
		"non-frozen stranded crate should render the red hazard overlay"
	)

	# No-pusher deadlock shows HUD label even without crate overlays
	var np_lv: Dictionary = bridge.parse_level("""
format = "cwl/1"
id = "no-pusher-feedback"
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
""")
	_assert(board.load_level(np_lv), "no-pusher feedback level should load")
	view.bind_board(board)
	main.call("_update_hud")
	var np_crate: Node3D = (view.get("_entity_nodes") as Dictionary).get(
		CubeTopology.cell_index(CubeTopology.FACE_F, 1, 1, board.size)
	) as Node3D
	_assert(np_crate != null and not _has_overlay_material(np_crate), "no-pusher crate should stay unshaded")
	_assert(view.is_deadlocked(), "no-pusher deadlock should activate global deadlock state")
	_assert(border.visible, "no-pusher deadlock should show global deadlock border")

	# Leaving gameplay hides the global deadlock border; returning restores it
	main.call("_show_screen", 0)
	_assert(not border.visible, "main menu should hide deadlock border")
	_assert(
		is_equal_approx(float(border_mat.get_shader_parameter("progress")), 0.0),
		"main menu should retract deadlock border progress to 0"
	)
	main.call("_show_screen", 2)
	_assert(border.visible, "returning to deadlocked gameplay should restore border")

	# Loading a live level retracts the global deadlock border
	_assert(board.load_level(live), "live feedback level should reload")
	view.bind_board(board)
	_assert(not view.is_deadlocked(), "reloading live level should clear deadlocked state")
	_assert(not border.visible, "reloading live level should hide deadlock border")
	_assert(
		is_equal_approx(float(border_mat.get_shader_parameter("progress")), 0.0),
		"reloading live level should retract deadlock border progress to 0"
	)


func _has_outline_layer(node: Node) -> bool:
	if node is VisualInstance3D and ((node as VisualInstance3D).layers & OutlineLayer.LAYER_MASK) != 0:
		return true
	for child in node.get_children():
		if _has_outline_layer(child):
			return true
	return false


func _practice_level_and_moves() -> Dictionary:
	var lv: Dictionary = CwlLoader.load_level_from_pack(
		GameCatalog.pack_file_path("01_practice"), 1
	)
	var bridge := AlgorithmBridge.new()
	var solved: Dictionary = bridge.solve_from_state(
		int(lv.get("size", 0)), lv.get("cells", PackedByteArray()),
		lv.get("dest", PackedByteArray()), {}
	)
	return {"lv": lv, "solved": solved, "moves": solved.get("moves", [])}


func _test_autoplay_playback(main: Node, sm: SaveManager) -> void:
	var fixture: Dictionary = _practice_level_and_moves()
	var lv: Dictionary = fixture["lv"]
	var moves: Array = fixture["moves"]
	_assert(bool((fixture["solved"] as Dictionary).get("ok", false)) and moves.size() == 4,
		"playback fixture should produce the 4-move practice solution")
	var board: BoardState = main.get("_board") as BoardState
	var view: BoardView3D = main.get("_board_view") as BoardView3D
	var victory: Control = main.get_node("UI/VictoryOverlay") as Control
	main.call("_show_screen", 2)
	await process_frame

	for instant in [true, false]:
		sm.set_animation_speed("instant" if instant else "normal")
		main.call("_apply_gameplay_settings")
		board.load_level(lv)
		view.bind_board(board)
		victory.visible = false
		main.set("_victory_shown", false)
		main.call("_sync_camera_interaction")
		main.call("_update_hud")
		await process_frame
		main.call("_start_autoplay", moves, true)
		var finished: bool = false
		for _i in (600 if instant else 2400):
			if not bool(main.get("_solver_autoplay")):
				finished = true
				break
			await process_frame
		var mode: String = "instant" if instant else "normal"
		_assert(finished, "autoplay should finish with %s animations" % mode)
		_assert(
			board.is_solved() and board.moves_count == moves.size() and not view.is_animating(),
			"autoplay should apply each of %d moves exactly once (%s, got %d)" % [
				moves.size(), mode, board.moves_count
			]
		)
		_assert(bool(main.get("_victory_shown")), "autoplay should finish with victory (%s)" % mode)

	sm.set_animation_speed("instant")
	main.call("_apply_gameplay_settings")
	board.load_level(lv)
	view.bind_board(board)
	victory.visible = false
	main.set("_victory_shown", false)
	main.call("_sync_camera_interaction")
	await process_frame

	main.call("_start_autoplay", moves, false)
	main.call("_finish_autoplay")
	for _i in 3:
		await process_frame
	_assert(board.moves_count == 0, "cancel before first autoplay step must drop the delayed callback")

	main.call("_start_autoplay", moves, false)
	await process_frame
	var applied_before_cancel: int = board.moves_count
	main.call("_finish_autoplay")
	for _i in 3:
		await process_frame
	_assert(board.moves_count == applied_before_cancel,
		"cancel mid-autoplay must stop later queued moves")

	board.load_level(lv)
	view.bind_board(board)
	victory.visible = false
	main.set("_victory_shown", false)
	main.call("_sync_camera_interaction")
	await process_frame
	main.call("_start_autoplay", moves, false)
	main.call("_finish_autoplay")
	main.call("_start_autoplay", moves, false)
	var restarted: bool = false
	for _i in 600:
		if not bool(main.get("_solver_autoplay")):
			restarted = true
			break
		await process_frame
	_assert(
		restarted and board.is_solved() and board.moves_count == moves.size(),
		"restart after cancel must ignore the stale callback and apply the new queue once"
	)


func _test_crate_waypoints_flow(main: Node) -> void:
	var bridge := AlgorithmBridge.new()
	_assert(bridge.available, "crate waypoints flow test needs the bridge")
	if not bridge.available:
		return
	var board: BoardState = main.get("_board") as BoardState
	var view: BoardView3D = main.get("_board_view") as BoardView3D
	var panel: SolverPanel = main.get_node("UI/SolverPanel") as SolverPanel
	var wp_cwl: String = """
format = "cwl/1"
id = "waypoint-flow"
size = 4
par = 2
default_face = "wall"
[faces]
F = \"\"\"
r $ _ .
# # # #
# # # #
# # # #
\"\"\"
"""
	var parsed: Dictionary = bridge.parse_level(wp_cwl)
	_assert(bool(parsed.get("ok", false)), "waypoint flow level should parse")
	_assert(board.load_level(parsed), "waypoint flow level should load")
	view.bind_board(board)
	main.set("_victory_shown", false)
	main.call("_sync_camera_interaction")
	await process_frame

	var crate_cell := Vector3i(CubeTopology.FACE_F, 0, 1)
	var dest_cell := Vector3i(CubeTopology.FACE_F, 0, 3)
	var crate_idx: int = CubeTopology.cell_index(crate_cell.x, crate_cell.y, crate_cell.z, board.size)
	var entities: Dictionary = view.get("_entity_nodes") as Dictionary
	var crate_node: Node3D = entities.get(crate_idx) as Node3D
	var crate_area: Area3D = crate_node.get_node_or_null("ClickArea") as Area3D if crate_node != null else null
	_assert(
		crate_area != null and crate_area.has_meta("cell") and crate_area.get_meta("cell") == crate_cell,
		"crate ClickArea should expose its cell metadata"
	)

	# Hovering an unselected crate places it on OutlineLayer (respecting hover_highlight_enabled)
	main.call("_on_cell_hovered", crate_cell.x, crate_cell.y, crate_cell.z)
	_assert(_has_outline_layer(crate_node), "hovered crate should be placed on OutlineLayer")
	view.hover_highlight_enabled = false
	_assert(not _has_outline_layer(crate_node), "disabling hover highlight should clear hovered crate outline")
	view.hover_highlight_enabled = true
	main.call("_on_cell_hovered", crate_cell.x, crate_cell.y, crate_cell.z)
	_assert(_has_outline_layer(crate_node), "re-hovering crate should restore outline")
	main.call("_on_cell_hovered", -1, -1, -1)
	_assert(not _has_outline_layer(crate_node), "unhovering unselected crate should clear outline")

	# Click crate -> shows waypoint marker (excluding crate's current cell) and outlines crate
	main.call("_on_cell_clicked", crate_cell.x, crate_cell.y, crate_cell.z)
	var waypoints: Dictionary = main.get("_waypoint_moves") as Dictionary
	_assert(main.get("_selected_crate") == crate_cell, "clicking crate should select it")
	_assert(not waypoints.has(crate_cell), "current crate cell should not be a waypoint marker")
	_assert(waypoints.has(dest_cell), "waypoint cell should be reachable")
	var trajectories: Dictionary = main.get("_waypoint_trajectories") as Dictionary
	_assert(trajectories.has(dest_cell), "waypoint should expose crate trajectory")
	_assert(
		trajectories.get(dest_cell, []).size() == 3,
		"single push trajectory should include every traversed cell"
	)
	var wp_nodes: Dictionary = view.get("_waypoint_nodes") as Dictionary
	var dest_idx: int = CubeTopology.cell_index(dest_cell.x, dest_cell.y, dest_cell.z, board.size)
	_assert(wp_nodes.has(dest_idx), "view should spawn waypoint marker at waypoint cell")
	_assert(
		(wp_nodes[dest_idx] as Dictionary).get("trajectory", []).size() == 3,
		"waypoint marker should retain its crate trajectory"
	)
	var marker_node: Node3D = (wp_nodes[dest_idx] as Dictionary)["node"] as Node3D
	var marker_area: Area3D = marker_node.get_node_or_null("ClickArea") as Area3D if marker_node != null else null
	_assert(
		marker_area != null and marker_area.has_meta("cell") and marker_area.get_meta("cell") == dest_cell,
		"waypoint marker ClickArea should expose waypoint cell metadata"
	)
	_assert(_has_outline_layer(crate_node), "selected crate should be placed on OutlineLayer")

	# Hovering a waypoint marker should swap to the hovered material
	var shell: MeshInstance3D = marker_node.get_node_or_null("Shell") as MeshInstance3D
	var normal_mat: Material = shell.material_override
	var preview: MeshInstance3D = view.get("_path_preview") as MeshInstance3D
	_assert(preview != null, "board view should own a waypoint path preview")
	_assert(preview.mesh == null, "path preview should start hidden")
	main.call("_on_cell_hovered", dest_cell.x, dest_cell.y, dest_cell.z)
	_assert(shell.material_override != normal_mat, "hovering waypoint marker should update material")
	_assert(preview.mesh != null and preview.visible, "hovering waypoint should show trajectory preview")
	_assert(preview.material_override is ShaderMaterial, "trajectory preview should use its shader material")
	main.call("_on_cell_hovered", -1, -1, -1)
	_assert(shell.material_override == normal_mat, "unhovering waypoint marker should restore material")
	_assert(preview.mesh == null and not preview.visible, "unhovering waypoint should clear trajectory preview")

	# Hovering a selected crate keeps outline when unhovered, and deselecting while hovered keeps it until unhovered
	main.call("_on_cell_hovered", crate_cell.x, crate_cell.y, crate_cell.z)
	main.call("_on_cell_hovered", -1, -1, -1)
	_assert(_has_outline_layer(crate_node), "unhovering selected crate should keep selected outline")
	main.call("_on_cell_hovered", crate_cell.x, crate_cell.y, crate_cell.z)
	main.call("_on_cell_clicked", crate_cell.x, crate_cell.y, crate_cell.z)
	_assert(main.get("_selected_crate") == Vector3i(-1, -1, -1), "clicking selected crate should deselect")
	_assert((view.get("_waypoint_nodes") as Dictionary).is_empty(), "deselect should clear waypoint markers")
	_assert(preview.mesh == null, "deselect should clear trajectory preview")
	_assert((trajectories as Dictionary).is_empty(), "deselect should clear waypoint trajectories")
	_assert(_has_outline_layer(crate_node), "deselecting while still hovered should keep hover outline")
	main.call("_on_cell_hovered", -1, -1, -1)
	_assert(not _has_outline_layer(crate_node), "unhovering after deselect should clear crate outline")

	# Clicking empty space also clears selection
	main.call("_on_cell_clicked", crate_cell.x, crate_cell.y, crate_cell.z)
	_assert(main.get("_selected_crate") == crate_cell, "re-selecting crate should show markers")
	main.call("_on_cell_clicked", -1, -1, -1)
	_assert(main.get("_selected_crate") == Vector3i(-1, -1, -1), "clicking empty space should deselect")
	_assert((view.get("_waypoint_nodes") as Dictionary).is_empty(), "empty click should clear markers")

	# Re-select crate and click waypoint marker -> auto-executes returned moves and solves level
	panel.close()
	main.call("_on_cell_clicked", crate_cell.x, crate_cell.y, crate_cell.z)
	main.call("_on_cell_clicked", dest_cell.x, dest_cell.y, dest_cell.z)
	_assert(main.get("_selected_crate") == Vector3i(-1, -1, -1), "clicking marker should clear selection")
	_assert((view.get("_waypoint_nodes") as Dictionary).is_empty(), "clicking marker should clear markers")
	var pushed: bool = false
	for _i in 60:
		if board.get_cell(dest_cell.x, dest_cell.y, dest_cell.z) == BoardState.CELL_CRATE:
			pushed = true
			break
		await process_frame
	_assert(pushed, "clicking waypoint marker should push crate to its waypoint cell")
	_assert(board.is_solved(), "pushing crate to target waypoint should solve the level")
	_assert(not panel.visible, "waypoint autoplay should not open the solver panel")
	_assert(board.moves_count == 1, "solving on push move 1 should finish immediately (got %d)" % board.moves_count)

	# Verify restorable vs mutating markers and full move replay on built-in practice #1
	var victory_overlay: Control = main.get_node("UI/VictoryOverlay") as Control
	victory_overlay.visible = false
	var practice_lv: Dictionary = CwlLoader.load_level_from_pack(
		GameCatalog.pack_file_path("01_practice"), 1
	)
	_assert(bool(practice_lv.get("ok", false)), "practice #1 should load")
	_assert(board.load_level(practice_lv), "practice #1 should bind to board")
	view.bind_board(board)
	main.set("_victory_shown", false)
	main.call("_sync_camera_interaction")
	await process_frame

	var p1_crate := Vector3i(CubeTopology.FACE_F, 0, 3)
	main.call("_on_cell_clicked", p1_crate.x, p1_crate.y, p1_crate.z)
	var p1_wp_nodes: Dictionary = view.get("_waypoint_nodes") as Dictionary
	_assert(p1_wp_nodes.size() == 2, "practice #1 should show 1 restorable + 1 mutating marker")
	var has_restorable: bool = false
	var has_mutating: bool = false
	for entry in p1_wp_nodes.values():
		if bool((entry as Dictionary)["mutating"]):
			has_mutating = true
		else:
			has_restorable = true
	_assert(has_restorable and has_mutating, "practice #1 should distinguish restorable and mutating markers")

	var p1_waypoints: Dictionary = main.get("_waypoint_moves") as Dictionary
	var chosen_cell := Vector3i(-1, -1, -1)
	var chosen_moves: Array = []
	for cell_key in p1_waypoints.keys():
		var candidate_cell: Vector3i = cell_key as Vector3i
		if not board.is_dest(candidate_cell.x, candidate_cell.y, candidate_cell.z):
			chosen_cell = candidate_cell
			chosen_moves = p1_waypoints[candidate_cell] as Array
			break
	_assert(chosen_cell.x >= 0 and not chosen_moves.is_empty(), "should find a non-target waypoint on practice #1")
	main.call("_on_cell_clicked", chosen_cell.x, chosen_cell.y, chosen_cell.z)
	var replayed: bool = false
	for _i in 60:
		if (
			not bool(main.get("_solver_autoplay"))
			and board.get_cell(chosen_cell.x, chosen_cell.y, chosen_cell.z) == BoardState.CELL_CRATE
		):
			replayed = true
			break
		await process_frame
	_assert(replayed, "non-target waypoint should replay full move sequence to its cell")
	_assert(
		board.moves_count == chosen_moves.size(),
		"full waypoint replay should record %d moves (got %d)" % [chosen_moves.size(), board.moves_count]
	)
