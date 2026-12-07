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
var _ring_mesh: Node3D
var _camera: Camera3D
var _default_cam_transform: Transform3D

var _active_billas: Array[BillaPiece] = []
var _nominated_target: BillaPiece = null
var _touched_this_shot: Array[BillaPiece] = []
var _hover_index: int = 0

var _stake_per_player: int = 5
var _current_striker_player: int = 1
var _turns_used: Dictionary = {1: 0, 2: 0}
var _settle_timer: float = 0.0
var _ai_timer: float = 0.0

var _hud_layer: CanvasLayer
var _status_label: Label
var _turn_label: Label
var _setup_panel: PanelContainer


func _ready() -> void:
	_striker = get_node(striker_path) as StrikerLauncher
	_chalk_zone = get_node(chalk_zone_path) as Area3D
	_ring_mesh = _chalk_zone.get_node_or_null("MeshInstance3D")
	_camera = get_node_or_null(camera_path) as Camera3D
	if _camera != null:
		_default_cam_transform = _camera.global_transform

	_striker.striker_launched.connect(_on_striker_launched)
	_striker.billa_touched.connect(_on_billa_touched)

	_build_match_hud()
	_enter_setup_state()


func _unhandled_input(event: InputEvent) -> void:
	# Allow selecting billa for AI using Mouse Click Raycast OR Keyboard/Controller!
	if _state != MatchState.NOMINATE_TARGET:
		return
	if vs_ai_bot and _current_striker_player == 1:
		return
	if _active_billas.is_empty():
		return

	# 1. Direct 3D Raycast on Left Mouse Click (generous radius check)
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var picked: BillaPiece = _raycast_nearest_billa(event.position)
		if picked != null:
			_lock_nominated_target(picked)
			return

	# 2. Keyboard/Controller Cycle (A/D or Left/Right) + Confirm (Space/Enter)
	if event.is_action_just_pressed("move_right"):
		_hover_index = (_hover_index + 1) % _active_billas.size()
		_highlight_hovered_billa()
	elif event.is_action_just_pressed("move_left"):
		_hover_index = (_hover_index - 1 + _active_billas.size()) % _active_billas.size()
		_highlight_hovered_billa()
	elif event.is_action_just_pressed("action_primary") or event.is_action_just_pressed("ui_accept"):
		_lock_nominated_target(_active_billas[_hover_index])


func _raycast_nearest_billa(screen_pos: Vector2) -> BillaPiece:
	if _camera == null:
		return null
	var ray_origin: Vector3 = _camera.project_ray_origin(screen_pos)
	var ray_dir: Vector3 = _camera.project_ray_normal(screen_pos)

	var closest_billa: BillaPiece = null
	var best_dist: float = 0.65 # Generous click forgiveness radius in meters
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


func _get_true_circle_center() -> Vector3:
	if _ring_mesh != null:
		return _ring_mesh.global_position
	return _chalk_zone.global_position


func _process(delta: float) -> void:
	_update_camera(delta)

	if _state == MatchState.AI_THINKING:
		_ai_timer -= delta
		if _ai_timer <= 0.0:
			_execute_ai_shot()

	elif _state == MatchState.SIMULATING_SHOT:
		if _are_all_bodies_settled():
			_settle_timer += delta
			if _settle_timer >= 0.6:
				_evaluate_shot_outcome()
		else:
			_settle_timer = 0.0


func _update_camera(delta: float) -> void:
	if _camera == null:
		return
	var center: Vector3 = _get_true_circle_center()
	if _state == MatchState.SIMULATING_SHOT:
		var mid_point: Vector3 = _striker.global_position.lerp(center, 0.6)
		var action_pos := mid_point + Vector3(0.0, 3.2, 3.6)
		_camera.global_position = _camera.global_position.lerp(action_pos, 3.5 * delta)
		_camera.look_at(center, Vector3.UP)
	else:
		_camera.global_transform = _camera.global_transform.interpolate_with(
			_default_cam_transform, 4.0 * delta
		)


func _enter_setup_state() -> void:
	_state = MatchState.SETUP_STAKE
	_striker.can_control = false
	_setup_panel.visible = true
	_status_label.text = "CHOOSE STAKE (BILLAS PER PLAYER)"
	_turn_label.text = ""


func _start_match_with_stake(per_player: int) -> void:
	_stake_per_player = per_player
	_setup_panel.visible = false
	_turns_used = {1: 0, 2: 0}

	for b: BillaPiece in _active_billas:
		if is_instance_valid(b):
			b.queue_free()
	_active_billas.clear()

	_spawn_billas_in_circle(_stake_per_player * 2)
	_current_striker_player = randi_range(1, 2)
	var starter_name: String = (
		"PLAYER 1 (YOU)" if _current_striker_player == 1 else "PLAYER 2 (AI BOT)"
	)
	_begin_nomination_phase(
		"TOSS WON BY %s! Pot: %d Billas." % [starter_name, _active_billas.size()]
	)


func _spawn_billas_in_circle(count: int) -> void:
	var center: Vector3 = _get_true_circle_center()
	for i: int in range(count):
		var billa := billa_scene.instantiate() as BillaPiece
		billa.billa_id = _active_billas.size() + 1
		var angle: float = randf() * TAU
		var dist: float = sqrt(randf()) * (circle_radius * 0.45)
		billa.position = Vector3(
			center.x + cos(angle) * dist,
			center.y + 0.12,
			center.z + sin(angle) * dist
		)
		get_parent().add_child(billa)
		_active_billas.append(billa)


func _begin_nomination_phase(prefix_msg: String) -> void:
	_state = MatchState.NOMINATE_TARGET
	_striker.can_control = false
	_striker.reset_striker()
	_nominated_target = null
	_hover_index = 0

	for b: BillaPiece in _active_billas:
		b.set_nominated(false)

	_update_turn_hud()

	if vs_ai_bot and _current_striker_player == 1:
		_status_label.text = "%s\nAI BOT is choosing a tough target for you..." % prefix_msg
		await get_tree().create_timer(1.0).timeout
		if _state == MatchState.NOMINATE_TARGET and _active_billas.size() > 0:
			var chosen: BillaPiece = _pick_hardest_billa_for_player()
			_lock_nominated_target(chosen)
	else:
		_highlight_hovered_billa()
		_status_label.text = (
			"%s\nYOUR TURN TO NOMINATE: Click any Billa (or [A/D] + [Space/Enter]) for AI Bot!"
			% prefix_msg
		)


func _pick_hardest_billa_for_player() -> BillaPiece:
	var center: Vector3 = _get_true_circle_center()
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

	_touched_this_shot.clear()

	if vs_ai_bot and _current_striker_player == 2:
		_state = MatchState.AI_THINKING
		_striker.can_control = false
		_ai_timer = 1.2
		_status_label.text = "PLAYER 2 (AI BOT) IS AIMING AT YOUR TARGET..."
	else:
		_state = MatchState.PLAYER_SHOOT
		_striker.can_control = true
		_status_label.text = (
			"YOUR STRIKE! Knock out the RED TARGET without touching other billas!"
		)


func _execute_ai_shot() -> void:
	if _nominated_target == null or not is_instance_valid(_nominated_target):
		return
	var jitter := Vector3(randf_range(-0.14, 0.14), 0.0, randf_range(-0.14, 0.14))
	var aim_point: Vector3 = _nominated_target.global_position + jitter
	var dist: float = _striker.global_position.distance_to(aim_point)
	var power: float = clampf(dist * 7.5 + randf_range(-5.0, 8.0), 45.0, 92.0)

	_state = MatchState.SIMULATING_SHOT
	_settle_timer = 0.0
	_turns_used[2] += 1
	_striker.ai_aim_and_fire(aim_point, power)


func _on_striker_launched(_power_percent: float) -> void:
	if _state != MatchState.PLAYER_SHOOT:
		return
	_state = MatchState.SIMULATING_SHOT
	_striker.can_control = false
	_settle_timer = 0.0
	_turns_used[_current_striker_player] += 1


func _on_billa_touched(billa: BillaPiece) -> void:
	if _state == MatchState.SIMULATING_SHOT and not _touched_this_shot.has(billa):
		_touched_this_shot.append(billa)


func _are_all_bodies_settled() -> bool:
	if _striker.linear_velocity.length() > 0.08:
		return false
	for b: BillaPiece in _active_billas:
		if is_instance_valid(b) and b.linear_velocity.length() > 0.08:
			return false
	return true


func _evaluate_shot_outcome() -> void:
	var center: Vector3 = _get_true_circle_center()
	var target_dist: float = Vector2(
		_nominated_target.global_position.x - center.x,
		_nominated_target.global_position.z - center.z
	).length()
	var target_is_out: bool = target_dist > circle_radius

	var foul_count: int = 0
	for touched: BillaPiece in _touched_this_shot:
		if touched != _nominated_target:
			foul_count += 1

	var actor_label: String = (
		"PLAYER 1 (YOU)" if _current_striker_player == 1 else "PLAYER 2 (AI BOT)"
	)

	if target_is_out and foul_count == 0:
		_state = MatchState.GAME_OVER
		_status_label.text = (
			"CLEAN KNOCKOUT! %s WINS ALL %d BILLAS!"
			% [actor_label, _active_billas.size()]
		)
		_setup_panel.visible = true
		return

	var msg: String = ""
	if foul_count > 0:
		_spawn_billas_in_circle(foul_count)
		msg = "FOUL by %s! Touched %d extra billa(s) -> +%d added! " % [
			actor_label, foul_count, foul_count
		]
	elif not target_is_out:
		msg = "%s MISSED! Target stayed inside. " % actor_label

	if target_is_out and foul_count > 0 and is_instance_valid(_nominated_target):
		var angle: float = randf() * TAU
		_nominated_target.linear_velocity = Vector3.ZERO
		_nominated_target.position = Vector3(
			center.x + cos(angle) * 0.35, center.y + 0.15, center.z + sin(angle) * 0.35
		)

	if (
		_turns_used[1] >= max_turns_per_player
		and _turns_used[2] >= max_turns_per_player
	):
		_state = MatchState.GAME_OVER
		_status_label.text = "3 TURNS COMPLETED! MATCH DRAW — POT SPLIT!"
		_setup_panel.visible = true
		return

	_current_striker_player = 2 if _current_striker_player == 1 else 1
	_begin_nomination_phase(msg)


func _update_turn_hud() -> void:
	_turn_label.text = (
		"Pot: %d Billas  |  You: %d/%d  |  AI Bot: %d/%d"
		% [
			_active_billas.size(),
			_turns_used[1],
			max_turns_per_player,
			_turns_used[2],
			max_turns_per_player,
		]
	)


func _build_match_hud() -> void:
	_hud_layer = CanvasLayer.new()
	add_child(_hud_layer)

	var top_vbox := VBoxContainer.new()
	top_vbox.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_vbox.offset_top = 20
	top_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(top_vbox)

	_status_label = Label.new()
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_vbox.add_child(_status_label)

	_turn_label = Label.new()
	_turn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_turn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_vbox.add_child(_turn_label)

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
