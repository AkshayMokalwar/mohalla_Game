class_name BillaMatchManager
extends Node

enum MatchState {
	SETUP_STAKE,
	NOMINATE_TARGET,
	PLAYER_SHOOT,
	AI_THINKING,
	SIMULATING_SHOT,
	GAME_OVER
}

@export var billa_scene: PackedScene
@export var striker_path: NodePath
@export var chalk_zone_path: NodePath
@export var camera_path: NodePath
@export var circle_radius: float = 2.0
@export var max_turns_per_player: int = 3
@export var vs_ai_bot: bool = true

var _state: MatchState = MatchState.SETUP_STAKE
var _striker: StrikerLauncher
var _chalk_zone: Area3D
var _camera: Camera3D
var _default_cam_pos: Vector3
var _default_cam_rot: Vector3

var _active_billas: Array[BillaPiece] = []
var _pebbles: Array[RigidBody3D] = []
var _nominated_target: BillaPiece = null
var _hover_index: int = 0

var _stake_per_player: int = 5
var _current_striker_player: int = 1
var _turns_used: Dictionary = {1: 0, 2: 0}
var _matches_won: Dictionary = {1: 0, 2: 0}
var _settle_timer: float = 0.0
var _shot_elapsed_timer: float = 0.0
var _ai_timer: float = 0.0

var _hud_layer: CanvasLayer
var _banner_label: Label
var _sub_banner_label: Label
var _scoreboard_label: Label
var _setup_panel: PanelContainer
var _end_panel: PanelContainer


func _ready() -> void:
	_striker = get_node(striker_path) as StrikerLauncher
	_chalk_zone = get_node(chalk_zone_path) as Area3D
	_camera = get_node_or_null(camera_path) as Camera3D
	if _camera != null:
		_default_cam_pos = _camera.global_position
		_default_cam_rot = _camera.global_rotation

	_striker.striker_launched.connect(_on_striker_launched)
	_striker.striker_landed_impact.connect(_on_striker_landed_impact)
	_striker.set_default_aim_center(_get_circle_center())

	_setup_lighting_and_atmosphere()
	_apply_procedural_soil_pbr_to_ground()
	_build_mohalla_pebbles_and_walls()
	_build_yellow_black_arena_markings()
	_build_match_hud()
	_enter_setup_state()


func _get_circle_center() -> Vector3:
	return Vector3(_chalk_zone.global_position.x, 0.0, _chalk_zone.global_position.z)


func _setup_lighting_and_atmosphere() -> void:
	var root_scene: Node = get_parent()

	# Warm golden-hour sunlight with real-time shadows
	var sun := root_scene.get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	if sun == null:
		sun = DirectionalLight3D.new()
		sun.name = "DirectionalLight3D"
		root_scene.add_child.call_deferred(sun)

	sun.light_color = Color(1.0, 0.93, 0.80)
	sun.light_energy = 1.45
	sun.shadow_enabled = true
	#sun.shadow_bias = 0.02
	#sun.shadow_normal_bias = 1.2
	sun.shadow_bias = 0.005
	sun.shadow_normal_bias = 0.25
	sun.directional_shadow_max_distance = 35.0
	sun.rotation_degrees = Vector3(-48.0, 32.0, 0.0)

	if root_scene.get_node_or_null("MohallaEnvironment") != null:
		return

	var env_node := WorldEnvironment.new()
	env_node.name = "MohallaEnvironment"
	var env := Environment.new()

	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.24, 0.52, 0.86)
	sky_mat.sky_horizon_color = Color(0.84, 0.78, 0.68)
	sky_mat.ground_bottom_color = Color(0.32, 0.20, 0.12)
	sky_mat.ground_horizon_color = Color(0.75, 0.64, 0.50)
	sky_mat.sun_angle_max = 28.0
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = true
	env.ssao_radius = 0.45
	env.ssao_intensity = 1.4

	env.fog_enabled = true
	env.fog_light_color = Color(0.86, 0.76, 0.62)
	env.fog_density = 0.006

	env_node.environment = env
	root_scene.add_child.call_deferred(env_node)


func _apply_procedural_soil_pbr_to_ground() -> void:
	var ground_node: Node = get_parent().get_node_or_null("Ground")
	if ground_node == null:
		return

	var ground_mesh_inst: MeshInstance3D = null
	if ground_node is MeshInstance3D:
		ground_mesh_inst = ground_node as MeshInstance3D
	else:
		ground_mesh_inst = ground_node.get_node_or_null("MeshInstance3D") as MeshInstance3D

	if ground_mesh_inst == null:
		return

	# Procedural dirt + sand noise albedo texture (replaces flat brown/tan circles)
	var color_noise := FastNoiseLite.new()
	color_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	color_noise.seed = 42
	color_noise.frequency = 0.045
	color_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	color_noise.fractal_octaves = 4

	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.35, 0.70, 1.0])
	gradient.colors = PackedColorArray([
		Color(0.34, 0.19, 0.10),
		Color(0.48, 0.29, 0.16),
		Color(0.62, 0.44, 0.27),
		Color(0.72, 0.57, 0.38)
	])

	var albedo_tex := NoiseTexture2D.new()
	albedo_tex.width = 512
	albedo_tex.height = 512
	albedo_tex.seamless = true
	albedo_tex.noise = color_noise
	albedo_tex.color_ramp = gradient

	# Micro-grain bump/normal map so sunlight casts realistic soil & sand grain shadows
	var bump_noise := FastNoiseLite.new()
	bump_noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	bump_noise.seed = 99
	bump_noise.frequency = 0.18

	var normal_tex := NoiseTexture2D.new()
	normal_tex.width = 512
	normal_tex.height = 512
	normal_tex.seamless = true
	normal_tex.as_normal_map = true
	normal_tex.bump_strength = 4.5
	normal_tex.noise = bump_noise

	var soil_pbr := StandardMaterial3D.new()
	soil_pbr.albedo_texture = albedo_tex
	soil_pbr.normal_enabled = true
	soil_pbr.normal_texture = normal_tex
	soil_pbr.normal_scale = 0.85
	soil_pbr.roughness = 0.92
	soil_pbr.uv1_scale = Vector3(14.0, 14.0, 14.0)

	ground_mesh_inst.material_override = soil_pbr


func _build_mohalla_pebbles_and_walls() -> void:
	var details_root := Node3D.new()
	details_root.name = "MohallaGroundDetails"
	get_parent().add_child.call_deferred(details_root)

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.36, 0.33, 0.30)
	stone_mat.roughness = 0.88

	var center: Vector3 = _get_circle_center()

	# 1. Tiny, flat ground-hugging micro-pebbles (0.014m - 0.024m) placed OUTSIDE the Billas cluster
	# so they sit cleanly on the ground and NEVER appear on top of Billas!
	for p: int in range(55):
		var angle: float = randf() * TAU
		var dist: float = randf_range(circle_radius * 0.85, 6.2)
		var pos_x: float = center.x + cos(angle) * dist
		var pos_z: float = center.z + sin(angle) * dist

		var pebble := RigidBody3D.new()
		pebble.mass = 0.02
		pebble.linear_damp = 3.0
		pebble.angular_damp = 4.0

		var mesh_inst := MeshInstance3D.new()
		var rock_mesh := SphereMesh.new()
		var pr: float = randf_range(0.014, 0.024)
		rock_mesh.radius = pr
		rock_mesh.height = pr * 0.9
		rock_mesh.radial_segments = 7
		rock_mesh.rings = 3
		mesh_inst.mesh = rock_mesh
		mesh_inst.material_override = stone_mat
		mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		pebble.add_child(mesh_inst)

		var col := CollisionShape3D.new()
		var shape := SphereShape3D.new()
		shape.radius = pr * 0.85
		col.shape = shape
		pebble.add_child(col)

		pebble.position = Vector3(pos_x, pr * 0.45, pos_z)
		pebble.rotation_degrees = Vector3(
			randf_range(-15.0, 15.0),
			randf_range(0.0, 360.0),
			randf_range(-15.0, 15.0)
		)
		details_root.add_child(pebble)
		_pebbles.append(pebble)

	# 2. Stylized Mohalla Red-Brick Compound Walls framing the gully lane
	var brick_mat := StandardMaterial3D.new()
	brick_mat.albedo_color = Color(0.66, 0.26, 0.17)
	brick_mat.roughness = 0.85

	var coping_mat := StandardMaterial3D.new()
	coping_mat.albedo_color = Color(0.82, 0.78, 0.70)
	coping_mat.roughness = 0.8

	var wall_configs: Array[Dictionary] = [
		{"pos": Vector3(center.x - 6.8, 0.65, center.z), "size": Vector3(0.45, 1.5, 16.0)},
		{"pos": Vector3(center.x + 6.8, 0.65, center.z), "size": Vector3(0.45, 1.5, 16.0)},
		{"pos": Vector3(center.x, 0.65, center.z - 6.5), "size": Vector3(14.0, 1.5, 0.45)}
	]

	for cfg: Dictionary in wall_configs:
		var wall := MeshInstance3D.new()
		var box := BoxMesh.new()
		var sz: Vector3 = cfg["size"]
		box.size = sz
		wall.mesh = box
		wall.material_override = brick_mat
		wall.position = cfg["pos"]
		wall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		details_root.add_child(wall)

		var cap := MeshInstance3D.new()
		var cap_box := BoxMesh.new()
		cap_box.size = Vector3(sz.x + 0.12, 0.12, sz.z + 0.12)
		cap.mesh = cap_box
		cap.material_override = coping_mat
		cap.position = (cfg["pos"] as Vector3) + Vector3(0.0, sz.y * 0.5 + 0.06, 0.0)
		cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		details_root.add_child(cap)


func _on_striker_landed_impact(impact_pos: Vector3, power_percent: float) -> void:
	var shock_radius: float = 1.9
	var force_scale: float = lerpf(0.14, 0.45, clampf((power_percent - 20.0) / 80.0, 0.0, 1.0))
	for pebble: RigidBody3D in _pebbles:
		if not is_instance_valid(pebble):
			continue
		var diff: Vector3 = pebble.global_position - impact_pos
		var dist: float = diff.length()
		if dist < shock_radius and dist > 0.02:
			var dir: Vector3 = (diff.normalized() + Vector3.UP * 0.45).normalized()
			pebble.apply_central_impulse(dir * force_scale * (1.0 - dist / shock_radius))

func _build_yellow_black_arena_markings() -> void:
	var old_mesh := _chalk_zone.get_node_or_null("MeshInstance3D") as MeshInstance3D
	if old_mesh != null:
		old_mesh.visible = false

	var yellow_mat := StandardMaterial3D.new()
	yellow_mat.albedo_color = Color(1.0, 0.86, 0.05)
	yellow_mat.emission_enabled = true
	yellow_mat.emission = Color(1.0, 0.82, 0.0)
	yellow_mat.emission_energy_multiplier = 0.45

	var black_mat := StandardMaterial3D.new()
	black_mat.albedo_color = Color(0.07, 0.07, 0.07)
	black_mat.roughness = 0.6

	var markings_root := Node3D.new()
	markings_root.name = "ArenaMarkings"
	get_parent().add_child.call_deferred(markings_root)

	# 1. Ground-flush Yellow-Black Target Circle (no floating shadow!)
	var center: Vector3 = _get_circle_center()
	var segments: int = 32
	var seg_length: float = (TAU * circle_radius) / float(segments) * 0.93
	for i: int in range(segments):
		var angle: float = (float(i) / float(segments)) * TAU
		var seg := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.10, 0.003, seg_length)
		seg.mesh = box
		seg.material_override = yellow_mat if (i % 2 == 0) else black_mat
		seg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		seg.position = Vector3(
			center.x + cos(angle) * circle_radius,
			0.002,
			center.z + sin(angle) * circle_radius
		)
		seg.rotation.y = -angle
		markings_root.add_child(seg)

	# 2. Ground-flush Bowler Crease Line 0.80m in front of Striker
	var striker_flat := Vector3(_striker.global_position.x, 0.0, _striker.global_position.z)
	var throw_dir: Vector3 = (center - striker_flat).normalized()
	var right_dir := Vector3(-throw_dir.z, 0.0, throw_dir.x)
	var crease_center: Vector3 = striker_flat + throw_dir * 0.80
	var crease_angle_y: float = atan2(right_dir.x, right_dir.z)

	var line_width: float = 5.8
	var stripe_count: int = 18
	var stripe_w: float = line_width / float(stripe_count)
	for j: int in range(stripe_count):
		var stripe := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.13, 0.003, stripe_w)
		stripe.mesh = box
		stripe.material_override = yellow_mat if (j % 2 == 0) else black_mat
		stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var offset: float = -line_width * 0.5 + (float(j) + 0.5) * stripe_w
		stripe.position = crease_center + right_dir * offset + Vector3(0.0, 0.002, 0.0)
		stripe.rotation.y = crease_angle_y
		markings_root.add_child(stripe)
		
func _unhandled_input(event: InputEvent) -> void:
	if _state != MatchState.NOMINATE_TARGET:
		return
	if vs_ai_bot and _current_striker_player == 1:
		return
	if _active_billas.is_empty():
		return

	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var picked: BillaPiece = _raycast_nearest_billa(event.position)
		if picked != null:
			_lock_nominated_target(picked)
			return

	if Input.is_action_just_pressed("move_right"):
		_hover_index = (_hover_index + 1) % _active_billas.size()
		_highlight_hovered_billa()
	elif Input.is_action_just_pressed("move_left"):
		_hover_index = (_hover_index - 1 + _active_billas.size()) % _active_billas.size()
		_highlight_hovered_billa()
	elif Input.is_action_just_pressed("action_primary") or Input.is_action_just_pressed("ui_accept"):
		_lock_nominated_target(_active_billas[_hover_index])


func _raycast_nearest_billa(screen_pos: Vector2) -> BillaPiece:
	if _camera == null:
		return null
	var ray_origin: Vector3 = _camera.project_ray_origin(screen_pos)
	var ray_dir: Vector3 = _camera.project_ray_normal(screen_pos)

	var closest_billa: BillaPiece = null
	var best_dist: float = 0.65
	for b: BillaPiece in _active_billas:
		if not is_instance_valid(b):
			continue
		var to_billa: Vector3 = b.global_position - ray_origin
		var proj: float = to_billa.dot(ray_dir)
		if proj > 0.0:
			var closest_pt: Vector3 = ray_origin + ray_dir * proj
			var dist: float = closest_pt.distance_to(b.global_position)
			if dist < best_dist:
				best_dist = dist
				closest_billa = b
	return closest_billa


func _highlight_hovered_billa() -> void:
	for i: int in range(_active_billas.size()):
		if is_instance_valid(_active_billas[i]):
			_active_billas[i].set_nominated(i == _hover_index)


func _process(delta: float) -> void:
	_update_camera(delta)

	if _state == MatchState.AI_THINKING:
		_ai_timer -= delta
		if _ai_timer <= 0.0:
			_execute_ai_shot()

	elif _state == MatchState.SIMULATING_SHOT:
		_shot_elapsed_timer += delta
		var center: Vector3 = _get_circle_center()
		var target_already_out: bool = (
			is_instance_valid(_nominated_target)
			and _is_billa_outside_circle(_nominated_target, center)
		)

		if target_already_out:
			_settle_timer += delta
			if _settle_timer >= 0.75:
				_evaluate_shot_outcome()
		elif _are_all_bodies_settled():
			_settle_timer += delta
			if _settle_timer >= 0.55:
				_evaluate_shot_outcome()
		elif _shot_elapsed_timer >= 2.6:
			_evaluate_shot_outcome()
		else:
			_settle_timer = 0.0


func _update_camera(delta: float) -> void:
	if _camera == null:
		return
	var center: Vector3 = _get_circle_center()
	if _state == MatchState.SIMULATING_SHOT:
		var target_cam_pos := Vector3(
			center.x, maxf(_default_cam_pos.y * 0.85, 3.6), center.z + 4.8
		)
		_camera.global_position = _camera.global_position.lerp(target_cam_pos, 3.0 * delta)
		_camera.look_at(Vector3(center.x, 0.1, center.z), Vector3.UP)
	else:
		_camera.global_position = _camera.global_position.lerp(_default_cam_pos, 4.0 * delta)
		_camera.global_rotation = _camera.global_rotation.lerp(_default_cam_rot, 4.0 * delta)


func _enter_setup_state() -> void:
	_state = MatchState.SETUP_STAKE
	_striker.can_control = false
	_setup_panel.visible = true
	_end_panel.visible = false
	_banner_label.text = "GULLY BILLA — SELECT MATCH STAKE"
	_sub_banner_label.text = "Throw from behind the Yellow-Black Crease Line & knock out the RED Target!"
	_update_scoreboard()


func _start_match_with_stake(per_player: int) -> void:
	_stake_per_player = per_player
	_setup_panel.visible = false
	_end_panel.visible = false
	_turns_used = {1: 0, 2: 0}

	for b: BillaPiece in _active_billas:
		if is_instance_valid(b):
			b.queue_free()
	_active_billas.clear()

	_spawn_billas_for_owner(1, _stake_per_player)
	_spawn_billas_for_owner(2, _stake_per_player)

	_current_striker_player = randi_range(1, 2)
	var winner_text: String = (
		"TOSS: PLAYER 1 (YOU) STRIKES FIRST!"
		if _current_striker_player == 1
		else "TOSS: PLAYER 2 (AI BOT) STRIKES FIRST!"
	)
	_begin_nomination_phase(winner_text)


func _spawn_billas_for_owner(owner_num: int, count: int) -> void:
	for i: int in range(count):
		var billa := billa_scene.instantiate() as BillaPiece
		billa.billa_id = _active_billas.size() + 1
		billa.position = _find_non_overlapping_spot(0.46)
		billa.rotation_degrees = Vector3(
			randf_range(-4.0, 4.0),
			randf_range(0.0, 360.0),
			randf_range(-4.0, 4.0)
		)
		get_parent().add_child(billa)
		billa.set_owner_player(owner_num)
		_active_billas.append(billa)


func _find_non_overlapping_spot(min_spacing: float) -> Vector3:
	var center: Vector3 = _get_circle_center()
	var max_spawn_r: float = circle_radius * 0.68
	for attempt: int in range(100):
		var angle: float = randf() * TAU
		var dist: float = sqrt(randf()) * max_spawn_r
		var candidate := Vector3(
			center.x + cos(angle) * dist,
			0.06,
			center.z + sin(angle) * dist
		)
		var too_close: bool = false
		for existing: BillaPiece in _active_billas:
			if is_instance_valid(existing):
				var flat_d: float = Vector2(
					candidate.x - existing.position.x,
					candidate.z - existing.position.z
				).length()
				if flat_d < min_spacing:
					too_close = true
					break
		if not too_close:
			return candidate

	var fallback_angle: float = randf() * TAU
	return Vector3(
		center.x + cos(fallback_angle) * (max_spawn_r * 0.4),
		0.06,
		center.z + sin(fallback_angle) * (max_spawn_r * 0.4)
	)


func _begin_nomination_phase(prefix_msg: String) -> void:
	_state = MatchState.NOMINATE_TARGET
	_striker.can_control = false
	_striker.set_active_player_style(_current_striker_player)
	_striker.set_default_aim_center(_get_circle_center())
	_striker.reset_striker()
	_nominated_target = null
	_hover_index = 0

	for b: BillaPiece in _active_billas:
		b.set_nominated(false)

	_update_scoreboard()

	if vs_ai_bot and _current_striker_player == 1:
		_banner_label.text = "TURN: PLAYER 1 (YOU — GREEN STRIKER)"
		_sub_banner_label.text = "%s | AI Bot is picking a RED target for you..." % prefix_msg
		await get_tree().create_timer(1.0).timeout
		if _state == MatchState.NOMINATE_TARGET and _active_billas.size() > 0:
			var chosen: BillaPiece = _pick_center_billa_for_player()
			_lock_nominated_target(chosen)
	else:
		_highlight_hovered_billa()
		_banner_label.text = "TURN: PLAYER 2 (AI BOT — PURPLE STRIKER)"
		_sub_banner_label.text = (
			"%s | Click any Billa (or [A/D] + [Space]) for AI Bot to hit!" % prefix_msg
		)


func _pick_center_billa_for_player() -> BillaPiece:
	var center: Vector3 = _get_circle_center()
	var best_billa: BillaPiece = _active_billas[0]
	var min_dist: float = INF
	for b: BillaPiece in _active_billas:
		var d: float = b.global_position.distance_to(center)
		if d < min_dist:
			min_dist = d
			best_billa = b
	return best_billa


func _lock_nominated_target(billa: BillaPiece) -> void:
	_nominated_target = billa
	for b: BillaPiece in _active_billas:
		b.set_nominated(b == _nominated_target)

	if vs_ai_bot and _current_striker_player == 2:
		_state = MatchState.AI_THINKING
		_striker.can_control = false
		_ai_timer = 1.2
		_banner_label.text = "PLAYER 2 (AI BOT) IS THROWING!"
		_sub_banner_label.text = "AI Bot is lobbing at your nominated RED target..."
	else:
		_state = MatchState.PLAYER_SHOOT
		_striker.can_control = true
		_banner_label.text = "PLAYER 1 (YOU) — SET GREEN RING & THROW!"
		_sub_banner_label.text = "[W/A/S/D] Aim on RED Target | [Click] Lock High Power (80-100%)"


func _execute_ai_shot() -> void:
	if _nominated_target == null or not is_instance_valid(_nominated_target):
		return
	var aim_point: Vector3 = _nominated_target.global_position
	var power: float = randf_range(76.0, 96.0)

	_state = MatchState.SIMULATING_SHOT
	_settle_timer = 0.0
	_shot_elapsed_timer = 0.0
	_turns_used[2] += 1
	_update_scoreboard()
	_striker.ai_aim_and_fire(aim_point, power)


func _on_striker_launched(_power_percent: float) -> void:
	if _state != MatchState.PLAYER_SHOOT:
		return
	_state = MatchState.SIMULATING_SHOT
	_striker.can_control = false
	_settle_timer = 0.0
	_shot_elapsed_timer = 0.0
	_turns_used[_current_striker_player] += 1
	_update_scoreboard()


func _are_all_bodies_settled() -> bool:
	if _striker.linear_velocity.length() > 0.14:
		return false
	for b: BillaPiece in _active_billas:
		if is_instance_valid(b) and b.linear_velocity.length() > 0.14:
			return false
	return true


func _is_billa_outside_circle(billa: BillaPiece, center: Vector3) -> bool:
	var dist: float = Vector2(
		billa.global_position.x - center.x,
		billa.global_position.z - center.z
	).length()
	return dist > circle_radius


func _evaluate_shot_outcome() -> void:
	var center: Vector3 = _get_circle_center()
	var target_is_out: bool = (
		is_instance_valid(_nominated_target)
		and _is_billa_outside_circle(_nominated_target, center)
	)

	var actor_label: String = (
		"PLAYER 1 (YOU)" if _current_striker_player == 1 else "PLAYER 2 (AI BOT)"
	)

	if target_is_out:
		_state = MatchState.GAME_OVER
		_matches_won[_current_striker_player] += 1
		_update_scoreboard()
		_banner_label.text = "DIRECT KNOCKOUT! %s WINS THE POT!" % actor_label
		_sub_banner_label.text = "Won all %d Billas!" % _active_billas.size()
		_end_panel.visible = true
		return

	var msg: String = "%s MISSED! Target stayed inside circle." % actor_label
	_update_scoreboard()

	if (
		_turns_used[1] >= max_turns_per_player
		and _turns_used[2] >= max_turns_per_player
	):
		_state = MatchState.GAME_OVER
		_banner_label.text = "3 TURNS OVER — MATCH DRAW!"
		_sub_banner_label.text = "Neither player knocked out the target."
		_end_panel.visible = true
		return

	_current_striker_player = 2 if _current_striker_player == 1 else 1
	_begin_nomination_phase(msg)


func _update_scoreboard() -> void:
	if _scoreboard_label == null:
		return
	var p1_billas: int = 0
	var p2_billas: int = 0
	for b: BillaPiece in _active_billas:
		if is_instance_valid(b):
			if b.owner_player == 1:
				p1_billas += 1
			else:
				p2_billas += 1

	_scoreboard_label.text = (
		"SCOREBOARD\n"
		+ "---------------------------\n"
		+ "Total Pot: %d Billas\n" % _active_billas.size()
		+ "P1 (You - Blue): %d | Turns: %d/%d | Wins: %d\n"
		% [p1_billas, _turns_used[1], max_turns_per_player, _matches_won[1]]
		+ "P2 (AI - Gold):  %d | Turns: %d/%d | Wins: %d"
		% [p2_billas, _turns_used[2], max_turns_per_player, _matches_won[2]]
	)


func _build_match_hud() -> void:
	_hud_layer = CanvasLayer.new()
	add_child(_hud_layer)

	var top_panel := PanelContainer.new()
	top_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	top_panel.offset_left = -380
	top_panel.offset_right = 380
	top_panel.offset_top = 15
	top_panel.offset_bottom = 85
	top_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(top_panel)

	var top_vbox := VBoxContainer.new()
	top_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	top_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_panel.add_child(top_vbox)

	_banner_label = Label.new()
	_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_label.add_theme_font_size_override("font_size", 20)
	_banner_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.3))
	_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_vbox.add_child(_banner_label)

	_sub_banner_label = Label.new()
	_sub_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_vbox.add_child(_sub_banner_label)

	var score_panel := PanelContainer.new()
	score_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	score_panel.offset_left = 20
	score_panel.offset_top = 20
	score_panel.offset_right = 330
	score_panel.offset_bottom = 140
	score_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(score_panel)

	_scoreboard_label = Label.new()
	_scoreboard_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_panel.add_child(_scoreboard_label)

	_setup_panel = PanelContainer.new()
	_setup_panel.set_anchors_preset(Control.PRESET_CENTER)
	_setup_panel.offset_left = -260
	_setup_panel.offset_right = 260
	_setup_panel.offset_top = -50
	_setup_panel.offset_bottom = 50
	_hud_layer.add_child(_setup_panel)

	var hbox := HBoxContainer.new()
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_theme_constant_override("separation", 16)
	_setup_panel.add_child(hbox)

	for stake: int in [3, 5, 7]:
		var btn := Button.new()
		btn.text = "Play %d Each (%d)" % [stake, stake * 2]
		btn.custom_minimum_size = Vector2(150, 50)
		btn.pressed.connect(_start_match_with_stake.bind(stake))
		hbox.add_child(btn)

	_end_panel = PanelContainer.new()
	_end_panel.set_anchors_preset(Control.PRESET_CENTER)
	_end_panel.offset_left = -210
	_end_panel.offset_right = 210
	_end_panel.offset_top = -50
	_end_panel.offset_bottom = 50
	_end_panel.visible = false
	_hud_layer.add_child(_end_panel)

	var end_hbox := HBoxContainer.new()
	end_hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	end_hbox.add_theme_constant_override("separation", 20)
	_end_panel.add_child(end_hbox)

	var retry_btn := Button.new()
	retry_btn.text = "RETRY MATCH"
	retry_btn.custom_minimum_size = Vector2(170, 50)
	retry_btn.pressed.connect(_enter_setup_state)
	end_hbox.add_child(retry_btn)

	var quit_btn := Button.new()
	quit_btn.text = "QUIT GAME"
	quit_btn.custom_minimum_size = Vector2(170, 50)
	quit_btn.pressed.connect(_on_quit_pressed)
	end_hbox.add_child(quit_btn)


func _on_quit_pressed() -> void:
	get_tree().quit()
