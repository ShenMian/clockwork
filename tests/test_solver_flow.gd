extends SceneTree
## Headless verification for the solver panel and solve-to-autoplay flow.
## Run: godot --headless --path . --script res://tests/test_solver_flow.gd --quit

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
	await _test_panel()
	await _test_controller_flow()
	if _failures == 0:
		print("SOLVER FLOW TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("SOLVER FLOW TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _test_panel() -> void:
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
	panel.close()
	_assert(not panel.visible, "close should hide panel")
	get_root().remove_child(panel)
	panel.free()


func _test_controller_flow() -> void:
	var path: String = "user://test_clockwork_solver_flow.cfg"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var sm: SaveManager = SaveManager.new(path)
	sm.set_sound_enabled(false)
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
	var solved: bool = false
	for _i in 600:
		if bool(main.get("_victory_shown")):
			solved = true
			break
		await process_frame
	_assert(solved, "solver should finish and solve practice #1")
	_assert(not bool(main.get("_solver_running")), "solver should stop after completion")
	_assert(not bool(main.get("_solver_autoplay")), "autoplay should stop after completion")
	var board: BoardState = main.get("_board")
	_assert(board.is_solved(), "board should be solved after autoplay")
	_assert(board.moves_count > 0, "autoplay should record moves")
	var panel: SolverPanel = main.get_node("UI/SolverPanel") as SolverPanel
	_assert(panel.status == "SOLVED", "panel should display solved status")

	main.call("_step_level", 1)
	await process_frame
	main.call("_on_solve_pressed")
	_assert(bool(main.get("_solver_running")), "second solve should start")
	main.call("_on_solve_pressed")
	await process_frame
	_assert(not bool(main.get("_solver_running")), "second press should cancel the solver")
	_assert(panel.status == "IDLE", "cancelled solve should show idle")

	await _test_dead_crate_feedback(main, sm)

	get_root().remove_child(main)
	main.free()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _has_overlay_material(node: Node) -> bool:
	if node is MeshInstance3D and (node as MeshInstance3D).material_overlay != null:
		return true
	for child in node.get_children():
		if _has_overlay_material(child):
			return true
	return false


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
	var live_idx: int = CubeTopology.cell_index(CubeTopology.FACE_F, 0, 1, board.size)
	var live_entities: Dictionary = view.get("_entity_nodes") as Dictionary
	var live_crate: Node3D = live_entities.get(live_idx) as Node3D
	_assert(
		live_crate != null and not _has_overlay_material(live_crate),
		"pooled crate should clear the hazard overlay"
	)
