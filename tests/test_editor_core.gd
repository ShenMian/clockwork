extends SceneTree
## Headless unit tests for EditorDocument / EditorHistory / CustomLevelStore
## and the Rust GDExtension CWL writer wrappers.
##
## Run: godot --headless --path . --script res://tests/test_editor_core.gd

var _failures: int = 0
var _checks: int = 0


class FakeParseBridge extends AlgorithmBridge:
	var single_response: Dictionary = {}
	var pack_response: Array[Dictionary] = []

	func _init() -> void:
		available = true

	func parse_level(_text: String) -> Dictionary:
		return single_response

	func parse_pack(_text: String) -> Array[Dictionary]:
		return pack_response


func _init() -> void:
	_test_document_roundtrip()
	_test_document_bounds_guards()
	_test_extended_pipes_and_truncation()
	_test_resize_and_face_ops()
	_test_validation_levels()
	_test_history()
	_test_editor_pack()
	_test_document_analysis_cache()
	_test_custom_store()
	_test_parse_text_rules()
	_test_bridge_writer()
	if _failures == 0:
		print("EDITOR CORE TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("EDITOR CORE TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _bridge() -> AlgorithmBridge:
	return AlgorithmBridge.new()


func _find_codes(issues: Array[Dictionary]) -> Dictionary:
	var out: Dictionary = {}
	for issue in issues:
		out[str(issue.get("code", ""))] = true
	return out


func _make_small_level_dict() -> Dictionary:
	var doc: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	doc.id = "unit-small"
	doc.title = "Unit Small"
	doc.pack = "unit"
	doc.difficulty = "Practice"
	doc.par = 5
	doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_CRATE, false)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_EMPTY, true)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 2, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	return doc.to_level_dict()


func _test_document_roundtrip() -> void:
	var src: Dictionary = CwlLoader.load_level_from_pack("res://levels/pm3d_packs/12_impossible.cwl", 1)
	_assert(bool(src.get("ok", false)), "impossible #1 load failed")
	var doc: EditorDocument = EditorDocument.from_level_dict(src)
	var out: Dictionary = doc.to_level_dict()
	var bridge: AlgorithmBridge = _bridge()
	var write_res: Dictionary = bridge.write_level(out)
	_assert(bool(write_res.get("ok", false)), "bridge write_level failed: %s" % str(write_res.get("error", "")))
	var reparsed: Dictionary = bridge.parse_level(str(write_res.get("text", "")))
	_assert(bool(reparsed.get("ok", false)), "bridge parse_level reparse failed: %s" % str(reparsed.get("error", "")))
	_assert(str(reparsed.get("id", "")) == str(src.get("id", "")), "id roundtrip mismatch")
	_assert(str(reparsed.get("title", "")) == str(src.get("title", "")), "title roundtrip mismatch")
	_assert(str(reparsed.get("pack", "")) == str(src.get("pack", "")), "pack roundtrip mismatch")
	_assert(int(reparsed.get("par", -1)) == int(src.get("par", -2)), "par roundtrip mismatch")
	_assert(int(reparsed.get("size", 0)) == int(src.get("size", 1)), "size roundtrip mismatch")
	_assert(str(reparsed.get("default_face", "")) == str(src.get("default_face", "")), "default_face mismatch")
	_assert(reparsed.get("cells") == src.get("cells"), "cells roundtrip mismatch")
	_assert(reparsed.get("dest") == src.get("dest"), "dest roundtrip mismatch")

	# Sparse -> all-face dense with default wall preserved
	var small: Dictionary = _make_small_level_dict()
	var small_doc: EditorDocument = EditorDocument.from_level_dict(small)
	_assert(small_doc.size == 4 and small_doc.default_face == "wall", "small doc meta mismatch")
	_assert(small_doc.get_cell(CubeTopology.FACE_L, 0, 0) == EditorDocument.CELL_WALL, "three-face template L face should be wall")
	var stats_doc: EditorDocument = EditorDocument.create_empty(4, "wall", false)
	stats_doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_CRATE, false)
	stats_doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_EMPTY, true)
	stats_doc.set_cell_full(CubeTopology.FACE_F, 0, 2, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	var stats: Dictionary = stats_doc.get_stats()
	_assert(
		int(stats["crates"]) == 1 and int(stats["targets"]) == 1
			and int(stats["pushers"]) == 1 and int(stats["active_faces"]) == 1,
		"get_stats should count pieces and distinct active faces in one pass"
	)

	# Template presets
	var empty6: EditorDocument = EditorDocument.create_empty(4, "empty")
	_assert(empty6.default_face == "empty", "empty6 default face")
	for f in CubeTopology.FACE_COUNT:
		_assert(empty6.get_cell(f, 1, 1) == EditorDocument.CELL_EMPTY, "empty6 cell should be empty")
	_assert(empty6.get_cell(0, 0, 0) == EditorDocument.CELL_EMPTY, "empty6 corner empty")
	var blank: EditorDocument = EditorDocument.create_empty(4, "wall", false)
	_assert(blank.get_cell(CubeTopology.FACE_U, 0, 0) == EditorDocument.CELL_WALL, "blank wall template")
	var three: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	_assert(three.get_cell(CubeTopology.FACE_U, 2, 2) == EditorDocument.CELL_EMPTY, "three-face U empty")
	_assert(three.get_cell(CubeTopology.FACE_D, 2, 2) == EditorDocument.CELL_WALL, "three-face D wall")


func _test_document_bounds_guards() -> void:
	var doc: EditorDocument = EditorDocument.create_empty(1, "empty")
	_assert(doc.cells.size() == 6 and doc.dest.size() == 6, "1x1 document buffers should have 6 cells")
	_assert(not doc.get_dest(4, 1, 1), "get_dest should reject out-of-bounds coordinates")
	_assert(doc.get_cell(4, 1, 1) == EditorDocument.CELL_EMPTY, "get_cell should reject out-of-bounds coordinates")
	_assert(not doc.get_dest(6, 0, 0), "get_dest should reject out-of-range faces")
	_assert(doc.get_cell(-1, 0, 0) == EditorDocument.CELL_EMPTY, "get_cell should reject negative coordinates")
	var short_doc: EditorDocument = EditorDocument.create_empty(2, "empty")
	short_doc.dest.resize(6)
	_assert(not short_doc.get_dest(1, 1, 1), "get_dest should guard against truncated dest buffers")


func _test_extended_pipes_and_truncation() -> void:
	var doc: EditorDocument = EditorDocument.create_empty(4, "empty")
	var base := Vector3i(CubeTopology.FACE_F, 0, 3)
	doc.set_cell_full(base.x, base.y, base.z, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	var max_len: int = doc.max_extension_len(base)
	_assert(max_len >= 6, "cross-edge max extension should be at least 6, got %d" % max_len)
	var eff: int = doc.set_extension(base, 3)
	_assert(eff == 3, "set_extension should return 3, got %d" % eff)
	var path: Array[Vector3i] = doc.extension_path(base)
	_assert(path.size() == 3, "extension path size should be 3")
	_assert(path[0] == Vector3i(CubeTopology.FACE_R, 0, 0), "cross-edge step should land on R(0,0), got %s" % str(path[0]))
	_assert(path[2] == Vector3i(CubeTopology.FACE_R, 0, 2), "cross-edge third step should be R(0,2)")
	var lv: Dictionary = doc.to_level_dict()
	_assert(Array(lv["extended"]).size() == 1 and str(Array(lv["extended"])[0]) == "F14:3",
		"extended entry should be F14:3, got %s" % str(lv.get("extended", [])))
	var cells: PackedByteArray = lv["cells"]
	var idx_r00: int = CubeTopology.cell_index(CubeTopology.FACE_R, 0, 0, 4)
	_assert(int(cells[idx_r00]) == EditorDocument.CELL_PIPE_BASE + CubeTopology.DIR_R,
		"pipe cell R00 direction mismatch")

	# Roundtrip through Rust writer/parser preserves extension pipes
	var bridge: AlgorithmBridge = _bridge()
	var wr: Dictionary = bridge.write_level(lv)
	_assert(bool(wr.get("ok", false)), "write cross-edge level failed: %s" % str(wr.get("error", "")))
	var reparsed: Dictionary = bridge.parse_level(str(wr.get("text", "")))
	_assert(bool(reparsed.get("ok", false)), "parse cross-edge level failed")
	_assert(reparsed.get("cells") == cells, "cross-edge pipe cells lost in roundtrip")
	var doc2: EditorDocument = EditorDocument.from_level_dict(reparsed)
	_assert(doc2.get_extension(base) == 3, "reparsed extension length mismatch: %d" % doc2.get_extension(base))

	# Obstacle in path auto-truncates extension
	doc.set_cell_full(CubeTopology.FACE_R, 0, 1, EditorDocument.CELL_WALL, false)
	_assert(doc.get_extension(base) == 1,
		"extension should truncate to 1 after wall at R(0,1), got %d" % doc.get_extension(base))
	var lv2: Dictionary = doc.to_level_dict()
	var cells2: PackedByteArray = lv2["cells"]
	_assert(int(cells2[CubeTopology.cell_index(CubeTopology.FACE_R, 0, 2, 4)]) == EditorDocument.CELL_EMPTY,
		"truncated pipe cell R02 should be empty")
	_assert(int(cells2[CubeTopology.cell_index(CubeTopology.FACE_R, 0, 1, 4)]) == EditorDocument.CELL_WALL,
		"wall cell should remain wall")

	# Placing crate also blocks
	doc.set_cell_full(CubeTopology.FACE_R, 0, 1, EditorDocument.CELL_CRATE, false)
	_assert(doc.get_extension(base) == 1, "extension should remain 1 with crate at R(0,1)")
	doc.set_extension(base, 0)
	_assert(doc.get_extension(base) == 0 and doc.extension_path(base).is_empty(), "clearing extension failed")

	# Multi-extension collision: second pusher's path cannot overlap first pipe
	var base2 := Vector3i(CubeTopology.FACE_F, 0, 0)
	doc.set_cell_full(base2.x, base2.y, base2.z, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 3, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_D, false)
	doc.set_extension(base, 2)
	var max2: int = doc.max_extension_len(base2)
	_assert(max2 <= 2, "second extension should be blocked before overlapping base, got %d" % max2)


func _test_resize_and_face_ops() -> void:
	var doc: EditorDocument = EditorDocument.create_empty(4, "empty")
	doc.set_cell_full(CubeTopology.FACE_F, 1, 2, EditorDocument.CELL_CRATE, true)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_U, false)
	doc.set_extension(Vector3i(CubeTopology.FACE_F, 0, 0), 2)
	_assert(doc.resize_with_mode(6, "center"), "resize 4->6 center should change")
	_assert(doc.cells.size() == 6 * 6 * 6, "resized buffer length mismatch")
	_assert(doc.get_cell(CubeTopology.FACE_F, 2, 3) == EditorDocument.CELL_CRATE, "center resize crate position")
	_assert(doc.get_dest(CubeTopology.FACE_F, 2, 3), "center resize dest flag")
	_assert(doc.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_U,
		"center resize pusher position")
	_assert(doc.get_extension(Vector3i(CubeTopology.FACE_F, 1, 1)) == 2, "center resize extension remap")
	_assert(doc.get_cell(CubeTopology.FACE_F, 0, 0) == EditorDocument.CELL_EMPTY, "new border cell empty")
	_assert(doc.resize_with_mode(4, "center"), "resize 6->4 center should change")
	_assert(doc.get_cell(CubeTopology.FACE_F, 1, 2) == EditorDocument.CELL_CRATE, "center shrink crate back")
	_assert(doc.get_cell(CubeTopology.FACE_F, 0, 0) == EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_U,
		"center shrink pusher back")

	# Top-left mode keeps top-left cells
	var doc_tl: EditorDocument = EditorDocument.create_empty(4, "empty")
	doc_tl.set_cell_full(CubeTopology.FACE_U, 0, 1, EditorDocument.CELL_CRATE, true)
	doc_tl.set_cell_full(CubeTopology.FACE_U, 3, 3, EditorDocument.CELL_WALL, false)
	doc_tl.resize_with_mode(2, "topleft")
	_assert(doc_tl.get_cell(CubeTopology.FACE_U, 0, 1) == EditorDocument.CELL_CRATE, "topleft keeps top-left crate")
	_assert(doc_tl.get_dest(CubeTopology.FACE_U, 0, 1), "topleft keeps dest")

	# Corner anchored resize modes keep existing cells relative to the opposite corner
	var corner_cases: Dictionary = {
		"top_left": Vector2i(2, 3),
		"top_right": Vector2i(2, 2),
		"bottom_left": Vector2i(1, 3),
		"bottom_right": Vector2i(1, 2),
	}
	for mode in corner_cases.keys():
		var cdoc: EditorDocument = EditorDocument.create_empty(4, "empty")
		cdoc.set_cell_full(CubeTopology.FACE_F, 1, 2, EditorDocument.CELL_CRATE, true)
		cdoc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
		cdoc.set_extension(Vector3i(CubeTopology.FACE_F, 0, 0), 2)
		_assert(cdoc.resize_with_mode(5, mode), "resize 4->5 %s should change" % mode)
		var mapped: Vector2i = corner_cases[mode]
		_assert(cdoc.get_cell(CubeTopology.FACE_F, mapped.x, mapped.y) == EditorDocument.CELL_CRATE,
			"%s resize crate position" % mode)
		_assert(cdoc.get_dest(CubeTopology.FACE_F, mapped.x, mapped.y), "%s resize dest flag" % mode)
		var row_off: int = mapped.x - 1
		var col_off: int = mapped.y - 2
		var mapped_pusher := Vector3i(CubeTopology.FACE_F, row_off, col_off)
		_assert(cdoc.get_cell(mapped_pusher.x, mapped_pusher.y, mapped_pusher.z)
			== EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, "%s resize pusher position" % mode)
		_assert(cdoc.get_extension(mapped_pusher) == 2, "%s resize extension remap" % mode)

	# 3D corner expansion keeps all faces aligned to the same world corner.
	var world_doc: EditorDocument = EditorDocument.create_empty(4, "empty")
	for f in EditorDocument.FACE_COUNT:
		world_doc.set_cell_full(f, 1, 1, EditorDocument.CELL_CRATE, true)
	_assert(world_doc.resize_toward_corner(5, CubeTopology.FACE_F, "top_right"),
		"world corner expansion should change")
	var expected_offsets: Dictionary = {
		CubeTopology.FACE_U: Vector2i(0, 0),
		CubeTopology.FACE_F: Vector2i(1, 0),
		CubeTopology.FACE_R: Vector2i(1, 1),
		CubeTopology.FACE_L: Vector2i(1, 0),
		CubeTopology.FACE_B: Vector2i(1, 1),
		CubeTopology.FACE_D: Vector2i(1, 0),
	}
	for f in EditorDocument.FACE_COUNT:
		var off: Vector2i = expected_offsets[f]
		_assert(
			world_doc.get_cell(f, 1 + off.x, 1 + off.y) == EditorDocument.CELL_CRATE
			and world_doc.get_dest(f, 1 + off.x, 1 + off.y),
			"world corner expansion mapping mismatch on face %d" % f
		)
	var shrink_doc: EditorDocument = EditorDocument.create_empty(4, "empty")
	for f in EditorDocument.FACE_COUNT:
		shrink_doc.set_cell_full(f, 1, 1, EditorDocument.CELL_CRATE, true)
	_assert(shrink_doc.resize_toward_corner(3, CubeTopology.FACE_F, "top_right"),
		"world corner shrink should change")
	for f in EditorDocument.FACE_COUNT:
		var off: Vector2i = expected_offsets[f]
		_assert(
			shrink_doc.get_cell(f, 1 - off.x, 1 - off.y) == EditorDocument.CELL_CRATE
			and shrink_doc.get_dest(f, 1 - off.x, 1 - off.y),
			"world corner shrink mapping mismatch on face %d" % f
		)

	# New border cells inherit a uniform wall face; all other faces default to empty floor.
	var uniform_doc: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	uniform_doc.set_cell_full(CubeTopology.FACE_F, 2, 2, EditorDocument.CELL_CRATE, false)
	_assert(uniform_doc.resize_with_mode(5, "top_left"), "uniform fill resize should change")
	_assert(uniform_doc.get_cell(CubeTopology.FACE_F, 0, 0) == EditorDocument.CELL_EMPTY,
		"mixed face new border should be empty even with default_face wall")
	_assert(uniform_doc.get_cell(CubeTopology.FACE_U, 0, 0) == EditorDocument.CELL_EMPTY,
		"uniform empty face new border should stay empty")
	_assert(uniform_doc.get_cell(CubeTopology.FACE_L, 0, 0) == EditorDocument.CELL_WALL,
		"uniform wall face new border should inherit wall")
	_assert(uniform_doc.get_cell(CubeTopology.FACE_D, 4, 4) == EditorDocument.CELL_WALL,
		"uniform wall face far border should inherit wall")

	var crate_face_doc: EditorDocument = EditorDocument.create_empty(3, "empty")
	for r in 3:
		for c in 3:
			crate_face_doc.set_cell_full(CubeTopology.FACE_F, r, c, EditorDocument.CELL_CRATE, true)
	_assert(crate_face_doc.resize_with_mode(4, "bottom_right"), "uniform crate face resize should change")
	_assert(crate_face_doc.get_cell(CubeTopology.FACE_F, 3, 0) == EditorDocument.CELL_EMPTY
		and not crate_face_doc.get_dest(CubeTopology.FACE_F, 3, 0),
		"uniform non-wall face new border should be empty floor")
	_assert(crate_face_doc.get_cell(CubeTopology.FACE_U, 0, 0) == EditorDocument.CELL_EMPTY,
		"uniform empty neighboring face should stay empty on expansion")

	# Manual resizing is only allowed when every face is uniformly empty or wall.
	var resize_lock_doc: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	_assert(resize_lock_doc.can_resize(), "empty/wall template should allow resizing")
	resize_lock_doc.set_cell_full(CubeTopology.FACE_F, 1, 1, EditorDocument.CELL_WALL, false)
	_assert(not resize_lock_doc.can_resize(), "face mixing empty and wall must lock resizing")
	resize_lock_doc.set_cell_full(CubeTopology.FACE_F, 1, 1, EditorDocument.CELL_EMPTY, false)
	_assert(resize_lock_doc.can_resize(), "restored empty/wall template should allow resizing")
	resize_lock_doc.toggle_dest(CubeTopology.FACE_U, 0, 0)
	_assert(not resize_lock_doc.can_resize(), "target marker must lock resizing")
	resize_lock_doc.toggle_dest(CubeTopology.FACE_U, 0, 0)
	resize_lock_doc.set_cell_full(CubeTopology.FACE_R, 2, 2, EditorDocument.CELL_CRATE, false)
	_assert(not resize_lock_doc.can_resize(), "non-empty/wall entity must lock resizing")

	# Clear mode wipes everything
	var doc_clear: EditorDocument = EditorDocument.create_empty(4, "empty")
	doc_clear.set_cell_full(CubeTopology.FACE_F, 1, 1, EditorDocument.CELL_CRATE, true)
	doc_clear.resize_with_mode(4, "clear") # same size no-op
	_assert(doc_clear.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_CRATE, "same size resize no-op")
	doc_clear.resize_with_mode(5, "clear")
	_assert(doc_clear.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_EMPTY, "clear resize wipes cells")
	_assert(doc_clear.cells.size() == 6 * 5 * 5, "clear resize buffer size")

	# Face rotation / mirror / fill / clear
	var face_doc: EditorDocument = EditorDocument.create_empty(3, "empty")
	face_doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_U, true)
	face_doc.rotate_face(CubeTopology.FACE_F, true)
	var p_idx: int = CubeTopology.cell_index(CubeTopology.FACE_F, 0, 2, 3)
	_assert(face_doc.cells[p_idx] == EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R,
		"rotate CW should move pusher to (0,2) facing R")
	_assert(face_doc.dest[p_idx] == 1, "rotate CW should keep dest flag")
	face_doc.mirror_face(CubeTopology.FACE_F, true)
	var p_idx2: int = CubeTopology.cell_index(CubeTopology.FACE_F, 0, 0, 3)
	_assert(face_doc.cells[p_idx2] == EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_L,
		"horizontal mirror should move pusher to (0,0) facing L")
	face_doc.mirror_face(CubeTopology.FACE_F, false)
	var p_idx3: int = CubeTopology.cell_index(CubeTopology.FACE_F, 2, 0, 3)
	_assert(face_doc.cells[p_idx3] == EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_L,
		"vertical mirror should move pusher down and keep L direction")
	face_doc.set_entity(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_U)
	face_doc.mirror_face(CubeTopology.FACE_F, false)
	_assert(face_doc.get_cell(CubeTopology.FACE_F, 2, 0) == EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_D,
		"vertical mirror should flip U to D")
	_assert(face_doc.fill_face_wall(CubeTopology.FACE_F), "fill wall should change")
	for r in 3:
		for c in 3:
			_assert(face_doc.get_cell(CubeTopology.FACE_F, r, c) == EditorDocument.CELL_WALL, "fill wall cell")
			_assert(not face_doc.get_dest(CubeTopology.FACE_F, r, c), "fill wall clears dest")
	_assert(face_doc.clear_face(CubeTopology.FACE_F), "clear face should change")
	_assert(face_doc.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_EMPTY, "clear face empty")
	face_doc.set_meta_value("default_face", "wall")
	_assert(face_doc.fill_face_with_default(CubeTopology.FACE_F), "fill default should change")
	_assert(face_doc.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_WALL, "fill default wall")

	# Restrict to classic U/F/R front faces
	var front_doc: EditorDocument = EditorDocument.create_empty(3, "empty")
	front_doc.set_cell_full(CubeTopology.FACE_F, 1, 1, EditorDocument.CELL_CRATE, true)
	front_doc.set_cell_full(CubeTopology.FACE_L, 0, 0, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	_assert(front_doc.restrict_to_front_faces(), "restrict front faces should change level")
	for back_face in [CubeTopology.FACE_L, CubeTopology.FACE_B, CubeTopology.FACE_D]:
		for r in 3:
			for c in 3:
				_assert(front_doc.get_cell(back_face, r, c) == EditorDocument.CELL_WALL, "restricted back face must be wall")
				_assert(not front_doc.get_dest(back_face, r, c), "restricted back face dest cleared")
	_assert(front_doc.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_CRATE, "front face crate kept")
	_assert(front_doc.get_dest(CubeTopology.FACE_F, 1, 1), "front face dest kept")

	# Toggle target forbidden on wall, allowed after clearing wall
	face_doc.set_entity(CubeTopology.FACE_U, 0, 0, EditorDocument.CELL_WALL)
	_assert(not face_doc.toggle_dest(CubeTopology.FACE_U, 0, 0), "toggle dest on wall must fail")
	face_doc.set_entity(CubeTopology.FACE_U, 0, 0, EditorDocument.CELL_EMPTY)
	_assert(face_doc.toggle_dest(CubeTopology.FACE_U, 0, 0), "toggle dest on empty should succeed")
	_assert(face_doc.get_dest(CubeTopology.FACE_U, 0, 0), "dest flag should be set")
	_assert(face_doc.set_entity(CubeTopology.FACE_U, 0, 0, EditorDocument.CELL_WALL), "place wall over target")
	_assert(not face_doc.get_dest(CubeTopology.FACE_U, 0, 0), "placing wall should clear target")


func _test_validation_levels() -> void:
	var doc: EditorDocument = EditorDocument.create_empty(4, "wall", true)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_CRATE, false)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_EMPTY, true)
	doc.set_cell_full(CubeTopology.FACE_F, 0, 2, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	doc.par = 3
	var issues: Array[Dictionary] = doc.validate(_bridge(), false)
	_assert(EditorDocument.count_issues(issues, EditorDocument.LEVEL_ERROR) == 0, "clean draft should have no errors")
	_assert(EditorDocument.count_issues(issues, EditorDocument.LEVEL_STRICT) == 0, "clean draft should have no strict issues")
	_assert(EditorDocument.count_issues(issues, EditorDocument.LEVEL_INFO) >= 1, "clean draft should emit info")

	# Strict: crate count mismatch / zero targets
	doc.set_cell_full(CubeTopology.FACE_F, 0, 1, EditorDocument.CELL_EMPTY, false)
	issues = doc.validate(_bridge(), false)
	var codes: Dictionary = _find_codes(issues)
	_assert(codes.has("dest_crate_mismatch"), "crate/target mismatch should emit strict dest_crate_mismatch")
	_assert(codes.has("no_targets"), "zero targets should emit strict no_targets")
	_assert(EditorDocument.severity(issues) == EditorDocument.LEVEL_STRICT, "severity should be strict")
	_assert(not EditorDocument.can_export_strict(issues), "strict issues block strict export")

	# Warnings: no pusher, par zero, initial solved, invalid solution
	var warn_doc: EditorDocument = EditorDocument.create_empty(2, "empty")
	warn_doc.par = 0
	warn_doc.set_cell_full(CubeTopology.FACE_F, 0, 0, EditorDocument.CELL_CRATE, true)
	warn_doc.set_meta_value("solution", "F11 F11")
	issues = warn_doc.validate(_bridge(), false)
	codes = _find_codes(issues)
	_assert(codes.has("no_pushers"), "missing pusher should warn")
	_assert(codes.has("par_zero"), "par 0 should warn")
	_assert(codes.has("initial_solved"), "already solved draft should warn")
	_assert(codes.has("solution_invalid"), "invalid stored solution should warn")
	_assert(EditorDocument.severity(issues) == EditorDocument.LEVEL_WARNING, "warning severity")

	# Error: invalid extension request + invalid buffer lengths
	var err_doc: EditorDocument = EditorDocument.create_empty(4, "empty")
	var base := Vector3i(CubeTopology.FACE_F, 0, 0)
	err_doc.set_entity(base.x, base.y, base.z, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R)
	err_doc.extended[base] = 99
	issues = err_doc.validate(_bridge(), false)
	codes = _find_codes(issues)
	_assert(codes.has("extended_invalid"), "oversized extension must be an error")
	_assert(EditorDocument.severity(issues) == EditorDocument.LEVEL_ERROR, "error severity")
	err_doc.extended.clear()
	err_doc.cells.resize(10)
	issues = err_doc.validate(_bridge(), false)
	_assert(_find_codes(issues).has("invalid_buffers"), "resized buffer mismatch must be an error")


func _make_doc(level_id: String, title: String) -> EditorDocument:
	var doc: EditorDocument = EditorDocument.from_level_dict(_make_small_level_dict())
	doc.id = level_id
	doc.title = title
	return doc


func _test_editor_pack() -> void:
	var doc_a: EditorDocument = _make_doc("pack-a", "Pack A")
	var doc_b: EditorDocument = _make_doc("pack-b", "Pack B")
	var single: EditorPack = EditorPack.new()
	single.load_single(doc_a, true)
	_assert(not single.is_pack() and single.count() == 1 and not single.is_dirty(),
		"clean single document should start clean")
	_assert(single.convert_to_pack() and single.is_pack() and single.current_doc() == doc_a,
		"single document should convert to pack without replacing its instance")
	var changed: bool = single.current_doc().set_meta_value("title", "Edited After Convert")
	_assert(changed and single.is_dirty(), "editing immediately after pack conversion should dirty the pack")
	single.mark_saved()
	_assert(not single.is_dirty(), "mark_saved should clear converted pack dirty state")
	var duplicate: EditorDocument = single.duplicate_current()
	_assert(
		duplicate != null and duplicate != doc_a and single.count() == 2
			and single.index() == 1 and single.is_dirty(),
		"duplicating should insert after current, select it, and dirty the pack"
	)
	var added: EditorDocument = single.add_empty()
	_assert(
		added != null and single.count() == 3 and single.index() == 2 and added.size == doc_a.size
			and added.pack == doc_a.pack and single.is_dirty(),
		"add_empty should append a same-sized level"
	)
	_assert(single.delete_current() and single.count() == 2 and single.is_dirty(),
		"delete_current should remove the selected level")
	single.select(0)
	_assert(single.delete_current() and single.count() == 1 and not single.delete_current(),
		"pack should keep at least one level")
	_assert(single.is_dirty(), "deleting a saved pack level should remain dirty")

	var packed: EditorPack = EditorPack.new()
	var docs: Array[EditorDocument] = [doc_a.copy(), doc_b.copy()]
	packed.load_documents(docs, true, true)
	_assert(not packed.is_dirty() and packed.count() == 2 and packed.is_pack(),
		"saved two-level pack should load clean")
	_assert(packed.move_current(1) and packed.index() == 1 and packed.is_dirty(),
		"moving a saved level should dirty the pack")
	_assert(packed.move_current(-1) and packed.index() == 0 and not packed.is_dirty(),
		"moving the level back to saved order should restore clean state")
	_assert(packed.move_current(1) and packed.is_dirty(), "reordering again should dirty the pack")
	_assert(packed.delete_current() and packed.count() == 1 and packed.is_dirty(),
		"deleting a saved level should dirty the pack")
	packed.mark_saved()
	_assert(not packed.is_dirty(), "saving should capture the current pack order")
	_assert(packed.move_current(-1) == false and packed.select(99) == false,
		"out-of-range pack operations should be ignored")

	var unsaved: EditorPack = EditorPack.new()
	unsaved.load_single(_make_doc("pack-c", "Pack C"), false)
	_assert(unsaved.is_dirty(), "unclean single load should dirty")
	unsaved.convert_to_pack()
	_assert(unsaved.is_dirty(), "unclean single conversion should stay dirty")
	unsaved.mark_saved()
	_assert(not unsaved.is_dirty(), "marking saved should clean single doc within pack")

	var cached_doc: EditorDocument = _make_doc("pack-cache", "Cache Pack")
	var cached: EditorPack = EditorPack.new()
	cached.load_single(cached_doc, true)
	_assert(not cached.is_dirty(), "cached pack should start clean")
	var revision_before: int = cached_doc.revision
	_assert(cached_doc.set_meta_value("title", "Changed"), "title mutation should bump revision")
	_assert(cached.is_dirty() and cached_doc.revision > revision_before,
		"dirty cache should detect document revision changes")
	_assert(cached_doc.set_meta_value("title", "Cache Pack"), "revert title mutation")
	_assert(not cached.is_dirty(), "reverted document should compare equal to saved snapshot")


func _solver_warning_codes(issues: Array[Dictionary]) -> Array[String]:
	var codes: Array[String] = []
	for issue in issues:
		var code: String = str(issue.get("code", ""))
		if code in ["crate_on_dead_cell", "frozen_crate", "stranded_crate"]:
			codes.append(code)
	return codes


func _test_document_analysis_cache() -> void:
	var bridge: AlgorithmBridge = _bridge()
	_assert(bridge.available, "document analysis cache test needs the bridge")
	if not bridge.available:
		return
	var doc: EditorDocument = _make_doc("analysis-cache", "Analysis Cache")
	var before: Array[Dictionary] = doc.validate(bridge, true)
	_assert(doc._solver_cache_board_revision == doc.board_revision,
		"validation should cache solver analysis for the current board revision")
	var board_rev: int = doc.board_revision
	var warnings_before: Array[String] = _solver_warning_codes(before)
	doc.set_meta_value("par", 7)
	var meta_issues: Array[Dictionary] = doc.validate(bridge, true)
	_assert(doc.board_revision == board_rev, "metadata mutation should not bump board revision")
	_assert(doc._solver_cache_board_revision == board_rev,
		"metadata validation should reuse cached solver warnings")
	_assert(_solver_warning_codes(meta_issues) == warnings_before,
		"metadata validation should keep solver warning results")
	doc.set_cell_full(CubeTopology.FACE_F, 0, 3, EditorDocument.CELL_WALL, false)
	var board_issues: Array[Dictionary] = doc.validate(bridge, true)
	_assert(doc.board_revision > board_rev, "board mutation should bump board revision")
	_assert(doc._solver_cache_board_revision == doc.board_revision
		and not board_issues.is_empty(), "board validation should refresh cached solver warnings")


func _test_history() -> void:
	var doc: EditorDocument = EditorDocument.create_empty(4, "empty")
	var history: EditorHistory = EditorHistory.new(3)
	var cell := Vector3i(CubeTopology.FACE_F, 1, 1)
	var changed: bool = history.execute(doc, func() -> void:
		doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_WALL)
	, "stroke:1")
	_assert(changed and doc.get_cell(cell.x, cell.y, cell.z) == EditorDocument.CELL_WALL, "execute should mutate doc")
	_assert(not history.execute(doc, func() -> void:
		doc.set_entity(cell.x, cell.y, cell.z, EditorDocument.CELL_WALL)
	, "stroke:1"), "no-op execute should not record")
	_assert(history.undo_count() == 1, "one command recorded")

	# Drag merge: same merge key folds into a single undo step
	for c in range(1, 4):
		history.execute(doc, func() -> void:
			doc.set_entity(CubeTopology.FACE_F, 1, c, EditorDocument.CELL_WALL)
		, "stroke:1")
	_assert(history.undo_count() == 1, "drag stroke should merge into 1 undo command")
	_assert(doc.get_cell(CubeTopology.FACE_F, 1, 3) == EditorDocument.CELL_WALL, "drag reach last cell")
	_assert(history.undo(doc), "undo merged stroke")
	_assert(doc.get_cell(CubeTopology.FACE_F, 1, 3) == EditorDocument.CELL_EMPTY, "undo reverts whole stroke")
	_assert(doc.get_cell(CubeTopology.FACE_F, 1, 1) == EditorDocument.CELL_EMPTY, "undo reverts first cell too")
	_assert(history.can_redo(), "redo available after undo")
	_assert(history.redo(doc), "redo merged stroke")
	_assert(doc.get_cell(CubeTopology.FACE_F, 1, 3) == EditorDocument.CELL_WALL, "redo reapplies stroke")

	# Branch truncation
	history.undo(doc)
	_assert(history.can_redo(), "redo should be available after undo")
	history.execute(doc, func() -> void:
		doc.set_entity(CubeTopology.FACE_F, 2, 2, EditorDocument.CELL_CRATE)
	, "click:crumb")
	_assert(not history.can_redo(), "recording new command clears redo stack")

	# Limit eviction
	var doc2: EditorDocument = EditorDocument.create_empty(4, "empty")
	var h2: EditorHistory = EditorHistory.new(3)
	for i in 5:
		h2.execute(doc2, func() -> void:
			doc2.set_entity(CubeTopology.FACE_F, 0, i, EditorDocument.CELL_WALL)
		, "s:%d" % i)
	_assert(h2.undo_count() == 3, "history limit should cap at 3, got %d" % h2.undo_count())
	var undone_count: int = 0
	while h2.undo(doc2):
		undone_count += 1
	_assert(undone_count == 3, "only 3 commands should be undoable after eviction")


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


func _test_custom_store() -> void:
	var dir: String = "user://test_editor_core_custom"
	_remove_dir_recursive(dir)
	var store: CustomLevelStore = CustomLevelStore.new(dir)
	_assert(store.ensure_dir(), "ensure custom store dir")
	var lv: Dictionary = _make_small_level_dict()
	var saved: Dictionary = store.save_level(lv, "")
	_assert(bool(saved.get("ok", false)), "save_level default path failed: %s" % str(saved.get("error", "")))
	var saved_path: String = str(saved.get("path", ""))
	_assert(saved_path.ends_with(".cwl") and saved_path.contains("unit-small"), "default save path should use id: %s" % saved_path)
	var loaded: Dictionary = store.load_file(saved_path)
	_assert(bool(loaded.get("ok", false)), "load saved level failed")
	_assert(not bool(loaded.get("is_pack", false)), "single saved file should not be pack")
	var levels: Array = loaded.get("levels", [])
	_assert(levels.size() == 1 and levels[0].get("cells") == lv["cells"], "loaded level cells mismatch")

	# Pack save/load/list
	var lv2: Dictionary = lv.duplicate(true)
	lv2["id"] = "unit-small-2"
	lv2["title"] = "Unit Small 2"
	var pack_saved: Dictionary = store.save_pack([lv, lv2], dir.path_join("unit_pack.cwl"))
	_assert(bool(pack_saved.get("ok", false)), "save_pack failed: %s" % str(pack_saved.get("error", "")))
	var pack_loaded: Dictionary = store.load_file(str(pack_saved.get("path", "")))
	_assert(bool(pack_loaded.get("ok", false)) and bool(pack_loaded.get("is_pack", false)), "loaded pack flags mismatch")
	_assert((pack_loaded.get("levels", []) as Array).size() == 2, "loaded pack should contain 2 levels")
	var listed: Array[Dictionary] = store.list_custom_levels()
	_assert(listed.size() == 3, "expected 3 listed custom levels, got %d" % listed.size())
	var grid: String = str(listed[0].get("grid", ""))
	_assert(grid.length() == 48, "preview grid should be 48 chars")

	# Autosave
	var auto_written: Dictionary = store.write_autosave(lv)
	_assert(bool(auto_written.get("ok", false)), "write_autosave failed")
	_assert(FileAccess.file_exists(store.autosave_path()), "autosave file missing")
	var auto_read: Dictionary = store.read_autosave()
	_assert(bool(auto_read.get("ok", false)), "read_autosave failed")
	_assert((auto_read.get("levels", []) as Array).size() == 1, "autosave level count")
	store.clear_autosave()
	_assert(not FileAccess.file_exists(store.autosave_path()), "autosave should be cleared")
	_assert(not bool(store.read_autosave().get("ok", true)), "missing autosave should fail cleanly")

	# Fallback GDScript serializer roundtrip
	var fb: Dictionary = store._fallback_write(lv, false)
	_assert(bool(fb.get("ok", false)), "fallback writer failed: %s" % str(fb.get("error", "")))
	var fb_parsed: Dictionary = CwlLoader.parse_single(str(fb.get("text", "")))
	_assert(bool(fb_parsed.get("ok", false)), "fallback output did not parse: %s" % str(fb_parsed.get("error", "")))
	_assert(fb_parsed.get("cells") == lv["cells"], "fallback output cells mismatch")
	_assert(fb_parsed.get("dest") == lv["dest"], "fallback output dest mismatch")

	_remove_dir_recursive(dir)


func _test_parse_text_rules() -> void:
	var store: CustomLevelStore = CustomLevelStore.new("user://test_parse_rules")
	var second: Dictionary = _make_small_level_dict()
	second["id"] = "second"
	second["title"] = "Second"
	var single_text: String = str(store.serialize_level(_make_small_level_dict()).get("text", ""))
	var pack_text: String = str(store.serialize_pack([_make_small_level_dict(), second]).get("text", ""))
	var bad_pack: String = (
		"[[levels]]\nformat = \"cwl/1\"\nsize = 4\ndefault_face = \"wall\"\n"
		+ "[levels.faces]\nF = \"\"\"\n# # # #\n# $ # _\n# # # #\n# # # #\n\"\"\"\n"
	)
	var fake: FakeParseBridge = FakeParseBridge.new()
	var cases: Array[Dictionary] = [
		{
			"name": "native single success",
			"text": "format = \"cwl/1\"",
			"use_fake": true,
			"single": {"ok": true, "id": "native-single", "error": ""},
			"pack": [],
			"expect_ok": true,
			"expect_pack": false,
			"expect_ids": ["native-single"],
			"expect_error": "",
		},
		{
			"name": "single native failure falls back to script parser",
			"text": single_text,
			"use_fake": true,
			"single": {"ok": false, "error": "native-single-error"},
			"pack": [],
			"expect_ok": true,
			"expect_pack": false,
			"expect_ids": ["unit-small"],
			"expect_error": "",
		},
		{
			"name": "single both parsers fail keeps native error source",
			"text": "format = \"cwl/2\"",
			"use_fake": true,
			"single": {"ok": false, "error": "native-single-error"},
			"pack": [],
			"expect_ok": false,
			"expect_pack": false,
			"expect_ids": [],
			"expect_error": "native-single-error",
		},
		{
			"name": "single without bridge uses script parser",
			"text": single_text,
			"use_fake": false,
			"single": {},
			"pack": [],
			"expect_ok": true,
			"expect_pack": false,
			"expect_ids": ["unit-small"],
			"expect_error": "",
		},
		{
			"name": "single without bridge reports script error",
			"text": "format = \"cwl/2\"",
			"use_fake": false,
			"single": {},
			"pack": [],
			"expect_ok": false,
			"expect_pack": false,
			"expect_ids": [],
			"expect_error": "Unsupported CWL format: cwl/2",
		},
		{
			"name": "pack native error is returned before fallback",
			"text": "[[levels]]\nformat = \"cwl/2\"",
			"use_fake": true,
			"single": {},
			"pack": [
				{"ok": false, "error": "native-pack-first"},
				{"ok": true, "id": "later"},
			],
			"expect_ok": false,
			"expect_pack": true,
			"expect_ids": [],
			"expect_error": "native-pack-first",
		},
		{
			"name": "pack native success preserves order",
			"text": "[[levels]]\nformat = \"cwl/1\"",
			"use_fake": true,
			"single": {},
			"pack": [{"ok": true, "id": "first"}, {"ok": true, "id": "second"}],
			"expect_ok": true,
			"expect_pack": true,
			"expect_ids": ["first", "second"],
			"expect_error": "",
		},
		{
			"name": "pack empty native result falls back to script parser",
			"text": pack_text,
			"use_fake": true,
			"single": {},
			"pack": [],
			"expect_ok": true,
			"expect_pack": true,
			"expect_ids": ["unit-small", "second"],
			"expect_error": "",
		},
		{
			"name": "pack fallback reports first item error",
			"text": bad_pack,
			"use_fake": true,
			"single": {},
			"pack": [],
			"expect_ok": false,
			"expect_pack": true,
			"expect_ids": [],
			"expect_error": "Target count (0) != crate count (1)",
		},
		{
			"name": "pack without bridge uses script parser",
			"text": pack_text,
			"use_fake": false,
			"single": {},
			"pack": [],
			"expect_ok": true,
			"expect_pack": true,
			"expect_ids": ["unit-small", "second"],
			"expect_error": "",
		},
	]
	for case in cases:
		if bool(case["use_fake"]):
			fake.single_response = case["single"]
			var pack_response: Array[Dictionary] = []
			for item in case["pack"]:
				pack_response.append(item as Dictionary)
			fake.pack_response = pack_response
			store._bridge = fake
		else:
			store._bridge = null
		var res: Dictionary = store.parse_text(str(case["text"]))
		var ids: Array[String] = []
		for level in res.get("levels", []):
			ids.append(str((level as Dictionary).get("id", "")))
		var expected_ids: Array[String] = []
		for level_id in case["expect_ids"]:
			expected_ids.append(str(level_id))
		var expected_error: String = str(case["expect_error"])
		var label: String = str(case["name"])
		_assert(bool(res.get("ok", false)) == bool(case["expect_ok"]),
			"%s: ok mismatch (%s)" % [label, str(res)])
		_assert(bool(res.get("is_pack", false)) == bool(case["expect_pack"]),
			"%s: is_pack mismatch" % label)
		_assert(ids == expected_ids, "%s: level order mismatch %s" % [label, str(ids)])
		_assert(str(res.get("error", "")) == expected_error,
			"%s: error mismatch got %s" % [label, str(res.get("error", ""))])

	var real_store: CustomLevelStore = CustomLevelStore.new("user://test_parse_rules")
	var real_bridge: AlgorithmBridge = real_store._bridge
	_assert(real_bridge != null and real_bridge.available, "parse rules test needs native bridge")
	if real_bridge != null and real_bridge.available:
		var two_blocks: String = bad_pack + "\n" + pack_text
		var native_entries: Array[Dictionary] = real_bridge.parse_pack(two_blocks)
		_assert(native_entries.size() >= 2, "native pack parser should return both entries")
		if native_entries.size() >= 2:
			var expected_native_error: String = str(native_entries[0].get("error", ""))
			var real_res: Dictionary = real_store.parse_text(two_blocks)
			_assert(not bool(real_res.get("ok", true)) and bool(real_res.get("is_pack", false))
				and str(real_res.get("error", "")) == expected_native_error,
				"pack native partial error should preserve first error source")


func _test_bridge_writer() -> void:
	var bridge: AlgorithmBridge = _bridge()
	_assert(bridge.available, "GDExtension bridge unavailable")

	# 6-face default empty roundtrip
	var six: EditorDocument = EditorDocument.create_empty(4, "empty")
	six.id = "six-face"
	var six_lv: Dictionary = six.to_level_dict()
	var wr: Dictionary = bridge.write_level(six_lv)
	_assert(bool(wr.get("ok", false)), "write_level six-face failed")
	var parsed: Dictionary = bridge.parse_level(str(wr["text"]))
	_assert(bool(parsed.get("ok", false)) and str(parsed.get("default_face", "")) == "empty", "six-face parse default_face")

	# Sparse 3-face level with solution serialization
	var small: Dictionary = _make_small_level_dict()
	small["solution"] = "F11 F12"
	var small_wr: Dictionary = bridge.write_level(small)
	_assert(bool(small_wr.get("ok", false)), "write sparse level failed")
	_assert(str(small_wr["text"]).contains("solution = \"F11 F12\""), "solution should be serialized")
	var small_parsed: Dictionary = bridge.parse_level(str(small_wr["text"]))
	_assert(bool(small_parsed.get("ok", false)), "parse written sparse level failed")

	# Pack roundtrip
	var pack_wr: Dictionary = bridge.write_pack([small, six_lv])
	_assert(bool(pack_wr.get("ok", false)), "write_pack failed")
	var pack_parsed: Array[Dictionary] = bridge.parse_pack(str(pack_wr["text"]))
	_assert(pack_parsed.size() == 2 and bool(pack_parsed[0].get("ok", false)) and bool(pack_parsed[1].get("ok", false)),
		"written pack should parse to 2 levels")

	# Size >= 10 comma coordinate
	var large: EditorDocument = EditorDocument.create_empty(10, "empty")
	large.id = "large"
	var large_base := Vector3i(CubeTopology.FACE_R, 0, 9)
	large.set_cell_full(large_base.x, large_base.y, large_base.z, EditorDocument.CELL_PUSHER_BASE + CubeTopology.DIR_R, false)
	large.set_extension(large_base, 2)
	var large_lv: Dictionary = large.to_level_dict()
	_assert(str((large_lv["extended"] as Array)[0]).contains("R1,10:2") or str((large_lv["extended"] as Array)[0]).contains("R1,10"),
		"size 10 extended coord should use comma format, got %s" % str(large_lv.get("extended", [])))
	var large_wr: Dictionary = bridge.write_level(large_lv)
	_assert(bool(large_wr.get("ok", false)), "write size 10 level failed: %s" % str(large_wr.get("error", "")))
	var large_parsed: Dictionary = bridge.parse_level(str(large_wr["text"]))
	_assert(bool(large_parsed.get("ok", false)) and int(large_parsed.get("size", 0)) == 10, "parse size 10 failed")

	# Stray pipe rejection
	var bad: Dictionary = _make_small_level_dict()
	var bad_cells: PackedByteArray = bad["cells"]
	var stray_idx: int = CubeTopology.cell_index(CubeTopology.FACE_U, 0, 0, 4)
	bad_cells[stray_idx] = EditorDocument.CELL_PIPE_BASE + CubeTopology.DIR_R
	bad["cells"] = bad_cells
	var bad_wr: Dictionary = bridge.write_level(bad)
	_assert(not bool(bad_wr.get("ok", false)) and str(bad_wr.get("error", "")).contains("stray pipe"),
		"stray pipe should be rejected by writer, got %s" % str(bad_wr.get("error", "")))

	# validate_level mirrors strict CWL constraints
	var mismatch: Dictionary = _make_small_level_dict()
	var mismatch_cells: PackedByteArray = mismatch["cells"]
	var crate_idx: int = CubeTopology.cell_index(CubeTopology.FACE_F, 0, 0, 4)
	mismatch_cells[crate_idx] = EditorDocument.CELL_EMPTY
	mismatch["cells"] = mismatch_cells
	_assert(not bool(bridge.validate_level(mismatch).get("ok", true)), "validate_level rejects dest/crate mismatch")
	_assert(bool(bridge.validate_level(small).get("ok", false)), "validate_level accepts valid level")
