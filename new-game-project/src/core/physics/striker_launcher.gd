class_name StrikerLauncher
extends RigidBody3D

signal power_oscillating(power_percent: float)
signal striker_launched(power_percent: float)
signal launcher_state_changed(new_state: String)
signal billa_touched(billa: BillaPiece)
signal striker_landed_impact(impact_pos: Vector3, power_percent: float)

enum LaunchState { AIMING, CHARGING, FIRED }

@export_group("Ballistic V-Bounce Physics")
@export var min_power_percent: float = 20.0
@export var max_power_percent: float = 100.0
@export var oscillation_speed: float = 105.0
@export var cursor_move_speed: float = 1.65
@export var base_flight_time: float = 0.50
@export var spin_swing_factor: float = 0.05
@export var skim_hit_radius: float = 0.38
@export var knockout_punch_force: float = 3.5

@export_group("V-Trajectory Visuals")
@export var primary_arc_dots: int = 14
@export var bounce_leg_dots: int = 6

var can_control: bool = false
var _state: LaunchState = LaunchState.AIMING
var _oscillation_time: float = 0.0
var _current_power_percent: float = 20.0
var _spawn_pos: Vector3
var _spawn_rot_y: float = 0.0
var _has_bounced_once: bool = false

var _target_ground_pos: Vector3 = Vector3.ZERO
var _default_target_center: Vector3 = Vector3.ZERO
var _priority_target_node: Node3D = null

var _landing_cursor: MeshInstance3D
var _center_beacon: MeshInstance3D
var _cursor_ready_mat: StandardMaterial3D
var _cursor_locked_mat: StandardMaterial3D
var _arc_dots: Array[MeshInstance3D] = []
var _bounce_dots: Array[MeshInstance3D] = []

var _visual_mesh: MeshInstance3D
var _strap_mesh_left: MeshInstance3D
var _strap_mesh_right: MeshInstance3D
var _p1_mat: StandardMaterial3D
var _ai_mat: StandardMaterial3D
var _p1_strap_mat: StandardMaterial3D
var _ai_strap_mat: StandardMaterial3D

var _dust_trail: CPUParticles3D
var _impact_burst: CPUParticles3D


func _ready() -> void:
	global_position.y = maxf(global_position.y, 0.06)
	_spawn_pos = global_position
	_spawn_rot_y = rotation.y
	_target_ground_pos = _spawn_pos + Vector3(0.0, 0.0, -5.0)
	_default_target_center = _target_ground_pos

	mass = 0.35
	linear_damp = 0.0
	angular_damp = 1.8
	axis_lock_angular_x = true
	axis_lock_angular_z = true
	continuous_cd = true

	var rubber_mat := PhysicsMaterial.new()
	rubber_mat.friction = 0.35
	rubber_mat.bounce = 0.45
	physics_material_override = rubber_mat

	_visual_mesh = get_node_or_null("MeshInstance3D")
	_p1_mat = StandardMaterial3D.new()
	_p1_mat.albedo_color = Color(0.92, 0.94, 0.96) # White rubber sole
	_p1_mat.roughness = 0.78

	_ai_mat = StandardMaterial3D.new()
	_ai_mat.albedo_color = Color(0.22, 0.22, 0.25) # Dark charcoal sole
	_ai_mat.roughness = 0.78

	_build_hawai_chappal_mesh()
	set_active_player_style(1)

	contact_monitor = true
	max_contacts_reported = 8
	body_entered.connect(_on_body_entered)
	_create_v_trajectory_visuals()
	_create_dust_and_impact_particles()
	launcher_state_changed.emit("AIMING")


func _build_hawai_chappal_mesh() -> void:
	if _visual_mesh == null:
		return
	var sole := CapsuleMesh.new()
	sole.radius = 0.14
	sole.height = 0.56
	_visual_mesh.mesh = sole
	_visual_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)

	_p1_strap_mat = StandardMaterial3D.new()
	_p1_strap_mat.albedo_color = Color(0.08, 0.45, 0.95) # Classic Blue Hawai Strap
	_p1_strap_mat.roughness = 0.65

	_ai_strap_mat = StandardMaterial3D.new()
	_ai_strap_mat.albedo_color = Color(0.92, 0.18, 0.22) # Red Hawai Strap for AI Bot
	_ai_strap_mat.roughness = 0.65

	var strap_box := BoxMesh.new()
	strap_box.size = Vector3(0.032, 0.025, 0.22)

	_strap_mesh_left = MeshInstance3D.new()
	_strap_mesh_left.mesh = strap_box
	_strap_mesh_left.position = Vector3(-0.055, 0.035, 0.02)
	_strap_mesh_left.rotation_degrees = Vector3(12.0, -24.0, 0.0)
	add_child(_strap_mesh_left)

	_strap_mesh_right = MeshInstance3D.new()
	_strap_mesh_right.mesh = strap_box
	_strap_mesh_right.position = Vector3(0.055, 0.035, 0.02)
	_strap_mesh_right.rotation_degrees = Vector3(12.0, 24.0, 0.0)
	add_child(_strap_mesh_right)


func set_active_player_style(player_num: int) -> void:
	if _visual_mesh != null:
		_visual_mesh.material_override = _p1_mat if player_num == 1 else _ai_mat
	var strap_mat: StandardMaterial3D = _p1_strap_mat if player_num == 1 else _ai_strap_mat
	if _strap_mesh_left != null:
		_strap_mesh_left.material_override = strap_mat
	if _strap_mesh_right != null:
		_strap_mesh_right.material_override = strap_mat


func set_default_aim_center(center_world_pos: Vector3) -> void:
	_default_target_center = Vector3(center_world_pos.x, 0.03, center_world_pos.z)
	_target_ground_pos = _default_target_center


func set_priority_target(target_node: Node3D) -> void:
	_priority_target_node = target_node


func _process(delta: float) -> void:
	if _dust_trail != null:
		_dust_trail.emitting = (
			_state == LaunchState.FIRED
			and _has_bounced_once
			and linear_velocity.length() > 0.7
		)

	if not can_control:
		return

	match _state:
		LaunchState.AIMING:
			_handle_fine_cursor_move(delta)
			_update_v_trajectory_dots(0.65)
			if Input.is_action_just_pressed("power_charge"):
				_start_power_oscillation()

		LaunchState.CHARGING:
			_update_oscillation(delta)
			var norm_power: float = _current_power_percent / max_power_percent
			_update_v_trajectory_dots(norm_power)
			_animate_charge_pullback(norm_power)
			if Input.is_action_just_pressed("power_charge"):
				_throw_ballistic_striker()

		LaunchState.FIRED:
			pass


func _handle_fine_cursor_move(delta: float) -> void:
	var move_x: float = Input.get_axis("move_left", "move_right")
	var move_z: float = 0.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move_z -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move_z += 1.0

	var speed_mult: float = 0.45 if Input.is_key_pressed(KEY_SHIFT) else 1.0

	if absf(move_x) > 0.05 or absf(move_z) > 0.05:
		_target_ground_pos.x += move_x * cursor_move_speed * speed_mult * delta
		_target_ground_pos.z += move_z * cursor_move_speed * speed_mult * delta
		_target_ground_pos.x = clampf(
			_target_ground_pos.x, _default_target_center.x - 3.2, _default_target_center.x + 3.2
		)
		_target_ground_pos.z = clampf(
			_target_ground_pos.z, _default_target_center.z - 3.2, _default_target_center.z + 3.2
		)

	if is_instance_valid(_priority_target_node) and _landing_cursor != null:
		var flat_dist: float = Vector2(
			_target_ground_pos.x - _priority_target_node.global_position.x,
			_target_ground_pos.z - _priority_target_node.global_position.z
		).length()
		var is_locked_on: bool = flat_dist <= skim_hit_radius
		_landing_cursor.material_override = (
			_cursor_locked_mat if is_locked_on else _cursor_ready_mat
		)
		_center_beacon.material_override = (
			_cursor_locked_mat if is_locked_on else _cursor_ready_mat
		)

	var dx: float = _target_ground_pos.x - global_position.x
	var dz: float = _target_ground_pos.z - global_position.z
	rotation = Vector3(0.0, atan2(-dx, -dz), 0.0)


func _start_power_oscillation() -> void:
	_state = LaunchState.CHARGING
	_oscillation_time = 0.0
	_current_power_percent = min_power_percent
	launcher_state_changed.emit("CHARGING")


func _update_oscillation(delta: float) -> void:
	_oscillation_time += delta * oscillation_speed
	var span: float = max_power_percent - min_power_percent
	_current_power_percent = min_power_percent + pingpong(_oscillation_time, span)
	power_oscillating.emit(_current_power_percent)


func _animate_charge_pullback(norm_power: float) -> void:
	if _visual_mesh == null:
		return
	_visual_mesh.position.y = lerpf(0.0, 0.2, norm_power)
	_visual_mesh.position.z = lerpf(0.0, 0.24, norm_power)


func _throw_ballistic_striker() -> void:
	_state = LaunchState.FIRED
	_has_bounced_once = false
	linear_damp = 0.0
	_set_aim_visuals_visible(false)
	if _visual_mesh != null:
		_visual_mesh.position = Vector3.ZERO
		_visual_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		_visual_mesh.scale = Vector3.ONE

	var displacement := Vector3(
		_target_ground_pos.x - global_position.x,
		0.0,
		_target_ground_pos.z - global_position.z
	)

	var power_t: float = (_current_power_percent - 20.0) / 80.0
	var flight_t: float = lerpf(base_flight_time * 1.1, base_flight_time * 0.78, power_t)
	var gravity: float = (
		float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)) * gravity_scale
	)

	var vx: float = displacement.x / flight_t
	var vz: float = displacement.z / flight_t
	var vy: float = 0.5 * gravity * flight_t

	linear_velocity = Vector3(vx, vy, vz)
	apply_torque_impulse(Vector3(0.0, lerpf(8.0, 20.0, power_t), 0.0))

	Input.start_joy_vibration(0, 0.35, 0.85 * power_t, 0.18)
	striker_launched.emit(_current_power_percent)
	launcher_state_changed.emit("FIRED")


func reset_striker() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	linear_damp = 0.0
	global_position = Vector3(_spawn_pos.x, maxf(_spawn_pos.y, 0.06), _spawn_pos.z)
	rotation = Vector3(0.0, _spawn_rot_y, 0.0)
	_target_ground_pos = _default_target_center
	_state = LaunchState.AIMING
	_has_bounced_once = false
	_current_power_percent = min_power_percent
	if _visual_mesh != null:
		_visual_mesh.position = Vector3.ZERO
		_visual_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		_visual_mesh.scale = Vector3.ONE
	_set_aim_visuals_visible(true)
	launcher_state_changed.emit("AIMING")


func ai_aim_and_fire(target_world_pos: Vector3, desired_power_percent: float) -> void:
	can_control = false
	var jitter := Vector3(randf_range(-0.18, 0.18), 0.0, randf_range(-0.18, 0.18))
	_target_ground_pos = Vector3(
		target_world_pos.x + jitter.x, 0.03, target_world_pos.z + jitter.z
	)
	_current_power_percent = clampf(desired_power_percent, min_power_percent, max_power_percent)
	power_oscillating.emit(_current_power_percent)
	_throw_ballistic_striker()


func _create_v_trajectory_visuals() -> void:
	_cursor_ready_mat = StandardMaterial3D.new()
	_cursor_ready_mat.albedo_color = Color(0.1, 1.0, 0.35, 1.0)
	_cursor_ready_mat.emission_enabled = true
	_cursor_ready_mat.emission = Color(0.1, 1.0, 0.35)
	_cursor_ready_mat.emission_energy_multiplier = 2.4
	_cursor_ready_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_cursor_locked_mat = StandardMaterial3D.new()
	_cursor_locked_mat.albedo_color = Color(0.15, 0.95, 1.0, 1.0)
	_cursor_locked_mat.emission_enabled = true
	_cursor_locked_mat.emission = Color(0.2, 1.0, 1.0)
	_cursor_locked_mat.emission_energy_multiplier = 3.5
	_cursor_locked_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_landing_cursor = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.22
	torus.outer_radius = 0.29
	_landing_cursor.mesh = torus
	_landing_cursor.material_override = _cursor_ready_mat
	_landing_cursor.top_level = true
	add_child(_landing_cursor)

	_center_beacon = MeshInstance3D.new()
	var pin_cyl := CylinderMesh.new()
	pin_cyl.top_radius = 0.055
	pin_cyl.bottom_radius = 0.055
	pin_cyl.height = 0.02
	_center_beacon.mesh = pin_cyl
	_center_beacon.material_override = _cursor_ready_mat
	_center_beacon.top_level = true
	add_child(_center_beacon)

	var arc_mat := StandardMaterial3D.new()
	arc_mat.albedo_color = Color(1.0, 0.9, 0.15, 1.0)
	arc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	for i: int in range(primary_arc_dots):
		var dot := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.036
		sphere.height = 0.072
		dot.mesh = sphere
		dot.material_override = arc_mat
		dot.top_level = true
		add_child(dot)
		_arc_dots.append(dot)

	var bounce_mat := StandardMaterial3D.new()
	bounce_mat.albedo_color = Color(0.15, 0.95, 1.0, 1.0)
	bounce_mat.emission_enabled = true
	bounce_mat.emission = Color(0.1, 0.85, 1.0)
	bounce_mat.emission_energy_multiplier = 1.6
	bounce_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	for j: int in range(bounce_leg_dots):
		var b_dot := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.032
		sphere.height = 0.064
		b_dot.mesh = sphere
		b_dot.material_override = bounce_mat
		b_dot.top_level = true
		add_child(b_dot)
		_bounce_dots.append(b_dot)


func _update_v_trajectory_dots(power_ratio: float) -> void:
	var tappa_pos := Vector3(_target_ground_pos.x, 0.04, _target_ground_pos.z)
	if _landing_cursor != null:
		_landing_cursor.global_position = tappa_pos
	if _center_beacon != null:
		_center_beacon.global_position = tappa_pos

	var start_pos: Vector3 = global_position
	var peak_h: float = lerpf(1.25, 0.85, clampf((power_ratio - 0.2) / 0.8, 0.0, 1.0))

	for i: int in range(_arc_dots.size()):
		var t: float = float(i + 1) / float(_arc_dots.size())
		var pos: Vector3 = start_pos.lerp(tappa_pos, t)
		pos.y = start_pos.y + (4.0 * peak_h * t * (1.0 - t))
		_arc_dots[i].global_position = pos

	var throw_dir: Vector3 = (tappa_pos - start_pos)
	throw_dir.y = 0.0
	var forward_dir: Vector3 = throw_dir.normalized()
	var side_spin_dir := Vector3(-forward_dir.z, 0.0, forward_dir.x) * spin_swing_factor
	var bounce_length: float = lerpf(0.65, 1.45, clampf((power_ratio - 0.2) / 80.0, 0.0, 1.0))
	var bounce_end: Vector3 = tappa_pos + (forward_dir + side_spin_dir).normalized() * bounce_length
	var bounce_peak_h: float = peak_h * 0.32

	for j: int in range(_bounce_dots.size()):
		var bt: float = float(j + 1) / float(_bounce_dots.size())
		var b_pos: Vector3 = tappa_pos.lerp(bounce_end, bt)
		b_pos.y = 0.04 + (4.0 * bounce_peak_h * bt * (1.0 - bt))
		_bounce_dots[j].global_position = b_pos


func _set_aim_visuals_visible(show_visuals: bool) -> void:
	if _landing_cursor != null:
		_landing_cursor.visible = show_visuals
	if _center_beacon != null:
		_center_beacon.visible = show_visuals
	for dot: MeshInstance3D in _arc_dots:
		dot.visible = show_visuals
	for b_dot: MeshInstance3D in _bounce_dots:
		b_dot.visible = show_visuals


func _create_dust_and_impact_particles() -> void:
	_dust_trail = CPUParticles3D.new()
	_dust_trail.amount = 36
	_dust_trail.lifetime = 0.55
	_dust_trail.emitting = false
	_dust_trail.local_coords = false
	_dust_trail.direction = Vector3(0.0, 1.0, 0.0)
	_dust_trail.spread = 50.0
	_dust_trail.gravity = Vector3(0.0, -2.5, 0.0)
	_dust_trail.initial_velocity_min = 0.6
	_dust_trail.initial_velocity_max = 1.6
	_dust_trail.scale_amount_min = 0.08
	_dust_trail.scale_amount_max = 0.22

	var puff_mesh := SphereMesh.new()
	puff_mesh.radius = 0.09
	puff_mesh.height = 0.18
	var puff_mat := StandardMaterial3D.new()
	puff_mat.albedo_color = Color(0.84, 0.72, 0.54, 0.52)
	puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff_mesh.material = puff_mat
	_dust_trail.mesh = puff_mesh
	add_child(_dust_trail)

	_impact_burst = CPUParticles3D.new()
	_impact_burst.amount = 48
	_impact_burst.lifetime = 0.75
	_impact_burst.one_shot = true
	_impact_burst.explosiveness = 0.92
	_impact_burst.emitting = false
	_impact_burst.local_coords = false
	_impact_burst.direction = Vector3(0.0, 0.65, -1.0)
	_impact_burst.spread = 75.0
	_impact_burst.gravity = Vector3(0.0, -4.0, 0.0)
	_impact_burst.initial_velocity_min = 1.9
	_impact_burst.initial_velocity_max = 4.4
	_impact_burst.scale_amount_min = 0.09
	_impact_burst.scale_amount_max = 0.26
	_impact_burst.mesh = puff_mesh
	add_child(_impact_burst)


func _on_body_entered(body: Node) -> void:
	var impact_speed: float = linear_velocity.length()

	if _state == LaunchState.FIRED and not _has_bounced_once and not (body is BillaPiece):
		_has_bounced_once = true
		linear_damp = 2.6
		if _impact_burst != null:
			_impact_burst.global_position = global_position
			_impact_burst.restart()
		striker_landed_impact.emit(global_position, _current_power_percent)
		_apply_tappa_skim_assist()

	if body is BillaPiece:
		billa_touched.emit(body)
		_launch_billa_on_hit(body)

	if body is RigidBody3D and impact_speed > 1.2:
		var rumble: float = clampf(impact_speed / 12.0, 0.25, 1.0)
		Input.start_joy_vibration(0, rumble * 0.5, rumble, 0.22)


func _apply_tappa_skim_assist() -> void:
	var space_state := get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = skim_hit_radius
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, global_position)
	var hits: Array[Dictionary] = space_state.intersect_shape(query, 4)
	for hit: Dictionary in hits:
		var collider: Object = hit.get("collider")
		if collider is BillaPiece:
			billa_touched.emit(collider)
			_launch_billa_on_hit(collider)
			break


func _launch_billa_on_hit(billa: BillaPiece) -> void:
	if billa.has_method("trigger_hit_flash"):
		billa.trigger_hit_flash()
	var power_t: float = clampf((_current_power_percent - 20.0) / 80.0, 0.1, 1.0)
	var push_dir: Vector3 = (billa.global_position - _spawn_pos)
	push_dir.y = 0.0
	push_dir = push_dir.normalized()
	var punch_impulse: Vector3 = (
		(push_dir + Vector3.UP * 0.26).normalized()
		* lerpf(1.2, knockout_punch_force, power_t)
	)
	billa.apply_central_impulse(punch_impulse)
