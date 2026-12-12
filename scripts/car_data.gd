class_name CarData
extends Resource
## Static catalog of the downloadable cars (data only, no visual code).
## Entries use the supplied source GLBs directly where available. The three
## archive-only vehicles use prepared GLBs under res://models/converted/.

@export var display_name: String = ""
@export var body_color: Color = Color.WHITE
@export var accent_color: Color = Color.BLACK
@export var detail_color: Color = Color.GRAY
@export var rim_color: Color = Color(0.12, 0.12, 0.14)
## Darker side-skirt tone. Defaults to a darkened body color when not set, so
## the silhouette still reads as "sitting on the road" on every car.
@export var skirt_color: Color = Color(0.05, 0.05, 0.07)
@export var max_speed: float = 60.0
@export var accel: float = 35.0
@export var turn: float = 2.8
@export var armor: float = 0.7
@export var style: int = 0
## Optional res:// path of a pre-built GLB model (see tools/blender/convert_car.py).
## When set, CarBuilder loads it instead of lofting the procedural shell, so
## real downloaded models can sit next to the hand-made ones. Empty = procedural.
@export var model_path: String = ""
static var _cache: Array[CarData] = []

static func catalog() -> Array[CarData]:
	if _cache.is_empty():
		_cache = _build()
	return _cache

static func _mk(p_name: String, body: Color, accent: Color, detail: Color, rim: Color,
		spd: float, acc: float, trn: float, arm: float, st: int,
		model: String = "") -> CarData:
	var c := CarData.new()
	c.display_name = p_name
	c.body_color = body
	c.accent_color = accent
	c.detail_color = detail
	c.rim_color = rim
	# darker, slightly desaturated version of the body for the side skirt
	c.skirt_color = body.darkened(0.55).lerp(Color(0.02, 0.02, 0.03), 0.55)
	c.max_speed = spd
	c.accel = acc
	c.turn = trn
	c.armor = arm
	c.style = st
	c.model_path = model
	return c

## Rim colours. Kept metallic-friendly on purpose: a near-black rim reads as
## a hole in the wheel, while a real metal tone catches the sun.
static func _build() -> Array[CarData]:
	## Every slot is a downloaded model prepared by tools/blender/convert_car.py.
	## The hand-lofted procedural bodies are gone: the garage now offers only
	## the real cars.
	var out: Array[CarData] = []
	# Catalog order matches the cars supplied for the game.
	out.append(_mk("Mustang 13.04.2021", Color(0.03, 0.12, 0.82), Color(0.08, 0.08, 0.09), Color(0.9, 0.8, 0.2), Color(0.65, 0.67, 0.7), 66.0, 38.0, 2.4, 0.82, 1, "res://models/converted/mustang_13.glb"))
	out.append(_mk("Mustang GT", Color(0.78, 0.79, 0.77), Color(0.08, 0.08, 0.09), Color(0.9, 0.3, 0.1), Color(0.65, 0.67, 0.7), 68.0, 39.0, 2.35, 0.84, 1, "res://models/converted/mustang_gt.glb"))
	out.append(_mk("Audi R8 V10 Spyder", Color(0.48, 0.48, 0.48), Color(0.08, 0.08, 0.09), Color(0.8, 0.25, 0.18), Color(0.65, 0.67, 0.7), 72.0, 41.0, 2.55, 0.8, 3, "res://models/converted/audi_r8.glb"))
	out.append(_mk("Toyota Supra MK4", Color(0.37, 0.41, 0.43), Color(0.1, 0.11, 0.14), Color(0.98, 0.62, 0.18), Color(0.8, 0.82, 0.86), 63.0, 39.0, 2.6, 0.66, 8, "res://models/1994_toyota_supra_sz-r_mk_iv.glb"))
	out.append(_mk("Mitsubishi Eclipse", Color(0.55, 0.88, 0.12), Color(0.12, 0.14, 0.17), Color(0.24, 0.52, 0.95), Color(0.86, 0.88, 0.92), 61.0, 39.0, 2.65, 0.70, 4, "res://models/1995_mitsubishi_eclipse_robocar_fast__furious.glb"))
	out.append(_mk("Mazda RX-8", Color(0.86, 0.12, 0.11), Color(0.60, 0.64, 0.70), Color(0.38, 0.65, 0.98), Color(0.55, 0.57, 0.62), 64.0, 36.0, 2.45, 0.80, 1, "res://models/2006_mazda_rx-8.glb"))
	out.append(_mk("Dodge Challenger SRT Hellcat", Color(0.62, 0.85, 0.10), Color(0.07, 0.07, 0.09), Color(0.94, 0.27, 0.27), Color(0.16, 0.17, 0.19), 62.0, 40.0, 2.35, 0.88, 2, "res://models/2015_dodge_challenger_srt_hellcat_lbworks.glb"))
	out.append(_mk("Corvette Grand Sport", Color(0.93, 0.94, 0.96), Color(0.10, 0.11, 0.13), Color(0.86, 0.12, 0.14), Color(0.72, 0.74, 0.78), 68.0, 38.0, 2.55, 0.72, 0, "res://models/2017_chevrolet_corvette_grand_sport_convertible.glb"))
	out.append(_mk("Hennessey Camaro ZL1", Color(0.09, 0.09, 0.11), Color(0.92, 0.16, 0.12), Color(0.95, 0.36, 0.10), Color(0.30, 0.31, 0.34), 67.0, 40.0, 2.40, 0.84, 1, "res://models/2018_hennessey_the_exorcist_camaro_zl1.glb"))
	out.append(_mk("Porsche 911 GT3 RSR", Color(0.97, 0.52, 0.06), Color(0.08, 0.08, 0.10), Color(0.20, 0.42, 0.90), Color(0.28, 0.29, 0.32), 71.0, 40.0, 2.30, 0.90, 6, "res://models/2022_porche_911_gt3_rsr.glb"))
	out.append(_mk("BMW M3 E46", Color(0.68, 0.72, 0.76), Color(0.08, 0.08, 0.09), Color(0.88, 0.2, 0.12), Color(0.65, 0.67, 0.70), 67.0, 40.0, 2.5, 0.8, 3, "res://models/bmw_m3_e46.glb"))
	out.append(_mk("BMW M4 Widebody", Color(0.10, 0.26, 0.22), Color(0.07, 0.08, 0.09), Color(0.92, 0.55, 0.12), Color(0.26, 0.27, 0.30), 69.0, 41.0, 2.45, 0.86, 3, "res://models/bmw_m4_modified_widebody_knitro_builds.glb"))
	out.append(_mk("Mercedes V8 Biturbo", Color(0.74, 0.58, 0.01), Color(0.08, 0.08, 0.09), Color(0.8, 0.22, 0.14), Color(0.65, 0.67, 0.70), 70.0, 39.0, 2.5, 0.86, 3, "res://models/cliffs_mercedes_v8_biturbo.glb"))
	out.append(_mk("Nissan GT-R R35 Nismo", Color(0.82, 0.84, 0.86), Color(0.10, 0.10, 0.12), Color(0.86, 0.12, 0.14), Color(0.20, 0.21, 0.24), 72.0, 42.0, 2.45, 0.94, 1, "res://models/nissan_gtr_r35_nismo.glb"))
	return out
