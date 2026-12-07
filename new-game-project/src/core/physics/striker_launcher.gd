class_name StrikerLauncher
extends RigidBody3D

## Emitted every frame while charging with oscillating power (20.0 to 100.0).
signal power_oscillating(power_percent: float)
## Emitted when player locks power and fires the striker.
signal striker_launched(power_percent: float)
## Emitted when aiming state resets or changes ("AIMING", "CHARGING", "FIRED").
signal launcher_state_changed(new_state: String)
signal billa_touched(billa: BillaPiece)
var can_control: bool = false

enum LaunchState { AIMING, CHARGING, FIRED }

@export_group("Power & Physics")
@export var min_power_percent: float = 20.0
@export var max_power_percent: float = 100.0
@export var min_launch_speed: float = 5.0
@export var max_launch_speed: float = 18.0
@export var oscillation_speed: float = 115.0
@export var aim_turn_speed: float = 1.8
@export var upward_loft: float = 0.05

@export_group("Aim Visuals")
@export var aim_dot_count: int = 12
@export var max_aim_distance: float = 8.0

var _state: LaunchState = LaunchState.AIMING
var _oscillation_time: float = 0.0
var _current_power_percent: float = 20.0
var _aim_angle_y: float = 0.0
var _spawn_transform: Transform3D
var _aim_dots: Array[MeshInstance3D] = []
var _visual_mesh: MeshInstance3D


func _ready() -> void:
	_spawn_transform = global_transform
	_visual_mesh = get_node_or_null("MeshInstance3D")
	contact_monitor = true
	max_contacts_reported = 4
	body_entered.connect(_on_body_entered)
	_create_aim_dots()
	launcher_state_changed.emit("AIMING")


func _process(delta: float) -> void:
	if not can_control:
		return
	if Input.is_action_just_pressed("action_primary"):
		reset_striker()
		return

	match _state:
		LaunchState.AIMING:
			_handle_aiming(delta)
			_update_aim_dots(0.45)
			if Input.is_action_just_pressed("power_charge"):
				_start_power_oscillation()

		LaunchState.CHARGING:
			_update_oscillation(delta)
			var norm_power: float = _current_power_percent / max_power_percent
			_update_aim_dots(norm_power)
			_animate_charge_pullback(norm_power)
			if Input.is_action_just_pressed("power_charge"):
				_fire_striker()

		LaunchState.FIRED:
			pass


func _handle_aiming(delta: float) -> void:
	var turn_input: float = Input.get_axis("move_left", "move_right")
	if absf(turn_input) > 0.05:
		_aim_angle_y -= turn_input * aim_turn_speed * delta
		rotation.y = _aim_angle_y


func _start_power_oscillation() -> void:
	_state = LaunchState.CHARGING
	_oscillation_time = 0.0
	_current_power_percent = min_power_percent
	launcher_state_changed.emit("CHARGING")


func _update_oscillation(delta: float) -> void:
	_oscillation_time += delta * oscillation_speed
	var span: float = max_power_percent - min_power_percent
	# Smooth 20 -> 100 -> 20 cricket-style oscillation
	_current_power_percent = min_power_percent + pingpong(_oscillation_time, span)
	power_oscillating.emit(_current_power_percent)


func _animate_charge_pullback(norm_power: float) -> void:
	if _visual_mesh == null:
		return
	# Pull visual mesh backward slightly and pulse scale with power
	_visual_mesh.position.z = lerpf(0.0, 0.25, norm_power)
	var pulse: float = 1.0 + (norm_power * 0.12)
	_visual_mesh.scale = Vector3(pulse, 1.0, pulse)


func _fire_striker() -> void:
	_state = LaunchState.FIRED
	_set_aim_dots_visible(false)
	if _visual_mesh != null:
		_visual_mesh.position = Vector3.ZERO
		_visual_mesh.scale = Vector3.ONE

	var t: float = (_current_power_percent - min_power_percent) / (
		max_power_percent - min_power_percent
	)
	var launch_speed: float = lerpf(min_launch_speed, max_launch_speed, t)
	var forward_dir: Vector3 = -global_transform.basis.z
	var launch_vector: Vector3 = (
		forward_dir + Vector3.UP * upward_loft
	).normalized()

	apply_central_impulse(launch_vector * launch_speed * mass)
	Input.start_joy_vibration(0, 0.35, 0.85 * t, 0.18)
	striker_launched.emit(_current_power_percent)
	launcher_state_changed.emit("FIRED")


## Resets striker back to throwing line for the next turn.
func reset_striker() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	global_transform = _spawn_transform
	rotation.y = _aim_angle_y
	_state = LaunchState.AIMING
	_current_power_percent = min_power_percent
	if _visual_mesh != null:
		_visual_mesh.position = Vector3.ZERO
		_visual_mesh.scale = Vector3.ONE
	_set_aim_dots_visible(true)
	launcher_state_changed.emit("AIMING")


func _create_aim_dots() -> void:
	var dot_mat := StandardMaterial3D.new()
	dot_mat.albedo_color = Color(1.0, 0.85, 0.1, 1.0)
	dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	for i: int in range(aim_dot_count):
		var dot := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.045
		sphere.height = 0.09
		dot.mesh = sphere
		dot.material_override = dot_mat
		add_child(dot)
		_aim_dots.append(dot)


func _update_aim_dots(power_ratio: float) -> void:
	var current_length: float = max_aim_distance * clampf(power_ratio, 0.25, 1.0)
	for i: int in range(_aim_dots.size()):
		var step: float = float(i + 1) / float(_aim_dots.size())
		# Local -Z is forward direction of the striker
		_aim_dots[i].position = Vector3(0.0, 0.05, -step * current_length)


func _set_aim_dots_visible(show_dots: bool) -> void:
	for dot: MeshInstance3D in _aim_dots:
		dot.visible = show_dots


func _on_body_entered(body: Node) -> void:
	var impact_speed: float = linear_velocity.length()
	if body is BillaPiece:
		billa_touched.emit(body)
	if body is RigidBody3D and impact_speed > 1.5:
		var rumble: float = clampf(impact_speed / max_launch_speed, 0.2, 1.0)
		Input.start_joy_vibration(0, rumble * 0.5, rumble, 0.22)
		
## Allows an AI bot to aim toward a target world position and launch with a given power (20-100).
func ai_aim_and_fire(target_world_pos: Vector3, desired_power_percent: float) -> void:
	can_control = false
	var flat_target := Vector3(target_world_pos.x, global_position.y, target_world_pos.z)
	look_at(flat_target, Vector3.UP)
	_aim_angle_y = rotation.y
	_current_power_percent = clampf(desired_power_percent, min_power_percent, max_power_percent)
	power_oscillating.emit(_current_power_percent)
	_fire_striker()
