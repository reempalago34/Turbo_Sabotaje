extends CharacterBody3D
class_name RacerController
## CharacterBody3D arcade physics + Player/AI state + sabotage debuffs.

enum Kind { PLAYER, AI }

const GRAVITY: float = 24.0
## Root offset so the collision box (bottom at +0.30) rests exactly on a y=0
## road: cars are spawned/reset at ground level instead of dropped from the air.
const REST_HEIGHT: float = -0.30
## Off the road surface the top speed is capped below half of the max, so the
## car stays controllable and can always drive back onto the asphalt alone.
const OFFROAD_MULT: float = 0.45
const OFFROAD_EDGE: float = 12.5 # metres from the spline centreline (past the shoulder)

var kind: int = Kind.AI
var display_name: String = "Racer"
var car_idx: int = 0
var stats: CarData
var mesh_root: Node3D = null
## Fake contact shadow blob under the car (see CarBuilder). Faded out while
## the car is airborne so it never floats in mid-air.
var _shadow: MeshInstance3D = null
## The shadow material, kept so the opacity can be animated per car.
var _shadow_mat: ShaderMaterial = null
## Current shadow fade (1 = fully opaque, 0 = invisible).
var _shadow_alpha: float = 1.0
var _dust_particles: CPUParticles3D = null
var _spark_particles: CPUParticles3D = null
var _spark_cooldown: float = 0.0
## The two wheel MultiMeshes, cached so the roll does not walk the tree.
var _wheels: Array = []
## GLB-imported cars: one pivot Node3D per wheel (WHEEL_FL/FR/RL/RR), each
## holding the rim + tyre + brake meshes. Spun around their local X axis,
## which is the axle on every glTF car imported with +Y up. Kept separate
## from _wheels so the procedural MultiMesh path is untouched.
var _wheel_pivots: Array[Node3D] = []
## Wheel radius of an imported GLB car, measured from its own geometry, so
## the roll matches the tyre instead of CarBuilder.WHEEL_R.
var _wheel_radius: float = 0.0
var curve: Curve3D = null
var total_laps: int = 3
var sabotage: Node = null
var rng := RandomNumberGenerator.new()

var lap: int = 1
var u: float = 0.0
var last_u: float = 0.0
var total_progress: float = 0.0
var has_finished: bool = false
var finish_time: float = -1.0

var held_item: int = -1

var spin_timer: float = 0.0
var emp_timer: float = 0.0
var slow_timer: float = 0.0
var slow_mult: float = 1.0

var ai_skill: float = 1.0
var ai_lane: float = 0.0

var _item_cooldown: float = 4.0
var _off_track_time: float = 0.0
var _stuck_time: float = 0.0
var _last_offset: float = 0.0
var _last_lateral: float = 0.0
var _started: bool = false
## Accumulated wheel rotation (radians) so the wheels look like they roll.
var _wheel_angle: float = 0.0
## Smoothed player steering (see _smooth_steer).
var _steer_sm: float = 0.0
## Released by MainController when the pre-race countdown reaches zero.
var can_drive: bool = false

func configure(p_is_player: bool, p_car_idx: int, p_name: String, p_curve: Curve3D,
		p_laps: int, p_seed: int) -> void:
	kind = Kind.PLAYER if p_is_player else Kind.AI
	car_idx = p_car_idx
	display_name = p_name
	curve = p_curve
	total_laps = p_laps
	rng.seed = p_seed
	var cats: Array[CarData] = CarData.catalog()
	stats = cats[clampi(car_idx, 0, cats.size() - 1)]
	var difficulty: int = clampi(GameState.selected_difficulty, 0, 2)
	match difficulty:
		0:
			ai_skill = rng.randf_range(0.84, 0.91)
		1:
			ai_skill = rng.randf_range(0.955, 1.035)
		_:
			ai_skill = rng.randf_range(1.02, 1.10)
	ai_lane = rng.randf_range(-5.0, 5.0)
	_item_cooldown = rng.randf_range(1.0, 2.0) if not p_is_player else 0.0
	_started = true

## Attaches the procedural car mesh. It is parented to MeshAnchor instead of
## the body root: the collision box bottom sits at local y=0.30 (that is what
## REST_HEIGHT compensates), while the mesh origin is the wheel contact
## patch, so the wheels rest exactly on the asphalt.
func attach_mesh(mesh: Node3D) -> void:
	mesh_root = mesh
	var anchor: Node3D = get_node_or_null("MeshAnchor") as Node3D
	if anchor != null:
		anchor.add_child(mesh)
	else:
		add_child(mesh)
	_shadow = mesh.get_node_or_null("CarShadow") as MeshInstance3D
	if _shadow != null:
		_shadow_mat = _shadow.material_override as ShaderMaterial
		_shadow_alpha = 1.0
	_wheels.clear()
	_wheel_pivots.clear()
	_wheel_radius = 0.0
	for nm in ["WheelTires", "WheelRims"]:
		var mmi := mesh.get_node_or_null(nm) as MultiMeshInstance3D
		if mmi != null:
			_wheels.append(mmi)
	if _wheels.is_empty() and mesh != null:
		_collect_glb_wheels(mesh)
	_create_race_effects()

func _create_race_effects() -> void:
	_dust_particles = _make_particles("TireDust", Color(0.72, 0.61, 0.43, 0.32), 18, 0.7, false)
	_dust_particles.position = Vector3(0.0, 0.43, 1.55)
	var dust_process := ParticleProcessMaterial.new()
	dust_process.direction = Vector3(0.0, 0.32, 1.0)
	dust_process.spread = 28.0
	dust_process.initial_velocity_min = 0.35
	dust_process.initial_velocity_max = 1.25
	dust_process.gravity = Vector3(0.0, 0.9, 0.0)
	dust_process.scale_min = 0.45
	dust_process.scale_max = 1.15
	_dust_particles.process_material = dust_process
	add_child(_dust_particles)

	_spark_particles = _make_particles("CollisionSparks", Color(1.0, 0.62, 0.16, 0.96), 16, 0.32, true)
	var spark_process := ParticleProcessMaterial.new()
	spark_process.direction = Vector3(0.0, 1.0, 0.0)
	spark_process.spread = 155.0
	spark_process.initial_velocity_min = 5.0
	spark_process.initial_velocity_max = 11.0
	spark_process.gravity = Vector3(0.0, -10.0, 0.0)
	spark_process.scale_min = 0.2
	spark_process.scale_max = 0.45
	_spark_particles.process_material = spark_process
	add_child(_spark_particles)

func _make_particles(effect_name: String, color: Color, count: int, life: float,
		one_shot: bool) -> CPUParticles3D:
	var particles := CPUParticles3D.new()
	particles.name = effect_name
	particles.amount = count
	particles.lifetime = life
	particles.one_shot = one_shot
	particles.explosiveness = 1.0 if one_shot else 0.0
	particles.emitting = false
	particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var quad := QuadMesh.new()
	quad.size = Vector2(0.42, 0.42)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = color
	mat.emission_enabled = one_shot
	if one_shot:
		mat.emission = Color(1.0, 0.34, 0.05)
		mat.emission_energy_multiplier = 2.2
	quad.material = mat
	particles.mesh = quad
	return particles

## Imported GLB cars carry their wheels as meshes named WHEEL_FL_*, WHEEL_FR_*,
## WHEEL_RL_* and WHEEL_RR_*; tools/blender/convert_car.py writes those names,
## because an Empty pivot node would be flattened away by the glTF exporter.
## Each corner is re-parented under a pivot placed at the wheel centre so the
## whole corner -- rim, tyre and brake disc -- turns as one piece.
##
## The pivot spins around its local X axis, which is the axle for every car
## imported with +Y up and the nose towards -Z (the orientation the rest of
## the game assumes).
func _collect_glb_wheels(mesh: Node3D) -> void:
	var corners: Array[String] = ["FL", "FR", "RL", "RR"]
	var mesh_list: Array[MeshInstance3D] = []
	_walk_meshes(mesh, mesh_list)
	for tag in corners:
		var parts: Array[MeshInstance3D] = []
		for mi in mesh_list:
			if String(mi.name).begins_with("WHEEL_" + tag + "_"):
				parts.append(mi)
		if parts.is_empty():
			continue
		# world-space box of every part of this corner
		var box := AABB()
		var first := true
		for mi in parts:
			var b: AABB = mi.global_transform * mi.get_aabb()
			box = b if first else box.merge(b)
			first = false
		var centre: Vector3 = box.get_center()
		var pivot := Node3D.new()
		pivot.name = "WheelPivot" + tag
		mesh.add_child(pivot)
		pivot.global_position = centre
		for mi in parts:
			var keep: Transform3D = mi.global_transform
			mi.reparent(pivot, false)
			mi.global_transform = keep
		_wheel_pivots.append(pivot)
		# Radius from the corner's own box: half its height, which is the tyre
		# diameter. The biggest corner wins, so a car whose front and rear
		# tyres differ still rolls at the right speed for its big wheels.
		_wheel_radius = maxf(_wheel_radius, box.size.y * 0.5)


func _walk_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			if mi.mesh != null:
				out.append(mi)
		_walk_meshes(child, out)


## move_and_slide + refresh the contact shadow and the wheel rotation. The
## shadow fades out while the car is off the ground so it never hovers in
## mid-air, and the wheels roll with the forward speed.
func _move(delta: float) -> void:
	move_and_slide()
	_emit_collision_sparks()
	_update_shadow(delta)
	_roll_wheels(delta)

func _emit_collision_sparks() -> void:
	if _spark_particles == null or _spark_cooldown > 0.0:
		return
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		var other := collision.get_collider()
		if not other is RacerController or other == self:
			continue
		var relative_speed: float = velocity.distance_to((other as RacerController).velocity)
		if relative_speed < 4.0:
			continue
		_spark_particles.global_position = collision.get_position() + Vector3.UP * 0.18
		_spark_particles.restart()
		_spark_particles.emitting = true
		_spark_cooldown = 0.28
		return

## Fades the contact shadow in and out instead of toggling it, so a small
## bump does not make the blob blink. The shadow is anchored to the car, so
## hiding it instantly would also look wrong while the car is descending.
func _update_shadow(delta: float) -> void:
	if _shadow == null or not is_instance_valid(_shadow):
		return
	var target: float = 1.0 if is_on_floor() else 0.0
	# ~0.15 s to fade in, ~0.25 s to fade out
	var rate: float = 6.0 if target > _shadow_alpha else 4.0
	_shadow_alpha = move_toward(_shadow_alpha, target, delta * rate)
	if _shadow_mat != null:
		_shadow_mat.set_shader_parameter("opacity",
			_shadow_alpha * CarBuilder.SHADOW_OPACITY)
	# skip the draw call entirely once the blob is fully faded
	_shadow.visible = _shadow_alpha > 0.005

## Rolls the wheels proportionally to the forward speed. Only the component
## along the car's forward axis counts, so a drifting car does not spin its
## wheels sideways. The sign is negative because the car drives towards -Z,
## so a forward roll turns the wheel top towards -Z.
func _roll_wheels(delta: float) -> void:
	if _wheels.is_empty() and _wheel_pivots.is_empty():
		return
	var fwd: Vector3 = -global_transform.basis.z
	var fwd_speed: float = velocity.dot(fwd)
	var radius: float = _wheel_radius if _wheel_radius > 0.01 else CarBuilder.WHEEL_R
	var next: float = fposmod(_wheel_angle - fwd_speed * delta / radius, TAU)
	# a stopped car keeps the transforms it already has: writing 8 instance
	# transforms per car per physics frame is wasted work while parked.
	if absf(next - _wheel_angle) < 0.004:
		return
	_wheel_angle = next
	if not _wheels.is_empty():
		CarBuilder.spin_wheels(_wheels, _wheel_angle)
	for pivot in _wheel_pivots:
		if is_instance_valid(pivot):
			pivot.rotation.x = _wheel_angle

# --- debuffs -----------------------------------------------------------
func apply_oil() -> void:
	if has_finished:
		return
	spin_timer = maxf(spin_timer, 1.15 * (1.1 - stats.armor * 0.4))
	_apply_slow(0.55, spin_timer)

func apply_emp() -> void:
	if has_finished:
		return
	var d: float = 3.2 * (1.15 - stats.armor * 0.45)
	emp_timer = maxf(emp_timer, d)
	_apply_slow(0.68, d)

func apply_missile() -> void:
	if has_finished:
		return
	velocity.y = 9.5
	spin_timer = maxf(spin_timer, 1.4)
	_apply_slow(0.35, 1.4)

func _apply_slow(mult: float, dur: float) -> void:
	if dur >= slow_timer:
		slow_timer = dur
		slow_mult = mult

func _update_debuffs(delta: float) -> void:
	if spin_timer > 0.0:
		spin_timer = maxf(spin_timer - delta, 0.0)
		if spin_timer == 0.0 and mesh_root != null:
			mesh_root.rotation = Vector3.ZERO
	if emp_timer > 0.0:
		emp_timer = maxf(emp_timer - delta, 0.0)
	if slow_timer > 0.0:
		slow_timer = maxf(slow_timer - delta, 0.0)
		if slow_timer == 0.0:
			slow_mult = 1.0

# --- progress ----------------------------------------------------------
func _update_progress() -> void:
	if has_finished:
		return
	var L: float = curve.get_baked_length()
	if L <= 0.0:
		return
	var off: float = curve.get_closest_offset(global_position)
	_last_offset = off
	# lateral distance from the racing line (drives the off-road speed cap)
	var cp: Vector3 = curve.sample_baked(off, true)
	var dx: float = global_position.x - cp.x
	var dz: float = global_position.z - cp.z
	_last_lateral = sqrt(dx * dx + dz * dz)
	last_u = u
	u = clampf(off / L, 0.0, 1.0)
	if last_u > 0.85 and u < 0.15:
		lap += 1
		if lap > total_laps:
			has_finished = true
			total_progress = float(total_laps) + 1.0
			return
	elif last_u < 0.15 and u > 0.85:
		lap = maxi(lap - 1, 1)
	total_progress = float(lap - 1) + u

func reset_to_track() -> void:
	if curve == null or has_finished:
		return
	var L: float = curve.get_baked_length()
	var off: float = curve.get_closest_offset(global_position)
	var pos: Vector3 = curve.sample_baked(off, true)
	var tan := _tangent_at(off, L)
	global_position = pos + Vector3.UP * REST_HEIGHT
	global_rotation = Vector3(0.0, atan2(-tan.x, -tan.z), 0.0)
	velocity = Vector3.ZERO
	_steer_sm = 0.0
	spin_timer = 0.0
	emp_timer = 0.0
	slow_timer = 0.0
	slow_mult = 1.0
	if mesh_root != null:
		mesh_root.rotation = Vector3.ZERO

func _tangent_at(off: float, L: float) -> Vector3:
	var a: Vector3 = curve.sample_baked(fposmod(off - 1.0, L), true)
	var b: Vector3 = curve.sample_baked(fposmod(off + 1.0, L), true)
	var t: Vector3 = b - a
	t.y = 0.0
	if t.length_squared() < 0.0001:
		return Vector3(0.0, 0.0, -1.0)
	return t.normalized()

# --- physics -----------------------------------------------------------
func _physics_process(delta: float) -> void:
	if not _started or stats == null:
		return
	_spark_cooldown = maxf(_spark_cooldown - delta, 0.0)
	_update_debuffs(delta)
	if curve != null:
		_update_progress()
	if has_finished:
		_coast(delta)
		return

	var throttle: float = 0.0
	var steer: float = 0.0
	var drifting: bool = false

	if not can_drive:
		# pre-race countdown: hold the car in place, no throttle at all
		velocity.x = 0.0
		velocity.z = 0.0
		velocity.y -= GRAVITY * delta
		_move(delta)
		return

	if kind == Kind.PLAYER:
		throttle = Input.get_axis("move_back", "move_forward")
		steer = Input.get_axis("steer_right", "steer_left")
		drifting = Input.is_action_pressed("drift")
		steer = _smooth_steer(steer, delta)
		if sabotage != null and Input.is_action_just_pressed("use_item"):
			sabotage.call("use_item", self)
		if Input.is_action_just_pressed("reset_car"):
			reset_to_track()
			return
	else:
		var ai := _ai_control(delta)
		throttle = ai.x
		steer = ai.y
		drifting = ai.z > 0.5
		_ai_item_logic(delta)

	_drive(delta, throttle, steer, drifting)
	_unstick(delta)

## Safety net: a car wedged against scenery/another car (or knocked off the
## world) is teleported back to the racing line instead of staying stuck.
func _unstick(delta: float) -> void:
	if global_position.y < -50.0:
		reset_to_track()
		return
	if kind != Kind.AI:
		return
	if velocity.length() < 2.0:
		_stuck_time += delta
		if _stuck_time > 3.0:
			_stuck_time = 0.0
			reset_to_track()
	else:
		_stuck_time = 0.0

## Player steering sensitivity: raw keyboard input snaps to full lock in one
## frame, which feels twitchy. The smoothed value ramps toward the target, and
## both the deflection and the ramp speed depend on the value set in the
## Settings panel (0.5 = suave, 1.5 = nervioso). The AI feeds _drive() analog
## steers already, so only the player path goes through this.
func _smooth_steer(raw: float, delta: float) -> float:
	var sens: float = GameState.sens_mult()
	var rate: float = 4.0 + 3.0 * sens
	_steer_sm = move_toward(_steer_sm, raw * sens, rate * delta)
	return _steer_sm

func _drive(delta: float, throttle: float, steer: float, drifting: bool) -> void:
	var speed_factor: float = slow_mult if slow_timer > 0.0 else 1.0
	if emp_timer > 0.0:
		steer = -steer

	var skill: float = ai_skill if kind == Kind.AI else 1.0
	var max_spd: float = stats.max_speed * speed_factor * skill
	# off the asphalt: less than half of the max so the car can still move and
	# drive itself back onto the road instead of getting stuck at zero
	if _last_lateral > OFFROAD_EDGE:
		max_spd = minf(max_spd, stats.max_speed * OFFROAD_MULT)

	var target: float = 0.0
	if throttle > 0.0:
		target = max_spd * throttle
	elif throttle < 0.0:
		target = -stats.max_speed * 0.3 * absf(throttle)

	var fwd: Vector3 = -global_transform.basis.z
	var right: Vector3 = global_transform.basis.x
	var fwd_speed: float = velocity.dot(fwd)
	if _dust_particles != null:
		var on_loose_surface: bool = _last_lateral > 8.0 and absf(fwd_speed) > 3.0
		var tire_smoke: bool = drifting and absf(fwd_speed) > 14.0
		_dust_particles.emitting = on_loose_surface or tire_smoke

	if target > 0.0:
		fwd_speed = move_toward(fwd_speed, target, stats.accel * speed_factor * delta)
	elif target < 0.0:
		fwd_speed = move_toward(fwd_speed, target, stats.accel * delta)
	else:
		fwd_speed = move_toward(fwd_speed, 0.0, 17.0 * delta)

	var lat: float = velocity.dot(right)
	var grip: float = 3.0 if drifting else 11.0
	lat = lerpf(lat, 0.0, clampf(grip * delta, 0.0, 1.0))
	velocity = fwd * fwd_speed + right * lat
	velocity.y -= GRAVITY * delta

	var sign_dir: float = 1.0 if fwd_speed >= 0.0 else -1.0
	var authority: float = clampf(absf(fwd_speed) / maxf(stats.max_speed * 0.45, 1.0), 0.3, 1.0)
	var rate: float = stats.turn * authority * (1.30 if drifting else 1.0)
	if spin_timer > 0.0:
		rate *= 0.2
		rotate_y(sign_dir * delta * 9.5)
		if mesh_root != null:
			mesh_root.rotation.y = fmod(mesh_root.rotation.y + delta * 14.0, TAU)
	rotate_y(steer * rate * delta * sign_dir)
	_move(delta)

func _coast(delta: float) -> void:
	var fwd: Vector3 = -global_transform.basis.z
	var right: Vector3 = global_transform.basis.x
	var fwd_speed: float = velocity.dot(fwd)
	fwd_speed = move_toward(fwd_speed, stats.max_speed * 0.35, 6.0 * delta)
	var lat: float = velocity.dot(right)
	lat = lerpf(lat, 0.0, clampf(9.0 * delta, 0.0, 1.0))
	velocity = fwd * fwd_speed + right * lat
	velocity.y -= GRAVITY * delta
	_move(delta)

# --- AI ----------------------------------------------------------------
func _ai_control(delta: float) -> Vector3:
	if curve == null:
		return Vector3(1.0, 0.0, 0.0)
	var L: float = curve.get_baked_length()
	var off: float = _last_offset
	var speed: float = velocity.length()
	var look: float = 14.0 + speed * 0.45

	var target_off: float = fposmod(off + look, L)
	var target: Vector3 = curve.sample_baked(target_off, true)
	var lane_dir: Vector3 = _tangent_at(target_off, L).cross(Vector3.UP).normalized()
	target += lane_dir * ai_lane

	var center: Vector3 = curve.sample_baked(off, true)
	var radial: Vector3 = global_position - center
	radial.y = 0.0
	var lateral: float = radial.length()

	var throttle: float = 1.0
	var steer: float = 0.0
	var to_t: Vector3 = target - global_position
	to_t.y = 0.0
	if to_t.length_squared() > 0.01:
		var dir: Vector3 = to_t.normalized()
		var fwd: Vector3 = -global_transform.basis.z
		steer = clampf(fwd.cross(dir).y * 3.2, -1.0, 1.0)
		# ease off for sharp corners ahead
		var t_now: Vector3 = curve.sample_baked(fposmod(off + 4.0, L), true)
		var t_far: Vector3 = curve.sample_baked(fposmod(off + 30.0, L), true)
		var d0: Vector3 = curve.sample_baked(fposmod(off + 22.0, L), true) - t_now
		var d1: Vector3 = curve.sample_baked(fposmod(off + 46.0, L), true) - t_far
		if d0.length_squared() > 0.01 and d1.length_squared() > 0.01:
			var ang: float = d0.normalized().angle_to(d1.normalized())
			throttle = 1.0 - clampf(ang / 1.1, 0.0, 1.0) * 0.5
	throttle *= lerp(1.0, ai_skill, 0.35)

	# --- hard safety net: never leave the racing ribbon ---------------
	if lateral > 7.0:
		var back: Vector3 = -radial.normalized()
		var fwd2: Vector3 = -global_transform.basis.z
		steer = clampf(fwd2.cross(back).y * 4.5, -1.0, 1.0)
		throttle = maxf(throttle, 0.8)
	if lateral > 13.0:
		_off_track_time += delta
		if _off_track_time > 1.0:
			_off_track_time = 0.0
			reset_to_track()
	else:
		_off_track_time = 0.0

	var drift: float = 1.0 if (absf(steer) > 0.75 and speed > stats.max_speed * 0.6) else 0.0
	return Vector3(throttle, steer, drift)

func _ai_item_logic(delta: float) -> void:
	if held_item < 0 or sabotage == null:
		return
	_item_cooldown -= delta
	if _item_cooldown > 0.0:
		return
	var difficulty: int = clampi(GameState.selected_difficulty, 0, 2)
	match difficulty:
		0:
			_item_cooldown = rng.randf_range(5.0, 8.0)
		1:
			_item_cooldown = rng.randf_range(3.0, 5.0)
		_:
			_item_cooldown = rng.randf_range(1.6, 3.2)
	sabotage.call("use_item", self)
