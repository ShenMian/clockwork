class_name EditorNetView2D
extends Control
## Interactive 2D standard cross-net view of an EditorDocument.
##
## Layout:
##          [U]
##    [L]   [F]   [R]   [B]
##          [D]
##
## Renders tactile tiles aligned with Clockwork's 3D material palette
## (sculpted stone walls, warm wood crates, glowing amber targets, brushed
## steel pushers with directional brass wedges, and teal-brass conduit pipes).

signal cell_drag_started(face: int, row: int, col: int)
signal cell_dragged(face: int, row: int, col: int)
signal cell_released
signal face_selected(face: int)
signal expand_requested(face: int, corner: String)

const COL_BG: Color = Color(0.068, 0.080, 0.102, 0.96)
const COL_FACE_BG: Color = Color(0.095, 0.110, 0.138, 1.0)
const COL_CELL_EMPTY: Color = Color(0.118, 0.135, 0.168, 1.0)
const COL_CELL_EMPTY_DEST: Color = Color(0.165, 0.135, 0.102, 1.0)
const COL_CELL_BEVEL: Color = Color(0.84, 0.88, 0.95, 0.06)

const COL_WALL_ICON: Color = Color(0.42, 0.46, 0.53, 0.72)
const COL_WALL_BG: Color = Color(0.16, 0.18, 0.22, 1.0)
const COL_CRATE_ICON: Color = Color(0.84, 0.62, 0.34, 0.98)
const COL_CRATE_BG: Color = Color(0.24, 0.16, 0.10, 1.0)
const COL_CRATE_SAT_RIM: Color = Color(0.95, 0.74, 0.28, 1.0)

const COL_PUSHER_BG: Color = Color(0.18, 0.21, 0.26, 1.0)
const COL_PUSHER_ARROW: Color = Color(0.94, 0.76, 0.32, 1.0)

const COL_DEST: Color = Color(0.95, 0.65, 0.22, 1.0)
const COL_DEST_GLOW: Color = Color(0.95, 0.65, 0.22, 0.18)
const COL_PIPE: Color = Color(0.32, 0.84, 0.78, 0.96)
const COL_PIPE_DARK: Color = Color(0.10, 0.22, 0.24, 0.85)

const ICON_WALL: Texture2D = preload("res://assets/ui/icons/wall.svg")
const ICON_CRATE: Texture2D = preload("res://assets/ui/icons/crate.svg")
const ICON_TARGET: Texture2D = preload("res://assets/ui/icons/target.svg")
const ICON_PUSHER: Texture2D = preload("res://assets/ui/icons/pusher.svg")

const COL_SELECT: Color = Color(0.91, 0.72, 0.29, 1.0)
const COL_HOVER: Color = Color(0.98, 0.93, 0.80, 0.78)
const COL_GRID: Color = Color(0.82, 0.86, 0.95, 0.10)
const COL_MUTED: Color = Color(0.56, 0.61, 0.69, 0.92)
const COL_BADGE_BG: Color = Color(0.14, 0.16, 0.20, 0.95)
const COL_BADGE_ACTIVE_BG: Color = Color(0.26, 0.21, 0.11, 0.98)
const EXPAND_CORNERS: Array[String] = ["top_left", "top_right", "bottom_left", "bottom_right"]
const EXPAND_HANDLE_RADIUS: float = 7.0

const NET_FACE_LAYOUT: Array[Vector3i] = [
	Vector3i(1, 0, CubeTopology.FACE_U),
	Vector3i(0, 1, CubeTopology.FACE_L),
	Vector3i(1, 1, CubeTopology.FACE_F),
	Vector3i(2, 1, CubeTopology.FACE_R),
	Vector3i(3, 1, CubeTopology.FACE_B),
	Vector3i(1, 2, CubeTopology.FACE_D),
]

var _doc: EditorDocument = null
var _cells_with_pipes: PackedByteArray = PackedByteArray()
var _selected_cell: Vector3i = Vector3i(-1, -1, -1)
var _hover_cell: Vector3i = Vector3i(-1, -1, -1)
var _selected_face: int = CubeTopology.FACE_F
var _dragging: bool = false
var _drag_button: int = 0
var _last_drag_cell: Vector3i = Vector3i(-1, -1, -1)
var _hover_expand_corner: String = ""
var _pad_x: float = 20.0
var _pad_top: float = 34.0
var _pad_bottom: float = 22.0
var _face_gap_x: float = 18.0
var _face_gap_y: float = 36.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(360, 260)
	focus_mode = Control.FOCUS_CLICK


func bind_document(doc: EditorDocument) -> void:
	_doc = doc
	refresh()


func refresh() -> void:
	if _doc != null:
		_cells_with_pipes = _doc.build_cells_with_pipes()
	queue_redraw()


func set_selected_cell(cell: Vector3i) -> void:
	_selected_cell = cell
	if cell.x >= 0:
		_selected_face = cell.x
	queue_redraw()


func set_selected_face(face: int) -> void:
	if face != _selected_face:
		_hover_expand_corner = ""
	_selected_face = face
	queue_redraw()


func get_selected_face() -> int:
	return _selected_face


func set_hovered_cell(cell: Vector3i) -> void:
	if cell == _hover_cell:
		return
	_hover_cell = cell
	queue_redraw()


func get_grid_metrics() -> Dictionary:
	var n: int = _doc.size if _doc != null else 4
	var cols: int = 4
	var rows: int = 3
	var avail_w: float = maxf(10.0, size.x - _pad_x * 2.0 - _face_gap_x * float(cols - 1))
	var avail_h: float = maxf(10.0, size.y - _pad_top - _pad_bottom - _face_gap_y * float(rows - 1))
	var cell_px: float = floor(minf(avail_w / float(cols * n), avail_h / float(rows * n)))
	cell_px = maxf(4.0, cell_px)
	var block_px: float = cell_px * float(n)
	var total_w: float = block_px * float(cols) + _face_gap_x * float(cols - 1)
	var total_h: float = block_px * float(rows) + _face_gap_y * float(rows - 1)
	var origin_x: float = floor((size.x - total_w) * 0.5)
	var origin_y: float = floor(_pad_top + (size.y - _pad_top - _pad_bottom - total_h) * 0.5)
	return {
		"cell_px": cell_px,
		"block_px": block_px,
		"origin": Vector2(origin_x, origin_y),
		"total_size": Vector2(total_w, total_h),
	}


func face_origin(face: int) -> Vector2:
	var m: Dictionary = get_grid_metrics()
	var origin: Vector2 = m["origin"]
	var block_px: float = float(m["block_px"])
	for entry in NET_FACE_LAYOUT:
		if entry.z == face:
			return origin + Vector2(
				float(entry.x) * (block_px + _face_gap_x),
				float(entry.y) * (block_px + _face_gap_y)
			)
	return origin


func cell_rect_for(face: int, row: int, col: int) -> Rect2:
	var m: Dictionary = get_grid_metrics()
	var cell_px: float = float(m["cell_px"])
	var origin: Vector2 = face_origin(face)
	return Rect2(origin + Vector2(float(col) * cell_px, float(row) * cell_px), Vector2(cell_px, cell_px))


func face_rect(face: int) -> Rect2:
	var m: Dictionary = get_grid_metrics()
	var block_px: float = float(m["block_px"])
	return Rect2(face_origin(face), Vector2(block_px, block_px))


func get_expand_handles() -> Dictionary:
	var handles: Dictionary = {}
	if _doc == null or _doc.size >= EditorDocument.MAX_SIZE:
		return handles
	var rect: Rect2 = face_rect(_selected_face)
	var r: float = EXPAND_HANDLE_RADIUS
	for corner in EXPAND_CORNERS:
		var cx: float = rect.position.x if corner.ends_with("left") else rect.end.x
		var cy: float = rect.position.y if corner.begins_with("top") else rect.end.y
		var center := Vector2(
			cx + (-1.0 if corner.ends_with("left") else 1.0) * r,
			cy + (-1.0 if corner.begins_with("top") else 1.0) * r
		)
		handles[corner] = Rect2(center - Vector2(r, r), Vector2(r * 2.0, r * 2.0))
	return handles


func expand_handle_at(pos: Vector2) -> String:
	var handles: Dictionary = get_expand_handles()
	for corner in EXPAND_CORNERS:
		if handles.has(corner) and (handles[corner] as Rect2).grow(4.0).has_point(pos):
			return corner
	return ""


func cell_at_position(pos: Vector2) -> Vector3i:
	if _doc == null:
		return Vector3i(-1, -1, -1)
	var m: Dictionary = get_grid_metrics()
	var cell_px: float = float(m["cell_px"])
	var block_px: float = float(m["block_px"])
	var origin: Vector2 = m["origin"]
	var stride_x: float = block_px + _face_gap_x
	var stride_y: float = block_px + _face_gap_y
	for entry in NET_FACE_LAYOUT:
		var face_origin_pos: Vector2 = origin + Vector2(float(entry.x) * stride_x, float(entry.y) * stride_y)
		var local: Vector2 = pos - face_origin_pos
		if local.x < 0.0 or local.y < 0.0 or local.x >= block_px or local.y >= block_px:
			continue
		var c: int = int(local.x / cell_px)
		var r: int = int(local.y / cell_px)
		if r >= 0 and r < _doc.size and c >= 0 and c < _doc.size:
			return Vector3i(int(entry.z), r, c)
	return Vector3i(-1, -1, -1)


func _gui_input(event: InputEvent) -> void:
	if _doc == null:
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var corner: String = expand_handle_at(mb.position)
				if not corner.is_empty():
					expand_requested.emit(_selected_face, corner)
					accept_event()
					return
				var cell: Vector3i = cell_at_position(mb.position)
				_drag_button = MOUSE_BUTTON_LEFT
				if cell.x >= 0:
					_dragging = true
					_last_drag_cell = cell
					_selected_face = cell.x
					face_selected.emit(cell.x)
					cell_drag_started.emit(cell.x, cell.y, cell.z)
				accept_event()
			elif _dragging and _drag_button == MOUSE_BUTTON_LEFT:
				_dragging = false
				_last_drag_cell = Vector3i(-1, -1, -1)
				cell_released.emit()
				accept_event()
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if not _dragging:
			var hover_corner: String = expand_handle_at(mm.position)
			if hover_corner != _hover_expand_corner:
				_hover_expand_corner = hover_corner
				queue_redraw()
		var cell: Vector3i = cell_at_position(mm.position)
		set_hovered_cell(cell)
		if _dragging and _drag_button == MOUSE_BUTTON_LEFT:
			if cell.x >= 0 and cell != _last_drag_cell:
				_last_drag_cell = cell
				_selected_face = cell.x
				cell_dragged.emit(cell.x, cell.y, cell.z)
			accept_event()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		set_hovered_cell(Vector3i(-1, -1, -1))
		if not _hover_expand_corner.is_empty():
			_hover_expand_corner = ""
			queue_redraw()
	elif what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	if _doc == null:
		return
	var m: Dictionary = get_grid_metrics()
	var block_px: float = float(m["block_px"])
	var cell_px: float = float(m["cell_px"])
	var font: Font = get_theme_default_font()
	if font == null:
		font = ThemeDB.fallback_font
	var badge_font_size: int = 11
	var coord_font_size: int = clampi(int(cell_px * 0.28), 8, 11)

	draw_rect(Rect2(Vector2.ZERO, size), COL_BG, true)

	# Draw subtle fold guide connectors between adjacent faces in cross net
	_draw_fold_connectors(block_px)

	for entry in NET_FACE_LAYOUT:
		var face: int = entry.z
		var face_pos: Vector2 = face_origin(face)
		var is_active_face: bool = (face == _selected_face)
		var face_rect: Rect2 = Rect2(face_pos - Vector2(3, 3), Vector2(block_px + 6, block_px + 6))
		draw_rect(face_rect, COL_FACE_BG, true)

		# Face header badge positioned cleanly above the coordinate strip so nothing collides
		var name_str: String = CubeTopology.FACE_NAMES[face]
		var badge_w: float = 20.0
		var badge_h: float = 15.0
		var badge_y: float = face_pos.y - 31.0 if is_active_face else face_pos.y - 21.0
		var badge_rect := Rect2(face_pos.x - 3.0, badge_y, badge_w, badge_h)
		draw_rect(badge_rect, COL_BADGE_ACTIVE_BG if is_active_face else COL_BADGE_BG, true)
		draw_rect(
			badge_rect,
			COL_SELECT if is_active_face else Color(0.85, 0.88, 0.94, 0.16),
			false,
			1.0
		)
		var ts: Vector2 = font.get_string_size(name_str, HORIZONTAL_ALIGNMENT_LEFT, -1, badge_font_size)
		draw_string(
			font,
			badge_rect.position + Vector2((badge_w - ts.x) * 0.5, badge_h - 3.5),
			name_str,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			badge_font_size,
			COL_SELECT if is_active_face else COL_MUTED
		)

		var n: int = _doc.size
		if is_active_face and cell_px >= 20.0:
			for c in n:
				var col_s: String = str(c + 1)
				var cts: Vector2 = font.get_string_size(col_s, HORIZONTAL_ALIGNMENT_LEFT, -1, coord_font_size)
				draw_string(
					font,
					face_pos + Vector2((float(c) + 0.5) * cell_px - cts.x * 0.5, -6.0),
					col_s,
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					coord_font_size,
					Color(0.65, 0.70, 0.78, 0.72)
				)
			for r in n:
				var row_s: String = str(r + 1)
				var rts: Vector2 = font.get_string_size(row_s, HORIZONTAL_ALIGNMENT_LEFT, -1, coord_font_size)
				draw_string(
					font,
					face_pos + Vector2(-rts.x - 6.0, (float(r) + 0.5) * cell_px + rts.y * 0.3),
					row_s,
					HORIZONTAL_ALIGNMENT_LEFT,
					-1,
					coord_font_size,
					Color(0.65, 0.70, 0.78, 0.65)
				)

		# Cells
		for r in n:
			for c in n:
				var idx: int = CubeTopology.cell_index(face, r, c, n)
				var cell_rect: Rect2 = cell_rect_for(face, r, c)
				var cell_val: int = int(_cells_with_pipes[idx]) if idx < _cells_with_pipes.size() else 0
				var base_val: int = _doc.get_cell(face, r, c)
				var is_dest: bool = int(_doc.dest[idx]) != 0
				var is_pipe: bool = EditorDocument.is_pipe_value(cell_val)

				_draw_cell_tile(cell_rect, base_val, is_dest, is_pipe, cell_val, cell_px)

				if Vector3i(face, r, c) == _hover_cell:
					draw_rect(cell_rect.grow(-1.0), COL_HOVER, false, 1.5)
				if Vector3i(face, r, c) == _selected_cell:
					draw_rect(cell_rect.grow(-1.0), COL_SELECT, false, 2.2)

		# Face outer frame
		draw_rect(
			face_rect,
			COL_SELECT if is_active_face else Color(0.85, 0.88, 0.94, 0.16),
			false,
			1.8 if is_active_face else 1.0
		)

	_draw_expand_handles()


func _draw_expand_handles() -> void:
	var handles: Dictionary = get_expand_handles()
	if handles.is_empty():
		return
	var radius: float = EXPAND_HANDLE_RADIUS
	for corner in EXPAND_CORNERS:
		if not handles.has(corner):
			continue
		var rect: Rect2 = handles[corner]
		var center: Vector2 = rect.get_center()
		var hot: bool = corner == _hover_expand_corner
		draw_circle(center, radius, COL_BADGE_ACTIVE_BG if hot else COL_BADGE_BG)
		draw_arc(
			center,
			radius,
			0.0,
			TAU,
			24,
			Color(0.98, 0.86, 0.52, 1.0) if hot else Color(0.91, 0.72, 0.29, 0.88),
			1.3,
			true
		)
		var arm: float = radius * 0.44
		var plus_color: Color = Color(1.0, 0.93, 0.74, 1.0) if hot else Color(0.91, 0.72, 0.29, 0.9)
		draw_line(center - Vector2(arm, 0.0), center + Vector2(arm, 0.0), plus_color, 1.5, true)
		draw_line(center - Vector2(0.0, arm), center + Vector2(0.0, arm), plus_color, 1.5, true)


func _draw_fold_connectors(block_px: float) -> void:
	var line_col := Color(0.85, 0.88, 0.94, 0.08)
	var u: Vector2 = face_origin(CubeTopology.FACE_U)
	var f: Vector2 = face_origin(CubeTopology.FACE_F)
	var d: Vector2 = face_origin(CubeTopology.FACE_D)
	var l: Vector2 = face_origin(CubeTopology.FACE_L)
	var r: Vector2 = face_origin(CubeTopology.FACE_R)
	var b: Vector2 = face_origin(CubeTopology.FACE_B)
	# Vertical seam U-F and F-D
	draw_line(u + Vector2(block_px * 0.5, block_px + 3), f + Vector2(block_px * 0.5, -3), line_col, 1.0)
	draw_line(f + Vector2(block_px * 0.5, block_px + 3), d + Vector2(block_px * 0.5, -3), line_col, 1.0)
	# Horizontal seams L-F-R-B
	draw_line(l + Vector2(block_px + 3, block_px * 0.5), f + Vector2(-3, block_px * 0.5), line_col, 1.0)
	draw_line(f + Vector2(block_px + 3, block_px * 0.5), r + Vector2(-3, block_px * 0.5), line_col, 1.0)
	draw_line(r + Vector2(block_px + 3, block_px * 0.5), b + Vector2(-3, block_px * 0.5), line_col, 1.0)


func _draw_cell_tile(
	rect: Rect2,
	base_val: int,
	is_dest: bool,
	is_pipe: bool,
	cell_val: int,
	cell_px: float
) -> void:
	var inner: Rect2 = rect.grow(-1.0)
	var center: Vector2 = rect.get_center()

	# Base recessed floor
	draw_rect(inner, COL_CELL_EMPTY_DEST if is_dest else COL_CELL_EMPTY, true)
	draw_rect(rect, COL_GRID, false, 1.0)

	# Destination icon on empty/floor cells
	if is_dest and base_val == EditorDocument.CELL_EMPTY:
		var icon_sz: float = maxf(6.0, cell_px * 0.72)
		var icon_rect := Rect2(center - Vector2(icon_sz * 0.5, icon_sz * 0.5), Vector2(icon_sz, icon_sz))
		draw_circle(center, icon_sz * 0.46, COL_DEST_GLOW)
		draw_texture_rect(ICON_TARGET, icon_rect, false, COL_DEST)

	# Entity icons unified with toolbar SVGs
	if base_val == EditorDocument.CELL_WALL:
		draw_rect(inner, COL_WALL_BG, true)
		var icon_sz: float = maxf(6.0, cell_px * 0.70)
		var icon_rect := Rect2(center - Vector2(icon_sz * 0.5, icon_sz * 0.5), Vector2(icon_sz, icon_sz))
		draw_texture_rect(ICON_WALL, icon_rect, false, COL_WALL_ICON)
	elif base_val == EditorDocument.CELL_CRATE:
		draw_rect(inner, COL_CRATE_BG, true)
		var icon_sz: float = maxf(6.0, cell_px * 0.78)
		var icon_rect := Rect2(center - Vector2(icon_sz * 0.5, icon_sz * 0.5), Vector2(icon_sz, icon_sz))
		draw_texture_rect(ICON_CRATE, icon_rect, false, COL_CRATE_ICON)
		if is_dest:
			draw_rect(inner.grow(-0.5), COL_CRATE_SAT_RIM, false, maxf(1.5, cell_px * 0.08))
	elif EditorDocument.is_pusher_value(base_val):
		draw_rect(inner, COL_PUSHER_BG, true)
		var pdir: int = base_val - EditorDocument.CELL_PUSHER_BASE
		var icon_sz: float = maxf(6.0, cell_px * 0.78)
		draw_set_transform(center, float(pdir) * PI * 0.5, Vector2.ONE)
		draw_texture_rect(
			ICON_PUSHER,
			Rect2(Vector2(-icon_sz * 0.5, -icon_sz * 0.5), Vector2(icon_sz, icon_sz)),
			false,
			COL_PUSHER_ARROW
		)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		if is_dest:
			draw_rect(inner.grow(-0.5), COL_DEST, false, maxf(1.5, cell_px * 0.08))

	# Pipe overlay (extension path)
	if is_pipe:
		var pdir: int = cell_val - EditorDocument.CELL_PIPE_BASE
		var vec := Vector2(CubeTopology.DIR_DC[pdir], CubeTopology.DIR_DR[pdir])
		var thick: float = maxf(2.5, cell_px * 0.18)
		draw_line(center - vec * cell_px * 0.46, center + vec * cell_px * 0.46, COL_PIPE_DARK, thick + 2.0)
		draw_line(center - vec * cell_px * 0.46, center + vec * cell_px * 0.46, COL_PIPE, thick)
		_draw_directional_chevron(center + vec * cell_px * 0.12, pdir, cell_px * 0.18, Color(0.95, 1.0, 0.98, 0.95))


func _draw_directional_chevron(center: Vector2, dir: int, radius: float, color: Color) -> void:
	var fwd := Vector2(CubeTopology.DIR_DC[dir], CubeTopology.DIR_DR[dir])
	var side := Vector2(-fwd.y, fwd.x)
	var tip: Vector2 = center + fwd * radius * 0.55
	var w: float = maxf(1.2, radius * 0.25)
	draw_line(tip, center - fwd * radius * 0.45 + side * radius * 0.65, color, w)
	draw_line(tip, center - fwd * radius * 0.45 - side * radius * 0.65, color, w)
