class_name TrackGenerator
extends RefCounted
## Path3D + CSGPolygon3D track builder: five long presets + random radial generator.
## Adds a displaced FastNoiseLite relief terrain (600x600 m, flattened within
## 18 m of the spline), MultiMesh biome props, a dashed yellow centre line and
## alternating curbs - each of those costs a single draw call.

const ROAD_WIDTH: float = 22.0
const ROAD_THICK: float = 0.6
const ITEM_COUNT: int = 7
const TERRAIN_SIZE: float = 600.0
const TERRAIN_STEP: float = 8.0
const FLATTEN: float = 18.0 # metres kept flat around the spline
const APRON: float = -0.30 # flat ground level (road lip)
const PROP_COUNT: int = 210
const SPRING_TREE_COUNT: int = 64
const SPRING_TREE_SCENE: PackedScene = preload("res://models/cherry_tree_spring.glb")
const PRESET_RADIUS_SCALE: float = 1.55
const PRESET_CHICANE_DEPTH: float = 14.0
const RANDOM_TRACK_MIN_POINTS: int = 14
const RANDOM_TRACK_MAX_POINTS: int = 16
## 1.4 km is about 30 s at the roster's average cruise speed (~46 m/s).
const TARGET_LAP_LENGTH: float = 1400.0

static func build(map_idx: int, seed_v: int = 0) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var idx := clampi(map_idx, 0, 5)
	var pts: Array[Vector3] = _random_points(rng) if idx == 5 else _preset_points(idx)

	var curve := Curve3D.new()
	var loop: Array[Vector3] = pts.duplicate()
	loop.append(pts[0])
	for p in loop:
		curve.add_point(p)
	_smooth_handles(curve, pts, curve.get_point_count())
	curve.bake_interval = 2.0
	_resize_curve_to_target_length(curve, pts)

	var root := Node3D.new()
	root.name = "Track"
	var path := Path3D.new()
	path.name = "TrackPath"
	path.curve = curve
	root.add_child(path)

	var ground_color: Color = GameState.MAP_COLORS[clampi(idx, 0, GameState.MAP_COLORS.size() - 1)]
	var accent: Color = _accent(idx)
	var noise := _make_noise(seed_v)
	var ntex := _make_noise_tex(seed_v)
	var grid := _build_grid(curve, pts, noise)

	# asphalt + ground get a procedural normal map (dark textured road)
	root.add_child(_poly(_road_poly(), 3.0, Color(0.15, 0.15, 0.17), 0.85, true,
		"../TrackPath", ntex, Vector3(0.25, 4.0, 0.0)))
	root.add_child(_dashes(curve))
	root.add_child(_curbs(curve, accent))
	root.add_child(_start_line(curve))
	root.add_child(_ground(ground_color, ntex))
	root.add_child(_terrain(ground_color, ntex, noise, grid))
	root.add_child(_props(rng, curve, idx, grid))

	var boxes := _make_item_boxes(curve)
	var box_root := Node3D.new()
	box_root.name = "ItemBoxes"
	for b in boxes:
		box_root.add_child(b)
	root.add_child(box_root)

	return {
		"root": root,
		"curve": curve,
		"path": path,
		"item_boxes": boxes,
		"map_idx": idx,
		"map_name": GameState.MAP_NAMES[idx],
	}

# --- noise -------------------------------------------------------------
static func _make_noise(seed_v: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_v
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.0035
	n.fractal_octaves = 4
	return n

static func _make_noise_tex(seed_v: int) -> NoiseTexture2D:
	var detail := FastNoiseLite.new()
	detail.seed = seed_v + 77
	detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	detail.frequency = 0.08
	var t := NoiseTexture2D.new()
	t.noise = detail
	t.width = 256
	t.height = 256
	t.seamless = true
	t.as_normal_map = true
	t.normalize = true
	t.bump_strength = 4.0
	return t

# --- geometry helpers --------------------------------------------------
static func _road_poly() -> PackedVector2Array:
	var h := ROAD_WIDTH * 0.5
	# sloped shoulders down to the terrain level (APRON): cars can drive off
	# the road and, more importantly, back on without hitting a vertical lip
	var s := 1.2
	return PackedVector2Array([
		Vector2(-h - s, -ROAD_THICK), Vector2(h + s, -ROAD_THICK),
		Vector2(h + s, APRON), Vector2(h, 0.0),
		Vector2(-h, 0.0), Vector2(-h - s, APRON),
	])

static func _poly(poly: PackedVector2Array, interval: float, color: Color,
		rough: float, coll: bool, path_rel: String, ntex: NoiseTexture2D = null,
		uv_scale: Vector3 = Vector3.ONE) -> CSGPolygon3D:
	var csg := CSGPolygon3D.new()
	csg.mode = CSGPolygon3D.MODE_PATH
	csg.polygon = poly
	csg.path_node = NodePath(path_rel)
	csg.path_interval = interval
	csg.use_collision = coll
	csg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = rough
	# a touch of dielectric specular + rim so the asphalt catches the sun
	# instead of looking like a flat grey sheet
	mat.metallic = 0.0
	mat.metallic_specular = 0.28
	mat.rim_enabled = true
	mat.rim = 0.12
	mat.rim_tint = 0.5
	if ntex != null:
		mat.normal_enabled = true
		mat.normal_texture = ntex
		mat.normal_scale = 0.6
		mat.uv1_scale = uv_scale
	csg.material = mat
	return csg

static func _ground(color: Color, ntex: NoiseTexture2D) -> CSGBox3D:
	var box := CSGBox3D.new()
	box.name = "Ground"
	box.size = Vector3(900.0, 4.0, 900.0)
	box.position = Vector3(0.0, -ROAD_THICK - 2.0, 0.0)
	box.use_collision = true
	box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	if ntex != null:
		mat.normal_enabled = true
		mat.normal_texture = ntex
		mat.normal_scale = 0.5
	box.material = mat
	return box

# --- dashed centre line + curbs (1 draw call each) ---------------------
static func _dashes(curve: Curve3D) -> MultiMeshInstance3D:
	var L: float = curve.get_baked_length()
	var step: float = 10.0
	var count: int = maxi(int(L / step), 1)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.35, 0.05, 5.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.96, 0.82, 0.14)
	mat.roughness = 0.7
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count
	for i in count:
		var off: float = fposmod(float(i) * step, L)
		var p: Vector3 = curve.sample_baked(off, true)
		var tan := _tangent(curve, off)
		var yaw: float = atan2(-tan.x, -tan.z)
		var xf := Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)),
			p + Vector3.UP * 0.04)
		mm.set_instance_transform(i, xf)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "CenterDashes"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi

static func _curbs(curve: Curve3D, accent: Color) -> MultiMeshInstance3D:
	var L: float = curve.get_baked_length()
	var step: float = 2.0
	var segs: int = maxi(int(L / step), 1)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.55, 0.14, 1.9)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.6
	mesh.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = segs * 2
	var white := Color(0.95, 0.95, 0.97)
	for s in 2:
		var lateral: float = -10.7 if s == 0 else 10.7
		for j in segs:
			var off: float = fposmod(float(j) * step, L)
			var p: Vector3 = curve.sample_baked(off, true)
			var tan := _tangent(curve, off)
			var yaw: float = atan2(-tan.x, -tan.z)
			var side: Vector3 = tan.cross(Vector3.UP).normalized() * lateral
			var xf := Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)),
				p + side + Vector3.UP * 0.05)
			var i: int = s * segs + j
			mm.set_instance_transform(i, xf)
			mm.set_instance_color(i, accent if (j % 2 == 0) else white)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Curbs"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi

static func _start_line(curve: Curve3D) -> Node3D:
	var holder := Node3D.new()
	holder.name = "StartLine"
	var p: Vector3 = curve.sample_baked(0.0, true)
	var tan := _tangent(curve, 0.0)
	holder.position = p + Vector3.UP * 0.04
	holder.rotation = Vector3(0.0, atan2(-tan.x, -tan.z), 0.0)
	var mat_w := StandardMaterial3D.new()
	mat_w.albedo_color = Color(0.95, 0.95, 0.96)
	var mat_b := StandardMaterial3D.new()
	mat_b.albedo_color = Color(0.06, 0.06, 0.07)
	for i in 11:
		var m := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(2.0, 0.05, 1.6)
		m.mesh = mesh
		m.material_override = mat_w if (i % 2 == 0) else mat_b
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.position = Vector3(-10.0 + float(i) * 2.0, 0.0, 0.0)
		holder.add_child(m)
	return holder

# --- relief terrain ----------------------------------------------------
static func _build_grid(curve: Curve3D, pts: Array[Vector3],
		noise: FastNoiseLite) -> PackedFloat32Array:
	var n: int = int(TERRAIN_SIZE / TERRAIN_STEP) + 1
	var half: float = TERRAIN_SIZE * 0.5
	var grid := PackedFloat32Array()
	grid.resize(n * n)
	for iy in n:
		for ix in n:
			var x: float = -half + float(ix) * TERRAIN_STEP
			var z: float = -half + float(iy) * TERRAIN_STEP
			grid[iy * n + ix] = _height_at(Vector3(x, 0.0, z), curve, pts, noise)
	return grid

## Bilinear sample of the heightfield - matches the rendered mesh exactly, so
## props never float or sink into the terrain.
static func _grid_sample(grid: PackedFloat32Array, x: float, z: float) -> float:
	var n: int = int(TERRAIN_SIZE / TERRAIN_STEP) + 1
	var half: float = TERRAIN_SIZE * 0.5
	var fx: float = clampf((x + half) / TERRAIN_STEP, 0.0, float(n) - 1.001)
	var fz: float = clampf((z + half) / TERRAIN_STEP, 0.0, float(n) - 1.001)
	var ix: int = int(fx)
	var iz: int = int(fz)
	var tx: float = fx - float(ix)
	var tz: float = fz - float(iz)
	var h00: float = grid[iz * n + ix]
	var h10: float = grid[iz * n + ix + 1]
	var h01: float = grid[(iz + 1) * n + ix]
	var h11: float = grid[(iz + 1) * n + ix + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)

static func _terrain(base: Color, ntex: NoiseTexture2D, noise: FastNoiseLite,
		grid: PackedFloat32Array) -> MeshInstance3D:
	var n: int = int(TERRAIN_SIZE / TERRAIN_STEP) + 1
	var half: float = TERRAIN_SIZE * 0.5

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for iy in n:
		for ix in n:
			var x: float = -half + float(ix) * TERRAIN_STEP
			var z: float = -half + float(iy) * TERRAIN_STEP
			var i: int = iy * n + ix
			var y: float = grid[i]
			verts.append(Vector3(x, y, z))
			var hl: float = grid[iy * n + maxi(ix - 1, 0)]
			var hr: float = grid[iy * n + mini(ix + 1, n - 1)]
			var hd: float = grid[maxi(iy - 1, 0) * n + ix]
			var hu: float = grid[mini(iy + 1, n - 1) * n + ix]
			var nor := Vector3(-(hr - hl) / (2.0 * TERRAIN_STEP), 1.0,
				-(hu - hd) / (2.0 * TERRAIN_STEP)).normalized()
			norms.append(nor)
			uvs.append(Vector2(x, z) / 8.0)
			colors.append(_biome_color(x, y, z, base, noise))
	for iy in n - 1:
		for ix in n - 1:
			var i00: int = iy * n + ix
			var i10: int = i00 + 1
			var i01: int = i00 + n
			var i11: int = i01 + 1
			indices.append(i00)
			indices.append(i01)
			indices.append(i10)
			indices.append(i10)
			indices.append(i01)
			indices.append(i11)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.85
	mat.normal_enabled = true
	mat.normal_texture = ntex
	mat.normal_scale = 0.7

	var mi := MeshInstance3D.new()
	mi.name = "Terrain"
	mi.mesh = mesh
	mi.material_override = mat

	# one concave shape for the whole heightfield so cars can drive on it
	var faces := PackedVector3Array()
	for i in indices.size() / 3:
		faces.append(verts[indices[i * 3]])
		faces.append(verts[indices[i * 3 + 1]])
		faces.append(verts[indices[i * 3 + 2]])
	var shape := ConcavePolygonShape3D.new()
	shape.data = faces
	# The one-sided concave faces respond only from their winding side, which
	# in Godot is the opposite of the rendered front face: without this the
	# terrain is solid from BELOW only, cars fall through onto the Ground box
	# (0.3 m too low) and wedge against the road shoulder - getting stuck.
	shape.backface_collision = true
	var cs := CollisionShape3D.new()
	cs.shape = shape
	var body := StaticBody3D.new()
	body.name = "TerrainBody"
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_child(cs)
	mi.add_child(body)
	return mi

static func _height_at(p: Vector3, curve: Curve3D, pts: Array[Vector3],
		noise: FastNoiseLite) -> float:
	# cheap distance to the nearest control point first
	var min_d2 := INF
	for c in pts:
		var dx: float = p.x - c.x
		var dz: float = p.z - c.z
		var d2: float = dx * dx + dz * dz
		if d2 < min_d2:
			min_d2 = d2
	var d: float
	if min_d2 < 10000.0: # closer than 100 m: exact distance to the spline
		var cp: Vector3 = curve.get_closest_point(p)
		var ex: float = p.x - cp.x
		var ez: float = p.z - cp.z
		d = sqrt(ex * ex + ez * ez)
	else:
		d = sqrt(min_d2)
	var w: float = clampf((d - FLATTEN) / 40.0, 0.0, 1.0)
	var amp: float = 14.0 + 60.0 * clampf((d - 70.0) / 130.0, 0.0, 1.0)
	var n01: float = noise.get_noise_2d(p.x, p.z) * 0.5 + 0.5
	var y: float = APRON + w * w * n01 * amp
	# taper to apron level at the terrain border: no visible cliff edge
	var edge: float = clampf((TERRAIN_SIZE * 0.5 - maxf(absf(p.x), absf(p.z))) / 50.0, 0.0, 1.0)
	return lerpf(APRON, y, edge)

static func _biome_color(x: float, y: float, z: float, base: Color,
		noise: FastNoiseLite) -> Color:
	var t: float = noise.get_noise_2d(x * 0.9 + 5.0, z * 0.9 - 3.0) * 0.5 + 0.5
	var c: Color = base.lerp(Color(0.45, 0.42, 0.38), t * 0.45)
	var snow: float = smoothstep(32.0, 66.0, y)
	return c.lerp(Color(0.96, 0.97, 1.0), snow * 0.9)

# --- biome props (200+ instances, 1 draw call) -------------------------
static func _props(rng: RandomNumberGenerator, curve: Curve3D,
		idx: int, grid: PackedFloat32Array) -> MultiMeshInstance3D:
	if idx == 4:
		return _spring_trees(rng, curve, grid)
	var biome: int = rng.randi_range(0, 3) if idx == 5 else clampi(idx, 0, 3)
	var mesh := _prop_mesh(biome)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.9
	if biome == 2:
		mat.emission_enabled = true
		mat.emission = Color(0.1, 0.75, 1.0)
		mat.emission_energy_multiplier = 0.7
	mesh.surface_set_material(0, mat)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var xfs: Array[Transform3D] = []
	var attempts: int = 0
	while xfs.size() < PROP_COUNT and attempts < PROP_COUNT * 8:
		attempts += 1
		var ang: float = rng.randf() * TAU
		var rad: float = rng.randf_range(45.0, 250.0)
		var p := Vector3(cos(ang) * rad, 0.0, sin(ang) * rad)
		var cp: Vector3 = curve.get_closest_point(p)
		if Vector2(p.x - cp.x, p.z - cp.z).length() < 22.0:
			continue
		var y: float = _grid_sample(grid, p.x, p.z)
		var s: float = rng.randf_range(0.7, 1.5)
		var sy: float = s * rng.randf_range(0.85, 1.25)
		var basis := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0))
		basis = basis.scaled(Vector3(s, sy, s))
		xfs.append(Transform3D(basis, Vector3(p.x, y, p.z)))
	mm.instance_count = xfs.size()
	for i in xfs.size():
		mm.set_instance_transform(i, xfs[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Props"
	mmi.multimesh = mm
	return mmi

static func _spring_trees(rng: RandomNumberGenerator, curve: Curve3D,
		grid: PackedFloat32Array) -> MultiMeshInstance3D:
	var template: Node = SPRING_TREE_SCENE.instantiate()
	var tree_mesh: Mesh = _find_tree_mesh(template)
	template.free()
	if tree_mesh == null:
		push_error("Spring cherry tree asset has no mesh")
		return MultiMeshInstance3D.new()
	tree_mesh = tree_mesh.duplicate()
	# GLB vertex colors are reliable for the blossom variation, but Godot's
	# imported bark surface can render almost white in the track lighting.
	# Give bark its own warm brown material and keep vertex colors on the petals.
	if tree_mesh.get_surface_count() >= 2:
		var bark_material := StandardMaterial3D.new()
		bark_material.albedo_color = Color(0.31, 0.13, 0.075)
		bark_material.roughness = 0.9
		tree_mesh.surface_set_material(0, bark_material)
		var petal_material := StandardMaterial3D.new()
		petal_material.vertex_color_use_as_albedo = true
		petal_material.albedo_color = Color.WHITE
		petal_material.roughness = 0.86
		tree_mesh.surface_set_material(1, petal_material)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = tree_mesh
	var transforms: Array[Transform3D] = []
	var positions: Array[Vector2] = []
	var attempts := 0
	var length := curve.get_baked_length()
	while transforms.size() < SPRING_TREE_COUNT and attempts < SPRING_TREE_COUNT * 20:
		attempts += 1
		var offset := rng.randf_range(0.0, length)
		var road_point := curve.sample_baked(offset, true)
		var tangent := _tangent(curve, offset)
		var side := tangent.cross(Vector3.UP).normalized()
		if rng.randf() < 0.5:
			side = -side
		var point := road_point + side * rng.randf_range(21.0, 36.0)
		var closest := curve.get_closest_point(point)
		if Vector2(point.x - closest.x, point.z - closest.z).length() < 20.0:
			continue
		var too_close := false
		for other in positions:
			if other.distance_to(Vector2(point.x, point.z)) < 12.0:
				too_close = true
				break
		if too_close:
			continue
		positions.append(Vector2(point.x, point.z))
		var scale := rng.randf_range(2.4, 3.0)
		var basis := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0))
		basis = basis.scaled(Vector3(scale, scale * rng.randf_range(0.92, 1.08), scale))
		var ground_y := _grid_sample(grid, point.x, point.z)
		transforms.append(Transform3D(basis, Vector3(point.x, ground_y, point.z)))

	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i, transforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Spring Cherry Trees"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi

static func _find_tree_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and node.mesh != null:
		return node.mesh
	for child in node.get_children():
		var mesh := _find_tree_mesh(child)
		if mesh != null:
			return mesh
	return null

static func _prop_mesh(biome: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	match biome:
		0:
			# Esmeralda: layered pines
			_st_cone(st, 0.4, 0.3, 2.0, 0.0, 6, Color(0.35, 0.24, 0.14), Vector3.ZERO)
			_st_cone(st, 2.4, 0.0, 3.4, 1.6, 7, Color(0.10, 0.34, 0.16), Vector3.ZERO)
			_st_cone(st, 1.8, 0.0, 3.0, 3.6, 7, Color(0.13, 0.42, 0.19), Vector3.ZERO)
			_st_cone(st, 1.2, 0.0, 2.6, 5.6, 7, Color(0.16, 0.50, 0.22), Vector3.ZERO)
		1:
			# Desierto: stepped mesas
			_st_box(st, Vector3(0.0, 2.0, 0.0), Vector3(10.0, 4.0, 9.0), Color(0.72, 0.52, 0.30))
			_st_box(st, Vector3(0.6, 5.75, 0.4), Vector3(7.5, 3.5, 6.5), Color(0.78, 0.58, 0.34))
			_st_box(st, Vector3(1.2, 9.0, 0.8), Vector3(5.0, 3.0, 4.5), Color(0.83, 0.64, 0.38))
		2:
			# Neón Cyber: lit towers
			_st_box(st, Vector3(0.0, 8.0, 0.0), Vector3(3.2, 16.0, 3.2), Color(0.05, 0.06, 0.12))
			_st_box(st, Vector3(0.0, 17.5, 0.0), Vector3(2.0, 3.0, 2.0), Color(0.10, 0.90, 1.0))
			_st_box(st, Vector3(1.7, 8.0, 0.0), Vector3(0.3, 14.0, 0.4), Color(0.91, 0.47, 0.98))
			_st_box(st, Vector3(-1.7, 8.0, 0.0), Vector3(0.3, 14.0, 0.4), Color(0.64, 0.90, 0.21))
		_:
			# Glaciar: ice peaks
			_st_cone(st, 4.5, 0.0, 12.0, 0.0, 7, Color(0.86, 0.93, 0.99), Vector3.ZERO)
			_st_cone(st, 2.6, 0.0, 7.0, 0.0, 6, Color(0.78, 0.88, 0.97), Vector3(3.2, 0.0, 1.8))
			_st_cone(st, 1.6, 0.0, 4.5, 0.0, 6, Color(0.92, 0.96, 1.0), Vector3(-2.6, 0.0, 2.4))
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	return mesh

static func _st_cone(st: SurfaceTool, r0: float, r1: float, h: float, y0: float,
		seg: int, col: Color, off: Vector3) -> void:
	var base: Array[Vector3] = []
	var top: Array[Vector3] = []
	for i in seg:
		var a: float = TAU * float(i) / float(seg)
		base.append(off + Vector3(cos(a) * r0, y0, sin(a) * r0))
		top.append(off + Vector3(cos(a) * r1, y0 + h, sin(a) * r1))
	var apex: Vector3 = off + Vector3(0.0, y0 + h, 0.0)
	for i in seg:
		var j: int = (i + 1) % seg
		var n0 := Vector3(base[i].x - off.x, 0.0, base[i].z - off.z).normalized()
		var n1 := Vector3(base[j].x - off.x, 0.0, base[j].z - off.z).normalized()
		if r1 > 0.001:
			_st_tri(st, base[i], top[i], top[j], n0, col)
			_st_tri(st, base[i], top[j], base[j], n1, col)
		else:
			_st_tri(st, base[i], apex, base[j], n0, col)
		if r1 > 0.001:
			_st_tri(st, off + Vector3(0.0, y0 + h, 0.0), top[j], top[i], Vector3.UP, col)

static func _st_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var e: Vector3 = size * 0.5
	var x := Vector3(e.x, 0.0, 0.0)
	var y := Vector3(0.0, e.y, 0.0)
	var z := Vector3(0.0, 0.0, e.z)
	_st_face(st, center + x, Vector3.RIGHT, y, z, col)
	_st_face(st, center - x, Vector3.LEFT, y, -z, col)
	_st_face(st, center + y, Vector3.UP, z, x, col)
	_st_face(st, center - y, Vector3.DOWN, z, -x, col)
	_st_face(st, center + z, Vector3.BACK, x, y, col)
	_st_face(st, center - z, Vector3.FORWARD, x, -y, col)

static func _st_face(st: SurfaceTool, center: Vector3, n: Vector3,
		t1: Vector3, t2: Vector3, col: Color) -> void:
	var a: Vector3 = center - t1 - t2
	var b: Vector3 = center + t1 - t2
	var c: Vector3 = center + t1 + t2
	var d: Vector3 = center - t1 + t2
	_st_tri(st, a, b, c, n, col)
	_st_tri(st, a, c, d, n, col)

static func _st_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		n: Vector3, col: Color) -> void:
	for v in [a, b, c]:
		st.set_normal(n)
		st.set_color(col)
		st.add_vertex(v)

# --- item boxes --------------------------------------------------------
static func _make_item_boxes(curve: Curve3D) -> Array:
	var boxes: Array = []
	var L: float = curve.get_baked_length()
	var laterals: Array[float] = [-6.0, 0.0, 6.0, -3.5, 3.5, -7.0, 7.0]
	for i in ITEM_COUNT:
		var off: float = fposmod(L * (0.10 + float(i) * 0.13), L)
		var pos: Vector3 = curve.sample_baked(off, true)
		var tan := _tangent(curve, off)
		var lateral := tan.cross(Vector3.UP).normalized()
		var area := Area3D.new()
		area.name = "ItemBox_%d" % i
		area.collision_layer = 8
		area.collision_mask = 2
		area.monitorable = false
		area.position = pos + lateral * laterals[i] + Vector3.UP * 1.4
		var m := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(2.2, 2.2, 2.2)
		m.mesh = mesh
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.15, 0.85, 1.0, 0.75)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.emission_enabled = true
		mat.emission = Color(0.1, 0.75, 1.0)
		mat.emission_energy_multiplier = 1.4
		m.material_override = mat
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		area.add_child(m)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.6, 2.6, 2.6)
		shape.shape = box
		area.add_child(shape)
		boxes.append(area)
	return boxes

# --- curve helpers -----------------------------------------------------
## Curve3D has no `closed` flag: the loop is closed by repeating the first
## point at the end and giving it the same Catmull-Rom handles.
static func _smooth_handles(curve: Curve3D, pts: Array[Vector3], count: int) -> void:
	var n: int = pts.size()
	for i in count:
		var base: int = i % n
		var prev: Vector3 = pts[(base - 1 + n) % n]
		var next: Vector3 = pts[(base + 1) % n]
		var h: Vector3 = (next - prev) / 6.0
		curve.set_point_in(i, -h)
		curve.set_point_out(i, h)

static func _resize_curve_to_target_length(curve: Curve3D, pts: Array[Vector3]) -> void:
	if pts.is_empty():
		return
	var current_length: float = curve.get_baked_length()
	if current_length <= 0.0:
		return
	var scale_factor: float = TARGET_LAP_LENGTH / current_length
	if absf(scale_factor - 1.0) < 0.005:
		return
	var scaled_points: Array[Vector3] = []
	for point in pts:
		scaled_points.append(point * scale_factor)
	var loop: Array[Vector3] = scaled_points.duplicate()
	loop.append(scaled_points[0])
	curve.clear_points()
	for point in loop:
		curve.add_point(point)
	_smooth_handles(curve, scaled_points, curve.get_point_count())

static func _tangent(curve: Curve3D, off: float) -> Vector3:
	var L: float = curve.get_baked_length()
	var a: Vector3 = curve.sample_baked(fposmod(off - 1.0, L), true)
	var b: Vector3 = curve.sample_baked(fposmod(off + 1.0, L), true)
	var t: Vector3 = b - a
	t.y = 0.0
	if t.length_squared() < 0.0001:
		return Vector3(0.0, 0.0, -1.0)
	return t.normalized()

static func _accent(idx: int) -> Color:
	match idx:
		0: return Color(0.55, 0.95, 0.55)
		1: return Color(1.0, 0.72, 0.25)
		2: return Color(0.1, 0.95, 1.0)
		3: return Color(0.55, 0.8, 1.0)
		4: return Color(1.0, 0.48, 0.68)
		_: return Color(0.95, 0.4, 0.95)

# --- presets -----------------------------------------------------------
static func _preset_points(idx: int) -> Array[Vector3]:
	var presets: Array = [
		[[0, 110], [45, 122], [90, 95], [135, 126], [180, 108], [225, 92], [270, 130], [315, 100]],
		[[0, 140], [40, 120], [80, 85], [110, 80], [150, 120], [180, 140],
			[220, 120], [260, 85], [290, 80], [330, 120]],
		[[0, 92], [35, 140], [75, 80], [115, 135], [155, 76], [195, 140],
			[235, 86], [275, 130], [315, 80], [350, 124]],
		[[0, 120], [30, 136], [60, 108], [90, 140], [120, 104], [150, 130],
			[180, 116], [210, 140], [240, 100], [270, 136], [300, 110], [330, 145]],
		[[0, 110], [35, 135], [75, 102], [110, 128], [145, 96], [180, 130],
			[215, 105], [250, 138], [285, 98], [320, 126], [345, 108]],
	]
	var chosen: Array = presets[clampi(idx, 0, 4)]
	var out: Array[Vector3] = []
	for i in chosen.size():
		var pair: Array = chosen[i]
		var next_pair: Array = chosen[(i + 1) % chosen.size()]
		var angle_a: float = float(pair[0])
		var angle_b: float = float(next_pair[0])
		if i == chosen.size() - 1:
			angle_b += 360.0
		var angle_mid: float = deg_to_rad((angle_a + angle_b) * 0.5)
		var radius: float = float(pair[1]) * PRESET_RADIUS_SCALE
		var next_radius: float = float(next_pair[1]) * PRESET_RADIUS_SCALE
		var chicane: float = PRESET_CHICANE_DEPTH if (i + idx) % 2 == 0 else -PRESET_CHICANE_DEPTH
		var radius_mid: float = (radius + next_radius) * 0.5 + chicane
		var angle: float = deg_to_rad(angle_a)
		out.append(Vector3(cos(angle) * radius, 0.0, sin(angle) * radius))
		out.append(Vector3(cos(angle_mid) * radius_mid, 0.0, sin(angle_mid) * radius_mid))
	return out

static func _random_points(rng: RandomNumberGenerator) -> Array[Vector3]:
	var n: int = rng.randi_range(RANDOM_TRACK_MIN_POINTS, RANDOM_TRACK_MAX_POINTS)
	var base: float = rng.randf_range(170.0, 185.0)
	var out: Array[Vector3] = []
	for i in n:
		var a: float = TAU * float(i) / float(n) + rng.randf_range(-0.16, 0.16)
		var r: float = base + rng.randf_range(-26.0, 26.0)
		out.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
	return out
