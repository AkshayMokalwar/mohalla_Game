class_name PowerMeterHUD
extends CanvasLayer

@export var striker_path: NodePath

var _striker: StrikerLauncher
var _power_bar: ProgressBar
var _power_label: Label
var _hint_label: Label
var _bar_fill_style: StyleBoxFlat


func _ready() -> void:
	_build_ui()
	_striker = get_node_or_null(striker_path) as StrikerLauncher
	if _striker != null:
		_striker.power_oscillating.connect(_on_power_oscillating)
		_striker.striker_launched.connect(_on_striker_launched)
		_striker.launcher_state_changed.connect(_on_state_changed)


func _build_ui() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.offset_left = -320
	panel.offset_top = -130
	panel.offset_right = -30
	panel.offset_bottom = -30
	add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	panel.add_child(vbox)

	_power_label = Label.new()
	_power_label.text = "POWER: 20%"
	_power_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_power_label)

	_power_bar = ProgressBar.new()
	_power_bar.min_value = 20.0
	_power_bar.max_value = 100.0
	_power_bar.value = 20.0
	_power_bar.show_percentage = false
	_power_bar.custom_minimum_size = Vector2(260, 26)

	_bar_fill_style = StyleBoxFlat.new()
	_bar_fill_style.bg_color = Color(0.2, 0.85, 0.3)
	_bar_fill_style.corner_radius_top_left = 6
	_bar_fill_style.corner_radius_top_right = 6
	_bar_fill_style.corner_radius_bottom_left = 6
	_bar_fill_style.corner_radius_bottom_right = 6
	_power_bar.add_theme_stylebox_override("fill", _bar_fill_style)
	vbox.add_child(_power_bar)

	_hint_label = Label.new()
	_hint_label.text = "[A/D] Aim  |  [Click / RT] Start Power"
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_hint_label)


func _on_power_oscillating(power_percent: float) -> void:
	_power_bar.value = power_percent
	_power_label.text = "POWER: %d%%" % int(round(power_percent))

	# Dynamic color shift: Green (20%) -> Yellow (60%) -> Red Hot (100%)
	var t: float = (power_percent - 20.0) / 80.0
	if t < 0.5:
		_bar_fill_style.bg_color = Color(0.2, 0.85, 0.3).lerp(
			Color(1.0, 0.8, 0.1), t * 2.0
		)
	else:
		_bar_fill_style.bg_color = Color(1.0, 0.8, 0.1).lerp(
			Color(0.95, 0.2, 0.15), (t - 0.5) * 2.0
		)


func _on_striker_launched(power_percent: float) -> void:
	_power_label.text = "LOCKED: %d%%!" % int(round(power_percent))


func _on_state_changed(new_state: String) -> void:
	match new_state:
		"AIMING":
			_power_bar.value = 20.0
			_bar_fill_style.bg_color = Color(0.2, 0.85, 0.3)
			_power_label.text = "POWER: 20%"
			_hint_label.text = "[A/D] Aim  |  [Click / RT] Start Meter"
		"CHARGING":
			_hint_label.text = "[Click / RT] LOCK POWER!"
		"FIRED":
			_hint_label.text = "[Space / A] Next Shot"
