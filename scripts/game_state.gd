extends Node
## Autoload singleton: global race configuration and input bootstrap.

const MAP_NAMES: Array[String] = ["Esmeralda", "Desierto", "Neón Cyber", "Glaciar", "Primavera", "Aleatorio"]
const MAP_COLORS: Array[Color] = [
	Color(0.13, 0.36, 0.18),
	Color(0.72, 0.58, 0.34),
	Color(0.09, 0.07, 0.16),
	Color(0.82, 0.90, 0.96),
	Color(0.30, 0.52, 0.30),
	Color(0.24, 0.26, 0.30),
]
const DIFFICULTY_NAMES: Array[String] = ["Fácil", "Normal", "Difícil"]
# steering sensitivity, set in the Settings panel: 0.5 = suave, 1.5 = nervioso
const SENS_MIN: float = 0.5
const SENS_MAX: float = 1.5
const SENS_PRESETS: Array[float] = [0.75, 1.0, 1.3]

var selected_car_idx: int = 0
var selected_map_idx: int = 0
var total_laps: int = 3
var selected_difficulty: int = 1
var steer_sens: float = 1.0
var race_results: Array = []

func _ready() -> void:
	_register_input()

## Declares the physical keys for every action declared in project.godot.
func _register_input() -> void:
	_bind("move_forward", [KEY_W, KEY_UP])
	_bind("move_back", [KEY_S, KEY_DOWN])
	_bind("steer_left", [KEY_A, KEY_LEFT])
	_bind("steer_right", [KEY_D, KEY_RIGHT])
	_bind("drift", [KEY_SHIFT, KEY_CTRL])
	_bind("use_item", [KEY_SPACE, KEY_E])
	_bind("reset_car", [KEY_R])

func _bind(action: String, keys: Array) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.2)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)

func clamp_laps() -> void:
	total_laps = clampi(total_laps, 2, 5)

## Steering deflection/response multiplier from the Settings panel.
func sens_mult() -> float:
	return clampf(steer_sens, SENS_MIN, SENS_MAX)

func map_name(idx: int) -> String:
	return MAP_NAMES[clampi(idx, 0, MAP_NAMES.size() - 1)]
