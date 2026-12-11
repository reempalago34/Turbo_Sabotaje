extends Node3D
## State machine: GARAGE -> RACE -> FINISHED + HUD + Final Standings UI.

enum Phase { GARAGE, RACE, FINISHED }

const RACER_SCENE: PackedScene = preload("res://scenes/racer.tscn")
const TrackGen: GDScript = preload("res://scripts/track_generator.gd")
const SAB_SCRIPT: GDScript = preload("res://scripts/sabotage_manager.gd")
const CarBuild: GDScript = preload("res://scripts/car_builder.gd")

const AI_NAMES: Array[String] = ["Vega", "Nitro", "Kira", "Dex", "Luna", "Rocco", "Zoe"]
const STAT_LABELS: Array[String] = ["VELOCIDAD", "ACELERACIÓN", "DIRECCIÓN", "BLINDAJE"]
const STAT_MAX: Array[float] = [70.0, 45.0, 3.5, 1.0]

# biome atmosphere (rayleigh / mie / fog / ambient / sun) per map
const BIOME_RAYLEIGH: Array[Color] = [
	Color(0.28, 0.45, 0.62), Color(0.42, 0.42, 0.58), Color(0.35, 0.22, 0.62),
	Color(0.35, 0.5, 0.75), Color(0.56, 0.42, 0.58), Color(0.3, 0.4, 0.65),
]
const BIOME_MIE: Array[Color] = [
	Color(0.62, 0.75, 0.62), Color(0.88, 0.72, 0.48), Color(0.85, 0.35, 0.9),
	Color(0.8, 0.88, 1.0), Color(0.96, 0.68, 0.78), Color(0.7, 0.7, 0.78),
]
const BIOME_MIE_COEFF: Array[float] = [0.004, 0.012, 0.01, 0.006, 0.005, 0.007]
const BIOME_TURBIDITY: Array[float] = [6.0, 22.0, 14.0, 3.0, 7.0, 10.0]
const BIOME_FOG: Array[Color] = [
	Color(0.6, 0.74, 0.63), Color(0.85, 0.72, 0.52), Color(0.22, 0.12, 0.38),
	Color(0.88, 0.93, 0.99), Color(0.88, 0.72, 0.78), Color(0.55, 0.6, 0.68),
]
const BIOME_FOG_DENSITY: Array[float] = [0.004, 0.0045, 0.006, 0.005, 0.0035, 0.004]
const BIOME_AMBIENT: Array[Color] = [
	Color(0.58, 0.68, 0.6), Color(0.64, 0.57, 0.46), Color(0.45, 0.4, 0.7),
	Color(0.78, 0.85, 0.95), Color(0.72, 0.62, 0.68), Color(0.6, 0.64, 0.72),
]
const BIOME_SUN: Array[Color] = [
	Color(1.0, 0.98, 0.92), Color(0.92, 0.84, 0.69), Color(0.8, 0.7, 1.0),
	Color(0.95, 0.98, 1.0), Color(1.0, 0.88, 0.82), Color(1.0, 0.97, 0.92),
]

@onready var garage_ui: Control = $UI/GarageUI
@onready var race_hud: Control = $UI/RaceHUD
@onready var results_modal: Control = $UI/ResultsModal
@onready var cam: Camera3D = $Camera3D
@onready var garage_stage: Node3D = $GarageStage
@onready var track_container: Node3D = $TrackContainer
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var sun: DirectionalLight3D = $Sun

var phase: int = Phase.GARAGE
var rng := RandomNumberGenerator.new()

var racers: Array = []
var player: RacerController = null
var sabotage: Node = null
var curve: Curve3D = null
var item_boxes: Array = []
var race_time: float = 0.0
var _hud_accum: float = 0.0
# pre-race countdown (3-2-1 -> ¡YA!); cars are locked until it reaches zero
var countdown: float = 0.0
var go_flash: float = 0.0
var countdown_label: Label = null

var turntable: Node3D = null
var garage_yaw: float = 0.0
## Fixed three-quarter FRONT view of the showcase. The camera must not reuse
## garage_yaw: when the turntable and the camera spin together the car never
## turns relative to the lens, so the player only ever saw its tail.
const GARAGE_CAM_YAW: float = 2.55

var speed_bar: ProgressBar = null
var speed_fill: StyleBoxFlat = null

# garage UI
var car_buttons: Array[Button] = []
var map_buttons: Array[Button] = []
var lap_buttons: Array[Button] = []
var difficulty_buttons: Array[Button] = []

# settings modal
var settings_modal: Control = null
var sens_slider: HSlider = null
var sens_value_label: Label = null
var stat_bars: Array[ProgressBar] = []
var car_title: Label = null

# hud UI
var rank_label: Label = null
var lap_label: Label = null
var timer_label: Label = null
var speed_label: Label = null
var item_label: Label = null

# results UI
var rows_box: VBoxContainer = null
var results_title: Label = null
var map_label: Label = null

# --- lifecycle ---------------------------------------------------------
func _ready() -> void:
	rng.randomize()
	cam.current = true
	_build_garage_ui()
	_build_race_hud()
	_build_results_modal()
	_build_settings_modal()
	_enter_garage()

func _process(delta: float) -> void:
	match phase:
		Phase.GARAGE:
			garage_yaw += delta * 0.28
			if turntable != null and is_instance_valid(turntable):
				turntable.rotation.y = garage_yaw
			_garage_camera(delta)
		Phase.RACE:
			_update_item_boxes(delta)
			_race_camera(delta)
			if countdown > 0.0:
				countdown -= delta
				if countdown > 0.0:
					if countdown_label != null:
						countdown_label.text = str(int(ceil(countdown)))
				else:
					_begin_race()
			else:
				race_time += delta
				_stamp_finish_times()
				if go_flash > 0.0:
					go_flash -= delta
					if go_flash <= 0.0 and countdown_label != null:
						countdown_label.visible = false
			_hud_accum += delta
			if _hud_accum >= 0.05:
				_hud_accum = 0.0
				_update_hud()
			if player != null and player.has_finished:
				_finish_race()
		Phase.FINISHED:
			_update_item_boxes(delta)
			_race_camera(delta)

func _unhandled_input(event: InputEvent) -> void:
	if phase == Phase.GARAGE:
		if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			garage_yaw -= event.relative.x * 0.012
			return
		if event.is_action_pressed("ui_cancel"):
			if settings_modal != null and is_instance_valid(settings_modal):
				settings_modal.visible = not settings_modal.visible
			return
		return
	if phase == Phase.RACE:
		if event.is_action_pressed("ui_cancel"):
			_enter_garage()

# --- garage ------------------------------------------------------------
func _enter_garage() -> void:
	_clear_race()
	phase = Phase.GARAGE
	garage_ui.visible = true
	race_hud.visible = false
	results_modal.visible = false
	_close_settings()
	_apply_biome(GameState.selected_map_idx)
	_refresh_turntable()
	_sync_selection_ui()

## Biome-tinted PhysicalSkyMaterial + exponential fog + light colour.
func _apply_biome(idx: int) -> void:
	var i: int = clampi(idx, 0, BIOME_RAYLEIGH.size() - 1)
	var env: Environment = world_env.environment
	var sm := env.sky.sky_material as PhysicalSkyMaterial
	if sm != null:
		sm.rayleigh_color = BIOME_RAYLEIGH[i]
		sm.mie_color = BIOME_MIE[i]
		sm.mie_coefficient = BIOME_MIE_COEFF[i]
		sm.turbidity = BIOME_TURBIDITY[i]
	env.fog_light_color = BIOME_FOG[i]
	env.fog_density = BIOME_FOG_DENSITY[i]
	env.ambient_light_color = BIOME_AMBIENT[i]
	env.ambient_light_energy = 0.85
	env.tonemap_exposure = 0.84
	env.glow_intensity = 0.55
	sun.light_color = BIOME_SUN[i]
	sun.light_energy = 0.98

func _refresh_turntable() -> void:
	if turntable != null and is_instance_valid(turntable):
		turntable.free()
	turntable = Node3D.new()
	turntable.name = "Turntable"
	garage_stage.add_child(turntable)

	var pod := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 3.6
	cyl.bottom_radius = 4.0
	cyl.height = 0.4
	cyl.radial_segments = 32
	pod.mesh = cyl
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.17, 0.20)
	mat.metallic = 0.4
	mat.roughness = 0.55
	pod.material_override = mat
	pod.position.y = -0.2
	turntable.add_child(pod)

	var disc := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = 3.1
	dm.bottom_radius = 3.1
	dm.height = 0.06
	dm.radial_segments = 32
	disc.mesh = dm
	var dmat := StandardMaterial3D.new()
	dmat.albedo_color = Color(0.35, 0.75, 1.0, 0.55)
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.emission_enabled = true
	dmat.emission = Color(0.2, 0.6, 1.0)
	dmat.emission_energy_multiplier = 1.2
	disc.material_override = dmat
	disc.position.y = 0.03
	turntable.add_child(disc)

	var mesh: Node3D = CarBuild.build_car(GameState.selected_car_idx, false)
	turntable.add_child(mesh)

# --- garage camera -----------------------------------------------------
func _garage_camera(delta: float) -> void:
	var target := Vector3(sin(GARAGE_CAM_YAW) * 7.6, 3.1, cos(GARAGE_CAM_YAW) * 7.6)
	cam.global_position = cam.global_position.lerp(target, 1.0 - pow(0.002, delta))
	cam.fov = lerpf(cam.fov, 58.0, clampf(4.0 * delta, 0.0, 1.0))
	if cam.global_position.distance_squared_to(Vector3.ZERO) > 0.01:
		cam.look_at(Vector3(0.0, 0.85, 0.0))

# --- race camera -------------------------------------------------------
func _race_camera(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	var spd: float = player.velocity.length()
	var spd_ratio: float = clampf(spd / maxf(player.stats.max_speed, 1.0), 0.0, 1.0)
	# NFS-style chase cam: low, close to the bumper, pulling back a touch with
	# speed, plus a subtle high-speed shake.
	var back: Vector3 = player.global_transform.basis.z * (5.6 + spd_ratio * 1.1) \
		+ Vector3.UP * (2.1 + spd_ratio * 0.35)
	var t_ms: float = float(Time.get_ticks_msec()) * 0.001
	var shake: float = spd_ratio * spd_ratio * 0.05
	var target: Vector3 = player.global_position + back \
		+ Vector3(sin(t_ms * 9.0), sin(t_ms * 13.7) * 0.6, 0.0) * shake
	# Smoothing must be tied to the frame time, not a fixed lerp weight. A
	# constant weight trails further behind the faster the car travels, which
	# is what pushed the camera ~10 m back at top speed and shrank the car to
	# a dot. 16/s settles in about 60 ms, quick enough to stay glued.
	cam.global_position = cam.global_position.lerp(target, 1.0 - exp(-16.0 * delta))
	# Safety net: never let the trail exceed the designed chase distance.
	var trail: Vector3 = cam.global_position - target
	if trail.length() > 1.2:
		cam.global_position = target + trail.normalized() * 1.2
	# FOV that stretches a little with speed. It used to reach 86 degrees,
	# which on its own shrinks the car noticeably at the top end.
	cam.fov = lerpf(cam.fov, 58.0 + spd_ratio * 13.0, clampf(4.0 * delta, 0.0, 1.0))
	# aim slightly ahead of the car and peek into the drift
	var lat: float = player.velocity.dot(player.global_transform.basis.x)
	var look: Vector3 = player.global_position + Vector3.UP * 1.1 \
		- player.global_transform.basis.z * 2.5 \
		+ player.global_transform.basis.x * clampf(lat * 0.06, -1.2, 1.2)
	cam.look_at(look)
	# lean the horizon into corners, like NFS does
	var roll: float = clampf(-lat * 0.004, -0.06, 0.06)
	cam.rotation.z = lerpf(cam.rotation.z, roll, clampf(5.0 * delta, 0.0, 1.0))

# --- UI helpers --------------------------------------------------------
## NFS-style vignette: darkens the screen edges so the eye stays on the road.
## Rendered with a small canvas shader - a single fullscreen fill, one draw
## call, no textures.
var vignette: ColorRect = null

func _add_vignette() -> void:
	vignette = ColorRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
void fragment() {
\tfloat d = distance(UV, vec2(0.5));
\tfloat v = smoothstep(0.45, 0.95, d);
\tCOLOR = vec4(0.0, 0.0, 0.015, v * 0.5);
}
"""
	var sm := ShaderMaterial.new()
	sm.shader = sh
	vignette.material = sm
	vignette.visible = true
	race_hud.add_child(vignette)

func _mk_label(text: String, size: int = 18, color: Color = Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	l.add_theme_constant_override("outline_size", 4)
	return l

func _mk_button(text: String, w: float, h: float, size: int = 16) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(w, h)
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_stylebox_override("normal", _btn_style(Color(0.13, 0.15, 0.20, 0.92), Color(0.35, 0.75, 1.0)))
	b.add_theme_stylebox_override("hover", _btn_style(Color(0.19, 0.23, 0.31, 0.95), Color(0.45, 0.85, 1.0)))
	b.add_theme_stylebox_override("pressed", _btn_style(Color(0.10, 0.45, 0.70, 0.95), Color(0.7, 0.95, 1.0)))
	b.add_theme_stylebox_override("focus", _btn_style(Color(0.13, 0.15, 0.20, 0.92), Color(1.0, 0.85, 0.2)))
	b.add_theme_stylebox_override("disabled", _btn_style(Color(0.10, 0.11, 0.13, 0.7), Color(0.3, 0.3, 0.3)))
	return b

func _btn_style(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(2)
	s.set_corner_radius_all(6)
	s.set_content_margin_all(8)
	return s

func _mk_bar() -> ProgressBar:
	var p := ProgressBar.new()
	p.show_percentage = false
	p.custom_minimum_size = Vector2(0, 16)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.08, 0.09, 0.12, 0.9)
	bg.set_corner_radius_all(4)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.25, 0.85, 0.55)
	fill.set_corner_radius_all(4)
	p.add_theme_stylebox_override("background", bg)
	p.add_theme_stylebox_override("fill", fill)
	return p

func _full_rect(c: Control) -> void:
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.grow_horizontal = Control.GROW_DIRECTION_BOTH
	c.grow_vertical = Control.GROW_DIRECTION_BOTH

# --- garage UI ---------------------------------------------------------
func _build_garage_ui() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.04, 0.05, 0.08, 0.45)
	_full_rect(dim)
	garage_ui.add_child(dim)

	var margin := MarginContainer.new()
	_full_rect(margin)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	garage_ui.add_child(margin)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 36)
	margin.add_child(cols)

	# --- left column: cars -------------------------------------------
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.35
	left.add_theme_constant_override("separation", 10)
	cols.add_child(left)

	left.add_child(_mk_label("TURBO SABOTAJE", 40, Color(0.35, 0.85, 1.0)))
	left.add_child(_mk_label("Selecciona tu vehículo", 15, Color(0.75, 0.8, 0.88)))

	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	left.add_child(grid)

	var bg_cars := ButtonGroup.new()
	# Follow the catalog: a hard-coded 8 hid every model added later, which
	# left the garage showing only the procedural cars.
	var garage_cars: Array[CarData] = CarData.catalog()
	for i in garage_cars.size():
		var d: CarData = garage_cars[i]
		var b := _mk_button(d.display_name, 148, 44, 14)
		b.toggle_mode = true
		b.button_group = bg_cars
		b.pressed.connect(_on_car_pressed.bind(i))
		grid.add_child(b)
		car_buttons.append(b)

	car_title = _mk_label("", 24, Color.WHITE)
	left.add_child(car_title)

	var stats_holder := VBoxContainer.new()
	stats_holder.add_theme_constant_override("separation", 7)
	left.add_child(stats_holder)
	for i in 4:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var lab := _mk_label(STAT_LABELS[i], 14, Color(0.72, 0.78, 0.88))
		lab.custom_minimum_size = Vector2(140, 0)
		row.add_child(lab)
		var bar := _mk_bar()
		row.add_child(bar)
		stats_holder.add_child(row)
		stat_bars.append(bar)

	var hint := _mk_label("Arrastra el ratón para girar el coche", 13, Color(0.6, 0.66, 0.76))
	left.add_child(hint)

	# --- right column: maps + laps + start ---------------------------
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.0
	# Keep the extra spring track choice inside the garage's fixed-height panel.
	right.add_theme_constant_override("separation", 8)
	cols.add_child(right)

	right.add_child(_mk_label("PISTAS", 24, Color(1.0, 0.85, 0.3)))
	var bg_maps := ButtonGroup.new()
	for i in GameState.MAP_NAMES.size():
		var b := _mk_button(GameState.MAP_NAMES[i], 300, 38, 17)
		b.toggle_mode = true
		b.button_group = bg_maps
		b.pressed.connect(_on_map_pressed.bind(i))
		right.add_child(b)
		map_buttons.append(b)

	right.add_child(_mk_label("VUELTAS", 24, Color(1.0, 0.85, 0.3)))
	var lap_row := HBoxContainer.new()
	lap_row.add_theme_constant_override("separation", 8)
	right.add_child(lap_row)
	var bg_laps := ButtonGroup.new()
	for n in [2, 3, 4, 5]:
		var b := _mk_button(str(n), 62, 48, 20)
		b.toggle_mode = true
		b.button_group = bg_laps
		b.pressed.connect(_on_lap_pressed.bind(n))
		lap_row.add_child(b)
		lap_buttons.append(b)

	right.add_child(_mk_label("DIFICULTAD", 24, Color(1.0, 0.85, 0.3)))
	var difficulty_row := HBoxContainer.new()
	difficulty_row.add_theme_constant_override("separation", 8)
	right.add_child(difficulty_row)
	var bg_difficulty := ButtonGroup.new()
	for i in GameState.DIFFICULTY_NAMES.size():
		var b := _mk_button(GameState.DIFFICULTY_NAMES[i], 94, 42, 16)
		b.toggle_mode = true
		b.button_group = bg_difficulty
		b.pressed.connect(_on_difficulty_pressed.bind(i))
		difficulty_row.add_child(b)
		difficulty_buttons.append(b)

	var settings_btn := _mk_button("⚙  AJUSTES", 300, 48, 18)
	settings_btn.pressed.connect(_open_settings)
	right.add_child(settings_btn)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 18)
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(spacer)

	var start := _mk_button("▶  START RACE", 300, 64, 24)
	start.pressed.connect(_start_race)
	right.add_child(start)

	var controls := _mk_label(
		"W/S: acelerar / frenar   A/D: girar   SHIFT: derrape\n" +
		"ESPACIO: usar sabotaje   R: reiniciar   ESC: garaje",
		14, Color(0.68, 0.74, 0.84))
	right.add_child(controls)

func _on_car_pressed(idx: int) -> void:
	if phase != Phase.GARAGE:
		return # vehicle switching is locked once the race has started
	GameState.selected_car_idx = clampi(idx, 0, CarData.catalog().size() - 1)
	_refresh_turntable()
	_sync_selection_ui()

func _on_map_pressed(idx: int) -> void:
	if phase != Phase.GARAGE:
		return
	GameState.selected_map_idx = clampi(idx, 0, GameState.MAP_NAMES.size() - 1)
	_apply_biome(GameState.selected_map_idx)
	_sync_selection_ui()

func _on_lap_pressed(n: int) -> void:
	if phase != Phase.GARAGE:
		return
	GameState.total_laps = clampi(n, 2, 5)
	_sync_selection_ui()

func _on_difficulty_pressed(idx: int) -> void:
	if phase != Phase.GARAGE:
		return
	GameState.selected_difficulty = clampi(idx, 0, GameState.DIFFICULTY_NAMES.size() - 1)
	_sync_selection_ui()

# --- settings modal ----------------------------------------------------
func _open_settings() -> void:
	if settings_modal == null or not is_instance_valid(settings_modal):
		return
	if sens_slider != null and is_instance_valid(sens_slider):
		sens_slider.set_value_no_signal(GameState.steer_sens)
	_refresh_sens_label()
	settings_modal.visible = true

func _close_settings() -> void:
	if settings_modal != null and is_instance_valid(settings_modal):
		settings_modal.visible = false

func _refresh_sens_label() -> void:
	if sens_value_label != null and is_instance_valid(sens_value_label):
		sens_value_label.text = "%.2f" % GameState.steer_sens

func _on_sens_slider_changed(v: float) -> void:
	GameState.steer_sens = clampf(v, GameState.SENS_MIN, GameState.SENS_MAX)
	_refresh_sens_label()

func _on_sens_preset(v: float) -> void:
	GameState.steer_sens = clampf(v, GameState.SENS_MIN, GameState.SENS_MAX)
	if sens_slider != null and is_instance_valid(sens_slider):
		sens_slider.set_value_no_signal(GameState.steer_sens)
	_refresh_sens_label()

func _build_settings_modal() -> void:
	settings_modal = Control.new()
	settings_modal.name = "SettingsModal"
	_full_rect(settings_modal)
	settings_modal.visible = false
	$UI.add_child(settings_modal)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.78)
	_full_rect(dim)
	settings_modal.add_child(dim)

	var center := CenterContainer.new()
	_full_rect(center)
	settings_modal.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.08, 0.10, 0.14, 0.97)
	ps.border_color = Color(0.3, 0.8, 1.0)
	ps.set_border_width_all(3)
	ps.set_corner_radius_all(12)
	ps.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", ps)
	center.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	panel.add_child(v)

	var title := _mk_label("AJUSTES", 34, Color(1.0, 0.85, 0.25))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(title)

	v.add_child(_mk_label("SENSIBILIDAD DE GIRO", 18, Color(0.75, 0.81, 0.90)))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)

	sens_slider = HSlider.new()
	sens_slider.min_value = GameState.SENS_MIN
	sens_slider.max_value = GameState.SENS_MAX
	sens_slider.step = 0.05
	sens_slider.value = GameState.steer_sens
	sens_slider.custom_minimum_size = Vector2(360, 32)
	sens_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sens_slider.value_changed.connect(_on_sens_slider_changed)
	row.add_child(sens_slider)

	sens_value_label = _mk_label("1.00", 22, Color(0.6, 0.95, 1.0))
	sens_value_label.custom_minimum_size = Vector2(64, 0)
	row.add_child(sens_value_label)

	var presets := HBoxContainer.new()
	presets.add_theme_constant_override("separation", 8)
	v.add_child(presets)
	var names: Array[String] = ["BAJA", "MEDIA", "ALTA"]
	for i in GameState.SENS_PRESETS.size():
		var b := _mk_button(names[i], 152, 38, 14)
		b.pressed.connect(_on_sens_preset.bind(GameState.SENS_PRESETS[i]))
		presets.add_child(b)

	v.add_child(_mk_label("BAJA: giros amplios y lentos · ALTA: reacción inmediata",
		13, Color(0.6, 0.66, 0.76)))

	var close := _mk_button("CERRAR", 180, 44, 17)
	close.pressed.connect(_close_settings)
	v.add_child(close)

func _sync_selection_ui() -> void:
	var cats: Array[CarData] = CarData.catalog()
	var idx: int = clampi(GameState.selected_car_idx, 0, cats.size() - 1)
	var d: CarData = cats[idx]
	for i in car_buttons.size():
		car_buttons[i].button_pressed = (i == idx)
	for i in map_buttons.size():
		map_buttons[i].button_pressed = (i == GameState.selected_map_idx)
	for i in lap_buttons.size():
		lap_buttons[i].button_pressed = (i + 2 == GameState.total_laps)
	for i in difficulty_buttons.size():
		difficulty_buttons[i].button_pressed = (i == GameState.selected_difficulty)
	if car_title != null:
		car_title.text = d.display_name
		car_title.add_theme_color_override("font_color", d.body_color)
	var values: Array[float] = [d.max_speed, d.accel, d.turn, d.armor]
	for i in stat_bars.size():
		stat_bars[i].max_value = 100.0
		stat_bars[i].value = clampf(values[i] / STAT_MAX[i] * 100.0, 0.0, 100.0)

# --- race HUD ----------------------------------------------------------
func _build_race_hud() -> void:
	_add_vignette()
	var stats := VBoxContainer.new()
	stats.set_anchors_preset(Control.PRESET_TOP_LEFT)
	stats.offset_left = 18.0
	stats.offset_top = 14.0
	stats.add_theme_constant_override("separation", 2)
	race_hud.add_child(stats)
	rank_label = _mk_label("1° / 8", 30, Color(1.0, 0.85, 0.25))
	stats.add_child(rank_label)
	lap_label = _mk_label("VUELTA 1 / 3", 20, Color.WHITE)
	stats.add_child(lap_label)
	timer_label = _mk_label("00:00.00", 22, Color(0.6, 0.95, 1.0))
	stats.add_child(timer_label)

	# NFS-style speedometer: thin bar on top, huge digital number below.
	speed_bar = ProgressBar.new()
	speed_bar.min_value = 0.0
	speed_bar.max_value = 100.0
	speed_bar.value = 0.0
	speed_bar.show_percentage = false
	speed_bar.anchor_left = 1.0
	speed_bar.anchor_top = 1.0
	speed_bar.anchor_right = 1.0
	speed_bar.anchor_bottom = 1.0
	speed_bar.offset_left = -320.0
	speed_bar.offset_top = -164.0
	speed_bar.offset_right = -22.0
	speed_bar.offset_bottom = -152.0
	var sb_bg := StyleBoxFlat.new()
	sb_bg.bg_color = Color(0.05, 0.07, 0.10, 0.72)
	sb_bg.set_corner_radius_all(3)
	speed_bar.add_theme_stylebox_override("background", sb_bg)
	speed_fill = StyleBoxFlat.new()
	speed_fill.bg_color = Color(0.3, 0.85, 1.0)
	speed_fill.set_corner_radius_all(3)
	speed_bar.add_theme_stylebox_override("fill", speed_fill)
	race_hud.add_child(speed_bar)

	speed_label = _mk_label("0", 64, Color.WHITE)
	speed_label.anchor_left = 1.0
	speed_label.anchor_top = 1.0
	speed_label.anchor_right = 1.0
	speed_label.anchor_bottom = 1.0
	speed_label.offset_left = -320.0
	speed_label.offset_top = -150.0
	speed_label.offset_right = -22.0
	speed_label.offset_bottom = -64.0
	speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	race_hud.add_child(speed_label)
	var kmh := _mk_label("KM/H", 16, Color(0.7, 0.78, 0.88))
	kmh.anchor_left = 1.0
	kmh.anchor_top = 1.0
	kmh.anchor_right = 1.0
	kmh.anchor_bottom = 1.0
	kmh.offset_left = -320.0
	kmh.offset_top = -60.0
	kmh.offset_right = -22.0
	kmh.offset_bottom = -36.0
	kmh.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	race_hud.add_child(kmh)

	var item_box := VBoxContainer.new()
	item_box.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	item_box.offset_left = 18.0
	item_box.offset_top = -130.0
	item_box.offset_right = 420.0
	item_box.offset_bottom = -16.0
	item_box.add_theme_constant_override("separation", 8)
	race_hud.add_child(item_box)
	item_label = _mk_label("ITEM: VACÍO", 22, Color(0.5, 0.95, 1.0))
	item_box.add_child(item_label)
	var quick := HBoxContainer.new()
	quick.add_theme_constant_override("separation", 8)
	item_box.add_child(quick)
	for i in 3:
		var b := _mk_button(SabotageManager.KIND_LABELS[i], 118, 38, 14)
		b.pressed.connect(_on_quick_item.bind(i))
		quick.add_child(b)
	var tip := _mk_label("ESPACIO = usar sabotaje    R = reiniciar    ESC = garaje", 14, Color(0.72, 0.78, 0.88))
	item_box.add_child(tip)

	var back := _mk_button("GARAGE", 140, 40, 15)
	back.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	back.offset_left = -158.0
	back.offset_top = 14.0
	back.offset_right = -18.0
	back.offset_bottom = 54.0
	back.pressed.connect(_enter_garage)
	race_hud.add_child(back)

	var map_lab := _mk_label("", 16, Color(0.8, 0.86, 0.95))
	map_lab.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	map_lab.offset_left = -420.0
	map_lab.offset_top = 64.0
	map_lab.offset_right = -18.0
	map_lab.offset_bottom = 90.0
	map_lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	race_hud.add_child(map_lab)
	map_label = map_lab

	# big centred countdown (3 - 2 - 1 - ¡YA!)
	var cd := _mk_label("3", 150, Color(1.0, 0.85, 0.25))
	cd.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cd.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cd.anchor_left = 0.5
	cd.anchor_top = 0.5
	cd.anchor_right = 0.5
	cd.anchor_bottom = 0.5
	cd.offset_left = -300.0
	cd.offset_top = -160.0
	cd.offset_right = 300.0
	cd.offset_bottom = 160.0
	cd.visible = false
	race_hud.add_child(cd)
	countdown_label = cd

func _on_quick_item(k: int) -> void:
	if phase == Phase.RACE and countdown <= 0.0 and player != null and is_instance_valid(player):
		player.held_item = k

func _update_hud() -> void:
	if player == null or not is_instance_valid(player):
		return
	var order: Array = _sorted_racers()
	var rank: int = order.find(player) + 1
	rank_label.text = "%d° / %d" % [rank, order.size()]
	lap_label.text = "VUELTA %d / %d" % [mini(player.lap, GameState.total_laps), GameState.total_laps]
	timer_label.text = _fmt_time(race_time)
	speed_label.text = str(int(round(player.velocity.length() * 3.6)))
	if speed_bar != null:
		var sr: float = clampf(player.velocity.length() / maxf(player.stats.max_speed, 1.0), 0.0, 1.0)
		speed_bar.value = sr * 100.0
		if speed_fill != null:
			speed_fill.bg_color = Color(0.3, 0.85, 1.0).lerp(Color(1.0, 0.45, 0.1), sr)
	if player.held_item >= 0:
		item_label.text = "ITEM: " + SabotageManager.KIND_LABELS[player.held_item]
		item_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.25))
	else:
		item_label.text = "ITEM: VACÍO"
		item_label.add_theme_color_override("font_color", Color(0.5, 0.95, 1.0))
	if player.spin_timer > 0.0:
		speed_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3))
	elif player.emp_timer > 0.0:
		speed_label.add_theme_color_override("font_color", Color(0.35, 0.95, 1.0))
	else:
		speed_label.add_theme_color_override("font_color", Color.WHITE)

func _fmt_time(t: float) -> String:
	var total: float = maxf(t, 0.0)
	var m: int = int(floor(total / 60.0))
	var s: int = int(floor(fmod(total, 60.0)))
	var c: int = int(floor(fmod(total, 1.0) * 100.0))
	return "%02d:%02d.%02d" % [m, s, c]

func _sorted_racers() -> Array:
	var arr: Array = racers.duplicate()
	arr.sort_custom(func(a, b) -> bool:
		var af: bool = a.has_finished
		var bf: bool = b.has_finished
		if af and bf:
			return a.finish_time < b.finish_time
		if af != bf:
			return af
		return a.total_progress > b.total_progress)
	return arr

# --- results modal -----------------------------------------------------
func _build_results_modal() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.05, 0.78)
	_full_rect(dim)
	results_modal.add_child(dim)

	var center := CenterContainer.new()
	_full_rect(center)
	results_modal.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(720, 0)
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.08, 0.10, 0.14, 0.97)
	ps.border_color = Color(0.3, 0.8, 1.0)
	ps.set_border_width_all(3)
	ps.set_corner_radius_all(12)
	ps.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", ps)
	center.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	panel.add_child(v)

	results_title = _mk_label("RESULTADOS", 34, Color(1.0, 0.85, 0.25))
	results_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(results_title)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	v.add_child(header)
	_add_header_cell(header, "POS", 70)
	_add_header_cell(header, "PILOTO", 210)
	_add_header_cell(header, "VEHÍCULO", 220)
	_add_header_cell(header, "TIEMPO", 150)

	rows_box = VBoxContainer.new()
	rows_box.add_theme_constant_override("separation", 4)
	v.add_child(rows_box)

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 16)
	v.add_child(buttons)
	var again := _mk_button("RACE AGAIN", 230, 52, 19)
	again.pressed.connect(_start_race)
	buttons.add_child(again)
	var garage := _mk_button("GARAGE", 230, 52, 19)
	garage.pressed.connect(_enter_garage)
	buttons.add_child(garage)

func _add_header_cell(parent: Node, text: String, w: float) -> void:
	var l := _mk_label(text, 15, Color(0.55, 0.85, 1.0))
	l.custom_minimum_size = Vector2(w, 0)
	parent.add_child(l)

func _fill_results() -> void:
	if rows_box == null:
		return
	for c in rows_box.get_children():
		c.free()
	var order: Array = _sorted_racers()
	for i in order.size():
		var r: RacerController = order[i]
		var estimated: bool = not r.has_finished
		var t: float = r.finish_time if r.has_finished else _estimate_time(r)
		var is_player: bool = r == player
		var col: Color = Color(1.0, 0.85, 0.25) if is_player else Color.WHITE
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		if is_player:
			var strip := ColorRect.new()
			strip.color = Color(1.0, 0.85, 0.2, 0.85)
			strip.custom_minimum_size = Vector2(6, 26)
			strip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(strip)
		_add_cell(row, "%d°" % (i + 1), 70, col, 17)
		_add_cell(row, ("▶ " if is_player else "") + r.display_name, 210, col, 17)
		var table: Array[CarData] = CarData.catalog()
		_add_cell(row, table[clampi(r.car_idx, 0, table.size() - 1)].display_name, 220, col, 15)
		_add_cell(row, ("~" if estimated else "") + _fmt_time(t), 150, col, 17)
		rows_box.add_child(row)
	GameState.race_results = order

func _add_cell(parent: Node, text: String, w: float, color: Color, size: int) -> void:
	var l := _mk_label(text, size, color)
	l.custom_minimum_size = Vector2(w, 0)
	parent.add_child(l)

func _estimate_time(r: RacerController) -> float:
	if curve == null:
		return race_time
	var L: float = curve.get_baked_length()
	var remaining: float = maxf(float(GameState.total_laps) - r.total_progress, 0.0) * L
	var avg: float = maxf(r.stats.max_speed * 0.7, 10.0)
	return race_time + remaining / avg

func _finish_race() -> void:
	if player != null and player.has_finished and player.finish_time < 0.0:
		player.finish_time = race_time
	phase = Phase.FINISHED
	race_hud.visible = false
	results_modal.visible = true
	_fill_results()

# --- race setup --------------------------------------------------------
func _start_race() -> void:
	_clear_race()
	GameState.clamp_laps()
	race_time = 0.0
	countdown = 3.0
	go_flash = 0.0
	phase = Phase.RACE
	garage_ui.visible = false
	results_modal.visible = false
	_close_settings()
	race_hud.visible = true
	if countdown_label != null:
		countdown_label.text = "3"
		countdown_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.25))
		countdown_label.visible = true

	var map_idx: int = clampi(GameState.selected_map_idx, 0, GameState.MAP_NAMES.size() - 1)
	_apply_biome(map_idx)
	var info: Dictionary = TrackGen.build(map_idx, rng.randi())
	track_container.add_child(info.root)
	curve = info.curve
	item_boxes = info.item_boxes
	if map_label != null:
		map_label.text = "%s   ·   %d VUELTAS" % [GameState.MAP_NAMES[map_idx], GameState.total_laps]

	sabotage = SAB_SCRIPT.new()
	sabotage.name = "SabotageManager"
	add_child(sabotage)

	_spawn_racers()
	sabotage.setup(racers, curve, cam)

	for b in item_boxes:
		b.body_entered.connect(_on_item_box.bind(b))

	cam.fov = 64.0 # matches the new NFS chase-cam baseline
	_update_hud()

## Countdown reached zero: release every car and flash "¡YA!".
func _begin_race() -> void:
	countdown = 0.0
	for r in racers:
		if is_instance_valid(r):
			(r as RacerController).can_drive = true
	if countdown_label != null:
		countdown_label.text = "¡YA!"
		countdown_label.add_theme_color_override("font_color", Color(0.35, 1.0, 0.5))
	go_flash = 0.8

func item_box_map_label() -> Label:
	return map_label

func _spawn_racers() -> void:
	var cats: Array[CarData] = CarData.catalog()
	var player_car: int = clampi(GameState.selected_car_idx, 0, cats.size() - 1)
	var ai_cars: Array[int] = []
	for i in cats.size():
		if i != player_car:
			ai_cars.append(i)
	for i in range(ai_cars.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: int = ai_cars[i]
		ai_cars[i] = ai_cars[j]
		ai_cars[j] = tmp

	var L: float = curve.get_baked_length()
	for i in 8:
		var r: RacerController = RACER_SCENE.instantiate()
		r.name = "Racer_%d" % i
		add_child(r)
		var is_player: bool = i == 0
		var c_idx: int = player_car if is_player else ai_cars[mini(i - 1, ai_cars.size() - 1)]
		var nm: String = "TÚ" if is_player else AI_NAMES[mini(i - 1, AI_NAMES.size() - 1)]
		r.configure(is_player, c_idx, nm, curve, GameState.total_laps, rng.randi())
		# CPU racers start armed so sabotage is visible from the opening laps;
		# item boxes replenish them during the race.
		if not is_player:
			r.held_item = rng.randi_range(0, 2)
		var mesh: Node3D = CarBuild.build_car(c_idx)
		r.attach_mesh(mesh)
		# every racer needs the manager: without it the CPUs hold an item but
		# _ai_item_logic() bails out on `sabotage == null` and never fires
		r.sabotage = sabotage
		if is_player:
			player = r
		var off: float = fposmod(6.0 + float(i / 2) * 7.5, L)
		var tan: Vector3 = _tangent(off, L)
		var side: Vector3 = tan.cross(Vector3.UP).normalized()
		var lateral: float = -4.5 if (i % 2 == 0) else 4.5
		# spawn at rest height on the asphalt: no drop from the air
		var pos: Vector3 = curve.sample_baked(off, true) + side * lateral \
			+ Vector3.UP * RacerController.REST_HEIGHT
		r.global_position = pos
		r.global_rotation = Vector3(0.0, atan2(-tan.x, -tan.z), 0.0)
		racers.append(r)

func _tangent(off: float, L: float) -> Vector3:
	var a: Vector3 = curve.sample_baked(fposmod(off - 1.0, L), true)
	var b: Vector3 = curve.sample_baked(fposmod(off + 1.0, L), true)
	var t: Vector3 = b - a
	t.y = 0.0
	if t.length_squared() < 0.0001:
		return Vector3(0.0, 0.0, -1.0)
	return t.normalized()

func _clear_race() -> void:
	countdown = 0.0
	go_flash = 0.0
	if countdown_label != null and is_instance_valid(countdown_label):
		countdown_label.visible = false
	for r in racers:
		if is_instance_valid(r):
			r.free()
	racers.clear()
	player = null
	if sabotage != null and is_instance_valid(sabotage):
		sabotage.free()
	sabotage = null
	for c in track_container.get_children():
		if is_instance_valid(c):
			c.free()
	curve = null
	item_boxes.clear()

func _stamp_finish_times() -> void:
	for r in racers:
		if r.has_finished and r.finish_time < 0.0:
			r.finish_time = race_time

# --- item boxes --------------------------------------------------------
func _on_item_box(body, box: Area3D) -> void:
	if not (body is RacerController):
		return
	if box == null or not is_instance_valid(box) or not box.visible:
		return
	if body.held_item >= 0:
		return
	body.held_item = rng.randi_range(0, 2)
	box.visible = false
	box.set_meta("respawn", 4.5)

func _update_item_boxes(delta: float) -> void:
	for b in item_boxes:
		if not is_instance_valid(b):
			continue
		if b.visible:
			b.rotation.y += delta * 1.7
			continue
		var t: float = float(b.get_meta("respawn", 0.0)) - delta
		if t <= 0.0:
			b.visible = true
			b.set_meta("respawn", 0.0)
		else:
			b.set_meta("respawn", t)
