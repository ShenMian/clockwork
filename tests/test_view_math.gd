extends SceneTree
## Headless verification for CubeTransform math and raycast picking.
## Run: godot --headless --path . --script res://tests/test_view_math.gd --quit

const WAYPOINT_PATH_PREVIEW_SCRIPT = preload("res://src/view/waypoint_path_preview.gd")

var _checks: int = 0
var _failures: int = 0


func _init() -> void:
	_test_face_bases()
	_test_tile_transforms()
	_test_step_position_continuity()
	_test_raycast_cube()
	_test_elbow_transform()
	_test_waypoint_path_preview()

	if _failures == 0:
		print("VIEW MATH TESTS PASSED (%d checks, 0 failures)" % _checks)
		quit(0)
	else:
		printerr("VIEW MATH TESTS FAILED (%d checks, %d failures)" % [_checks, _failures])
		quit(1)


func _assert(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		printerr("FAIL: %s" % msg)


func _test_face_bases() -> void:
	for f in CubeTopology.FACE_COUNT:
		var b: Basis = CubeTransform.face_basis(f)
		_assert(is_equal_approx(b.determinant(), 1.0), "face %d basis det != 1 (%f)" % [f, b.determinant()])
		_assert(b.y.is_equal_approx(CubeTransform.face_normal(f)), "face %d +Y != normal" % f)
		for d in 4:
			var db: Basis = CubeTransform.dir_basis(f, d)
			_assert(is_equal_approx(db.determinant(), 1.0), "dir_basis(%d,%d) det != 1" % [f, d])
			_assert(db.y.is_equal_approx(CubeTransform.face_normal(f)), "dir_basis(%d,%d) +Y != normal" % [f, d])
			_assert((-db.z).is_equal_approx(CubeTransform.dir_world_vec(f, d)), "dir_basis(%d,%d) -Z != fwd" % [f, d])


func _test_tile_transforms() -> void:
	for n in [3, 4]:
		var tiles: Dictionary = {}
		for f in CubeTopology.FACE_COUNT:
			for r in n:
				for c in n:
					var core := CubeTransform.core_cell_transform(f, r, c, n)
					if tiles.has(core.origin):
						_assert(core.basis.is_equal_approx(tiles[core.origin]), "shared inlays must align")
					tiles[core.origin] = core.basis
		_assert(tiles.size() == n * n * n - (n - 2) * (n - 2) * (n - 2), "core should cover the outer shell")


func _test_step_position_continuity() -> void:
	var n: int = 4
	# Same-face step must move exactly 1.0m along dir_world_vec.
	# Cross-face step must share an edge on the core surface (distance between core cells == 1.0m along corner).
	for f in CubeTopology.FACE_COUNT:
		for r in n:
			for c in n:
				for d in 4:
					var nxt: Vector4i = CubeTopology.step(f, r, c, d, n)
					var p0: Vector3 = CubeTransform.core_cell_position(f, r, c, n)
					var p1: Vector3 = CubeTransform.core_cell_position(nxt.x, nxt.y, nxt.z, n)
					if nxt.x == f:
						_assert(is_equal_approx(p0.distance_to(p1), 1.0), "same-face core dist != 1.0")
						_assert((p1 - p0).normalized().is_equal_approx(CubeTransform.dir_world_vec(f, d)), "same-face dir mismatch")
					else:
						# Adjacent outer core cells across a shared cube edge are identical!
						_assert(p0.is_equal_approx(p1),
							"cross-face edge core mismatch: %s(%d,%d) d=%d -> %s(%d,%d) | %s vs %s" % [
								CubeTopology.face_to_name(f), r, c, d,
								CubeTopology.face_to_name(nxt.x), nxt.y, nxt.z, p0, p1
							])


func _test_raycast_cube() -> void:
	var n: int = 4
	for f in CubeTopology.FACE_COUNT:
		var normal: Vector3 = CubeTransform.face_normal(f)
		for r in n:
			for c in n:
				var cell_pos: Vector3 = CubeTransform.surface_cell_position(f, r, c, n)
				var origin: Vector3 = cell_pos + normal * 10.0
				var hit: Dictionary = CubeTransform.raycast_cube(origin, -normal, n, 1.0)
				_assert(bool(hit.get("hit", false)), "raycast missed %s(%d,%d)" % [CubeTopology.face_to_name(f), r, c])
				_assert(
					int(hit.get("face", -1)) == f and int(hit.get("row", -1)) == r and int(hit.get("col", -1)) == c,
					"raycast wrong cell: expected %s(%d,%d), got %s(%d,%d)" % [
						CubeTopology.face_to_name(f), r, c,
						CubeTopology.face_to_name(int(hit.get("face", -1))),
						int(hit.get("row", -1)), int(hit.get("col", -1))
					]
				)


func _test_waypoint_path_preview() -> void:
	var single_face: Array[Vector3i] = [
		Vector3i(CubeTopology.FACE_F, 0, 1),
		Vector3i(CubeTopology.FACE_F, 0, 2),
		Vector3i(CubeTopology.FACE_F, 0, 3),
	]
	var mesh: ImmediateMesh = WAYPOINT_PATH_PREVIEW_SCRIPT.build_ribbon_mesh(single_face, 4)
	_assert(mesh != null, "same-face trajectory should build a ribbon mesh")
	if mesh != null:
		_assert(mesh.get_aabb().size.x > 0.0 and mesh.get_aabb().size.x <= 2.5,
			"same-face ribbon should span the trajectory")
	var cross_face: Array[Vector3i] = [
		Vector3i(CubeTopology.FACE_F, 0, 1),
		Vector3i(CubeTopology.FACE_U, 3, 1),
		Vector3i(CubeTopology.FACE_U, 2, 1),
	]
	var cross_mesh: ImmediateMesh = WAYPOINT_PATH_PREVIEW_SCRIPT.build_ribbon_mesh(cross_face, 4)
	_assert(cross_mesh != null, "cross-face trajectory should build a ribbon mesh")
	if cross_mesh != null:
		var aabb: AABB = cross_mesh.get_aabb()
		_assert(aabb.position.is_finite() and aabb.size.is_finite(),
			"cross-face ribbon bounds should be finite")
	var cross_rev: Array[Vector3i] = [
		Vector3i(CubeTopology.FACE_U, 0, 2),
		Vector3i(CubeTopology.FACE_U, 0, 3),
		Vector3i(CubeTopology.FACE_R, 0, 3),
		Vector3i(CubeTopology.FACE_U, 0, 3),
	]
	var cross_rev_mesh: ImmediateMesh = WAYPOINT_PATH_PREVIEW_SCRIPT.build_ribbon_mesh(cross_rev, 4)
	_assert(cross_rev_mesh != null, "cross-face reversal trajectory should build a ribbon mesh")
	if cross_rev_mesh != null:
		var rev_aabb: AABB = cross_rev_mesh.get_aabb()
		_assert(rev_aabb.position.is_finite() and rev_aabb.size.is_finite(),
			"cross-face reversal ribbon bounds should be finite")
	var same_rev: Array[Vector3i] = [
		Vector3i(CubeTopology.FACE_U, 0, 2),
		Vector3i(CubeTopology.FACE_U, 0, 1),
		Vector3i(CubeTopology.FACE_U, 0, 0),
		Vector3i(CubeTopology.FACE_U, 0, 1),
	]
	var same_rev_mesh: ImmediateMesh = WAYPOINT_PATH_PREVIEW_SCRIPT.build_ribbon_mesh(same_rev, 4)
	_assert(same_rev_mesh != null, "same-face reversal trajectory should build a ribbon mesh")
	if same_rev_mesh != null:
		var same_rev_aabb: AABB = same_rev_mesh.get_aabb()
		_assert(same_rev_aabb.position.is_finite() and same_rev_aabb.size.is_finite(),
			"same-face reversal ribbon bounds should be finite")


func _test_elbow_transform() -> void:
	# U(3,1) going DOWN into F(0,1): +Z points backward toward U (-Z), -Y points downward into F (-Y)
	var xf: Transform3D = CubeTransform.edge_elbow_transform(CubeTopology.FACE_U, 3, 1, CubeTopology.DIR_D, 4)
	_assert(is_equal_approx(xf.basis.determinant(), 1.0), "elbow det != 1")
	_assert(xf.basis.z.is_equal_approx(Vector3(0, 0, -1)), "elbow U->F +Z should point -Z")
	_assert((-xf.basis.y).is_equal_approx(Vector3(0, -1, 0)), "elbow U->F -Y should point -Y")
	var p_from: Vector3 = CubeTransform.surface_cell_position(CubeTopology.FACE_U, 3, 1, 4)
	var p_to: Vector3 = CubeTransform.surface_cell_position(CubeTopology.FACE_F, 0, 1, 4)
	var port_a: Vector3 = xf * Vector3(0, 0, 0.5)
	var port_b: Vector3 = xf * Vector3(0, -0.5, 0)
	_assert(port_a.is_equal_approx(p_from + Vector3(0, 0, 0.5)), "elbow port A must meet U(3,1) front")
	_assert(port_b.is_equal_approx(p_to + Vector3(0, 0.5, 0)), "elbow port B must meet F(0,1) back")
