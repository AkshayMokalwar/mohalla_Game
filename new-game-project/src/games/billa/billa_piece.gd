class_name BillaPiece
extends RigidBody3D

signal billa_clicked(billa: BillaPiece)

var billa_id: int = 0
var owner_player: int = 1
var is_nominated_target: bool = false

var _mesh: MeshInstance3D
var _glow_halo: MeshInstance3D
var _p1_mat: StandardMaterial3D
var _p2_mat: StandardMaterial3D
var _target_mat: StandardMaterial3D
var _pulse_time: float = 0.0


func _ready() -> void:
	_mesh = get_node_or_null("MeshInstance3D")
	input_ray_pickable = true

	# Crisp knockout physics so clean hits launch billas cleanly outside the circle
	mass = 0.12
	linear_damp = 1.1
	angular_damp = 2.5
	var phys_mat := PhysicsMaterial.new()
	phys_mat.friction = 0.22
	phys_mat.bounce = 0.48
	physics_material_override = phys_mat

	input_event.connect(_on_input_event)

	_p1_mat = StandardMaterial3D.new()
	_p1_mat.albedo_color = Color(0.15, 0.55, 1.0) # Player 1: Royal Blue

	_p2_mat = StandardMaterial3D.new()
	_p2_mat.albedo_color = Color(0.95, 0.72, 0.12) # Player 2 (AI): Vibrant Gold

	_target_mat = StandardMaterial3D.new()
	_target_mat.albedo_color = Color(1.0, 0.12, 0.08)
	_target_mat.emission_enabled = true
	_target_mat.emission = Color(1.0, 0.2, 0.05)
	_target_mat.emission_energy_multiplier = 2.2

	_create_glow_halo()
	_refresh_material()


func _process(delta: float) -> void:
	if is_nominated_target and _glow_halo != null:
		_pulse_time += delta * 5.0
		var scale_pulse: float = 1.0 + sin(_pulse_time) * 0.15
		_glow_halo.scale = Vector3(scale_pulse, 1.0, scale_pulse)
		_glow_halo.position.y = 0.08 + sin(_pulse_time) * 0.03


func _create_glow_halo() -> void:
	_glow_halo = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.22
	torus.outer_radius = 0.28
	_glow_halo.mesh = torus

	var halo_mat := StandardMaterial3D.new()
	halo_mat.albedo_color = Color(1.0, 0.25, 0.1, 0.9)
	halo_mat.emission_enabled = true
	halo_mat.emission = Color(1.0, 0.3, 0.05)
	halo_mat.emission_energy_multiplier = 2.8
	halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_halo.material_override = halo_mat
	_glow_halo.visible = false
	add_child(_glow_halo)


func set_owner_player(player_num: int) -> void:
	owner_player = player_num
	_refresh_material()


func set_nominated(nominated: bool) -> void:
	is_nominated_target = nominated
	if _glow_halo != null:
		_glow_halo.visible = nominated
	_refresh_material()


func _refresh_material() -> void:
	if _mesh == null:
		return
	if is_nominated_target:
		_mesh.material_override = _target_mat
	elif owner_player == 1:
		_mesh.material_override = _p1_mat
	else:
		_mesh.material_override = _p2_mat


func _on_input_event(
	_camera: Node, event: InputEvent, _pos: Vector3, _normal: Vector3, _shape_idx: int
) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		billa_clicked.emit(self)
