extends Node3D
class_name SabotageManager
## Pooled sabotage effects: OilSlick, EMPWave and HomingMissile.
## Every node is pre-built once in _ready() inside a "SabotagePool" node and
## recycled on fire/expire instead of instantiate()/queue_free(), and each type
## shares a single pre-compiled material, so triggering a sabotage never causes
## a CPU/GPU spike or a mid-race shader-compile stutter.

enum Kind { OIL, EMP, MISSILE }

const KIND_LABELS: Array[String] = ["ACEITE", "EMP", "MISIL"]
const OIL_LIFE: float = 14.0
const EMP_TIME: float = 0.55
const EMP_RADIUS: float = 42.0
const MISSILE_SPEED: float = 62.0
const MISSILE_LIFE: float = 8.0
const MISSILE_HIT_SQ: float = 6.76 # 2.6 m, squared
const POOL_OIL: int = 8
const POOL_EMP: int = 4
const POOL_MISSILE: int = 8
const POOL_FLASH: int = 4
const WARM_FRAMES: int = 3

var racers: Array = []
var curve: Curve3D = null
var rng := RandomNumberGenerator.new()

var _hazards: Array[Dictionary] = []
var _pool_oil: Array[Dictionary] = []
var _pool_emp: Array[Dictionary] = []
var _pool_missile: Array[Dictionary] = []
var _pool_flash: Array[Dictionary] = []

# One shared, pre-compiled material per sabotage type.
var _mat_oil: StandardMaterial3D
var _mat_emp: StandardMaterial3D
var _mat_missile: StandardMaterial3D
var _mat_flash: StandardMaterial3D

# Shader pre-warm: tiny mesh holding the 3 materials, drawn in front of the
# camera for the first frames so every pipeline compiles at race start.
var _warmup: MeshInstance3D = null
var _warm_left: int = 0
var _cam: Camera3D = null

func _ready() -> void:
	rng.randomize()
	_build_materials()
	_build_pool()
	_build_warmup()

func setup(p_racers: Array, p_curve: Curve3D, p_cam: Camera3D = null) -> void:
	racers = p_racers
	curve = p_curve
	_cam = p_cam
	if _warmup != null and _cam != null:
		_warmup.visible = true
		_warm_left = WARM_FRAMES
		_track_warmup()

func random_kind() -> int:
	return rng.randi_range(0, 2)

func use_item(user) -> void:
	if user == null or not is_instance_valid(user):
		return
	var k: int = int(user.get("held_item"))
	if k < 0:
		return
	user.set("held_item", -1)
	match k:
		Kind.OIL:
			_spawn_oil(user)
		Kind.EMP:
			_spawn_emp(user)
		Kind.MISSILE:
			_spawn_missile(user)

func clear_all() -> void:
	for h in _hazards.duplicate():
		_deactivate(h)

# --- shared materials --------------------------------------------------
func _build_materials() -> void:
	_mat_oil = StandardMaterial3D.new()
	_mat_oil.albedo_color = Color(0.03, 0.03, 0.05, 0.9)
	_mat_oil.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_oil.roughness = 0.12

	_mat_emp = StandardMaterial3D.new()
	_mat_emp.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_emp.albedo_color = Color(0.2, 0.95, 1.0, 0.35)
	_mat_emp.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_emp.emission_enabled = true
	_mat_emp.emission = Color(0.2, 0.9, 1.0)
	_mat_emp.emission_energy_multiplier = 2.0
	_mat_emp.cull_mode = BaseMaterial3D.CULL_DISABLED

	_mat_missile = StandardMaterial3D.new()
	_mat_missile.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_missile.albedo_color = Color(1.0, 0.55, 0.1)
	_mat_missile.emission_enabled = true
	_mat_missile.emission = Color(1.0, 0.45, 0.05)
	_mat_missile.emission_energy_multiplier = 2.2

	_mat_flash = StandardMaterial3D.new()
	_mat_flash.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat_flash.albedo_color = Color(1.0, 0.7, 0.2, 0.75)
	_mat_flash.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_flash.emission_enabled = true
	_mat_flash.emission = Color(1.0, 0.6, 0.1)
	_mat_flash.emission_energy_multiplier = 3.0
	_mat_flash.cull_mode = BaseMaterial3D.CULL_DISABLED

# --- pool --------------------------------------------------------------
func _build_pool() -> void:
	var pool := Node3D.new()
	pool.name = "SabotagePool"
	add_child(pool)
	for i in POOL_OIL:
		_pool_oil.append(_make_oil(pool))
	for i in POOL_EMP:
		_pool_emp.append(_make_emp(pool))
	for i in POOL_MISSILE:
		_pool_missile.append(_make_missile(pool))
	for i in POOL_FLASH:
		_pool_flash.append(_make_flash(pool))

func _hide(n: Node) -> void:
	n.visible = false
	n.set_physics_process(false)
	if n is Area3D:
		var a := n as Area3D
		a.monitoring = false
		a.monitorable = false

func _make_oil(pool: Node) -> Dictionary:
	var area := Area3D.new()
	area.name = "OilSlick"
	area.collision_layer = 4
	area.collision_mask = 2
	area.monitorable = false
	var mesh := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.7
	cyl.bottom_radius = 1.7
	cyl.height = 0.08
	cyl.radial_segments = 16
	mesh.mesh = cyl
	mesh.material_override = _mat_oil
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	area.add_child(mesh)
	var shape := CollisionShape3D.new()
	var s := SphereShape3D.new()
	s.radius = 1.8
	shape.shape = s
	shape.position.y = 0.1
	area.add_child(shape)
	pool.add_child(area)
	area.body_entered.connect(_on_oil_body.bind(area))
	_hide(area)
	return {"type": Kind.OIL, "node": area, "t": 0.0, "active": false}

func _make_emp(pool: Node) -> Dictionary:
	var area := Area3D.new()
	area.name = "EMPWave"
	area.collision_layer = 4
	var mesh := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 0.6
	cyl.radial_segments = 24
	mesh.mesh = cyl
	mesh.material_override = _mat_emp
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	area.add_child(mesh)
	pool.add_child(area)
	_hide(area)
	return {
		"type": Kind.EMP, "node": area, "t": 0.0, "active": false,
		"origin": Vector3.ZERO, "hits": [], "mesh": mesh,
	}

func _make_missile(pool: Node) -> Dictionary:
	var area := Area3D.new()
	area.name = "HomingMissile"
	area.collision_layer = 4
	var mesh := MeshInstance3D.new()
	var body := CylinderMesh.new()
	body.top_radius = 0.16
	body.bottom_radius = 0.30
	body.height = 1.6
	body.radial_segments = 10
	mesh.mesh = body
	mesh.material_override = _mat_missile
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.rotation = Vector3(-PI * 0.5, 0.0, 0.0)
	area.add_child(mesh)
	pool.add_child(area)
	_hide(area)
	return {
		"type": Kind.MISSILE, "node": area, "t": 0.0, "active": false,
		"user": null, "target": null, "vel": Vector3.ZERO, "mesh": mesh,
	}

func _make_flash(pool: Node) -> Dictionary:
	var flash := MeshInstance3D.new()
	flash.name = "Blast"
	var sph := SphereMesh.new()
	sph.radius = 2.4
	sph.height = 4.8
	flash.mesh = sph
	flash.material_override = _mat_flash
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pool.add_child(flash)
	_hide(flash)
	return {"type": -1, "node": flash, "t": 0.0, "active": false}

func _take(list: Array[Dictionary]) -> Dictionary:
	for h in list:
		if not bool(h.active):
			return h
	# pool exhausted: recycle the oldest active entry
	var oldest: Dictionary = list[0]
	if _hazards.has(oldest):
		_deactivate(oldest)
	return oldest

func _deactivate(h: Dictionary) -> void:
	var n: Node = h.node
	if is_instance_valid(n):
		n.visible = false
		if n is Area3D:
			(n as Area3D).set_deferred("monitoring", false)
		if n is Node3D:
			(n as Node3D).scale = Vector3.ONE
	h.active = false
	h.t = 0.0
	var hits: Variant = h.get("hits")
	if hits is Array:
		(hits as Array).clear()
	_hazards.erase(h)

# --- shader pre-warm ---------------------------------------------------
func _build_warmup() -> void:
	var m := ArrayMesh.new()
	var mats: Array[StandardMaterial3D] = [_mat_oil, _mat_emp, _mat_missile]
	for i in 3:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_append_box(st, Vector3(float(i) * 0.06, 0.0, 0.0), Vector3(0.045, 0.045, 0.045))
		st.commit(m)
		m.surface_set_material(i, mats[i])
	_warmup = MeshInstance3D.new()
	_warmup.name = "ShaderWarmup"
	_warmup.mesh = m
	_warmup.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_warmup.visible = false
	add_child(_warmup)

func _track_warmup() -> void:
	if _warmup == null or _cam == null or not is_instance_valid(_cam):
		return
	var b: Basis = _cam.global_transform.basis
	_warmup.global_position = _cam.global_position - b.z * 1.2 - b.y * 0.18 + b.x * 0.3

static func _append_box(st: SurfaceTool, pos: Vector3, size: Vector3) -> void:
	var e: Vector3 = size * 0.5
	var x := Vector3(e.x, 0.0, 0.0)
	var y := Vector3(0.0, e.y, 0.0)
	var z := Vector3(0.0, 0.0, e.z)
	_face(st, pos + x, Vector3.RIGHT, y, z)
	_face(st, pos - x, Vector3.LEFT, y, -z)
	_face(st, pos + y, Vector3.UP, z, x)
	_face(st, pos - y, Vector3.DOWN, z, -x)
	_face(st, pos + z, Vector3.BACK, x, y)
	_face(st, pos - z, Vector3.FORWARD, x, -y)

static func _face(st: SurfaceTool, center: Vector3, n: Vector3,
		t1: Vector3, t2: Vector3) -> void:
	var a: Vector3 = center - t1 - t2
	var b: Vector3 = center + t1 - t2
	var c: Vector3 = center + t1 + t2
	var d: Vector3 = center - t1 + t2
	for v in [a, b, c, a, c, d]:
		st.set_normal(n)
		st.add_vertex(v)

# --- oil slick ---------------------------------------------------------
func _spawn_oil(user) -> void:
	var h: Dictionary = _take(_pool_oil)
	var area: Area3D = h.node
	var fwd: Vector3 = -user.global_transform.basis.z
	var pos: Vector3 = user.global_position - fwd * 3.4
	pos.y = 0.12
	area.global_position = pos
	area.visible = true
	# the owner never slips on the slick they just dropped (it spawns right
	# behind their rear bumper, so it would otherwise trigger on themselves)
	area.set_meta("user", user)
	area.set_meta("consumed", false)
	area.set_deferred("monitoring", true)
	h.t = 0.0
	h.active = true
	_hazards.append(h)

func _on_oil_body(body, area: Area3D) -> void:
	if not body is RacerController or body == area.get_meta("user", null):
		return # own oil: no self-sabotage and does not consume the puddle
	if bool(area.get_meta("consumed", false)):
		return
	var target := body as RacerController
	if target.has_finished:
		return
	# Consume the puddle on its first real hit. Mark it before applying the
	# effect so multiple body_entered callbacks in one physics frame cannot hit
	# two cars with the same slick.
	area.set_meta("consumed", true)
	target.apply_oil()
	for h in _pool_oil:
		if h.node == area:
			_deactivate(h)
			return

# --- EMP wave ----------------------------------------------------------
func _spawn_emp(user) -> void:
	var h: Dictionary = _take(_pool_emp)
	var area: Area3D = h.node
	var p: Vector3 = user.global_position
	p.y = 0.35
	area.scale = Vector3.ONE
	area.global_position = p
	area.visible = true
	h.t = 0.0
	h.active = true
	h.user = user
	h.origin = p
	var hits: Variant = h.get("hits")
	if hits is Array:
		(hits as Array).clear()
	_hazards.append(h)

func _update_emp(h: Dictionary, t: float) -> void:
	var p: float = clampf(t / EMP_TIME, 0.0, 1.0)
	var radius: float = EMP_RADIUS * p
	# visual only: scale the ring, never resize meshes or collision shapes
	var area: Area3D = h.node
	area.scale = Vector3(maxf(radius, 0.05), 1.0, maxf(radius, 0.05))
	# single squared-distance loop over the 8 racers (no physics queries)
	var r_sq: float = radius * radius
	var origin: Vector3 = h.origin
	var hits: Array = h.hits
	for r in racers:
		if r == h.user or not is_instance_valid(r):
			continue
		var rc := r as RacerController
		if rc.has_finished or hits.has(rc):
			continue
		var d: Vector3 = rc.global_position - origin
		d.y = 0.0
		if d.length_squared() <= r_sq:
			hits.append(rc)
			rc.apply_emp()
	if t > EMP_TIME + 0.25:
		_deactivate(h)

# --- homing missile ----------------------------------------------------
func _spawn_missile(user) -> void:
	var target: Node = _find_target(user)
	if target == null:
		return
	var h: Dictionary = _take(_pool_missile)
	var area: Area3D = h.node
	var fwd: Vector3 = -user.global_transform.basis.z
	var p: Vector3 = user.global_position + fwd * 3.0 + Vector3.UP * 1.1
	area.scale = Vector3.ONE
	area.global_position = p
	area.rotation = Vector3.ZERO
	area.visible = true
	h.t = 0.0
	h.active = true
	h.user = user
	h.target = target
	h.vel = fwd * MISSILE_SPEED * 0.6
	_hazards.append(h)

func _update_missile(h: Dictionary, t: float, delta: float) -> void:
	if t > MISSILE_LIFE:
		_deactivate(h)
		return
	var area: Area3D = h.node
	var target: Variant = h.target
	if target == null or not is_instance_valid(target) or bool(target.get("has_finished")):
		target = _find_target(h.user)
		h.target = target
		if target == null:
			_deactivate(h)
			return
	# squared-distance impact test against every racer (no raycasts)
	for r in racers:
		if r == h.user or not is_instance_valid(r):
			continue
		var rc := r as RacerController
		if rc.has_finished:
			continue
		var d: Vector3 = rc.global_position - area.global_position
		d.y = 0.0
		if d.length_squared() < MISSILE_HIT_SQ:
			rc.apply_missile()
			_explode(area, h)
			return
	# homing: dir = dir.lerp(to_target, dt * 6.5).normalized()
	var vel: Vector3 = h.vel
	var to_t: Vector3 = (target.global_position + Vector3.UP * 0.9) - area.global_position
	if to_t.length_squared() > 0.0001:
		var dir: Vector3 = to_t.normalized()
		if vel.length_squared() > 0.01:
			dir = vel.normalized().lerp(dir, clampf(6.5 * delta, 0.0, 1.0)).normalized()
		vel = dir * MISSILE_SPEED
		h.vel = vel
	area.global_position += vel * delta
	var mesh: MeshInstance3D = h.mesh
	if vel.length_squared() > 0.01:
		var fwd: Vector3 = vel.normalized()
		var up: Vector3 = Vector3.UP
		if absf(fwd.dot(up)) > 0.98:
			up = Vector3.RIGHT
		area.look_at(area.global_position + fwd, up)
		mesh.rotation = Vector3(-PI * 0.5, 0.0, 0.0)

func _explode(area: Area3D, h: Dictionary) -> void:
	var fh: Dictionary = _take(_pool_flash)
	var flash: MeshInstance3D = fh.node
	flash.global_position = area.global_position
	flash.scale = Vector3.ONE
	flash.visible = true
	fh.t = 0.0
	fh.active = true
	_deactivate(h)
	_hazards.append(fh)

# --- helpers -----------------------------------------------------------
func _find_target(user) -> Variant:
	var best: Variant = null
	var best_gap: float = 1e18
	for r in racers:
		if r == user or not is_instance_valid(r):
			continue
		if bool(r.get("has_finished")):
			continue
		var gap: float = float(r.get("total_progress")) - float(user.get("total_progress"))
		if gap > 0.0 and gap < best_gap:
			best_gap = gap
			best = r
	if best != null:
		return best
	var best_d: float = 1e18
	for r in racers:
		if r == user or not is_instance_valid(r):
			continue
		var d: float = (r.global_position - user.global_position).length_squared()
		if d < best_d:
			best_d = d
			best = r
	return best

# --- per-frame update --------------------------------------------------
func _process(delta: float) -> void:
	if _warm_left > 0:
		_track_warmup()
		_warm_left -= 1
		if _warm_left <= 0 and _warmup != null:
			_warmup.visible = false
	if _hazards.is_empty():
		return
	var snapshot: Array[Dictionary] = _hazards.duplicate()
	for h in snapshot:
		if not is_instance_valid(h.node):
			_hazards.erase(h)
			continue
		var t: float = float(h.t) + delta
		h.t = t
		match int(h.type):
			Kind.OIL:
				if t > OIL_LIFE:
					_deactivate(h)
			Kind.EMP:
				_update_emp(h, t)
			Kind.MISSILE:
				_update_missile(h, t, delta)
			_:
				# explosion flash
				var n: Node = h.node
				if n is Node3D:
					var sc: float = 1.0 + t * 6.0
					(n as Node3D).scale = Vector3(sc, sc, sc)
				if t > 0.35:
					_deactivate(h)
