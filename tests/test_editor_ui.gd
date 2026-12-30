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
	await _test_net_view_geometry()
	await _test_editor_flow()
	await _test_custom_tab_flow()
	if _failures == 0:
		print("EDITOR UI TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("EDITOR UI TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _test_net_view_geometry() -> void:
	var doc: EditorDocument = _make_solvable_doc()
	var net: EditorNetView2D = EditorNetView2D.new()
	net.size = Vector2(640, 480)
	get_root().add_child(net)
	await process_frame
	net.bind_document(doc)
	for face in CubeTopology.FACE_COUNT:
		for r in 4:
			for c in 4:
				var rect: Rect2 = net.cell_rect_for(face, r, c)
				var hit: Vector3i = net.cell_at_position(rect.get_center())
				_assert(hit == Vector3i(face, r, c),
					"net geometry mismatch for %s expected %s got %s" % [str(Vector3i(face, r, c)), str(Vector3i(face, r, c)), str(hit)])
	_assert(net.cell_at_position(Vector2(1, 1)) == Vector3i(-1, -1, -1), "net click outside should return invalid")
	var blank_doc: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	net.bind_document(blank_doc)
	net.set_selected_face(CubeTopology.FACE_F)
	var handles: Dictionary = net.get_expand_handles()
	_assert(handles.size() == 4, "net should expose four expand handles on active face")
	for corner in EditorNetView2D.EXPAND_CORNERS:
		var rect: Rect2 = handles.get(corner, Rect2())
		var center: Vector2 = rect.get_center()
		_assert(net.expand_handle_at(center) == corner, "net expand handle hit mismatch for %s" % corner)
		_assert(net.cell_at_position(center) == Vector3i(-1, -1, -1),
			"net expand handle should sit outside face cells (%s)" % corner)
	net.bind_document(doc)
	_assert(net.get_expand_handles().size() == 4, "net expand handles should remain available on edited levels")
	get_root().remove_child(net)
	net.free()


func _test_editor_flow() -> void:
	var cfg_path: String = "user://test_editor_ui.cfg"
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))
	var custom_dir: String = "user://test_editor_ui_custom"
	_remove_dir_recursive(custom_dir)
	var sm: SaveManager = SaveManager.new(cfg_path)
	sm.set_sound_enabled(false)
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
	editor._rig.set_view_preset("B", false)
	await process_frame
	_assert(editor._expand_face_3d == CubeTopology.FACE_B and editor._expand_handles_3d.size() == 4,
		"3D expand handles should follow camera-facing face without clicking the face")
	editor._rig.set_view_preset("Iso", false)
	await process_frame
	_assert(editor._expand_face_3d == CubeTopology.FACE_F,
		"iso view should restore handles to the selected visible face")
	_assert(editor._doc.get_cell(CubeTopology.FACE_U, 1, 1) == EditorDocument.CELL_EMPTY, "3-face template U empty")
	_assert(editor._doc.get_cell(CubeTopology.FACE_D, 1, 1) == EditorDocument.CELL_WALL, "3-face template D wall")

	# Resize strategy on blank template
	editor._apply_resize(5, "topleft")
	_assert(editor._doc.size == 5 and editor._doc.cells.size() == 150, "resize to 5x5 top-left")
	editor._apply_resize(4, "topleft")
	_assert(editor._doc.size == 4, "resize back to 4x4")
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

	# Place/erase/undo/redo via tools
	editor._set_tool(LevelEditorController.Tool.WALL)
	var cell := Vector3i(CubeTopology.FACE_F, 1, 1)
	editor._apply_tool_at(cell, "stroke:t1", false, true)
	_assert(editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL, "wall tool should place wall")
	_assert(editor._preview_board.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL, "preview board should update")
	_assert(not editor._doc.can_resize() and editor._spin_size.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"edited level should lock manual resizing and size spinbox")
	_assert(editor._expand_handles_3d.size() == 4, "edited level should keep 3D expand handles visible")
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
	_assert(editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_EMPTY, "undo should revert wall")
	_assert(editor._doc.can_resize() and editor._spin_size.mouse_filter == Control.MOUSE_FILTER_STOP,
		"undo back to blank template should unlock resizing")
	editor._do_redo()
	_assert(editor._doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL, "redo should restore wall")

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

	# 2D face operations + view toggle
	editor._set_view_mode(true)
	_assert(editor._view2d_panel.visible, "2D panel should be visible")
	_assert(editor._expand_handles_3d.is_empty(), "3D expand handles should hide in 2D view")
	editor._selected_face = CubeTopology.FACE_L
	editor._face_op("fill_wall")
	_assert(editor._doc.get_cell(CubeTopology.FACE_L, 1, 1) == EditorDocument.CELL_WALL, "fill wall face op")
	editor._face_op("clear")
	_assert(editor._doc.get_cell(CubeTopology.FACE_L, 1, 1) == EditorDocument.CELL_EMPTY, "clear face op")
	editor._set_view_mode(false)
	_assert(not editor._view2d_panel.visible, "2D panel should hide in 3D mode")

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
	_assert(EditorDocument.severity(editor._validation_issues) == "ok",
		"solvable draft should validate cleanly")
	_assert(editor._issues_list.get_child_count() == 0, "valid draft should have empty issue list")
	editor._show_issues_popup()
	_assert(not editor._issues_popup.visible, "issues popup should stay hidden when validation passes")
	editor._on_solver_start_pressed()
	_assert(editor._solver_running, "solver should start for valid draft")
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
	editor._pack_add()
	_assert(editor._pack_docs.size() == 2 and editor._is_pack, "convert/add pack should create 2 levels")
	editor._pack_duplicate()
	_assert(editor._pack_docs.size() == 3, "duplicate should create 3 levels")
	editor._pack_move(-1)
	editor._pack_delete()
	_assert(editor._pack_docs.size() == 2, "delete should leave 2 levels")
	var pack_path: String = custom_dir.path_join("ui_pack.cwl")
	var pack_save: Dictionary = editor._store.save_pack(
		[editor._pack_docs[0].to_level_dict(), editor._pack_docs[1].to_level_dict()], pack_path
	)
	_assert(bool(pack_save.get("ok", false)), "pack save should succeed")
	editor.open_path(pack_path)
	await process_frame
	_assert(editor._is_pack and editor._pack_docs.size() == 2, "reopened pack should have 2 levels")

	# Playtest isolation and completion flow
	var play_doc: EditorDocument = _make_solvable_doc()
	editor.open_level_dict(play_doc.to_level_dict())
	await process_frame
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
	editor._return_to_edit_mode()
	await process_frame
	_assert(not editor.is_playtesting() and editor._edit_chrome.visible, "return to edit restores edit chrome")
	_assert(editor._board_view.get("_board") == editor._preview_board, "return to edit rebinds preview board")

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
	editor._saved_state = editor._doc.capture_state()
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
	sm.set_sound_enabled(false)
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
