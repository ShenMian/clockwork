extends Node3D
## Playable Phase 2 sandbox connecting OrbitCameraRig -> BoardState -> BoardView3D.

@export var pack_path: String = "res://levels/pm3d_packs/01_practice.cwl"
@export var level_index: int = 1

var _board: BoardState = BoardState.new()
@onready var _camera_rig: OrbitCameraRig = $OrbitCameraRig
@onready var _board_view: BoardView3D = $BoardView3D


func _ready() -> void:
	_camera_rig.cell_clicked.connect(_on_cell_clicked)
	_board_view.animation_finished.connect(_on_animation_finished)
	load_level(pack_path, level_index)


func load_level(path: String, index_1based: int) -> void:
	var lv: Dictionary = CwlLoader.load_level_from_pack(path, index_1based)
	if not bool(lv.get("ok", false)):
		push_error("Failed to load level: %s" % str(lv.get("error", "")))
		return
	_board.load_level(lv, true)
	_camera_rig.set_board_size(_board.size)
	_board_view.bind_board(_board)


func _on_cell_clicked(face: int, row: int, col: int) -> void:
	if _board_view.is_animating():
		_camera_rig.enqueue_click(face, row, col)
		return
	_try_activate(face, row, col)


func _on_animation_finished() -> void:
	var queued: Vector3i = _camera_rig.pop_queued_click()
	if queued.x >= 0:
		_try_activate(queued.x, queued.y, queued.z)


func _try_activate(face: int, row: int, col: int) -> void:
	# Allow tapping anywhere along an extended pipe to retract its owning pusher
	var owner: Vector3i = _board.find_owner_pusher(face, row, col)
	if owner.x < 0:
		return
	var ev: Dictionary = _board.apply_move(owner.x, owner.y, owner.z)
	if bool(ev.get("ok", false)):
		_board_view.play_move_event(ev)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("undo"):
		if _board.undo():
			_board_view.rebuild_dynamic()
	elif event.is_action_pressed("redo"):
		if _board.redo():
			_board_view.rebuild_dynamic()
	elif event.is_action_pressed("reset"):
		_board.reset()
		_board_view.rebuild_dynamic()
