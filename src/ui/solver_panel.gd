class_name SolverPanel
extends DraggablePanel
## Read-only display of the running solver. Shown when a solve starts and kept
## on screen afterwards so the result stays readable; closing it only hides the
## panel and does not stop the solver.

const STATUS_COLORS := {
	"SEARCHING": Color(0.62, 0.88, 1.0),
	"SOLVED": Color(0.55, 0.9, 0.6),
	"NO_SOLUTION": Color(0.95, 0.45, 0.45),
	"LIMIT_EXCEEDED": Color(0.95, 0.45, 0.45),
	"ERROR": Color(0.95, 0.45, 0.45),
	"IDLE": Color(0.65, 0.65, 0.65),
}
const STATUS_KEYS := {
	"SEARCHING": "UI_SOLVER_SEARCHING",
	"SOLVED": "UI_SOLVER_SOLVED",
	"NO_SOLUTION": "UI_SOLVER_NO_SOLUTION",
	"LIMIT_EXCEEDED": "UI_SOLVER_LIMIT_EXCEEDED",
	"ERROR": "UI_SOLVER_ERROR",
	"IDLE": "UI_SOLVER_IDLE",
}
@onready var _title_label: Label = %TitleLabel
@onready var _close_button: Button = %CloseButton
@onready var _status_label: Label = %StatusLabel
@onready var _status_caption: Label = %StatusCaption
@onready var _algorithm_caption: Label = %AlgorithmCaption
@onready var _algorithm_value: Label = %AlgorithmValue
@onready var _strategy_caption: Label = %StrategyCaption
@onready var _strategy_value: Label = %StrategyValue
@onready var _speed_caption: Label = %SpeedCaption
@onready var _speed_value: Label = %SpeedValue
@onready var _time_caption: Label = %TimeCaption
@onready var _time_value: Label = %TimeValue
@onready var _expanded_caption: Label = %ExpandedCaption
@onready var _expanded_value: Label = %ExpandedValue
@onready var _generated_caption: Label = %GeneratedCaption
@onready var _generated_value: Label = %GeneratedValue

var sfx: SfxPlayer = null
var status: String = "IDLE"
var right_margin: float = 18.0
var top_margin: float = 14.0
var _algorithm_key: String = "UI_ALGO_ASTAR"
var _strategy_key: String = "UI_STRATEGY_OPTIMAL"
var _expanded: int = 0
var _generated: int = 0
var _started_at: float = 0.0
var _running: bool = false
var _open: bool = false


func _ready() -> void:
	super()
	_close_button.pressed.connect(_on_close_pressed)
	refresh_translations()
	_set_status("IDLE")
	set_process(false)
	hide()


func _on_close_pressed() -> void:
	if sfx != null:
		sfx.play_ui_back()
	close()


func refresh_translations() -> void:
	_title_label.text = tr("UI_SOLVER_TITLE")
	_status_caption.text = tr("UI_SOLVER_STATUS")
	_algorithm_caption.text = tr("UI_SOLVER_ALGORITHM")
	_strategy_caption.text = tr("UI_SOLVER_STRATEGY")
	_speed_caption.text = tr("UI_SOLVER_SPEED")
	_time_caption.text = tr("UI_SOLVER_TIME")
	_expanded_caption.text = tr("UI_SOLVER_EXPANDED")
	_generated_caption.text = tr("UI_SOLVER_GENERATED")
	_close_button.tooltip_text = tr("UI_SOLVER_CLOSE")
	_algorithm_value.text = tr(_algorithm_key)
	_strategy_value.text = tr(_strategy_key)
	_status_label.text = tr(str(STATUS_KEYS.get(status, "UI_SOLVER_IDLE")))


## Shows the panel for a new solve and starts the elapsed-time counter.
func open(algorithm_key: String, strategy_key: String) -> void:
	_algorithm_key = algorithm_key
	_strategy_key = strategy_key
	_algorithm_value.text = tr(_algorithm_key)
	_strategy_value.text = tr(_strategy_key)
	_started_at = Time.get_ticks_msec() / 1000.0
	_running = true
	_expanded = 0
	_generated = 0
	_refresh_stats()
	_set_status("SEARCHING")
	_open = true
	set_process(true)
	show()


## Hides the panel without stopping the solver; `resume()` brings it back.
func close() -> void:
	_open = false
	set_process(false)
	hide()


func suspend() -> void:
	set_process(false)
	hide()


func resume() -> void:
	if _open:
		if _running:
			set_process(true)
		show()


func is_open() -> bool:
	return _open


func update_stats(expanded: int, generated: int) -> void:
	_expanded = maxi(0, expanded)
	_generated = maxi(0, generated)
	_refresh_stats()


## Stops the elapsed-time counter and shows the final status.
func finish(new_status: String) -> void:
	_running = false
	set_process(false)
	_refresh_stats()
	_set_status(new_status)


## Clamps the panel width and keeps it pinned to the top-right corner until
## the user drags or resizes it.
func update_layout(vp_size: Vector2) -> void:
	if vp_size.x <= 0.0 or vp_size.y <= 0.0:
		return
	if is_floating():
		clamp_to_viewport(vp_size)
		return
	var margin: float = right_margin
	var width: float = minf(212.0, maxf(176.0, vp_size.x - margin * 2.0))
	custom_minimum_size.x = minf(176.0, width)
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_right = -margin
	offset_left = -margin - width
	offset_top = top_margin
	offset_bottom = top_margin


func _process(_delta: float) -> void:
	if not visible or not _running:
		set_process(false)
		return
	_refresh_stats()


func _set_status(new_status: String) -> void:
	status = new_status
	if _status_label == null:
		return
	_status_label.text = tr(str(STATUS_KEYS.get(status, "UI_SOLVER_IDLE")))
	_status_label.add_theme_color_override(
		"font_color", STATUS_COLORS.get(status, STATUS_COLORS["IDLE"])
	)


func _refresh_stats() -> void:
	if _expanded_value == null:
		return
	var elapsed: float = _elapsed_seconds()
	var speed: String = "—" if elapsed <= 0.0 else format_count(int(float(_expanded) / elapsed)) + "/s"
	_speed_value.text = speed
	_time_value.text = format_duration(elapsed)
	_expanded_value.text = format_count(_expanded)
	_generated_value.text = format_count(_generated)


func _elapsed_seconds() -> float:
	if _started_at <= 0.0:
		return 0.0
	var now: float = Time.get_ticks_msec() / 1000.0
	return maxf(0.0, now - _started_at)


static func format_duration(seconds: float) -> String:
	var value: float = maxf(0.0, seconds)
	if value < 1.0:
		return "%dms" % int(round(value * 1000.0))
	var unit: String = "s"
	for step in [["m", 60.0], ["h", 60.0], ["d", 24.0]]:
		var factor: float = step[1]
		if value < factor:
			break
		value /= factor
		unit = str(step[0])
	return _format_unit(value, unit)


static func format_count(count: int) -> String:
	var value: int = maxi(0, count)
	if value < 1000:
		return str(value)
	var scaled: float = float(value)
	var unit: String = ""
	for suffix in ["k", "M", "B", "T"]:
		scaled /= 1000.0
		unit = suffix
		if scaled < 1000.0:
			break
	return _format_unit(scaled, unit)


static func _format_unit(value: float, unit: String) -> String:
	if value >= 100.0 or is_equal_approx(value, floor(value)):
		return "%d%s" % [int(value), unit]
	return "%.1f%s" % [value, unit]
