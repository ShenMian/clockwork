class_name LevelPreviewCard
extends Button
## Recycled preview card inside VirtualLevelGrid displaying level number,
## real 3D rendered thumbnail texture, par / stars, and best moves.

signal level_selected(level_index: int)

const COL_GOLD: Color = Color(0.91, 0.72, 0.29, 1.0)
const COL_MUTED: Color = Color(0.55, 0.59, 0.66, 1.0)
const COL_JADE: Color = Color(0.32, 0.76, 0.54, 1.0)
const TEX_STAR_FILLED: Texture2D = preload("res://assets/ui/icons/star_filled.svg")
const TEX_STAR_EMPTY: Texture2D = preload("res://assets/ui/icons/star_empty.svg")

static var _shared_active_style: StyleBoxFlat = null
var _level_index: int = 0
var _cache_key: String = ""

@onready var _num_label: Label = $Margin/VBox/Header/NumLabel
@onready var _stars_label: Label = $Margin/VBox/Header/StarsLabel
@onready var _stars_row: HBoxContainer = $Margin/VBox/Header/StarsRow
@onready var _preview_tex: TextureRect = $Margin/VBox/PreviewTex
@onready var _status_label: Label = $Margin/VBox/StatusLabel


func _ready() -> void:
	pressed.connect(func() -> void:
		if _level_index > 0:
			level_selected.emit(_level_index)
	)
	if _shared_active_style == null:
		var base: StyleBox = get_theme_stylebox("normal")
		if base is StyleBoxFlat:
			_shared_active_style = (base as StyleBoxFlat).duplicate() as StyleBoxFlat
			_shared_active_style.border_color = Color(0.91, 0.72, 0.29, 0.85)
			_shared_active_style.border_width_top = 2


func _ensure_refs() -> void:
	if _num_label == null:
		_num_label = $Margin/VBox/Header/NumLabel
		_stars_label = $Margin/VBox/Header/StarsLabel
		_stars_row = $Margin/VBox/Header/StarsRow
		_preview_tex = $Margin/VBox/PreviewTex
		_status_label = $Margin/VBox/StatusLabel


func get_cache_key() -> String:
	return _cache_key


func set_thumbnail(tex: Texture2D) -> void:
	_ensure_refs()
	_preview_tex.texture = tex


func bind(lv_idx: int, cache_key: String, par: int, best_moves: int, is_active: bool, tex: Texture2D) -> void:
	_ensure_refs()
	_level_index = lv_idx
	_cache_key = cache_key
	_num_label.text = "#%d" % lv_idx

	if best_moves > 0:
		var stars: int = BoardState.compute_stars(par, best_moves)
		_stars_label.visible = false
		_stars_row.visible = true
		for i in range(3):
			var star_tex: TextureRect = _stars_row.get_child(i) as TextureRect
			var filled: bool = (i + 1) <= stars
			star_tex.texture = TEX_STAR_FILLED if filled else TEX_STAR_EMPTY
			star_tex.modulate = COL_GOLD if filled else Color(0.55, 0.59, 0.66, 0.75)
		_status_label.text = tr("UI_CARD_BEST") % best_moves
		_status_label.add_theme_color_override("font_color", COL_JADE)
	else:
		_stars_row.visible = false
		_stars_label.visible = true
		_stars_label.text = tr("UI_CARD_PAR") % par
		_stars_label.add_theme_color_override("font_color", COL_MUTED)
		if is_active:
			_status_label.text = tr("UI_CARD_IN_PROGRESS")
			_status_label.add_theme_color_override("font_color", COL_GOLD)
		else:
			_status_label.text = ""

	if is_active and _shared_active_style != null:
		add_theme_stylebox_override("normal", _shared_active_style)
	else:
		remove_theme_stylebox_override("normal")

	_preview_tex.texture = tex
