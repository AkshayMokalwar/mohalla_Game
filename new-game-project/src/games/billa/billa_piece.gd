class_name BillaPiece
extends RigidBody3D

signal billa_clicked(billa: BillaPiece)

var billa_id: int = 0
var is_nominated_target: bool = false
var _mesh: MeshInstance3D
var _default_mat: StandardMaterial3D
var _target_mat: StandardMaterial3D


func _ready() -> void:
	_mesh = get_node_or_null("MeshInstance3D")
	input_ray_pickable = true
	input_event.connect(_on_input_event)

	_default_mat = StandardMaterial3D.new()
	_default_mat.albedo_color = Color(0.2, 0.55, 0.95) # Classic Blue Cap

	_target_mat = StandardMaterial3D.new()
	_target_mat.albedo_color = Color(1.0, 0.25, 0.15) # Glowing Red Target
	_target_mat.emission_enabled = true
	_target_mat.emission = Color(0.9, 0.15, 0.1)
	_target_mat.emission_energy_multiplier = 0.6

	set_nominated(false)


func set_nominated(nominated: bool) -> void:
	is_nominated_target = nominated
	if _mesh != null:
		_mesh.material_override = _target_mat if nominated else _default_mat


func _on_input_event(
	_camera: Node, event: InputEvent, _pos: Vector3, _normal: Vector3, _shape_idx: int
) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		billa_clicked.emit(self)
