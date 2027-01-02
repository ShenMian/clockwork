extends SceneTree
## Headless integration tests for the level editor UI, validation, solver
## round-trip, isolated playtest, custom level browsing and localized layout.
##
## Run: godot --headless --path . --script res://tests/test_editor_ui.gd

var _checks: int = 0
var _failures: int = 0


func _init() -> void:
	call_deferred("_run")


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _remove_dir_recursive(path: String) -> void:
	var abs_path: String = ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var da: DirAccess = DirAccess.open(path)
	if da == null:
		return
	da.list_dir_begin()
	var name: String = da.get_next()
	while not name.is_empty():
		var full: String = path.path_join(name)
		if da.current_is_dir():
			if name != "." and name != "..":
				_remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(full))
		name = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _test_waypoint_parser() -> void:
	var crate := Vector3i(CubeTopology.FACE_F, 0, 1)
	var target := Vector3i(CubeTopology.FACE_F, 0, 3)
	var other_target := Vector3i(CubeTopology.FACE_U, 1, 2)
	var move := Vector3i(CubeTopology.FACE_F, 0, 0)
	var second_move := Vector3i(CubeTopology.FACE_U, 0, 1)
	var parsed: Dictionary = WaypointParser.parse(
		[
			{"cell": target, "moves": [move], "trajectory": [crate, Vector3i(CubeTopology.FACE_F, 0, 2), target]},
			{"cell": crate, "moves": [move]},
			{"cell": "bad", "moves": [move]},
			{"cell": Vector3i(CubeTopology.FACE_F, 1, 1), "moves": []},
			{"cell": Vector3i(CubeTopology.FACE_F, 1, 2), "moves": ["not-a-move"]},
			{"cell": Vector3i(CubeTopology.FACE_F, 1, 3), "moves": "not-an-array"},
			"not-a-dictionary",
		],
		[{"cell": other_target, "moves": [move, second_move], "trajectory": [crate]}],
		crate
	)
	var restorable_cells: Array[Vector3i] = parsed["restorable"]
	var mutating_cells: Array[Vector3i] = parsed["mutating"]
	var moves: Dictionary = parsed["moves"]
	var trajectories: Dictionary = parsed["trajectories"]
	_assert(restorable_cells == [target], "editor parser should drop invalid restorable entries")
	_assert(mutating_cells == [other_target], "editor parser should keep valid mutating cell")
	_assert(moves.get(other_target, []) == [move, second_move], "editor parser should keep move sequence")
	_assert(trajectories.has(target) and trajectories[target].size() == 3,
		"editor parser should keep valid trajectory")
	_assert(not trajectories.has(other_target), "editor parser should ignore one-cell trajectory")


func _make_solvable_doc() -> EditorDocument:
	var doc: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	doc.id = "ui-solvable"
	doc.title = "UI Solvable"
	doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_CRATE, false)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 2, EditorDocument.CELL_EMPTY, true)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 3, EditorDocument.CELL_WALL, false)
	doc.par = 1
	return doc


func _run() -> void:
	await process_frame
	_test_waypoint_parser()
	await _test_editor_flow()
	await _test_custom_tab_flow()
	if _failures == 0:
		print("EDITOR UI TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("EDITOR UI TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _test_editor_flow() -> void:
	var cfg_path: String = "user://test_editor_ui.cfg"
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	var custom_dir: String = "user://test_editor_ui_custom"
	_remove_dir_recursive(custom_dir)
	var sm: SaveManager = SaveManager.new(cfg_path)
	sm.set_sfx_volume(0.0)
	sm.set_animation_speed("instant")
	sm.set_solver_algorithm("astar")
	sm.set_solver_strategy("optimal")
	sm.set_language("en")

	var main_scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = main_scene.instantiate()
	main.set("_save", sm)
	get_root().add_child(main)
	await process_frame
	var editor: LevelEditorController = main.get("_level_editor")
	_assert(editor != null, "editor node should exist")
	editor._store.base_dir = custom_dir
	editor._autosave_checked = true

	# Entry from main menu
	main.call("_open_editor_from_main")
	await process_frame
	_assert(int(main.get("_screen")) == 3, "screen should be EDITOR")
	_assert(editor.is_active(), "editor should be active")
	_assert(editor._tool_buttons.size() == 6, "toolbox should contain 6 tools")
	_assert(editor._spin_size != null and editor._spin_par != null and editor._btn_solve_short != null and editor._issues_list != null,
		"slim inspector should expose size, par, solve button, and issues list")
	_assert(editor._doc != null and editor._doc.size == 4, "new doc should default to 4x4")
	_assert(editor._doc.can_resize(), "blank template should allow resizing")
	_assert(editor._spin_size.mouse_filter == Control.MOUSE_FILTER_STOP, "size spinbox should be interactive on blank template")
	_assert(editor._expand_handles_3d.size() == 4, "3D view should expose four expand handles on active face")
	_assert(editor._shrink_handles_3d.size() == 4, "3D view should expose four shrink handles on active face")
	editor._rig.set_view_preset("B", false)
	await process_frame
	_assert(editor._expand_face_3d == CubeTopology.FACE_B and editor._expand_handles_3d.size() == 4
		and editor._shrink_handles_3d.size() == 4,
		"3D expand/shrink handles should follow camera-facing face without clicking the face")
	editor._rig.set_view_preset("Iso", false)
	await process_frame
	_assert(editor._expand_face_3d == CubeTopology.FACE_F,
		"iso view should restore handles to the selected visible face")
	var shared_corner_pos: Vector2 = editor._expand_handles_3d["top_right"]
	editor._selected_face = CubeTopology.FACE_U
	editor._refresh_expand_handles_3d()
	_assert(editor._expand_face_3d == CubeTopology.FACE_U
		and shared_corner_pos.distance_to(editor._expand_handles_3d["bottom_right"]) < 0.01,
		"the same cube corner should keep the same handle position across faces")
	editor._selected_face = CubeTopology.FACE_F
	editor._refresh_expand_handles_3d()
	_assert(editor._doc.get_cell(CubeTopology.FACE_U, 1, 1) == EditorDocument.CELL_EMPTY, "3-face template U empty")
	_assert(editor._doc.get_cell(CubeTopology.FACE_D, 1, 1) == EditorDocument.CELL_WALL, "3-face template D wall")

	# Resize strategy on blank template
	editor._apply_resize(5, "topleft")
	_assert(editor._doc.size == 5 and editor._doc.cells.size() == 150
		and editor._preview_board.size == 5, "resize to 5x5 top-left should refresh preview")
	editor._apply_resize(4, "topleft")
	_assert(editor._doc.size == 4 and editor._preview_board.size == 4, "resize back to 4x4")
	var expand_cam_before: Dictionary = editor._rig.snapshot_camera_state()
	var undo_before_expand: int = editor._history.undo_count()
	editor._expand_toward("top_left")
	_assert(editor._doc.size == 5 and editor._history.undo_count() == undo_before_expand + 1,
		"+ handle should expand board by one layer and record undo")
	var expand_cam_after: Dictionary = editor._rig.snapshot_camera_state()
	_assert(
		is_equal_approx(float(expand_cam_before["target_yaw"]), float(expand_cam_after["target_yaw"]))
		and is_equal_approx(float(expand_cam_before["target_pitch"]), float(expand_cam_after["target_pitch"]))
		and is_equal_approx(float(expand_cam_before["distance"]), float(expand_cam_after["distance"])),
		"+ handle expansion should preserve the camera view"
	)
	_assert(editor._rig.max_distance >= float(editor._doc.size) * OrbitCameraRig.ZOOM_OUT_DISTANCE_PER_CELL,
		"camera max zoom-out distance should follow board size")
	editor._do_undo()
	_assert(editor._doc.size == 4, "undo should revert + handle expansion")
	editor._request_resize(5)
	_assert(editor._doc.size == 5 and not editor._modal_overlay.visible,
		"size spinbox should resize directly without resize modal")
	editor._do_undo()
	_assert(editor._doc.size == 4, "undo should revert spinbox resize")
	var undo_before_shrink: int = editor._history.undo_count()
	editor._shrink_toward("top_right", CubeTopology.FACE_F)
	_assert(editor._doc.size == 3 and editor._history.undo_count() == undo_before_shrink + 1,
		"- handle should shrink board by one layer and record undo")
	editor._do_undo()
	_assert(editor._doc.size == 4, "undo should revert - handle shrink")

	# Place/erase/undo/redo via tools
	editor._set_tool(LevelEditorController.Tool.WALL)
	var cell := Vector3i(CubeTopology.FACE_F, 1, 1)
	editor._apply_tool_at(cell, "stroke:t1", false, true)
	_assert(editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL, "wall tool should place wall")
	_assert(editor._preview_board.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL, "preview board should update")
	_assert(not editor._doc.can_resize() and editor._spin_size.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"edited level should lock manual resizing and size spinbox")
	_assert(editor._expand_handles_3d.size() == 4 and editor._shrink_handles_3d.size() == 4,
		"edited level should keep 3D expand/shrink handles visible")
	editor._request_resize(5)
	_assert(editor._doc.size == 4, "locked size spinbox request must not resize")
	var undo_before_expand_locked: int = editor._history.undo_count()
	editor._expand_toward("top_left")
	_assert(editor._doc.size == 5 and editor._history.undo_count() == undo_before_expand_locked + 1,
		"expand handle should still work on edited levels")
	editor._do_undo()
	_assert(editor._doc.size == 4 and editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL,
		"undo should revert edited-level expansion")
	editor._do_undo()
	_assert(editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_EMPTY
		and editor._preview_board.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_EMPTY,
		"undo should revert wall in document and preview")
	_assert(editor._doc.can_resize() and editor._spin_size.mouse_filter == Control.MOUSE_FILTER_STOP,
		"undo back to blank template should unlock resizing")
	editor._do_redo()
	_assert(editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL
		and editor._preview_board.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL,
		"redo should restore wall in document and preview")

	# Drag stroke merge: 3 cells in one stroke
	editor._set_tool(LevelEditorController.Tool.WALL)
	var stroke_key: String = "stroke:test_merge"
	var undo_before: int = editor._history.undo_count()
	for c in range(1, 4):
		editor._apply_tool_at(Vector3i(CubeTopology.FACE_U, 2, c), stroke_key, false, true)
	_assert(editor._history.undo_count() == undo_before + 1, "drag stroke should merge into one undo command")
	editor._do_undo()
	for c in range(1, 4):
		_assert(editor._doc.get_cell(CubeTopology.FACE_U, 2, c) == EditorDocument.CELL_EMPTY, "merged undo should clear stroke cell %d" % c)

	# Target tool cannot be placed on wall; crate combines with dest
	editor._set_tool(LevelEditorController.Tool.WALL)
	editor._apply_tool_at(Vector3i(CubeTopology.FACE_R, 1, 1), "s:w", false, true)
	editor._set_tool(LevelEditorController.Tool.TARGET)
	editor._apply_tool_at(Vector3i(CubeTopology.FACE_R, 1, 1), "s:t", false, true)
	_assert(not editor._doc.get_dest(CubeTopology.FACE_R, 1, 1), "target tool should ignore wall")
	editor._set_tool(LevelEditorController.Tool.ERASE)
	editor._apply_tool_at(Vector3i(CubeTopology.FACE_R, 1, 1), "s:e", false, true)
	editor._set_tool(LevelEditorController.Tool.TARGET)
	editor._apply_tool_at(Vector3i(CubeTopology.FACE_R, 1, 1), "s:t", false, true)
	_assert(editor._doc.get_dest(CubeTopology.FACE_R, 1, 1), "target tool should toggle empty cell")
	editor._set_tool(LevelEditorController.Tool.CRATE)
	editor._apply_tool_at(Vector3i(CubeTopology.FACE_R, 1, 1), "s:c", false, true)
	_assert(editor._doc.get_cell(CubeTopology.FACE_R, 1, 1) == EditorDocument.CELL_CRATE
		and editor._doc.get_dest(CubeTopology.FACE_R, 1, 1), "crate on target should combine as *")

	# Pusher placement, repeated click rotation, and extension slider
	editor._set_tool(LevelEditorController.Tool.PUSHER)
	var pcell := Vector3i(CubeTopology.FACE_F, 0, 0)
	editor._apply_tool_at(pcell, "s:p", false, true)
	_assert(editor._doc.get_cell(pcell.x, pcell.y, pcell.z) == EditorDocument.CELL_PUSHER_BASE + editor._pusher_dir,
		"pusher tool should place pusher with preset direction")
	var dir_before: int = editor._doc.get_cell(pcell.x, pcell.y, pcell.z) - EditorDocument.CELL_PUSHER_BASE
	editor._apply_tool_at(pcell, "s:p2", false, true)
	var dir_after: int = editor._doc.get_cell(pcell.x, pcell.y, pcell.z) - EditorDocument.CELL_PUSHER_BASE
	_assert(dir_after == posmod(dir_before + 1, 4), "repeated pusher click should rotate CW")
	editor._select_cell(pcell)
	_assert(editor._doc.max_extension_len(pcell) >= 1, "pusher max extension must be computed")
	editor._doc.set_extension(pcell, 2)
	_assert(editor._doc.get_extension(pcell) == 2, "set_extension should set extension length")
	editor._apply_meta_change("title", "Edited Title", "meta:test:title")
	_assert(editor._doc.title == "Edited Title" and editor._title_label.text.begins_with("Edited Title"),
		"title metadata should apply")

	# Validation: mismatch strict error appears in list
	editor._doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_CRATE, false)
	editor._after_edit(true)
	_assert(EditorDocument.count_issues(editor._validation_issues, EditorDocument.LEVEL_STRICT) > 0,
		"mismatched crate/target should produce strict validation issues")
	_assert(editor._issues_list.get_child_count() > 0, "validation issue list should be populated")
	editor._doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_EMPTY, false)
	editor._after_edit(true)
	_assert(EditorDocument.count_issues(editor._validation_issues, EditorDocument.LEVEL_STRICT) == 0,
		"repaired draft should have no strict issues")

	# Solver flow: use clean solvable document
	var solvable: EditorDocument = _make_solvable_doc()
	editor.open_level_dict(solvable.to_level_dict())
	await process_frame
	editor._preview_board.moves_count = 42
	editor._apply_meta_change("par", 2, "")
	_assert(editor._doc.par == 2 and editor._preview_board.moves_count == 42
		and editor._board_view.get("_board") == editor._preview_board,
		"changing par should not reload or rebind the preview board")
	editor._apply_meta_change("par", 1, "")
	_assert(EditorDocument.severity(editor._validation_issues) == "ok",
		"solvable draft should validate cleanly")
	_assert(editor._issues_list.get_child_count() == 0, "valid draft should have empty issue list")
	editor._show_issues_popup()
	_assert(not editor._issues_popup.visible, "issues popup should stay hidden when validation passes")
	editor._on_solver_start_pressed()
	editor._on_solver_start_pressed()
	_assert(not editor._solver_running, "second editor solve press should cancel")
	editor._on_solver_start_pressed()
	_assert(editor._solver_running, "solver should restart immediately after cancel")
	var solved: bool = false
	for _i in 600:
		if not editor._solver_running:
			solved = true
			break
		await process_frame
	_assert(solved, "editor solver should finish")
	_assert(not editor._solver_result.is_empty(), "editor solver should record result")
	var solve_moves: Array = editor._solver_result.get("moves", [])
	_assert(solve_moves.size() == 1, "solvable level should solve in 1 move, got %d" % solve_moves.size())
	editor._on_apply_both_pressed()
	_assert(editor._doc.par == 1, "apply both should set par to solved move count")
	_assert(not editor._doc.solution.is_empty(), "apply both should set solution notation")

	# Replay demo enters playtest and autoplays the solver solution
	editor._on_replay_pressed()
	await process_frame
	for _i in 60:
		if editor._playtest_complete.visible:
			break
		await process_frame
	_assert(editor.is_playtesting(), "replay should enter playtest mode")
	_assert(editor._play_board.is_solved(), "replay autoplay should solve the draft")
	_assert(editor._playtest_complete.visible, "replay autoplay should show completion dialog")
	editor._return_to_edit_mode()
	await process_frame
	_assert(not editor.is_playtesting(), "replay return should restore edit mode")

	# Editing while solving invalidates the old result
	editor._on_solver_start_pressed()
	editor._set_tool(LevelEditorController.Tool.WALL)
	editor._apply_tool_at(Vector3i(CubeTopology.FACE_U, 2, 2), "s:invalidate", false, false)
	_assert(not editor._solver_running, "editing board should stop running solver")
	_assert(editor._solver_result.is_empty(), "editing board should invalidate previous solver result")
	# Undo invalidating edit and restore solvable state
	editor._do_undo()

	# Autosave explicit write + read
	var autosave_res: Dictionary = editor._store.read_autosave()
	editor._write_autosave()
	autosave_res = editor._store.read_autosave()
	_assert(bool(autosave_res.get("ok", false)), "autosave should be readable after writing")

	# Save single level into temp custom dir
	editor._current_path = ""
	var save_res: Dictionary = editor._save_current()
	_assert(bool(save_res.get("ok", false)), "save current should succeed: %s" % str(save_res.get("error", "")))
	_assert(FileAccess.file_exists(str(save_res.get("path", ""))), "saved file should exist")
	_assert(not editor.is_dirty(), "editor should be clean after save")
	var saved_text: String = FileAccess.get_file_as_string(str(save_res.get("path", "")))
	var parsed_back: Dictionary = AlgorithmBridge.new().parse_level(saved_text)
	_assert(bool(parsed_back.get("ok", false)), "saved level should parse back: %s" % str(parsed_back.get("error", "")))
	_assert(int(parsed_back.get("par", 0)) == 1, "saved par mismatch")

	# CWL clipboard export + import text roundtrip
	var exported_text: String = editor._export_to_clipboard()
	await process_frame
	_assert(exported_text.contains("format = \"cwl/1\"") and exported_text.contains("UI Solvable"), "exported text missing content")
	editor._on_cwl_import_requested(exported_text, true)
	await process_frame
	_assert(editor._doc.title == "UI Solvable", "imported text should restore title")

	# Pack management
	editor._convert_to_pack()
	_assert(_pack_titles(editor).size() == 1 and editor._title_label.text.begins_with("[1/1] "),
		"convert should create a one-level pack")
	editor._pack_add()
	_assert(_pack_titles(editor).size() == 2 and editor._title_label.text.begins_with("[2/2] "),
		"add should append a level and select it")
	editor._pack_duplicate()
	_assert(_pack_titles(editor).size() == 3, "duplicate should create 3 levels")
	editor._pack_move(-1)
	editor._pack_delete()
	_assert(_pack_titles(editor).size() == 2, "delete should leave 2 levels")
	var pack_path: String = custom_dir.path_join("ui_pack.cwl")
	var pack_save: Dictionary = editor._save_current(pack_path)
	_assert(bool(pack_save.get("ok", false)), "pack save should succeed: %s" % str(pack_save.get("error", "")))
	editor.open_path(pack_path)
	await process_frame
	_assert(_pack_titles(editor).size() == 2 and editor._title_label.text.begins_with("[1/2] "),
		"reopened pack should have 2 levels")
	await _test_pack_dirty_state(editor, custom_dir)

	# Playtest isolation and completion flow
	var play_doc: EditorDocument = _make_solvable_doc()
	editor.open_level_dict(play_doc.to_level_dict())
	await process_frame
	editor._enter_playtest()
	await process_frame
	editor._on_playtest_solve_pressed()
	_assert(editor._solver_running, "playtest solve should start")
	editor._return_to_edit_mode()
	for _i in 5:
		await process_frame
	_assert(
		not editor.is_playtesting() and not editor._solver_running and not editor._autoplay_active
			and editor._doc.solution.is_empty(),
		"leaving playtest while solving must discard the old result"
	)
	editor._enter_playtest()
	await process_frame
	_assert(editor.is_playtesting(), "editor should be in playtest mode")
	_assert(editor._edit_chrome.visible == false, "edit chrome should hide in playtest")
	_assert(editor._playtest_hud.visible, "playtest HUD should show")
	_assert(editor._board_view.deadlock_warning_enabled, "playtest should always enable deadlock detection")
	var save_file_before: String = FileAccess.get_file_as_string(cfg_path)
	editor._on_rig_cell_clicked(CubeTopology.FACE_F, 0, 1)
	_assert(editor._play_selected_crate == Vector3i(CubeTopology.FACE_F, 0, 1),
		"clicking a crate in playtest should select it")
	_assert(editor._play_waypoint_moves.has(Vector3i(CubeTopology.FACE_F, 0, 2)),
		"selected crate should expose reachable waypoint")
	_assert(editor._play_waypoint_trajectories.has(Vector3i(CubeTopology.FACE_F, 0, 2)),
		"selected crate should expose waypoint trajectory")
	var play_target := Vector3i(CubeTopology.FACE_F, 0, 2)
	editor._update_playtest_hover(play_target.x, play_target.y, play_target.z)
	var preview: MeshInstance3D = editor._board_view.get("_path_preview") as MeshInstance3D
	_assert(preview != null and preview.mesh != null,
		"hovering playtest waypoint should show trajectory preview")
	editor._on_rig_cell_clicked(CubeTopology.FACE_F, 0, 2)
	for _i in 60:
		if editor._playtest_complete.visible:
			break
		await process_frame
	_assert(editor._play_board.is_solved(), "clicking waypoint should autoplay crate to target")
	_assert(editor._playtest_complete.visible, "playtest completion dialog should show")
	editor._return_to_edit_mode()
	await process_frame
	_assert(not editor.is_playtesting(), "return to edit should exit playtest mode")
	_assert(sm.get_best_moves(editor._doc.id) == 0, "playtest must not write challenge records")
	_assert(not sm.has_active_session(), "playtest must not write active session")
	_assert(FileAccess.get_file_as_string(cfg_path) == save_file_before, "playtest must not modify progress.cfg")

	# Undo/redo in playtest
	editor._enter_playtest()
	await process_frame
	editor._playtest_activate(CubeTopology.FACE_F, 0, 0)
	_assert(editor._play_board.is_solved(), "playtest solved before undo")
	editor._playtest_undo()
	_assert(not editor._play_board.is_solved(), "playtest undo should unsolve")
	editor._playtest_redo()
	_assert(editor._play_board.is_solved(), "playtest redo should solve again")
	editor._playtest_undo_all()
	_assert(
		editor._play_board.moves_count == 0 and not editor._play_board.is_solved()
		and editor._play_board.can_redo(),
		"playtest undo_all should rewind and keep redo available"
	)
	_assert(editor._btn_pt_undo_all.disabled and not editor._btn_pt_redo.disabled, "playtest buttons should reflect undo_all state")
	editor._playtest_redo()
	_assert(editor._play_board.is_solved(), "playtest redo after undo_all should solve again")
	editor._return_to_edit_mode()
	await process_frame
	_assert(not editor.is_playtesting() and editor._edit_chrome.visible, "return to edit restores edit chrome")
	_assert(editor._board_view.get("_board") == editor._preview_board, "return to edit rebinds preview board")
	await _test_playtest_playback(editor, main, sm)
	await _test_hover_bounds_regression(editor)

	# Responsive portrait layout + localization
	var root_vp: Window = get_root()
	var old_size: Vector2i = root_vp.size
	root_vp.size = Vector2i(430, 820)
	await process_frame
	editor._apply_responsive_layout()
	await process_frame
	_assert(editor._is_portrait, "narrow viewport should use portrait layout")
	_assert(editor._toolbox_container is HBoxContainer, "portrait toolbox should be horizontal")
	_assert(editor._toolbox_panel.offset_bottom == 0.0 and editor._toolbox_panel.offset_top < 0.0,
		"portrait toolbox should dock at bottom")
	_assert(editor._btn_top_overflow.visible, "portrait top bar should show overflow menu")
	_assert(editor._btn_inspector_toggle.visible, "portrait top bar should show inspector toggle")
	_assert(not editor._inspector_panel.visible, "portrait inspector drawer should start collapsed")
	editor._on_inspector_toggle_pressed()
	_assert(editor._inspector_panel.visible, "inspector toggle should open drawer")
	root_vp.size = Vector2i(1152, 648)
	await process_frame
	editor._apply_responsive_layout()
	await process_frame
	_assert(not editor._is_portrait, "desktop layout restored")
	_assert(editor._inspector_panel.visible and editor._file_buttons.visible, "desktop panels should be visible")
	_assert(editor._toolbox_container is VBoxContainer, "desktop toolbox should be vertical")

	TranslationServer.set_locale("zh_CN")
	main.call("_refresh_localized_ui")
	_assert(editor._lbl_size.text == "尺寸" and editor._lbl_par.text == "目标步数", "zh_CN inspector labels should update")
	_assert(editor._btn_copy.text == "复制" and editor._btn_paste.text == "粘贴", "zh_CN copy/paste labels should update")
	TranslationServer.set_locale("en")
	main.call("_refresh_localized_ui")
	_assert(editor._lbl_size.text == "Size" and editor._lbl_par.text == "Par", "en inspector labels should update")
	_assert(editor._btn_copy.text == "Copy" and editor._btn_paste.text == "Paste", "en copy/paste labels should update")

	# New confirms before discarding a dirty draft
	editor._apply_meta_change("title", "Dirty Draft", "meta:test:dirty")
	editor._on_new_pressed()
	_assert(editor._modal_overlay.visible and editor._pending_confirm_action == "new_level",
		"new on a dirty draft should ask before discarding")
	_assert(editor._doc.title == "Dirty Draft", "draft must remain until discard is confirmed")
	var modal_buttons: Array[Node] = editor._modal_buttons.get_children()
	(modal_buttons[modal_buttons.size() - 1] as Button).pressed.emit()
	await process_frame
	_assert(not editor._modal_overlay.visible and editor._doc.title == "" and not editor._is_dirty(),
		"confirming discard should create a clean blank draft")

	# Exit editor returns to main menu and restores gameplay board
	editor._current_path = ""
	_assert(not editor.is_dirty(), "blank confirmed draft should stay clean before exit")
	editor.request_exit()
	await process_frame
	_assert(int(main.get("_screen")) == 0, "closing editor should return to MAIN_MENU")
	_assert(not editor.is_active(), "editor should deactivate")
	_assert(main.get("_board_view").get("_board") == main.get("_board"), "world should rebind gameplay board")

	get_root().remove_child(main)
	main.free()
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	_remove_dir_recursive(custom_dir)


func _test_hover_bounds_regression(editor: LevelEditorController) -> void:
	var doc2: EditorDocument = EditorDocument.create_empty(2, "empty")
	editor.open_level_dict(doc2.to_level_dict())
	await process_frame
	editor._set_tool(LevelEditorController.Tool.CRATE)
	editor._on_rig_cell_hovered_raw(CubeTopology.FACE_B, 1, 1)
	_assert(editor._hover_cell == Vector3i(CubeTopology.FACE_B, 1, 1),
		"hover should accept an in-bounds cell on a 2x2 board")
	editor._apply_resize(1, "center")
	_assert(editor._doc.size == 1, "shrink to 1x1 should succeed")
	_assert(editor._hover_cell == Vector3i(-1, -1, -1), "resize should clear stale hover cell")
	editor._on_rig_cell_hovered_raw(CubeTopology.FACE_B, 1, 1)
	_assert(editor._hover_cell == Vector3i(-1, -1, -1),
		"out-of-bounds hover should be ignored on a 1x1 board")
	var doc2b: EditorDocument = EditorDocument.create_empty(2, "empty")
	editor.open_level_dict(doc2b.to_level_dict())
	await process_frame
	editor._on_rig_cell_hovered_raw(CubeTopology.FACE_B, 1, 1)
	var doc1: EditorDocument = EditorDocument.create_empty(1, "empty")
	editor.open_level_dict(doc1.to_level_dict())
	await process_frame
	_assert(editor._hover_cell == Vector3i(-1, -1, -1),
		"opening a smaller level should clear hover from the previous board")
	_assert(editor._rig.board_size == editor._doc.size, "rig board size should match the new document")


func _pack_titles(editor: LevelEditorController) -> Array[String]:
	var bridge := AlgorithmBridge.new()
	var serialized: Dictionary = editor._serialize_current_text()
	var parsed: Array[Dictionary] = bridge.parse_pack(str(serialized.get("text", "")))
	var titles: Array[String] = []
	for item in parsed:
		titles.append(str(item.get("title", "")))
	return titles


func _test_pack_dirty_state(editor: LevelEditorController, custom_dir: String) -> void:
	var doc_a: EditorDocument = _make_solvable_doc()
	doc_a.id = "dirty-a"
	doc_a.title = "Dirty A"
	var doc_b: EditorDocument = doc_a.copy()
	doc_b.id = "dirty-b"
	doc_b.title = "Dirty B"
	var pack_path: String = custom_dir.path_join("dirty_pack.cwl")
	var saved: Dictionary = editor._store.save_pack(
		[doc_a.to_level_dict(), doc_b.to_level_dict()], pack_path
	)
	_assert(bool(saved.get("ok", false)), "dirty-state fixture pack save should succeed")
	editor._autosave_timer.stop()
	editor._store.clear_autosave()
	editor.open_path(pack_path)
	await process_frame
	_assert(not editor.is_dirty() and _pack_titles(editor) == ["Dirty A", "Dirty B"],
		"opened saved pack should be clean with original order")
	_assert(editor._autosave_timer.is_stopped() and not FileAccess.file_exists(editor._store.autosave_path()),
		"loading a saved pack should not trigger an autosave write")

	editor._pack_move(1)
	_assert(editor.is_dirty() and _pack_titles(editor) == ["Dirty B", "Dirty A"],
		"reordering a saved pack should mark it dirty")
	_assert(editor._title_label.text.ends_with("•"), "dirty pack title should show the modified marker")
	editor._pack_move(-1)
	_assert(not editor.is_dirty() and _pack_titles(editor) == ["Dirty A", "Dirty B"],
		"moving a pack level back to its saved position should restore clean state")

	editor._pack_move(1)
	var failed_save: Dictionary = editor._save_current(
		custom_dir.path_join("missing_parent").path_join("dirty_pack.cwl")
	)
	_assert(not bool(failed_save.get("ok", true)) and editor.is_dirty(),
		"failed pack save should keep dirty state")
	var saved_move: Dictionary = editor._save_current(pack_path)
	_assert(bool(saved_move.get("ok", false)) and not editor.is_dirty(),
		"successful pack save should mark reordered pack clean")
	editor.open_path(pack_path)
	await process_frame
	_assert(not editor.is_dirty() and _pack_titles(editor) == ["Dirty B", "Dirty A"],
		"reopened pack should preserve reordered level order")

	editor._pack_delete()
	_assert(editor.is_dirty() and _pack_titles(editor) == ["Dirty A"],
		"deleting a saved pack level should mark it dirty")
	var saved_delete: Dictionary = editor._save_current(pack_path)
	_assert(bool(saved_delete.get("ok", false)) and not editor.is_dirty(),
		"successful pack save should mark deleted pack clean")
	editor.open_path(pack_path)
	await process_frame
	_assert(not editor.is_dirty() and _pack_titles(editor) == ["Dirty A"],
		"reopened pack should preserve deleted level result")


func _test_playtest_playback(
	editor: LevelEditorController, main: Node, sm: SaveManager
) -> void:
	var lv: Dictionary = CwlLoader.load_level_from_pack(
		GameCatalog.pack_file_path("01_practice"), 1
	)
	var bridge := AlgorithmBridge.new()
	var solved: Dictionary = bridge.solve_from_state(
		int(lv["size"]), lv["cells"], lv["dest"], {}
	)
	var moves: Array = solved.get("moves", [])
	_assert(bool(solved.get("ok", false)) and moves.size() == 4,
		"playtest playback fixture should have 4 moves")
	editor.open_level_dict(lv)
	await process_frame

	for instant in [true, false]:
		sm.set_animation_speed("instant" if instant else "normal")
		main.call("_apply_gameplay_settings")
		editor._enter_playtest()
		await process_frame
		editor._start_autoplay(moves)
		var completed: bool = false
		for _i in (600 if instant else 2400):
			if not editor._autoplay_active and editor._playtest_complete.visible:
				completed = true
				break
			await process_frame
		var mode: String = "instant" if instant else "normal"
		_assert(completed, "playtest autoplay should complete with %s animations" % mode)
		_assert(
			editor._play_board.is_solved() and editor._play_board.moves_count == moves.size(),
			"playtest autoplay should apply each of %d moves once (%s, got %d)" % [
				moves.size(), mode, editor._play_board.moves_count
			]
		)
		editor._return_to_edit_mode()
		await process_frame

	sm.set_animation_speed("instant")
	main.call("_apply_gameplay_settings")
	editor._enter_playtest()
	await process_frame
	editor._start_autoplay(moves)
	editor._finish_autoplay()
	for _i in 3:
		await process_frame
	_assert(
		editor._play_board.moves_count == 0 and not editor._playtest_complete.visible,
		"cancelling playtest autoplay before its first step must drop delayed actions"
	)

	editor._start_autoplay(moves)
	await process_frame
	var applied_before_cancel: int = editor._play_board.moves_count
	editor._finish_autoplay()
	for _i in 3:
		await process_frame
	_assert(editor._play_board.moves_count == applied_before_cancel,
		"cancelling playtest autoplay mid-run must stop later queued moves")
	editor._return_to_edit_mode()
	await process_frame

	editor._enter_playtest()
	await process_frame
	editor._start_autoplay(moves)
	editor._finish_autoplay()
	editor._start_autoplay(moves)
	var restarted: bool = false
	for _i in 600:
		if not editor._autoplay_active and editor._playtest_complete.visible:
			restarted = true
			break
		await process_frame
	_assert(
		restarted and editor._play_board.is_solved()
			and editor._play_board.moves_count == moves.size(),
		"restarting playtest autoplay must ignore stale callbacks and apply the new queue once"
	)
	editor._return_to_edit_mode()
	await process_frame


func _test_custom_tab_flow() -> void:
	var custom_dir: String = "user://test_editor_ui_custom_tab"
	_remove_dir_recursive(custom_dir)
	var store: CustomLevelStore = CustomLevelStore.new(custom_dir)
	var doc: EditorDocument = _make_solvable_doc()
	doc.id = "ui-custom-1"
	doc.title = "Custom One"
	var saved: Dictionary = store.save_level(doc.to_level_dict(), custom_dir.path_join("ui_custom_1.cwl"))
	_assert(bool(saved.get("ok", false)), "custom tab fixture save failed")

	var cfg_path: String = "user://test_editor_ui_custom_tab.cfg"
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	var sm: SaveManager = SaveManager.new(cfg_path)
	sm.set_sfx_volume(0.0)
	sm.set_animation_speed("instant")
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = main_scene.instantiate()
	main.set("_save", sm)
	get_root().add_child(main)
	await process_frame
	main.set("_custom_store", CustomLevelStore.new(custom_dir))
	main.call("_show_screen", 1)
	await process_frame
	main.set("_show_custom_levels", true)
	main.call("_populate_level_browser", false)
	await process_frame
	var grid: GridContainer = main.get("_custom_grid")
	_assert(grid != null and grid.get_child_count() >= 1, "custom tab should show saved custom level card")
	var entries: Dictionary = main.get("_custom_entries_by_idx")
	_assert(entries.has(1), "custom entry index map should have entry 1")
	var file_before: String = FileAccess.get_file_as_string(cfg_path)
	main.call("_on_custom_card_selected", 1)
	await process_frame
	_assert(bool(main.get("_playing_custom")), "selecting custom card should enter custom playback")
	var board: BoardState = main.get("_board")
	_assert(board.level_id == "ui-custom-1", "custom board id mismatch")
	# Solve custom level in gameplay and make sure SaveManager stays untouched
	var solved: bool = false
	for _i in 20:
		var owner: Vector3i = board.find_owner_pusher(CubeTopology.FACE_F, 0, 0)
		if owner.x >= 0:
			var ev: Dictionary = board.apply_move(owner.x, owner.y, owner.z)
			if bool(ev.get("ok", false)) and board.is_solved():
				solved = true
				break
		await process_frame
	_assert(solved, "custom level should be solvable in gameplay")
	main.call("_on_level_solved")
	await process_frame
	_assert(sm.get_best_moves("ui-custom-1") == 0, "custom playback must not write built-in records")
	_assert(FileAccess.get_file_as_string(cfg_path) == file_before, "custom playback must not modify progress.cfg")
	get_root().remove_child(main)
	main.free()
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	_remove_dir_recursive(custom_dir)
