class_name StrikerLauncher
extends RigidBody3D

## Emitted when the striker is launched with normalized power (0.0 to 1.0).
signal striker_launched(power_ratio: float)

@export_group("Launch Settings")
@export var min_launch_speed: float = 4.0
@export var max_launch_speed: float = 18.0
@export var charge_rate: float = 1.2
@export var aim_turn_speed: float = 1.8
@export var upward_loft: float = 0.08

var _current_charge: float = 0.0
var _is_charging: bool = false
var _has_launched: bool = false
var _aim_angle_y: float = 0.0
var _spawn_transform: Transform3D


func _ready() -> void:
	_spawn_transform = global_transform
	# Enable contact monitoring so we can trigger controller rumble on hit
	contact_monitor = true
	max_contacts_reported = 4
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	# Reset striker position with 'action_primary' (Controller A / Spacebar)
	if Input.is_action_just_pressed("action_primary"):
		reset_striker()
		return

	if _has_launched:
		return

	_handle_aiming(delta)
	_handle_power_charge(delta)


func _handle_aiming(delta: float) -> void:
	var turn_input: float = Input.get_axis("move_left", "move_right")
	if absf(turn_input) > 0.05:
		_aim_angle_y -= turn_input * aim_turn_speed * delta
		rotation.y = _aim_angle_y


func _handle_power_charge(delta: float) -> void:
	if Input.is_action_pressed("power_charge"):
		_is_charging = true
		# Ping-pong charge between 0.0 and 1.0 like classic sports games
		_current_charge = pingpong(
			_current_charge + charge_rate * delta, 1.0
		)
	elif _is_charging and Input.is_action_just_released("power_charge"):
		_fire_striker()


func _fire_striker() -> void:
	_is_charging = false
	_has_launched = true

	var launch_speed: float = lerpf(
		min_launch_speed, max_launch_speed, _current_charge
	)
	# Forward direction in Godot 3D is -Z
	var forward_dir: Vector3 = -global_transform.basis.z
	var launch_vector: Vector3 = (
		forward_dir + Vector3.UP * upward_loft
	).normalized()

	apply_central_impulse(launch_vector * launch_speed * mass)
	Input.start_joy_vibration(0, 0.3, 0.7 * _current_charge, 0.15)
	striker_launched.emit(_current_charge)


## Resets the striker back to the throwing line for the next shot.
func reset_striker() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	global_transform = _spawn_transform
	rotation.y = _aim_angle_y
	_current_charge = 0.0
	_is_charging = false
	_has_launched = false


func _on_body_entered(body: Node) -> void:
	# Vibrate controller proportional to impact speed when hitting Billa caps
	var impact_speed: float = linear_velocity.length()
	if body is RigidBody3D and impact_speed > 1.5:
		var rumble: float = clampf(impact_speed / max_launch_speed, 0.2, 1.0)
		Input.start_joy_vibration(0, rumble * 0.5, rumble, 0.2)
