class_name DraggablePanel
extends PanelContainer
## Base frosted-glass panel supporting title-bar dragging and optional
## bottom-right corner resizing. Modeled after sokoban's DraggablePanel.

## Directions the bottom-right corner can resize the panel along.
enum ResizeAxis {
	NONE = 0,
	HORIZONTAL = 1,
	VERTICAL = 2,
	BOTH = 3,
}

## Hit area size of the bottom-right corner that starts a resize.
const RESIZE_GRIP_SIZE := 12.0
## Inset from the panel edge keeping grip lines inside the 4px corner radius
## and clear of footer controls.
const GRIP_INSET := 3.5
## Diagonal grip lines drawn in the bottom-right corner, shortest first.
const GRIP_LINES := 3
const GRIP_LINE_LENGTH := 2.0
const GRIP_LINE_SPACING := 2.5
const GRIP_COLOR := Color(1.0, 1.0, 1.0, 0.35)

## Title bar control that starts dragging.
@export var handle: Control
## Axes the bottom-right corner resizes along. `NONE` disables resizing.
@export var resize_axis: ResizeAxis = ResizeAxis.NONE:
	set(value):
		resize_axis = value
		_update_grip()

var _dragging := false
var _drag_offset := Vector2.ZERO
var _floating := false
var _resizing := false
var _resize_origin := Vector2.ZERO
var _resize_start_size := Vector2.ZERO
var _grip_overlay: Control = null
var _grip: Control = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	_setup_grip()
	if handle != null:
		handle.mouse_default_cursor_shape = Control.CURSOR_MOVE
		if not handle.gui_input.is_connected(_on_handle_gui_input):
			handle.gui_input.connect(_on_handle_gui_input)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_end_drag()
		_end_resize()


## Creates an overlay above glass and content so grip lines remain visible and
## the bottom-right hit area overrides child cursors.
func _setup_grip() -> void:
	if _grip != null:
		return

	_grip_overlay = Control.new()
	_grip_overlay.name = "ResizeOverlay"
	_grip_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grip_overlay.draw.connect(_on_grip_overlay_draw)
	_grip_overlay.resized.connect(_grip_overlay.queue_redraw)
	add_child(_grip_overlay)

	_grip = Control.new()
	_grip.name = "ResizeGrip"
	_grip.mouse_filter = Control.MOUSE_FILTER_STOP
	_grip_overlay.add_child(_grip)
	_grip.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_grip.offset_left = -RESIZE_GRIP_SIZE
	_grip.offset_top = -RESIZE_GRIP_SIZE
	_grip.offset_right = 0.0
	_grip.offset_bottom = 0.0
	_update_grip()


func _update_grip() -> void:
	if _grip == null:
		return
	var enabled: bool = resize_axis != ResizeAxis.NONE
	_grip.visible = enabled
	_grip.mouse_default_cursor_shape = _grip_cursor_shape()
	if _grip_overlay != null:
		_grip_overlay.queue_redraw()


func _on_grip_overlay_draw() -> void:
	if _grip_overlay == null or resize_axis == ResizeAxis.NONE:
		return
	var corner: Vector2 = _grip_overlay.size - Vector2(GRIP_INSET, GRIP_INSET)
	for i in GRIP_LINES:
		var line_length: float = GRIP_LINE_LENGTH + i * GRIP_LINE_SPACING
		_grip_overlay.draw_line(
			corner - Vector2(line_length, 0.0),
			corner - Vector2(0.0, line_length),
			GRIP_COLOR,
			1.0,
			true
		)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index in [
			MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN,
			MOUSE_BUTTON_WHEEL_LEFT,
			MOUSE_BUTTON_WHEEL_RIGHT,
			MOUSE_BUTTON_LEFT,
			MOUSE_BUTTON_RIGHT,
			MOUSE_BUTTON_MIDDLE,
		]:
			accept_event()


## Tracks presses anywhere so dragging/resizing continues smoothly outside the
## panel and doesn't leak to the 3D camera.
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_on_press(mb.position)
		elif _dragging or _resizing:
			_end_drag()
			_end_resize()
			_mark_input_handled()
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if _dragging:
			_set_clamped_position(mm.position - _drag_offset)
			_mark_input_handled()
		elif _resizing:
			_set_clamped_size(_resize_start_size + mm.position - _resize_origin)
			_mark_input_handled()
	elif event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event as InputEventScreenTouch
		if st.pressed:
			_on_press(st.position)
		elif _dragging or _resizing:
			_end_drag()
			_end_resize()
			_mark_input_handled()
	elif event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event as InputEventScreenDrag
		if _dragging:
			_set_clamped_position(sd.position - _drag_offset)
			_mark_input_handled()
		elif _resizing:
			_set_clamped_size(_resize_start_size + sd.position - _resize_origin)
			_mark_input_handled()


func _on_press(pos: Vector2) -> void:
	if _is_in_grip(pos):
		_mark_input_handled()
		_begin_resize(pos)
	elif (
		handle != null
		and _control_contains_point(handle, pos)
		and not _is_over_interactive_child(handle, pos)
	):
		_mark_input_handled()
		_begin_drag(pos)


func _on_handle_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		var canvas_pos: Vector2 = handle.get_global_transform_with_canvas() * mb.position
		if mb.pressed:
			if not _is_over_interactive_child(handle, canvas_pos):
				_begin_drag(canvas_pos)
		else:
			_end_drag()
		handle.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		var canvas_pos: Vector2 = handle.get_global_transform_with_canvas() * mm.position
		_set_clamped_position(canvas_pos - _drag_offset)
		handle.accept_event()


func _begin_drag(from: Vector2) -> void:
	_make_floating()
	_drag_offset = from - global_position
	_dragging = true
	Input.set_default_cursor_shape(Input.CURSOR_DRAG)


func _end_drag() -> void:
	if not _dragging:
		return
	_dragging = false
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _begin_resize(from: Vector2) -> void:
	_make_floating()
	_resize_origin = from
	_resize_start_size = size
	_resizing = true
	Input.set_default_cursor_shape(_resize_input_cursor())
	_on_user_resize_started()


func _end_resize() -> void:
	if not _resizing:
		return
	_resizing = false
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _is_in_grip(pos: Vector2) -> bool:
	return _grip != null and _grip.visible and _control_contains_point(_grip, pos)


func _has_axis(axis: ResizeAxis) -> bool:
	return (resize_axis & axis) != 0


func _grip_cursor_shape() -> Control.CursorShape:
	match resize_axis:
		ResizeAxis.HORIZONTAL:
			return Control.CURSOR_HSIZE
		ResizeAxis.VERTICAL:
			return Control.CURSOR_VSIZE
		_:
			return Control.CURSOR_FDIAGSIZE


func _resize_input_cursor() -> Input.CursorShape:
	match resize_axis:
		ResizeAxis.HORIZONTAL:
			return Input.CURSOR_HSIZE
		ResizeAxis.VERTICAL:
			return Input.CURSOR_VSIZE
		_:
			return Input.CURSOR_FDIAGSIZE


## Whether the user has dragged or resized the panel out of its anchored slot.
func is_floating() -> bool:
	return _floating


## Drops scene anchors so the panel stays where the user dragged or resized it.
func _make_floating() -> void:
	if _floating:
		return
	_floating = true
	var pos: Vector2 = global_position
	var sz: Vector2 = size
	anchor_left = 0.0
	anchor_top = 0.0
	anchor_right = 0.0
	anchor_bottom = 0.0
	grow_horizontal = Control.GROW_DIRECTION_END
	grow_vertical = Control.GROW_DIRECTION_END
	offset_left = pos.x
	offset_top = pos.y
	offset_right = pos.x + sz.x
	offset_bottom = pos.y + sz.y
	global_position = pos


## Keeps a floating panel inside `vp_size` after viewport resizes.
func clamp_to_viewport(vp_size: Vector2) -> void:
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	var min_size: Vector2 = _get_resize_min_size()
	var target_size: Vector2 = Vector2(
		clampf(size.x, min_size.x, maxf(vp_size.x, min_size.x)),
		clampf(size.y, min_size.y, maxf(vp_size.y, min_size.y))
	)
	if not size.is_equal_approx(target_size):
		size = target_size
	var max_pos: Vector2 = vp_size - size
	global_position = Vector2(
		clampf(global_position.x, 0.0, maxf(max_pos.x, 0.0)),
		clampf(global_position.y, 0.0, maxf(max_pos.y, 0.0))
	)


func _set_clamped_position(pos: Vector2) -> void:
	var vp_size: Vector2 = get_viewport_rect().size
	var max_pos: Vector2 = vp_size - size
	global_position = Vector2(
		clampf(pos.x, 0.0, maxf(max_pos.x, 0.0)),
		clampf(pos.y, 0.0, maxf(max_pos.y, 0.0))
	)


func _set_clamped_size(new_size: Vector2) -> void:
	var vp_size: Vector2 = get_viewport_rect().size
	var min_size: Vector2 = _get_resize_min_size()
	var max_size: Vector2 = Vector2(
		maxf(vp_size.x - global_position.x, min_size.x),
		maxf(vp_size.y - global_position.y, min_size.y)
	)
	var target: Vector2 = size
	if _has_axis(ResizeAxis.HORIZONTAL):
		target.x = clampf(new_size.x, min_size.x, max_size.x)
	if _has_axis(ResizeAxis.VERTICAL):
		target.y = clampf(new_size.y, min_size.y, max_size.y)
	size = target
	_on_user_resized(target)
	if _grip_overlay != null:
		_grip_overlay.queue_redraw()


## Override in subclasses that shrink an inner scrollable area below its
## auto-fitted height during vertical resize.
func _get_resize_min_size() -> Vector2:
	return get_combined_minimum_size()


func _on_user_resize_started() -> void:
	pass


func _on_user_resized(_new_size: Vector2) -> void:
	pass


func _mark_input_handled() -> void:
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


static func _control_contains_point(ctrl: Control, canvas_pos: Vector2) -> bool:
	if ctrl == null or not ctrl.is_visible_in_tree():
		return false
	var local_pos: Vector2 = ctrl.get_global_transform_with_canvas().affine_inverse() * canvas_pos
	return Rect2(Vector2.ZERO, ctrl.size).has_point(local_pos)


static func _is_over_interactive_child(root: Control, canvas_pos: Vector2) -> bool:
	for child in root.get_children():
		if child is BaseButton:
			var btn: BaseButton = child as BaseButton
			if _control_contains_point(btn, canvas_pos):
				return true
		elif child is Control and _is_over_interactive_child(child as Control, canvas_pos):
			return true
	return false
