class_name CarBuilder
extends RefCounted
## Procedural supercar meshes. The body is a lofted shell instead of a pile of
## boxes: rounded cross-sections are swept front to back and skinned into one
## mesh, so the silhouette is curved (low nose, glass canopy, rear haunches)
## while still costing a single draw call. Details, lamps and wheels ride on
## top, and everything is baked into one ArrayMesh per material group, so a
## car costs ~9 draw calls. All materials are shared between the 8 cars: only
## the vertex colours differ from car to car.
## NO text or numbers on liveries.

const BODY_LEN: float = 4.4
const BODY_WID: float = 1.9
const WHEEL_R: float = 0.42
const WHEEL_W: float = 0.34
## Size of the contact shadow blob (matches the car footprint, slightly
## wider so it peeks out from under the body).
const SHADOW_SIZE: Vector2 = Vector2(2.5, 4.4)
## Peak opacity of the contact shadow. The racer fades it in and out while
## the car is airborne, so this is the value it fades towards.
const SHADOW_OPACITY: float = 0.55
## Radius of the soft glow ball around every lamp.
const GLOW_R: float = 0.19
## How opaque the tinted glass is (1 = solid, 0 = invisible).
const GLASS_ALPHA: float = 0.86

enum Grp { MATTE, METAL, GLASS, LAMP, GLOW }

## Cross-sections of the body shell, nose (z = -2.20) to tail (z = +2.20).
## Each station is:
##   [z, half width, floor y, roof y, shoulder, e_top, e_bottom, tumblehome]
## `shoulder` is how far up the widest point sits (0 = floor, 1 = roof),
## `e_top` / `e_bottom` are superellipse exponents (2 = round, 5 = boxy, so
## the floor stays flat while the roof stays rounded) and `tumblehome`
## narrows the roof so the car does not read as an egg.
const SHELL_STATIONS: Array = [
	[-2.20, 0.50, 0.34, 0.46, 0.46, 2.2, 4.0, 0.04],
	[-2.10, 0.66, 0.31, 0.52, 0.44, 2.3, 4.0, 0.05],
	[-1.92, 0.80, 0.28, 0.57, 0.56, 2.3, 4.2, 0.06],
	[-1.70, 0.89, 0.26, 0.62, 0.68, 2.4, 4.5, 0.07],
	[-1.44, 0.94, 0.24, 0.69, 0.70, 2.5, 4.8, 0.08],
	[-1.16, 0.97, 0.23, 0.76, 0.60, 2.6, 5.0, 0.09],
	[-0.88, 0.98, 0.22, 0.83, 0.44, 2.7, 5.0, 0.10],
	[-0.60, 0.98, 0.22, 0.97, 0.40, 2.9, 5.0, 0.12],
	[-0.32, 0.97, 0.22, 1.10, 0.40, 3.1, 5.0, 0.14],
	[-0.05, 0.96, 0.22, 1.19, 0.40, 3.3, 5.0, 0.16],
	[0.24, 0.96, 0.22, 1.22, 0.40, 3.4, 5.0, 0.16],
	[0.54, 0.96, 0.23, 1.18, 0.42, 3.2, 5.0, 0.15],
	[0.84, 0.97, 0.24, 1.09, 0.48, 3.0, 5.0, 0.13],
	[1.16, 0.98, 0.25, 1.02, 0.60, 2.8, 5.0, 0.11],
	[1.50, 0.98, 0.27, 0.96, 0.72, 2.6, 5.0, 0.09],
	[1.82, 0.97, 0.30, 0.94, 0.66, 2.5, 4.6, 0.08],
	[2.08, 0.90, 0.34, 0.91, 0.54, 2.4, 4.2, 0.07],
	[2.20, 0.78, 0.38, 0.86, 0.46, 2.3, 4.0, 0.05],
]

## Ring points per station per side. 10 keeps the silhouette smooth at the
## chase-camera distance for ~680 triangles.
const SHELL_SEGMENTS: int = 10
## How many quads either side of the roof centre are cabin glazing.
const GLASS_POINTS: int = 3
const GLASS_FRONT_Z: float = -0.72
const GLASS_BACK_Z: float = 1.20

## Wheel arches. The lower flank is pulled inward around each wheel so the
## tyres are actually visible: without this the shell swallows them and the
## car reads as a slab on a platform.
const ARCH_Z: float = 1.50
const ARCH_HALF_LEN: float = 0.62
const ARCH_TOP: float = 0.86
const ARCH_DEPTH: float = 0.42

## Wheel anchor points (car-local). The wheels are separate MultiMeshes so
## they can spin; the axle runs along X.
const WHEEL_POSITIONS: Array[Vector3] = [
	Vector3(-0.80, WHEEL_R, -1.50),
	Vector3(0.80, WHEEL_R, -1.50),
	Vector3(-0.80, WHEEL_R, 1.50),
	Vector3(0.80, WHEEL_R, 1.50),
]

static func build_car(idx: int, with_shadow: bool = true) -> Node3D:
	var cats: Array[CarData] = CarData.catalog()
	var d: CarData = cats[clampi(idx, 0, cats.size() - 1)]
	if not d.model_path.is_empty():
		var imported: Node3D = _load_model(d, with_shadow)
		if imported != null:
			return imported
	return _build_procedural(d, with_shadow)


## Instantiates a pre-built GLB car. Returns null when the scene is missing so
## build_car() can silently fall back to the lofted shell instead of spawning
## an invisible racer.
static func _load_model(d: CarData, with_shadow: bool) -> Node3D:
	if not ResourceLoader.exists(d.model_path):
		push_warning("CarBuilder: model not found, using procedural: " + d.model_path)
		return null
	var packed: PackedScene = load(d.model_path) as PackedScene
	if packed == null:
		push_warning("CarBuilder: model is not a scene: " + d.model_path)
		return null
	var inst: Node = packed.instantiate()
	var car := Node3D.new()
	car.name = "CarMesh"
	if inst is Node3D:
		# The converter leaves the nose pointing at +Z (Blender's -Y becomes
		# +Z through glTF's Y-up), but racers drive towards -Z. Without this
		# half turn the car faces the camera and slides backwards.
		(inst as Node3D).rotation.y = PI
		car.add_child(inst)
	else:
		inst.queue_free()
		return null
	_apply_paint(car, d)
	if with_shadow:
		_add_contact_shadow(car)
	return car


## Repaints the GLB's body material so the catalogue colour still decides
## what the car looks like. Only the material names listed on the CarData are
## touched, so glass, chrome and tyres keep their own look.
static func _apply_paint(root: Node3D, d: CarData) -> void:
	if d.model_paint_materials.is_empty():
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var src: Material = mi.mesh.surface_get_material(s)
			if src == null:
				continue
			if _is_non_body_part(src) or _is_non_body_part(mi):
				continue
			# Godot keeps the glTF material name on resource_name, but the
			# importer may suffix it, and some exporters bake the paint into a
			# mesh whose *node* name carries it. Accept either.
			if not _is_paint_material(src, d.model_paint_materials) \
					and not _is_paint_material(mi, d.model_paint_materials):
				continue
			var base := src as BaseMaterial3D
			var painted: StandardMaterial3D
			if base != null:
				painted = base.duplicate() as StandardMaterial3D
			else:
				painted = StandardMaterial3D.new()
			if painted != null:
				# Always drop the baked-in texture: Eclipse, Camaro, Viper and
				# GT-R carry their body colour in an image, so keeping it left
				# them unchanged while only the flat-painted RX-8 recoloured.
				painted.albedo_texture = null
				painted.albedo_color = d.body_color
				# Body paint should be consistent across every panel. Some imported
				# GLBs carry dark vertex colors on only part of a painted surface;
				# multiplying those colors by the palette left patchy, faded panels.
				painted.vertex_color_use_as_albedo = false
				painted.metallic = 0.55
				painted.roughness = 0.32
				painted.clearcoat_enabled = true
				painted.clearcoat = 0.85
				mi.set_surface_override_material(s, painted)


## Keep colorable material aliases from repainting similarly named glass,
## seatbelts, trim, and mechanical parts on imported meshes.
static func _is_non_body_part(src: Object) -> bool:
	if src == null:
		return false
	var n := ""
	var res := src as Material
	if res != null:
		n = res.resource_name.to_lower()
	else:
		var node := src as Node
		if node != null:
			n = node.name.to_lower()
	for token in ["window", "glass", "interior", "seatbelt", "seat_belt", "seat-belt",
			"wheel", "tire", "tyre", "rim", "grille", "light", "lamp", "badge",
			"chrome", "carbon", "caliper", "brake", "disc", "engine", "exhaust",
			"mirror", "black_color"]:
		if n.find(token) >= 0:
			return true
	return false


## True when any wanted token appears in the material's name or, for a mesh
## pass-through, in the node's name. Prefix a token with `=` to require an
## exact name match (used for the GT-R's similarly named trim materials).
# Materials expose `resource_name`, NOT `name`: reading `.name` off a
# StandardMaterial3D is a runtime error, so probe it only when the object is
# not a Material (the caller may hand us a Node instead).
static func _is_paint_material(src: Object, wanted: PackedStringArray) -> bool:
	if src == null:
		return false
	var n := ""
	var res := src as Material
	if res != null:
		n = res.resource_name.to_lower()
	else:
		var node := src as Node
		if node != null:
			n = node.name.to_lower()
	for w in wanted:
		var token := w.to_lower()
		if token.begins_with("="):
			if n == token.substr(1):
				return true
		elif n.find(token) >= 0:
			return true
	return false


static func _build_procedural(d: CarData, with_shadow: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "CarMesh"
	_add_shell(root, d)
	var parts: Array[Dictionary] = []
	_add_details(parts, d)
	_flush(root, parts)
	_add_wheels(root, d)
	if with_shadow:
		_add_contact_shadow(root)
	return root

# --- lofted body -------------------------------------------------------
## Skins the stations into a curved body. Two surfaces come out of it, the
## painted shell and the glass canopy, so every quad belongs to exactly one
## of them and there is no z-fighting along the window line.
static func _add_shell(root: Node3D, d: CarData) -> void:
	var n: int = SHELL_STATIONS.size()
	var seg: int = SHELL_SEGMENTS
	var ring_w: int = 2 * seg
	var rings: Array = []
	for i in n:
		var s: Array = SHELL_STATIONS[i]
		var pts := PackedVector3Array()
		for j in ring_w:
			pts.append(_ring_point(s, j, seg))
		rings.append(pts)
	# Triangles are collected before anything is emitted: a smooth normal
	# needs every triangle that touches a position, and that is only known
	# once the whole shell exists.
	var body: Array = []
	var glass: Array = []
	var acc: Dictionary = {}
	var glass_tint := Color(0.04, 0.05, 0.07, GLASS_ALPHA)
	for i in n - 1:
		var z_mid: float = (float(SHELL_STATIONS[i][0]) + float(SHELL_STATIONS[i + 1][0])) * 0.5
		var c_mid: Vector3 = _station_center(i).lerp(_station_center(i + 1), 0.5)
		for j in ring_w:
			var j2: int = (j + 1) % ring_w
			var a: Vector3 = rings[i][j]
			var b: Vector3 = rings[i + 1][j]
			var c: Vector3 = rings[i + 1][j2]
			var e: Vector3 = rings[i][j2]
			if _is_glass_quad(z_mid, j, seg):
				_tri_quad(glass, acc, a, b, c, e, c_mid)
			else:
				_tri_quad(body, acc, a, b, c, e, c_mid)
	# nose and tail caps: without them the shell is a tunnel and the chase
	# camera would see straight through the car.
	_tri_cap(body, acc, _station_center(0), rings[0], Vector3(0.0, 0.0, -1.0))
	_tri_cap(body, acc, _station_center(n - 1), rings[n - 1], Vector3(0.0, 0.0, 1.0))
	var mats: Dictionary = _shared_materials()
	_commit_shell(root, "CarBody", body, acc, d.body_color, mats[Grp.MATTE])
	_commit_shell(root, "CarGlass", glass, acc, glass_tint, mats[Grp.GLASS])

## Centre of a station's cross-section (the axis the shell is swept around).
static func _station_center(i: int) -> Vector3:
	var s: Array = SHELL_STATIONS[i]
	var yb: float = float(s[2])
	var yt: float = float(s[3])
	return Vector3(0.0, yb + (yt - yb) * float(s[4]), float(s[0]))

## One point of a station's cross-section. j = 0 is the roof centre, j grows
## down the right flank, reaches the floor centre at j = seg and climbs back
## up the left flank, so the result is a closed ring of 2 * seg points.
static func _ring_point(s: Array, j: int, seg: int) -> Vector3:
	var hw: float = float(s[1])
	var yb: float = float(s[2])
	var yt: float = float(s[3])
	var sh: float = float(s[4])
	var et: float = float(s[5])
	var eb: float = float(s[6])
	var tum: float = float(s[7])
	var cy: float = yb + (yt - yb) * sh
	var rt: float = yt - cy
	var rb: float = cy - yb
	var side: float = 1.0
	var t: float
	if j <= seg:
		t = float(j) / float(seg)
	else:
		t = float(2 * seg - j) / float(seg)
		side = -1.0
	var ang: float = (t - 0.5) * PI
	var c: float = maxf(cos(ang), 0.0)
	var sn: float = sin(ang)
	var x: float
	var y: float
	if sn <= 0.0:
		# upper half: from the roof centre down to the shoulders
		x = hw * pow(c, 2.0 / et) * (1.0 - tum * sn * sn)
		y = cy + rt * pow(-sn, 2.0 / et)
	else:
		# lower half: from the shoulders down to the flat floor
		x = hw * pow(c, 2.0 / eb)
		y = cy - rb * pow(sn, 2.0 / eb)
	# carves the wheel arch: the flank is pulled toward the centre line around
	# each wheel, fading out at the top of the tyre so the fender stays wide.
	# Without it the shell swallows the wheels and the car reads as a slab.
	var z: float = float(s[0])
	var dz: float = absf(absf(z) - ARCH_Z)
	if dz < ARCH_HALF_LEN:
		var k: float = 1.0 - dz / ARCH_HALF_LEN
		var lift: float = clampf((y - yb) / maxf(ARCH_TOP - yb, 0.01), 0.0, 1.0)
		var fade: float = (1.0 - lift) * (1.0 - lift)
		x *= 1.0 - ARCH_DEPTH * k * k * fade
	return Vector3(x * side, y, z)

## True when the quad between stations passes through the cabin glazing.
static func _is_glass_quad(z: float, j: int, seg: int) -> bool:
	if z < GLASS_FRONT_Z or z > GLASS_BACK_Z:
		return false
	# the roof centreline (j = 0) and the floor (j = seg) stay painted: a real
	# car has a painted roof, only the side glazing and the screens are glass.
	# Tinting the whole roof made the car read as a hollow glass bubble.
	var n: int = 2 * seg
	return (j >= 1 and j <= GLASS_POINTS) or (j >= n - 1 - GLASS_POINTS and j <= n - 2)

## Adds one quad as two triangles, oriented so its normal points away from
## `inside` (the section centre), and accumulates that normal per position.
## Winding is deliberately NOT used for culling anywhere: Godot 4 treats
## clockwise as front facing, and a hand-built shell wound the other way gets
## its front faces culled, so the camera sees the hollow inside of the car.
## That reads exactly like a semi-transparent car. The shell materials use
## CULL_DISABLED and carry explicit normals instead, so they are correct
## whichever way round a triangle ends up.
static func _tri_quad(dst: Array, acc: Dictionary, a: Vector3, b: Vector3,
		c: Vector3, d: Vector3, inside: Vector3) -> void:
	if (b - a).cross(d - a).dot(((a + c) * 0.5) - inside) < 0.0:
		var swap: Vector3 = b
		b = d
		d = swap
	_tri(dst, acc, a, b, d)
	_tri(dst, acc, b, c, d)

## Closes one end of the shell with a triangle fan around the section centre.
static func _tri_cap(dst: Array, acc: Dictionary, centre: Vector3,
		ring: PackedVector3Array, outward: Vector3) -> void:
	var count: int = ring.size()
	for j in count:
		var p: Vector3 = ring[j]
		var q: Vector3 = ring[(j + 1) % count]
		if (p - centre).cross(q - centre).dot(outward) < 0.0:
			_tri(dst, acc, centre, q, p)
		else:
			_tri(dst, acc, centre, p, q)

## Stores one triangle and feeds its outward normal to the three corners.
static func _tri(dst: Array, acc: Dictionary, a: Vector3, b: Vector3,
		c: Vector3) -> void:
	var nrm: Vector3 = (b - a).cross(c - a)
	if nrm.length_squared() < 1e-12:
		return
	nrm = nrm.normalized()
	dst.append(PackedVector3Array([a, b, c]))
	acc[a] = (acc.get(a, Vector3.ZERO) as Vector3) + nrm
	acc[b] = (acc.get(b, Vector3.ZERO) as Vector3) + nrm
	acc[c] = (acc.get(c, Vector3.ZERO) as Vector3) + nrm

static func _commit_shell(root: Node3D, nm: String, tris: Array,
		acc: Dictionary, col: Color, mat: Material) -> void:
	if tris.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in tris:
		var tri: PackedVector3Array = t
		for k in 3:
			var v: Vector3 = tri[k]
			st.set_color(col)
			st.set_normal((acc[v] as Vector3).normalized())
			st.add_vertex(v)
	var mesh := st.commit()
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.material_override = mat
	root.add_child(mi)

## Half width / floor / roof of the shell at an arbitrary z, interpolated
## between the two stations that bracket it. Details are placed with it so
## they sit on the surface instead of floating next to it.
static func _section_at(z: float) -> Vector3:
	var n: int = SHELL_STATIONS.size()
	var zc: float = clampf(z, float(SHELL_STATIONS[0][0]), float(SHELL_STATIONS[n - 1][0]))
	for i in n - 1:
		var z0: float = SHELL_STATIONS[i][0]
		var z1: float = SHELL_STATIONS[i + 1][0]
		if zc <= z1:
			var t: float = (zc - z0) / maxf(z1 - z0, 0.0001)
			return Vector3(
				lerpf(float(SHELL_STATIONS[i][1]), float(SHELL_STATIONS[i + 1][1]), t),
				lerpf(float(SHELL_STATIONS[i][2]), float(SHELL_STATIONS[i + 1][2]), t),
				lerpf(float(SHELL_STATIONS[i][3]), float(SHELL_STATIONS[i + 1][3]), t))
	return Vector3(float(SHELL_STATIONS[n - 1][1]), float(SHELL_STATIONS[n - 1][2]),
		float(SHELL_STATIONS[n - 1][3]))

# --- aero kit and liveries ---------------------------------------------
static func _add_details(parts: Array[Dictionary], d: CarData) -> void:
	_lights(parts, d)
	_add_mirrors(parts, d)
	_add_splitter(parts, d)
	_add_diffuser(parts, d)
	match d.style:
		0:
			_add_wing(parts, d, 1.80, 0.40, 0.12)
			_add_blade(parts, d, 0.46, -1.00, 1.70, d.accent_color)
		1:
			_add_wing(parts, d, 1.72, 0.38, 0.10)
			_add_exhausts(parts, d, 4)
			_add_blade(parts, d, 0.44, 0.40, 1.30, d.accent_color)
		2:
			_add_wing(parts, d, 1.86, 0.34, 0.14)
			_add_exhausts(parts, d, 2)
			for i in 3:
				_add_gill(parts, d, -0.10 + float(i) * 0.24)
		3:
			_add_wing(parts, d, 1.90, 0.46, 0.15)
			_add_blade(parts, d, 0.48, -1.40, 1.90, d.detail_color)
		4:
			_add_wing(parts, d, 1.60, 0.30, 0.07)
			_add_blade(parts, d, 0.42, -0.60, 2.20, d.accent_color)
		5:
			_add_wing(parts, d, 1.70, 0.36, 0.09)
			_add_blade(parts, d, 0.46, -1.20, 1.10, d.detail_color)
		6:
			_add_wing(parts, d, 1.84, 0.40, 0.13)
			for i in 3:
				_add_gill(parts, d, -0.20 + float(i) * 0.24)
		7:
			_add_wing(parts, d, 1.88, 0.44, 0.16)
			_add_blade(parts, d, 0.50, -1.10, 1.40, d.accent_color)
			_add_blade(parts, d, 0.50, 1.10, 1.90, d.detail_color)

## Rear wing on two uprights, tilted so it reads as an aerofoil instead of a
## plank. `rise` is how far the blade floats above the rear deck.
static func _add_wing(parts: Array[Dictionary], d: CarData, span: float,
		chord: float, rise: float) -> void:
	# keep the blade inside the body width: a wing as wide as the car reads as
	# a plank bolted on top instead of an aero part
	span = minf(span, 1.74)
	var roof: float = float(_section_at(1.95).z)
	for sx in [-1.0, 1.0]:
		_box(parts, Vector3(0.07, 0.18, 0.22),
			Vector3(float(sx) * span * 0.31, roof + 0.04, 1.98),
			d.accent_color, Grp.METAL)
	_box_rot(parts, Vector3(span, 0.05, chord),
		Vector3(0.0, roof + rise, 2.02), Vector3(0.22, 0.0, 0.0),
		d.accent_color, Grp.MATTE)

## Thin lip under the nose: the single detail that makes a car look planted.
static func _add_splitter(parts: Array[Dictionary], d: CarData) -> void:
	var s := _section_at(-1.98)
	_box(parts, Vector3(float(s.x) * 2.0 + 0.08, 0.05, 0.50),
		Vector3(0.0, float(s.y) + 0.04, -1.98), d.skirt_color, Grp.MATTE)

## Dark diffuser lip under the tail.
static func _add_diffuser(parts: Array[Dictionary], d: CarData) -> void:
	var s := _section_at(2.06)
	_box(parts, Vector3(float(s.x) * 2.0 + 0.06, 0.10, 0.42),
		Vector3(0.0, float(s.y) + 0.06, 2.06), d.skirt_color, Grp.MATTE)

## Mirrors on a short stalk off the shoulder line.
static func _add_mirrors(parts: Array[Dictionary], d: CarData) -> void:
	var y: float = float(_section_at(-0.30).z) - 0.42
	var hw: float = float(_section_at(-0.30).x)
	for sx in [-1.0, 1.0]:
		_box(parts, Vector3(0.10, 0.03, 0.05),
			Vector3(float(sx) * (hw + 0.04), y, -0.30), d.accent_color, Grp.METAL)
		_box(parts, Vector3(0.12, 0.045, 0.085),
			Vector3(float(sx) * (hw + 0.11), y + 0.01, -0.30), d.body_color, Grp.MATTE)

## Round exhaust tips poking out of the diffuser.
static func _add_exhausts(parts: Array[Dictionary], d: CarData, count: int) -> void:
	var y: float = float(_section_at(2.06).y) + 0.13
	for i in count:
		var x: float = (float(i) - float(count - 1) * 0.5) * 0.26
		_box(parts, Vector3(0.15, 0.09, 0.20), Vector3(x, y, 2.12),
			Color(0.66, 0.68, 0.72), Grp.METAL)

## Painted stripe on the flank, hugging the widest point of the body so it
## reads as a livery instead of a floating plank.
static func _add_blade(parts: Array[Dictionary], d: CarData, height: float,
		z_from: float, z_to: float, col: Color) -> void:
	var zc: float = (z_from + z_to) * 0.5
	var hw: float = float(_section_at(zc).x)
	for sx in [-1.0, 1.0]:
		_box(parts, Vector3(0.05, 0.13, absf(z_to - z_from)),
			Vector3(float(sx) * (hw + 0.02), height, zc), col, Grp.MATTE)

## Vent slot on the rear haunch.
static func _add_gill(parts: Array[Dictionary], d: CarData, z: float) -> void:
	var hw: float = float(_section_at(z).x)
	for sx in [-1.0, 1.0]:
		_box(parts, Vector3(0.05, 0.17, 0.06),
			Vector3(float(sx) * (hw - 0.01), 0.60, z), Color(0.03, 0.03, 0.04), Grp.MATTE)

# --- spinning wheels ---------------------------------------------------
## The 4 wheels live in two MultiMeshes (tyres + rims), so they cost 2 draw
## calls and can be rotated independently to look like they are rolling.
static func _add_wheels(root: Node3D, d: CarData) -> void:
	var tires := _make_multimesh(_tire_mesh(), WHEEL_POSITIONS)
	tires.name = "WheelTires"
	tires.material_override = _rubber_material()
	root.add_child(tires)
	var rims := _make_multimesh(_rim_mesh(d), WHEEL_POSITIONS)
	rims.name = "WheelRims"
	rims.material_override = _shared_materials()[Grp.METAL]
	root.add_child(rims)

static func _make_multimesh(mesh: Mesh, positions: Array[Vector3]) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = positions.size()
	for i in positions.size():
		mm.set_instance_transform(i, Transform3D(Basis(), positions[i]))
	# Explicit AABB: the MultiMesh AABB is otherwise only refreshed when the
	# transform buffer is re-uploaded, and a stale box would cull the wheels
	# as soon as the car leaves the centre of the screen. AABB has no
	# translate() in Godot 4, so each shifted box is built by hand.
	var src := mesh.get_aabb()
	var box := AABB(src.position + positions[0], src.size)
	for i in range(1, positions.size()):
		box = box.merge(AABB(src.position + positions[i], src.size))
	mm.custom_aabb = box
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	return mmi

## Shared tyre mesh: a cylinder with its axle along X.
static var _tire_mesh_cache: Mesh = null
static var _rubber_mat_cache: StandardMaterial3D = null

static func _tire_mesh() -> Mesh:
	if _tire_mesh_cache != null:
		return _tire_mesh_cache
	var tire := CylinderMesh.new()
	tire.top_radius = WHEEL_R
	tire.bottom_radius = WHEEL_R
	tire.height = WHEEL_W
	tire.radial_segments = 20
	var parts: Array[Dictionary] = [{
		"prim": tire,
		"xf": Transform3D(Basis.from_euler(Vector3(0.0, 0.0, PI * 0.5)), Vector3.ZERO),
		"col": Color(0.10, 0.10, 0.12),
		"g": Grp.MATTE,
	}]
	_tire_mesh_cache = _bake(parts)
	return _tire_mesh_cache

## Rubber: rough and almost matte, without the rim lighting the painted body
## uses. Keeps the tyres from looking like grey plastic discs.
static func _rubber_material() -> StandardMaterial3D:
	if _rubber_mat_cache != null:
		return _rubber_mat_cache
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color.WHITE
	rubber.metallic = 0.0
	rubber.metallic_specular = 0.12
	rubber.roughness = 0.92
	rubber.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	rubber.vertex_color_use_as_albedo = true
	_rubber_mat_cache = rubber
	return rubber

## Rim mesh (hub + 5 radial spokes). Baked per car because the rim colour is
## part of the car's identity.
static var _rim_mesh_cache: Dictionary = {}

static func _rim_mesh(d: CarData) -> Mesh:
	var key: int = d.rim_color.to_rgba32()
	if _rim_mesh_cache.has(key):
		return _rim_mesh_cache[key]
	var parts: Array[Dictionary] = []
	# hub: slightly wider than the tyre so its face stays visible from the
	# chase camera
	var hub := CylinderMesh.new()
	hub.top_radius = WHEEL_R * 0.58
	hub.bottom_radius = WHEEL_R * 0.58
	hub.height = WHEEL_W + 0.04
	hub.radial_segments = 16
	parts.append({
		"prim": hub,
		"xf": Transform3D(Basis.from_euler(Vector3(0.0, 0.0, PI * 0.5)), Vector3.ZERO),
		"col": d.rim_color,
		"g": Grp.METAL,
	})
	# spokes: 5 radial bars. The wheel disc lies in the YZ plane (the axle
	# is X), so each spoke is a bar along local Y rotated about X. The bar is
	# pushed outwards by half its length, so the spokes radiate from the hub
	# instead of crossing it (which would read as 10 arms).
	var sp := BoxMesh.new()
	var spoke_len: float = WHEEL_R * 0.46
	sp.size = Vector3(WHEEL_W + 0.06, spoke_len * 2.0, 0.04)
	for i in 5:
		var a: float = TAU * float(i) / 5.0
		# direction of the spoke in the wheel plane after the rotation
		var dir := Vector3(0.0, cos(a), sin(a))
		parts.append({
			"prim": sp,
			"xf": Transform3D(Basis.from_euler(Vector3(a, 0.0, 0.0)), dir * spoke_len),
			"col": d.rim_color.lerp(Color.WHITE, 0.3),
			"g": Grp.METAL,
		})
	var mesh := _bake(parts)
	_rim_mesh_cache[key] = mesh
	return mesh

## Rolls the wheels of a car mesh. `angle` is the accumulated rotation in
## radians around the X axis.
static func spin_wheels(wheels: Array, angle: float) -> void:
	if wheels.is_empty():
		return
	var basis := Basis.from_euler(Vector3(angle, 0.0, 0.0))
	for mmi in wheels:
		if mmi == null or not is_instance_valid(mmi):
			continue
		var mm: MultiMesh = mmi.multimesh
		if mm == null:
			continue
		for i in mini(mm.instance_count, WHEEL_POSITIONS.size()):
			mm.set_instance_transform(i, Transform3D(basis, WHEEL_POSITIONS[i]))

# --- batching ----------------------------------------------------------
static func _flush(root: Node3D, parts: Array[Dictionary]) -> void:
	for g in Grp.values():
		var list: Array[Dictionary] = []
		for p in parts:
			if int(p.g) == g:
				list.append(p)
		if list.is_empty():
			continue
		var mesh := _bake(list)
		if mesh == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "CarPart_%d" % g
		mi.mesh = mesh
		mi.material_override = _material_for(g)
		# transparent / additive parts never cast shadows
		if g == Grp.GLASS or g == Grp.GLOW:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)

static func _material_for(g: int) -> Material:
	match g:
		Grp.LAMP: return _lamp_material()
		Grp.GLOW: return _glow_material()
		_: return _shared_materials()[g]

static func _bake(parts: Array[Dictionary]) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base: int = 0
	# several parts share the same PrimitiveMesh (e.g. the 5 spokes of a wheel),
	# so the generated arrays are cached instead of rebuilt for each instance.
	var cache: Dictionary = {}
	for p in parts:
		var prim: PrimitiveMesh = p.prim
		var key: int = prim.get_instance_id()
		var arrays: Array = cache[key] if cache.has(key) else prim.get_mesh_arrays()
		cache[key] = arrays
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var xf: Transform3D = p.xf
		var nb: Basis = xf.basis.orthonormalized()
		var col: Color = p.col
		for i in verts.size():
			var n: Vector3 = norms[i] if i < norms.size() else Vector3.UP
			st.set_normal(nb * n)
			st.set_color(col)
			st.add_vertex(xf * verts[i])
		if idx.is_empty():
			for i in verts.size():
				st.add_index(base + i)
		else:
			for i in idx.size():
				st.add_index(base + idx[i])
		base += verts.size()
	if base == 0:
		return null
	return st.commit()

# --- shared materials --------------------------------------------------
## Shared by the 8 cars: only the vertex colours differ from car to car.
static var _shared_mats: Dictionary = {}

static func _shared_materials() -> Dictionary:
	if not _shared_mats.is_empty():
		return _shared_mats
	# matte paint: mid roughness + a little dielectric specular so the body
	# reads as painted metal instead of chalky plastic. Rim lighting defines
	# the silhouette against the terrain.
	var matte := StandardMaterial3D.new()
	matte.albedo_color = Color.WHITE
	matte.metallic = 0.0
	matte.metallic_specular = 0.42
	matte.roughness = 0.30
	matte.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	matte.rim_enabled = true
	matte.rim = 0.35
	matte.rim_tint = 0.6
	matte.vertex_color_use_as_albedo = true
	# the shell is built by hand, so its winding cannot be trusted to match
	# Godot's clockwise front-face rule; drawing both sides with explicit
	# normals keeps the paint solid from every angle and costs nothing on a
	# 720-triangle body.
	matte.cull_mode = BaseMaterial3D.CULL_DISABLED
	# polished metal: rims, exhaust tips, bright trim
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color.WHITE
	metal.metallic = 1.0
	metal.roughness = 0.24
	metal.vertex_color_use_as_albedo = true
	# glass: the tint (and its opacity) travels in the vertex colour, so a
	# single material serves every windscreen.
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color.WHITE
	glass.metallic = 0.0
	glass.metallic_specular = 0.8
	glass.roughness = 0.05
	glass.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.vertex_color_use_as_albedo = true
	_shared_mats = {
		Grp.MATTE: matte,
		Grp.METAL: metal,
		Grp.GLASS: glass,
	}
	return _shared_mats

## Lamps: an unshaded, opaque shader so the lens is a solid bright shape
## that the scene glow picks up. ALPHA is never written, so it stays in the
## opaque pipeline (no transparency sorting issues between the 8 cars).
static var _lamp_mat: ShaderMaterial = null

static func _lamp_material() -> ShaderMaterial:
	if _lamp_mat != null:
		return _lamp_mat
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque, shadows_disabled;

uniform float energy : hint_range(0.0, 8.0) = 1.5;

void fragment() {
	// COLOR carries the per-lamp tint (vertex colour). The Compatibility
	// renderer uses an LDR buffer, so the energy is kept modest to preserve
	// the hue; the soft halo comes from the additive GLOW group.
	ALBEDO = COLOR.rgb * energy;
}
"""
	var m := ShaderMaterial.new()
	m.shader = s
	m.set_shader_parameter("energy", 1.5)
	_lamp_mat = m
	return m

## Glow ball around each lamp: additive and view-dependent, so it reads as
## a soft halo from every angle. Additive blending is order independent,
## therefore no sorting artefacts when the 8 cars overlap.
static var _glow_mat: ShaderMaterial = null

static func _glow_material() -> ShaderMaterial:
	if _glow_mat != null:
		return _glow_mat
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

uniform float energy : hint_range(0.0, 4.0) = 1.0;

void fragment() {
	// NORMAL and VIEW are both in view space. The dot product is 1 at the
	// centre of the ball (facing the camera) and 0 at the silhouette, which
	// produces a soft round halo instead of a hard-edged sphere.
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	ALBEDO = COLOR.rgb * energy;
	ALPHA = COLOR.a * facing * facing;
}
"""
	var m := ShaderMaterial.new()
	m.shader = s
	m.set_shader_parameter("energy", 1.0)
	_glow_mat = m
	return m

# --- contact shadow (1 extra draw call, anchors the car to the road) ----
## Tiny shader: dark blob with a soft radial gradient. Much cheaper than a
## real shadow map and looks the same from the chase camera. depth_draw_never
## so it never punches through other geometry when cars overlap.
static var _shadow_shader: Shader = null
static var _shadow_mesh: Mesh = null

static func _add_contact_shadow(root: Node3D) -> void:
	if _shadow_shader == null:
		_shadow_shader = Shader.new()
		_shadow_shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform float softness : hint_range(0.0, 1.0) = 0.55;
uniform float opacity : hint_range(0.0, 1.0) = 0.55;
uniform vec4 tint : source_color = vec4(0.0, 0.0, 0.0, 1.0);

void fragment() {
	vec2 uv = UV - vec2(0.5);
	float d = length(uv) * 2.0;
	float a = 1.0 - smoothstep(0.55 - softness, 0.95, d);
	ALBEDO = tint.rgb;
	ALPHA = tint.a * a * opacity;
}
"""
	if _shadow_mesh == null:
		var qm := QuadMesh.new()
		qm.size = SHADOW_SIZE
		_shadow_mesh = qm
	var mi := MeshInstance3D.new()
	mi.name = "CarShadow"
	mi.mesh = _shadow_mesh
	var mat := ShaderMaterial.new()
	mat.shader = _shadow_shader
	mat.set_shader_parameter("softness", 0.45)
	mat.set_shader_parameter("opacity", SHADOW_OPACITY)
	mat.set_shader_parameter("tint", Color(0.0, 0.0, 0.0, 1.0))
	mi.material_override = mat
	mi.rotation.x = -PI * 0.5
	mi.position.y = 0.04
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)

# --- part helpers ------------------------------------------------------
static func _push(parts: Array[Dictionary], size: Vector3, pos: Vector3, rot: Vector3,
		color: Color, grp: int) -> void:
	var box := BoxMesh.new()
	box.size = size
	_push_prim(parts, box, pos, rot, color, grp)

static func _push_prim(parts: Array[Dictionary], prim: PrimitiveMesh, pos: Vector3,
		rot: Vector3, color: Color, grp: int) -> void:
	parts.append({
		"prim": prim,
		"xf": Transform3D(Basis.from_euler(rot), pos),
		"col": color,
		"g": grp,
	})

static func _box(parts: Array[Dictionary], size: Vector3, pos: Vector3, color: Color,
		grp: int = Grp.MATTE) -> void:
	_push(parts, size, pos, Vector3.ZERO, color, grp)

static func _box_rot(parts: Array[Dictionary], size: Vector3, pos: Vector3, rot: Vector3,
		color: Color, grp: int = Grp.MATTE) -> void:
	_push(parts, size, pos, rot, color, grp)

## Lamps: a solid emissive lens plus a soft additive halo around it. The
## lens stays in the opaque pipeline (crisp shape, picked up by the scene
## glow) while the halo is additive (order independent, no sorting issues).
static func _lamp(parts: Array[Dictionary], pos: Vector3, size: Vector3,
		color: Color, glow_alpha: float = 0.55) -> void:
	_push(parts, size, pos, Vector3.ZERO, color, Grp.LAMP)
	var ball := SphereMesh.new()
	ball.radius = GLOW_R
	ball.height = GLOW_R * 2.0
	ball.radial_segments = 8
	ball.rings = 4
	_push_prim(parts, ball, pos, Vector3.ZERO,
		Color(color.r, color.g, color.b, glow_alpha), Grp.GLOW)

## Headlamps sit low and wide on the nose and the taillights run as slim LED
## bars across the tail: two thin strips read far better than the old dots.
static func _lights(parts: Array[Dictionary], d: CarData) -> void:
	var head: Color = d.detail_color.lerp(Color(1.0, 0.97, 0.86), 0.72)
	var tail: Color = Color(0.98, 0.13, 0.11)
	# the nose deck is low and curved, so the lamp is centred just under the
	# surface: the top of the box breaks through it as a slim LED strip.
	var hy: float = float(_section_at(-2.06).z) - 0.03
	var ty: float = float(_section_at(2.16).z) - 0.20
	for sx in [-1.0, 1.0]:
		_lamp(parts, Vector3(float(sx) * 0.36, hy, -2.06), Vector3(0.36, 0.10, 0.14),
			head, 0.60)
		_lamp(parts, Vector3(float(sx) * 0.42, ty, 2.19), Vector3(0.42, 0.08, 0.12),
			tail, 0.42)
