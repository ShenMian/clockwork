class_name WaypointPathPreview
extends MeshInstance3D
## Draws a surface-hugging guidance track along a crate's waypoint trajectory.

const PATH_SHADER: Shader = preload("res://assets/shaders/waypoint_path.gdshader")
const RESTORABLE_COLOR: Color = Color(0.24, 0.86, 0.78)
const RESTORABLE_CORE_COLOR: Color = Color(0.76, 1.0, 0.96)
const MUTATING_COLOR: Color = Color(1.0, 0.56, 0.18)
const MUTATING_CORE_COLOR: Color = Color(1.0, 0.88, 0.64)
const CORNER_RADIUS: float = 0.38
const REVERSAL_CORNER_RADIUS: float = 0.30
const CORNER_RESOLUTION: int = 12
const EDGE_RESOLUTION: int = 10
const UTURN_RESOLUTION: int = 16
const TRANSITION_RESOLUTION: int = 8
const RIBBON_WIDTH: float = 0.36
const REVERSAL_RIBBON_WIDTH: float = 0.22
const LANE_OFFSET: float = 0.16
const MAX_BUNDLE_HALF_WIDTH: float = 0.26
const RIBBON_HEIGHT: float = 0.018
const SURFACE_HEIGHT: float = 0.06
const START_TRIM: float = 0.36
const END_TRIM: float = 0.39
const MIN_VISIBLE_LEN: float = 0.22
const REVEAL_DURATION: float = 0.18

var _materials: Dictionary = {}
var _active_material: ShaderMaterial = null
var _reveal_tween: Tween = null
var _last_signature: String = ""


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


## Shows the guidance track for `trajectory` (cell coordinates including both
## the start and the destination). Passing fewer than two valid cells clears it.
func show_path(
	trajectory: Array, size: int, is_mutating: bool = false, animate: bool = true
) -> void:
	var cells: Array[Vector3i] = []
	for entry in trajectory:
		if not (entry is Vector3i):
			continue
		var cell: Vector3i = entry as Vector3i
		if cell.x < 0 or cell.y < 0 or cell.z < 0 or cell.x >= CubeTopology.FACE_COUNT:
			continue
		if cell.y >= size or cell.z >= size:
			continue
		if not cells.is_empty() and cells[cells.size() - 1] == cell:
			continue
		cells.append(cell)
	if cells.size() < 2:
		clear()
		return

	var sig: String = "%d_%d_%s" % [size, int(is_mutating), str(cells)]
	if visible and mesh != null and sig == _last_signature:
		return

	var built: Dictionary = _build_ribbon_data(cells, size, -1.0, SURFACE_HEIGHT)
	var ribbon: ImmediateMesh = built.get("mesh", null) as ImmediateMesh
	if ribbon == null:
		clear()
		return

	_last_signature = sig
	mesh = ribbon
	var mat: ShaderMaterial = _get_material(is_mutating)
	mat.set_shader_parameter("path_length", maxf(float(built.get("length", 1.0)), 0.001))
	material_override = mat
	_active_material = mat
	visible = true

	_kill_reveal_tween()
	if animate and is_inside_tree():
		mat.set_shader_parameter("reveal_progress", 0.0)
		_reveal_tween = create_tween()
		_reveal_tween.tween_method(
			func(v: float) -> void:
				if _active_material != null:
					_active_material.set_shader_parameter("reveal_progress", v),
			0.0, 1.0, REVEAL_DURATION
		).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	else:
		mat.set_shader_parameter("reveal_progress", 1.0)


## Clears the guidance track.
func clear() -> void:
	_kill_reveal_tween()
	_last_signature = ""
	_active_material = null
	mesh = null
	visible = false


func _kill_reveal_tween() -> void:
	if _reveal_tween != null and _reveal_tween.is_valid():
		_reveal_tween.kill()
	_reveal_tween = null


func _get_material(is_mutating: bool) -> ShaderMaterial:
	var key: int = 1 if is_mutating else 0
	if _materials.has(key):
		return _materials[key] as ShaderMaterial
	var sm := ShaderMaterial.new()
	sm.shader = PATH_SHADER
	# Draw just beneath translucent waypoint pads/shells so docked tips tuck cleanly.
	sm.render_priority = -1
	sm.set_shader_parameter(
		"path_color", MUTATING_COLOR if is_mutating else RESTORABLE_COLOR
	)
	sm.set_shader_parameter(
		"core_color", MUTATING_CORE_COLOR if is_mutating else RESTORABLE_CORE_COLOR
	)
	sm.set_shader_parameter("is_mutating", 1.0 if is_mutating else 0.0)
	sm.set_shader_parameter("flow_speed", 1.45 if is_mutating else 1.1)
	sm.set_shader_parameter("chevron_period", 0.32 if is_mutating else 0.38)
	_materials[key] = sm
	return sm


## Builds the ribbon mesh in board space for a sequence of adjacent cells.
static func build_ribbon_mesh(
	cells: Array, size: int, ribbon_width: float = -1.0,
	surface_height: float = SURFACE_HEIGHT
) -> ImmediateMesh:
	var typed: Array[Vector3i] = []
	for entry in cells:
		if entry is Vector3i:
			typed.append(entry as Vector3i)
	var data: Dictionary = _build_ribbon_data(typed, size, ribbon_width, surface_height)
	return data.get("mesh", null) as ImmediateMesh


static func _build_ribbon_data(
	cells: Array[Vector3i], size: int, requested_width: float, surface_height: float
) -> Dictionary:
	if cells.size() < 2:
		return {"mesh": null, "length": 0.0}

	var lane_info: Dictionary = _compute_step_offsets(cells)
	var has_overlap: bool = bool(lane_info["has_overlap"])
	var step_offsets: PackedFloat32Array = lane_info["offsets"]
	var ribbon_width: float = requested_width
	if ribbon_width <= 0.0:
		ribbon_width = REVERSAL_RIBBON_WIDTH if has_overlap else RIBBON_WIDTH

	var sampled: Dictionary = _build_surface_path(
		cells, size, surface_height, step_offsets, has_overlap
	)
	var path_points: Array[Vector3] = sampled["points"]
	var path_normals: Array[Vector3] = sampled["normals"]
	if path_points.size() < 2:
		return {"mesh": null, "length": 0.0}

	var trimmed: Dictionary = _trim_polyline(path_points, path_normals, START_TRIM, END_TRIM)
	var pts: Array[Vector3] = trimmed["points"]
	var nrms: Array[Vector3] = trimmed["normals"]
	var dists: Array[float] = trimmed["dists"]
	if pts.size() < 2:
		return {"mesh": null, "length": 0.0}

	var total_length: float = dists[dists.size() - 1]
	if total_length < 0.0001:
		return {"mesh": null, "length": 0.0}

	# Low-profile 5-point arched cross section (u, side_factor, lift) from left -> right.
	var half_width: float = ribbon_width * 0.5
	var profile_u: PackedFloat32Array = PackedFloat32Array([0.0, 0.22, 0.5, 0.78, 1.0])
	var profile_side: PackedFloat32Array = PackedFloat32Array([
		-half_width, -half_width * 0.56, 0.0, half_width * 0.56, half_width
	])
	var profile_lift: PackedFloat32Array = PackedFloat32Array([
		0.0, RIBBON_HEIGHT, RIBBON_HEIGHT * 1.15, RIBBON_HEIGHT, 0.0
	])
	var cols: int = profile_u.size()

	var rings: Array[Array] = []
	var prev_side := Vector3.ZERO
	for i in pts.size():
		var point: Vector3 = pts[i]
		var normal: Vector3 = nrms[i].normalized()
		var tangent: Vector3
		if i == 0:
			tangent = pts[1] - point
		elif i == pts.size() - 1:
			tangent = point - pts[i - 1]
		else:
			var t_in: Vector3 = point - pts[i - 1]
			var t_out: Vector3 = pts[i + 1] - point
			var lin: float = t_in.length()
			var lout: float = t_out.length()
			if lin > 0.000001 and lout > 0.000001:
				var din: Vector3 = t_in / lin
				var dout: Vector3 = t_out / lout
				if din.dot(dout) < -0.9:
					tangent = din
				else:
					tangent = (din + dout)
			else:
				tangent = t_in if lin >= lout else t_out
		if tangent.length_squared() < 0.000001:
			tangent = Vector3.FORWARD
		else:
			tangent = tangent.normalized()
		var side: Vector3 = tangent.cross(normal)
		if side.length_squared() < 0.000001:
			if prev_side.length_squared() > 0.000001:
				side = prev_side
			else:
				var fallback := Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT
				side = tangent.cross(fallback)
		side = side.normalized()
		prev_side = side

		var ring: Array[Vector3] = []
		ring.resize(cols)
		for j in cols:
			ring[j] = point + side * profile_side[j] + normal * profile_lift[j]
		rings.append(ring)

	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(pts.size() - 1):
		var r0: Array = rings[i]
		var r1: Array = rings[i + 1]
		var d0: float = dists[i]
		var d1: float = dists[i + 1]
		for j in range(cols - 1):
			var u0: float = profile_u[j]
			var u1: float = profile_u[j + 1]
			var p00: Vector3 = r0[j]
			var p10: Vector3 = r0[j + 1]
			var p01: Vector3 = r1[j]
			var p11: Vector3 = r1[j + 1]
			# CW winding viewed from +normal so cull_back keeps the top surface visible.
			mesh.surface_set_uv(Vector2(u0, d0))
			mesh.surface_add_vertex(p00)
			mesh.surface_set_uv(Vector2(u0, d1))
			mesh.surface_add_vertex(p01)
			mesh.surface_set_uv(Vector2(u1, d0))
			mesh.surface_add_vertex(p10)

			mesh.surface_set_uv(Vector2(u0, d1))
			mesh.surface_add_vertex(p01)
			mesh.surface_set_uv(Vector2(u1, d1))
			mesh.surface_add_vertex(p11)
			mesh.surface_set_uv(Vector2(u1, d0))
			mesh.surface_add_vertex(p10)
	mesh.surface_end()
	return {"mesh": mesh, "length": total_length}


static func _edge_key(a: Vector3i, b: Vector3i) -> String:
	var sa: String = "%d,%d,%d" % [a.x, a.y, a.z]
	var sb: String = "%d,%d,%d" % [b.x, b.y, b.z]
	return (sa + "|" + sb) if sa < sb else (sb + "|" + sa)


## Computes per-step lateral lane offsets so overlapping/reversed segments run
## side by side instead of folding directly over each other.
static func _compute_step_offsets(cells: Array[Vector3i]) -> Dictionary:
	var step_count: int = cells.size() - 1
	var offsets := PackedFloat32Array()
	offsets.resize(step_count)

	var edge_counts: Dictionary = {}
	var edge_canon_from: Dictionary = {}
	var edge_seen: Dictionary = {}
	var has_overlap: bool = false

	for k in step_count:
		var a: Vector3i = cells[k]
		var b: Vector3i = cells[k + 1]
		var key: String = _edge_key(a, b)
		if not edge_counts.has(key):
			edge_counts[key] = 1
			edge_canon_from[key] = a
		else:
			edge_counts[key] = int(edge_counts[key]) + 1
			has_overlap = true

	if not has_overlap:
		return {"has_overlap": false, "offsets": offsets}

	for k in step_count:
		var a: Vector3i = cells[k]
		var b: Vector3i = cells[k + 1]
		var key: String = _edge_key(a, b)
		var count: int = int(edge_counts[key])
		if count <= 1:
			offsets[k] = 0.0
			continue
		var slot: int = int(edge_seen.get(key, 0))
		edge_seen[key] = slot + 1
		var half_span: float = minf(LANE_OFFSET * float(count - 1), MAX_BUNDLE_HALF_WIDTH)
		var step_spacing: float = (half_span * 2.0) / float(count - 1)
		var world_off: float = -half_span + step_spacing * float(slot)
		var canon_from: Vector3i = edge_canon_from[key] as Vector3i
		# Convert canonical world-side offset into this step's local (tangent x normal) side.
		offsets[k] = world_off if a == canon_from else -world_off

	return {"has_overlap": true, "offsets": offsets}


static func _surface_center(cell: Vector3i, size: int) -> Vector3:
	var n: Vector3 = CubeTransform.face_normal(cell.x)
	return (
		CubeTransform.core_cell_position(cell.x, cell.y, cell.z, size)
		+ n * (CubeTransform.CELL_SIZE * 0.5)
	)


## Builds a C1-smooth surface-hugging polyline with exact quarter-circle edge
## wraps, parallel lanes on overlapping runs, and semicircular U-turn hairpins.
static func _build_surface_path(
	cells: Array[Vector3i],
	size: int,
	surface_height: float,
	step_offsets: PackedFloat32Array,
	has_overlap: bool
) -> Dictionary:
	var half_cell: float = CubeTransform.CELL_SIZE * 0.5
	var arc_radius: float = maxf(surface_height, 0.005)
	var corner_r: float = REVERSAL_CORNER_RADIUS if has_overlap else CORNER_RADIUS

	# Build oriented planar segments (each segment lies on a single face).
	# Cross-face transitions are represented by an edge_arc entry connecting two
	# consecutive planar segments.
	var segs: Array[Dictionary] = []
	for k in range(cells.size() - 1):
		var a: Vector3i = cells[k]
		var b: Vector3i = cells[k + 1]
		var off: float = step_offsets[k]
		var n_a: Vector3 = CubeTransform.face_normal(a.x)
		var p_a: Vector3 = _surface_center(a, size)
		if a.x == b.x:
			var p_b: Vector3 = _surface_center(b, size)
			var d_vec: Vector3 = p_b - p_a
			if d_vec.length_squared() < 0.000001:
				continue
			var dir: Vector3 = d_vec.normalized()
			var side: Vector3 = dir.cross(n_a).normalized()
			segs.append({
				"kind": "line",
				"face": a.x,
				"normal": n_a,
				"dir": dir,
				"start": p_a + side * off + n_a * surface_height,
				"end": p_b + side * off + n_a * surface_height,
			})
		else:
			var n_b: Vector3 = CubeTransform.face_normal(b.x)
			var p_b: Vector3 = _surface_center(b, size)
			var edge_pt: Vector3 = p_a + n_b * half_cell
			var dir_a: Vector3 = n_b
			var dir_b: Vector3 = -n_a
			var side_edge: Vector3 = dir_a.cross(n_a).normalized()
			var edge_off: Vector3 = edge_pt + side_edge * off
			segs.append({
				"kind": "line",
				"face": a.x,
				"normal": n_a,
				"dir": dir_a,
				"start": p_a + side_edge * off + n_a * surface_height,
				"end": edge_off + n_a * surface_height,
			})
			segs.append({
				"kind": "arc",
				"face_a": a.x,
				"face_b": b.x,
				"normal_a": n_a,
				"normal_b": n_b,
				"edge": edge_off,
				"radius": arc_radius,
			})
			segs.append({
				"kind": "line",
				"face": b.x,
				"normal": n_b,
				"dir": dir_b,
				"start": edge_off + n_b * surface_height,
				"end": p_b + side_edge * off + n_b * surface_height,
			})

	if segs.is_empty():
		return {"points": [] as Array[Vector3], "normals": [] as Array[Vector3]}

	# Compute trim distances at junctions between consecutive planar line segments.
	var trim_start := PackedFloat32Array()
	var trim_end := PackedFloat32Array()
	trim_start.resize(segs.size())
	trim_end.resize(segs.size())
	var junctions: Dictionary = {} # seg_idx (incoming) -> Dictionary describing bridge to seg_idx + 1

	for i in range(segs.size() - 1):
		var s0: Dictionary = segs[i]
		var s1: Dictionary = segs[i + 1]
		if str(s0["kind"]) != "line" or str(s1["kind"]) != "line":
			continue
		if int(s0["face"]) != int(s1["face"]):
			continue
		var n: Vector3 = s0["normal"]
		var d0: Vector3 = s0["dir"]
		var d1: Vector3 = s1["dir"]
		var p_in: Vector3 = s0["end"]
		var p_out: Vector3 = s1["start"]
		var avail_in: float = (s0["end"] as Vector3).distance_to(s0["start"] as Vector3) - trim_start[i]
		var avail_out: float = (s1["end"] as Vector3).distance_to(s1["start"] as Vector3) - trim_end[i + 1]
		var dot: float = d0.dot(d1)

		if dot < -0.95:
			# 180° reversal -> smooth semicircular U-turn connecting incoming & outgoing lanes.
			var span_vec: Vector3 = p_out - p_in
			var span_len: float = span_vec.length()
			var r_arc: float = span_len * 0.5
			var shift: float = clampf(minf(r_arc, minf(avail_in, avail_out) - 0.04), 0.0, 0.28)
			trim_end[i] = shift
			trim_start[i + 1] = shift
			junctions[i] = {
				"type": "uturn",
				"normal": n,
				"dir_in": d0,
				"p0": p_in - d0 * shift,
				"p1": p_out + d1 * shift,
			}
		elif dot > 0.99:
			# Collinear -> straight merge, or smooth S-curve when switching lane offsets.
			var lat_gap: float = p_in.distance_to(p_out)
			if lat_gap > 0.01:
				var s_len: float = minf(0.28, minf(avail_in, avail_out) * 0.65)
				if s_len > 0.04:
					trim_end[i] = s_len
					trim_start[i + 1] = s_len
					junctions[i] = {
						"type": "scurve",
						"normal": n,
						"dir": d0,
						"p0": p_in - d0 * s_len,
						"p1": p_out + d1 * s_len,
					}
		else:
			# 90° planar turn -> smooth quadratic Bezier corner.
			var r_turn: float = minf(corner_r, minf(avail_in, avail_out) * 0.5)
			if r_turn > 0.02:
				trim_end[i] = r_turn
				trim_start[i + 1] = r_turn
				junctions[i] = {
					"type": "corner",
					"normal": n,
					"p0": p_in - d0 * r_turn,
					"ctrl": (p_in + p_out) * 0.5,
					"p1": p_out + d1 * r_turn,
				}

	var out_points: Array[Vector3] = []
	var out_normals: Array[Vector3] = []

	for i in segs.size():
		var seg: Dictionary = segs[i]
		if str(seg["kind"]) == "line":
			var n: Vector3 = seg["normal"]
			var d: Vector3 = seg["dir"]
			var p_start: Vector3 = (seg["start"] as Vector3) + d * trim_start[i]
			var p_end: Vector3 = (seg["end"] as Vector3) - d * trim_end[i]
			_append_point(out_points, out_normals, p_start, n)
			if p_end.distance_squared_to(p_start) > 0.000001 and (p_end - p_start).dot(d) > 0.0:
				_append_point(out_points, out_normals, p_end, n)
		else:
			var n_a: Vector3 = seg["normal_a"]
			var n_b: Vector3 = seg["normal_b"]
			var edge_pt: Vector3 = seg["edge"]
			var rad: float = float(seg["radius"])
			for j in range(1, EDGE_RESOLUTION):
				var ang: float = (PI * 0.5) * float(j) / float(EDGE_RESOLUTION)
				var n_arc: Vector3 = (n_a * cos(ang) + n_b * sin(ang)).normalized()
				_append_point(out_points, out_normals, edge_pt + n_arc * rad, n_arc)

		if junctions.has(i):
			var junc: Dictionary = junctions[i]
			var jtype: String = str(junc["type"])
			var n: Vector3 = junc["normal"]
			if jtype == "uturn":
				var p0: Vector3 = junc["p0"]
				var p1: Vector3 = junc["p1"]
				var dir_in: Vector3 = junc["dir_in"]
				var mid: Vector3 = (p0 + p1) * 0.5
				var u_vec: Vector3 = p0 - mid
				var r_arc: float = u_vec.length()
				if r_arc < 0.001:
					r_arc = LANE_OFFSET
					u_vec = -dir_in.cross(n).normalized() * r_arc
				for j in range(1, UTURN_RESOLUTION):
					var ang: float = PI * float(j) / float(UTURN_RESOLUTION)
					var pt: Vector3 = mid + u_vec * cos(ang) + dir_in * (r_arc * sin(ang))
					_append_point(out_points, out_normals, pt, n)
			elif jtype == "scurve":
				var p0: Vector3 = junc["p0"]
				var p1: Vector3 = junc["p1"]
				var dir: Vector3 = junc["dir"]
				var handle: float = maxf(0.05, (p1 - p0).dot(dir) * 0.5)
				var c0: Vector3 = p0 + dir * handle
				var c1: Vector3 = p1 - dir * handle
				for j in range(1, TRANSITION_RESOLUTION):
					var t: float = float(j) / float(TRANSITION_RESOLUTION)
					var inv_t: float = 1.0 - t
					var pt: Vector3 = (
						p0 * (inv_t * inv_t * inv_t)
						+ c0 * (3.0 * inv_t * inv_t * t)
						+ c1 * (3.0 * inv_t * t * t)
						+ p1 * (t * t * t)
					)
					_append_point(out_points, out_normals, pt, n)
			elif jtype == "corner":
				var p0: Vector3 = junc["p0"]
				var ctrl: Vector3 = junc["ctrl"]
				var p1: Vector3 = junc["p1"]
				for j in range(1, CORNER_RESOLUTION):
					var t: float = float(j) / float(CORNER_RESOLUTION)
					var inv_t: float = 1.0 - t
					var pt: Vector3 = (
						p0 * (inv_t * inv_t)
						+ ctrl * (2.0 * inv_t * t)
						+ p1 * (t * t)
					)
					_append_point(out_points, out_normals, pt, n)

	return {"points": out_points, "normals": out_normals}


static func _append_point(
	points: Array[Vector3], normals: Array[Vector3], pt: Vector3, nrm: Vector3
) -> void:
	if points.is_empty() or points[points.size() - 1].distance_squared_to(pt) > 0.0000001:
		points.append(pt)
		normals.append(nrm)


static func _trim_polyline(
	points: Array[Vector3],
	normals: Array[Vector3],
	start_trim_in: float,
	end_trim_in: float
) -> Dictionary:
	var cum: Array[float] = [0.0]
	for i in range(1, points.size()):
		cum.append(cum[i - 1] + points[i].distance_to(points[i - 1]))
	var total: float = cum[cum.size() - 1]
	if total < 0.0001:
		return {"points": points, "normals": normals, "dists": cum}

	var start_trim: float = minf(start_trim_in, maxf(0.0, (total - MIN_VISIBLE_LEN) * 0.5))
	var end_trim: float = minf(end_trim_in, maxf(0.0, total - start_trim - MIN_VISIBLE_LEN))
	var s_start: float = start_trim
	var s_end: float = total - end_trim

	var out_pts: Array[Vector3] = []
	var out_nrms: Array[Vector3] = []
	var out_dists: Array[float] = []

	var start_sample: Dictionary = _sample_at_dist(points, normals, cum, s_start)
	out_pts.append(start_sample["point"])
	out_nrms.append(start_sample["normal"])
	out_dists.append(0.0)

	for i in points.size():
		if cum[i] > s_start + 0.0001 and cum[i] < s_end - 0.0001:
			out_pts.append(points[i])
			out_nrms.append(normals[i])
			out_dists.append(cum[i] - s_start)

	var end_sample: Dictionary = _sample_at_dist(points, normals, cum, s_end)
	if out_pts[out_pts.size() - 1].distance_squared_to(end_sample["point"]) > 0.0000001:
		out_pts.append(end_sample["point"])
		out_nrms.append(end_sample["normal"])
		out_dists.append(s_end - s_start)

	return {"points": out_pts, "normals": out_nrms, "dists": out_dists}


static func _sample_at_dist(
	points: Array[Vector3], normals: Array[Vector3], cum: Array[float], target: float
) -> Dictionary:
	if target <= 0.0:
		return {"point": points[0], "normal": normals[0]}
	var last: int = points.size() - 1
	if target >= cum[last]:
		return {"point": points[last], "normal": normals[last]}
	for i in range(last):
		if target >= cum[i] and target <= cum[i + 1]:
			var seg_len: float = cum[i + 1] - cum[i]
			var t: float = (target - cum[i]) / seg_len if seg_len > 0.000001 else 0.0
			return {
				"point": points[i].lerp(points[i + 1], t),
				"normal": normals[i].lerp(normals[i + 1], t).normalized(),
			}
	return {"point": points[last], "normal": normals[last]}
