class_name CarData
extends Resource
## Static catalog of the downloadable cars (data only, no visual code).
## Every entry points at a GLB under res://models/converted/.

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
## Paintable material names inside the GLB, so the catalogue colour still
## applies to an imported model. Compared case-insensitively against the
## material resource name.
@export var model_paint_materials: PackedStringArray = PackedStringArray()

static var _cache: Array[CarData] = []

static func catalog() -> Array[CarData]:
	if _cache.is_empty():
		_cache = _build()
	return _cache

static func _mk(p_name: String, body: Color, accent: Color, detail: Color, rim: Color,
		spd: float, acc: float, trn: float, arm: float, st: int,
		model: String = "", paint: PackedStringArray = PackedStringArray()) -> CarData:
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
	c.model_paint_materials = paint
	return c

## Rim colours. Kept metallic-friendly on purpose: a near-black rim reads as
## a hole in the wheel, while a real metal tone catches the sun.
static func _build() -> Array[CarData]:
	## Every slot is a downloaded GLB model built by tools/blender/convert_car.py.
	## The hand-lofted procedural bodies are gone: the garage now offers only
	## the real cars.
	var out: Array[CarData] = []
	# 1 Mazda RX-8
	out.append(_mk("Mazda RX-8", Color(0.86, 0.12, 0.11), Color(0.60, 0.64, 0.70),
		Color(0.38, 0.65, 0.98), Color(0.55, 0.57, 0.62),
		64.0, 36.0, 2.45, 0.80, 1,
		"res://models/converted/rx8_final.glb",
		PackedStringArray(["CaarPaint"])))
	# 2 Toyota Supra MK4
	out.append(_mk("Toyota Supra", Color(0.96, 0.97, 0.98), Color(0.10, 0.11, 0.14),
		Color(0.98, 0.62, 0.18), Color(0.80, 0.82, 0.86),
		63.0, 39.0, 2.60, 0.66, 8,
		"res://models/converted/supra.glb",
		PackedStringArray(["PaintTNR", "Coloured_Material1"])))
	# 3 Dodge Challenger SRT Hellcat
	out.append(_mk("Challenger", Color(0.62, 0.85, 0.10), Color(0.07, 0.07, 0.09),
		Color(0.94, 0.27, 0.27), Color(0.16, 0.17, 0.19),
		62.0, 40.0, 2.35, 0.88, 2,
		"res://models/converted/challenger.glb",
		PackedStringArray(["Paint_Material", "Coloured_Material1"])))
	# 4 Mitsubishi Eclipse (Fast & Furious)
	out.append(_mk("Eclipse", Color(0.55, 0.88, 0.12), Color(0.12, 0.14, 0.17),
		Color(0.24, 0.52, 0.95), Color(0.86, 0.88, 0.92),
		61.0, 39.0, 2.65, 0.70, 4,
		"res://models/converted/eclipse.glb",
		PackedStringArray(["Paint_Material", "Coloured_Material1"])))
	# 5 Chevrolet Corvette Grand Sport
	out.append(_mk("Corvette GS", Color(0.93, 0.94, 0.96), Color(0.10, 0.11, 0.13),
		Color(0.86, 0.12, 0.14), Color(0.72, 0.74, 0.78),
		68.0, 38.0, 2.55, 0.72, 0,
		"res://models/converted/corvette.glb",
		PackedStringArray(["Paint_Material", "Coloured_Material1"])))
	# 6 Hennessey Camaro ZL1 Exorcist
	out.append(_mk("Camaro ZL1", Color(0.09, 0.09, 0.11), Color(0.92, 0.16, 0.12),
		Color(0.95, 0.36, 0.10), Color(0.30, 0.31, 0.34),
		67.0, 40.0, 2.40, 0.84, 1,
		"res://models/converted/camaro.glb",
		PackedStringArray(["Paint_Material", "Coloured_Material"])))
	# 7 Porsche 911 GT3 RSR
	out.append(_mk("911 GT3 RSR", Color(0.97, 0.52, 0.06), Color(0.08, 0.08, 0.10),
		Color(0.20, 0.42, 0.90), Color(0.28, 0.29, 0.32),
		71.0, 40.0, 2.30, 0.90, 6,
		"res://models/converted/porsche.glb",
		PackedStringArray(["beat1Mtl"])))
	# 8 BMW M4 Widebody (Knitro builds)
	out.append(_mk("M4 Widebody", Color(0.10, 0.26, 0.22), Color(0.07, 0.08, 0.09),
		Color(0.92, 0.55, 0.12), Color(0.26, 0.27, 0.30),
		69.0, 41.0, 2.45, 0.86, 3,
		"res://models/converted/m4.glb",
		PackedStringArray(["PaintTNR_Material", "Coloured_Material_004"])))
	# 9 Dodge Viper GTS
	out.append(_mk("Viper GTS", Color(0.12, 0.28, 0.62), Color(0.94, 0.95, 0.96),
		Color(0.90, 0.20, 0.12), Color(0.76, 0.78, 0.82),
		73.0, 41.0, 2.30, 0.90, 1,
		"res://models/converted/viper.glb",
		PackedStringArray(["Dodge_Viper_GTS"])))
	# 10 Nissan GT-R R35 Nismo
	out.append(_mk("GT-R Nismo", Color(0.90, 0.91, 0.93), Color(0.10, 0.10, 0.12),
		Color(0.86, 0.12, 0.14), Color(0.20, 0.21, 0.24),
		72.0, 42.0, 2.45, 0.94, 1,
		"res://models/converted/gtr.glb",
		PackedStringArray(["=nismo_gtr_paint"])))
	return out
