# GameSceneSetup.gd - OPTIMIZED VERSION
#GameSceneSetup.gd (scene manager)
#├── Defines constants: MIN/MAX/DEFAULT for each parameter
#├── _setup_parameter_controls_panel()
#│   └── Iterates "parameters" array → creates HSlider + SpinBox pairs
#├── _on_parameter_changed(param_name, value)
#│   └── Calls set_{param_name}(value) on all active balls
#└── _sync_all_parameters_to_ball(ball)
#    └── Syncs all UI values to newly spawned balls
	# Key optimizations:
# 1. Spatial hash for O(n) collision queries instead of O(n²)
# 2. Input caching at scene level instead of per-ball polling
# 3. Score update timer reduced from 0.1s to 0.2s
# 4. Spatial hash rebuilt once per frame and passed to balls

extends Node2D

@export var BouncyBall: PackedScene
@export var ball_count: int = 1
@export var spawn_positions: Array[Vector2] = [
	Vector2(100, 300),
	Vector2(200, 300),
	Vector2(300, 300),
	Vector2(400, 300),
	Vector2(500, 300),
	Vector2(600, 300),
	Vector2(700, 300),
	Vector2(800, 300),
	Vector2(900, 300),
	Vector2(1000, 300),
]

# Physics parameter ranges
const POWERX_MIN = 0.0
const POWERX_DEFAULT = 750.0
const POWERX_MAX = 5000.0
const POWERY_MIN = 0.0
const POWERY_DEFAULT = 1000.0
const POWERY_MAX = 5000.0
const GRAV_MIN = -29.43
const GRAV_DEFAULT = 9.81
const GRAV_MAX = 29.43
const BOUNCE_LOSS_MIN = 0.0
const BOUNCE_LOSS_DEFAULT = .9
const BOUNCE_LOSS_MAX = 2.0
const AIR_RESIST_MIN = 0.0
const AIR_RESIST_DEFAULT = 0.99
const AIR_RESIST_MAX = 1.0
const ROPE_LENGTH_MIN = 0.0
const ROPE_LENGTH_DEFAULT = 100.0
const ROPE_LENGTH_MAX = 500.0
const ROPE_STIFFNESS_MIN = 0.0
const ROPE_STIFFNESS_DEFAULT = 20.0
const ROPE_STIFFNESS_MAX = 50.0
const ROPE_CATCH_BONUS_MIN = -100.0
const ROPE_CATCH_BONUS_DEFAULT = 25.0
const ROPE_CATCH_BONUS_MAX = 100.0
const PULLPOWER_MIN = 0.0
const PULLPOWER_DEFAULT = 50.0
const PULLPOWER_MAX = 100.0
const PUSHPOWER_MIN = 0.0
const PUSHPOWER_DEFAULT = 50.0
const PUSHPOWER_MAX = 100.0
const ORBITPOWER_MIN = 0.0
const ORBITPOWER_DEFAULT = 50.0
const ORBITPOWER_MAX = 150.0
const BALL_COUNT_MIN = 0
const BALL_COUNT_DEFAULT = 1
const BALL_COUNT_MAX = 500
const RADIUS_MIN = 0.0
var RADIUS = 20.0
const RADIUS_MAX = 40.0

# OPTIMIZATION: Spatial hash for collision culling
var SPATIAL_GRID_SIZE = 2.2 * RADIUS  # Tune this; larger = fewer cells,
								  # fewer checks; smaller = more precise
var spatial_hash: Dictionary = {}  # cell_key_string -> [balls]

# OPTIMIZATION: Input caching
var cached_inputs: Dictionary = {
	"ClickL": false,
	"ClickR": false,
	"Up": false,
	"Down": false,
	"Left": false,
	"Right": false,
	"WheelUp": false,
	"WheelDown": false
}
var scroll_accumulator: float = 0.0
var score_manager: Node

# UI elements
var score_label: Label
var force_breakdown_label: Label
var achievement_label: Label

# Control toggles
var wasd_toggle: CheckBox
var rope_toggle: CheckBox
var push_toggle: CheckBox
var gravity_pull_toggle: CheckBox

# Parameter controls
var parameter_controls = {}

# Draggable panels
var toggle_panel: Panel
var parameter_panel: Panel

# Ball spawning system
var next_ball_id = 0
var spawn_queue: Array = []
var despawn_queue: Array = []
var spawn_timer = 0.0
const SPAWN_RATE = 50.0
const SPAWN_INTERVAL = 1.0 / SPAWN_RATE

func _ready():
	score_manager = get_node("ScoreManager")
	
	if not BouncyBall:
		BouncyBall = load(
		 "res://Scenes/bouncy_ball.tscn")
	
	_setup_ui()
	
	next_ball_id = 1
	spawn_queue.clear()
	despawn_queue.clear()
	
	_spawn_initial_balls()
	
	# OPTIMIZATION: Score timer reduced from 0.1s to 0.2s
	var score_timer = Timer.new()
	score_timer.wait_time = 0.2
	score_timer.timeout.connect(_on_score_update_timer)
	add_child(score_timer)
	score_timer.start()

func _process(delta: float) -> void:
	# OPTIMIZATION: Update input cache once per frame
	_update_input_cache()
	
	# OPTIMIZATION: Rebuild spatial hash once per frame
	_rebuild_spatial_hash()
	
	# Make Liquid
	_apply_density_based_separation()
	
	# Broadcast spatial hash to all balls for collision queries
	for ball in score_manager.active_balls:
		if is_instance_valid(ball):
			ball.set_spatial_hash(spatial_hash, SPATIAL_GRID_SIZE)
	
	spawn_timer += delta
	
	while spawn_timer >= SPAWN_INTERVAL and spawn_queue.size() > 0:
		_process_spawn()
		spawn_timer -= SPAWN_INTERVAL
	
	while spawn_timer >= SPAWN_INTERVAL and despawn_queue.size() > 0:
		_process_despawn()
		spawn_timer -= SPAWN_INTERVAL

var last_cached_inputs: Dictionary = {}

func _update_input_cache() -> void:
	var new_inputs = {
		"ClickL_pressed": Input.is_action_pressed("ClickL"),
		"ClickL_just_pressed": Input.is_action_just_pressed("ClickL"),
		"ClickL_just_released": Input.is_action_just_released("ClickL"),  # ADD THIS
		"ClickR_pressed": Input.is_action_pressed("ClickR"),
		"ClickR_just_pressed": Input.is_action_just_pressed("ClickR"),
		"Up": Input.is_action_pressed("Up"),
		"Down": Input.is_action_pressed("Down"),
		"Left": Input.is_action_pressed("Left"),
		"Right": Input.is_action_pressed("Right"),
		"scroll_amount": scroll_accumulator,
	}
	
	# Force broadcast if any just_* event fired (they only last 1 frame)
	var has_instant_event = (new_inputs.get("ClickL_just_pressed", false) or
							 new_inputs.get("ClickL_just_released", false) or
							 new_inputs.get("ClickR_just_pressed", false))
	
	if new_inputs != last_cached_inputs or has_instant_event:
		cached_inputs = new_inputs.duplicate()
		for ball in score_manager.active_balls:
			if is_instance_valid(ball):
				ball.set_cached_inputs(cached_inputs)
		last_cached_inputs = new_inputs.duplicate()
	
	scroll_accumulator = 0.0

# OPTIMIZATION: Build spatial hash by partitioning balls into grid cells
func _rebuild_spatial_hash() -> void:
	spatial_hash.clear()
	
	for ball in score_manager.active_balls:
		if not is_instance_valid(ball):
			continue
		
		var cell_coords = (ball.position / SPATIAL_GRID_SIZE).floor()
		var cell_key = Vector2i(int(cell_coords.x), int(cell_coords.y))
		
		if not spatial_hash.has(cell_key):
			spatial_hash[cell_key] = []
		
		spatial_hash[cell_key].append(ball)
		#print("Hash rebuild: %d cells, %d total balls" % [spatial_hash.size(), score_manager.active_balls.size()])

func _apply_density_based_separation() -> void:
	const DENSITY_THRESHOLD = 1.2  # 120% of max
	const SEPARATION_STRENGTH = 1500.0  # Tune this
	
	# Calculate theoretical max balls per cell dynamically
	var cell_area = SPATIAL_GRID_SIZE * SPATIAL_GRID_SIZE
	var ball_area = PI * RADIUS * RADIUS
	var theoretical_max_balls_per_cell = cell_area / ball_area
	
	for cell_coords in spatial_hash.keys():
		var balls_in_cell = spatial_hash[cell_coords]
		
		if balls_in_cell.size() < 2:
			continue
		
		var current_density = float(balls_in_cell.size()) / theoretical_max_balls_per_cell
		
		if current_density > DENSITY_THRESHOLD:
			var overage_factor = (current_density - 1.0) / DENSITY_THRESHOLD
			
			# Cell center in world space
			var cell_center = Vector2(cell_coords.x * SPATIAL_GRID_SIZE + 
									  SPATIAL_GRID_SIZE * 0.5,
									  cell_coords.y * SPATIAL_GRID_SIZE + 
									  SPATIAL_GRID_SIZE * 0.5)
			
			for ball in balls_in_cell:
				if not is_instance_valid(ball):
					continue
				
				var separation_direction = (ball.position - cell_center).normalized()
				var separation_impulse = (separation_direction * 
										 SEPARATION_STRENGTH * 
										 overage_factor * 
										 get_physics_process_delta_time())
				
				ball.velocity += separation_impulse

func _setup_ui() -> void:
	var ui_container = Control.new()
	ui_container.name = "UIContainer"
	add_child(ui_container)
	
	score_label = Label.new()
	score_label.position = Vector2(10, 10)
	ui_container.add_child(score_label)
	
	force_breakdown_label = Label.new()
	force_breakdown_label.position = Vector2(10, 50)
	ui_container.add_child(force_breakdown_label)
	
	achievement_label = Label.new()
	achievement_label.position = Vector2(10, 235)
	ui_container.add_child(achievement_label)
	
	_setup_control_toggles_panel(ui_container)
	_setup_parameter_controls_panel(ui_container)

func _setup_control_toggles_panel(parent: Control) -> void:
	toggle_panel = Panel.new()
	toggle_panel.position = Vector2(10, 300)
	toggle_panel.custom_minimum_size = Vector2(200, 150)
	toggle_panel.gui_input.connect(_on_panel_gui_input.bind(toggle_panel,
	 "toggle"))
	parent.add_child(toggle_panel)
	
	var vbox = VBoxContainer.new()
	vbox.position = Vector2(10, 10)
	toggle_panel.add_child(vbox)
	
	var toggles = [
		{"name": "WASD Controls", "var": "wasd_toggle", "method":
		 "_on_wasd_toggled"},
		{"name": "Rope Controls", "var": "rope_toggle", "method":
		 "_on_rope_toggled"},
		{"name": "Push Controls", "var": "push_toggle", "method":
		 "_on_push_toggled"},
		{"name": "Gravity Pull Controls", "var": "gravity_pull_toggle",
		 "method": "_on_gravity_pull_toggled"}
	]
	
	for toggle_data in toggles:
		var checkbox = CheckBox.new()
		checkbox.text = toggle_data.name
		checkbox.button_pressed = true
		checkbox.toggled.connect(Callable(self, toggle_data.method))
		vbox.add_child(checkbox)
		set(toggle_data.var, checkbox)

func _setup_parameter_controls_panel(parent: Control) -> void:
	parameter_panel = Panel.new()
	parameter_panel.position = Vector2(1510, 10)
	parameter_panel.custom_minimum_size = Vector2(400, 600)
	parameter_panel.gui_input.connect(_on_panel_gui_input.bind(
	 parameter_panel, "param"))
	parent.add_child(parameter_panel)
	
	var vbox = VBoxContainer.new()
	vbox.position = Vector2(10, 10)
	vbox.add_theme_constant_override("separation", 8)
	parameter_panel.add_child(vbox)
	
	var title_label = Label.new()
	title_label.text = "Physics Parameters"
	title_label.add_theme_font_size_override("font_size", 16)
	vbox.add_child(title_label)
	
	_create_ball_count_control(vbox)
	
	var parameters = [
		{"label": "radius", "min": RADIUS_MIN, "max": RADIUS_MAX,
 "default": RADIUS, "step": 1.0, "name": "radius"},
		{"label": "Power X", "min": POWERX_MIN, "max": POWERX_MAX,
		 "default": POWERX_DEFAULT, "step": 1.0, "name": "powerx"},
		{"label": "Power Y", "min": POWERY_MIN, "max": POWERY_MAX,
		 "default": POWERY_DEFAULT, "step": 1.0, "name": "powery"},
		{"label": "Gravity", "min": GRAV_MIN, "max": GRAV_MAX,
		 "default": GRAV_DEFAULT, "step": .01, "name": "grav"},
		{"label": "Bounce Loss", "min": BOUNCE_LOSS_MIN,
		 "max": BOUNCE_LOSS_MAX, "default": BOUNCE_LOSS_DEFAULT,
		 "step": 0.01, "name": "bounce_loss"},
		{"label": "Air Resistance", "min": AIR_RESIST_MIN,
		 "max": AIR_RESIST_MAX, "default": AIR_RESIST_DEFAULT,
		 "step": 0.001, "name": "AIR_RESIST"},
		{"label": "Rope Length", "min": ROPE_LENGTH_MIN,
		 "max": ROPE_LENGTH_MAX, "default": ROPE_LENGTH_DEFAULT,
		 "step": 1.0, "name": "rope_length"},
		{"label": "Rope Stiffness", "min": ROPE_STIFFNESS_MIN,
		 "max": ROPE_STIFFNESS_MAX, "default": ROPE_STIFFNESS_DEFAULT,
		 "step": 1.0, "name": "rope_stiffness"},
		{"label": "Rope Catch Bonus", "min": ROPE_CATCH_BONUS_MIN,
		 "max": ROPE_CATCH_BONUS_MAX, "default": ROPE_CATCH_BONUS_DEFAULT,
		 "step": 1.0, "name": "rope_catch_bonus"},
		{"label": "Pull Power", "min": PULLPOWER_MIN,
		 "max": PULLPOWER_MAX, "default": PULLPOWER_DEFAULT,
		 "step": 1.0, "name": "pullpower"},
		{"label": "Push Power", "min": PUSHPOWER_MIN,
		 "max": PUSHPOWER_MAX, "default": PUSHPOWER_DEFAULT,
		 "step": 1.0, "name": "pushpower"},
		{"label": "Orbit Power", "min": ORBITPOWER_MIN, "max": ORBITPOWER_MAX,
 "default": ORBITPOWER_DEFAULT, "step": 1.0, "name": "orbitpower"}
	]
	
	for param in parameters:
		_create_parameter_control(vbox, param)

func _create_ball_count_control(parent: VBoxContainer) -> void:
	var hbox = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 5)
	parent.add_child(hbox)
	
	var label = Label.new()
	label.text = "Ball Count:"
	label.custom_minimum_size = Vector2(120, 0)
	hbox.add_child(label)
	
	var slider = HSlider.new()
	slider.min_value = BALL_COUNT_MIN
	slider.max_value = BALL_COUNT_MAX
	slider.value = ball_count
	slider.step = 1.0
	slider.custom_minimum_size = Vector2(150, 0)
	hbox.add_child(slider)
	
	var spinbox = SpinBox.new()
	spinbox.min_value = BALL_COUNT_MIN
	spinbox.max_value = BALL_COUNT_MAX
	spinbox.value = ball_count
	spinbox.step = 1.0
	spinbox.custom_minimum_size = Vector2(100, 0)
	hbox.add_child(spinbox)
	
	parameter_controls["ball_count"] = {
		"slider": slider,
		"spinbox": spinbox,
	}
	
	slider.value_changed.connect(func(value):
		spinbox.set_value_no_signal(value)
		_on_ball_count_changed(int(value))
	)
	
	spinbox.value_changed.connect(func(value):
		slider.set_value_no_signal(clamp(value, slider.min_value,
		 slider.max_value))
		_on_ball_count_changed(int(value))
	)

func _create_parameter_control(parent: VBoxContainer,
 param: Dictionary) -> void:
	var hbox = HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 5)
	parent.add_child(hbox)
	
	var label = Label.new()
	label.text = param.label + ":"
	label.custom_minimum_size = Vector2(120, 0)
	hbox.add_child(label)
	
	var slider = HSlider.new()
	slider.min_value = param.min
	slider.max_value = param.max
	slider.step = param.step
	slider.custom_minimum_size = Vector2(150, 0)
	hbox.add_child(slider)
	
	var spinbox = SpinBox.new()
	spinbox.min_value = -999999.0
	spinbox.max_value = 999999.0
	spinbox.step = param.step
	spinbox.custom_minimum_size = Vector2(100, 0)
	hbox.add_child(spinbox)
	
	slider.value = param.default
	spinbox.value = param.default
	
	parameter_controls[param.name] = {"slider": slider, "spinbox": spinbox}
	
	slider.value_changed.connect(func(value):
		if spinbox.value != value:
			spinbox.set_value_no_signal(value)
			_on_parameter_changed(param.name, value)
	)
	
	spinbox.value_changed.connect(func(value):
		var clamped_val = clamp(value, slider.min_value,
		 slider.max_value)
		if slider.value != clamped_val:
			slider.set_value_no_signal(clamped_val)
		_on_parameter_changed(param.name, value)
	)

func _spawn_initial_balls() -> void:
	score_manager.active_balls.clear()
	
	var existing_balls = []
	for child in get_children():
		if child.has_method("get_ball_id"):
			existing_balls.append(child)
	
	for ball in existing_balls:
		ball.ball_id = next_ball_id
		next_ball_id += 1
		score_manager.register_ball(ball)
		_sync_all_parameters_to_ball(ball)
	
	var needed = ball_count - existing_balls.size()
	if needed > 0:
		for i in range(needed):
			spawn_queue.append(i)
	elif needed < 0:
		for i in range(abs(needed)):
			despawn_queue.append(existing_balls.pop_back())

func _adjust_ball_count(delta: int) -> void:
	var new_count = clampi(ball_count + delta, BALL_COUNT_MIN,
	 BALL_COUNT_MAX)
	_on_ball_count_changed(new_count)

func _on_ball_count_changed(new_count: int) -> void:
	ball_count = new_count
	var current_count = score_manager.active_balls.size()
	
	spawn_queue.clear()
	despawn_queue.clear()
	
	if new_count > current_count:
		for i in range(new_count - current_count):
			spawn_queue.append(i)
	elif new_count < current_count:
		for i in range(current_count - new_count):
			if i < score_manager.active_balls.size():
				despawn_queue.append(
				 score_manager.active_balls[
				 score_manager.active_balls.size() - 1 - i])
	
	if parameter_controls.has("ball_count"):
		var controls = parameter_controls["ball_count"]
		controls.slider.set_value_no_signal(new_count)
		controls.spinbox.set_value_no_signal(new_count)

func _process_spawn() -> void:
	if spawn_queue.is_empty(): return
	spawn_queue.pop_front()
	
	if not BouncyBall:
		print("Critical Error: BouncyBall scene could not be loaded!")
		return
	
	var new_ball = BouncyBall.instantiate()
	new_ball.ball_id = next_ball_id
	next_ball_id += 1
	
	var screen = get_viewport_rect().size
	new_ball.position = Vector2(randf_range(50, screen.x - 50),
	 randf_range(50, screen.y - 50))
	
	add_child(new_ball)
	score_manager.register_ball(new_ball)
	_sync_all_parameters_to_ball(new_ball)

func _sync_all_parameters_to_ball(ball: Node2D) -> void:
	for param_name in parameter_controls.keys():
		if param_name == "ball_count": continue
		var val = parameter_controls[param_name].spinbox.value
		var method = "set_" + param_name
		if ball.has_method(method):
			ball.call(method, val)
	
	ball.set_control_state("wasd", wasd_toggle.button_pressed)
	ball.set_control_state("rope", rope_toggle.button_pressed)
	ball.set_control_state("push", push_toggle.button_pressed)
	ball.set_control_state("gravity_pull", gravity_pull_toggle.button_pressed)

func _process_despawn() -> void:
	if despawn_queue.is_empty():
		return
	
	var ball_to_remove = despawn_queue.pop_front()
	
	if is_instance_valid(ball_to_remove):
		score_manager.unregister_ball(ball_to_remove)
		ball_to_remove.queue_free()
		print("Despawned ball " + str(ball_to_remove.ball_id))

func _on_score_update_timer() -> void:
	var score_data = score_manager.get_global_score_breakdown()
	_update_score_display(score_data)

func _update_score_display(score_data: Dictionary) -> void:
	score_label.text = "Total Score: " + str(
	 snapped(score_data.total_score, 0.01))
	
	var breakdown_text = "Force Breakdown:\n"
	for force_type in score_data.force_breakdown.keys():
		var force_value = score_data.force_breakdown[force_type]
		var percentage = (force_value / score_data.total_score * 100
		 ) if score_data.total_score > 0 else 0.0
		breakdown_text += force_type + ": " + str(snapped(force_value,
		 0.01)) + " (" + str(snapped(percentage, 0.1)) + "%)\n"
	
	force_breakdown_label.text = breakdown_text
	
	if score_data.achievements.size() > 0:
		achievement_label.text = "Achievements: " + ", ".join(
		 score_data.achievements)
		achievement_label.add_theme_color_override("font_color",
		 Color.YELLOW)
	else:
		achievement_label.text = "Achievements: None yet"
		achievement_label.add_theme_color_override("font_color",
		 Color.WHITE)

func _on_wasd_toggled(toggled: bool) -> void:
	_broadcast_control_state("wasd", toggled)

func _on_rope_toggled(toggled: bool) -> void:
	_broadcast_control_state("rope", toggled)

func _on_push_toggled(toggled: bool) -> void:
	_broadcast_control_state("push", toggled)

func _on_gravity_pull_toggled(toggled: bool) -> void:
	_broadcast_control_state("gravity_pull", toggled)

func _broadcast_control_state(control_type: String, enabled: bool) -> void:
	for ball in score_manager.active_balls:
		if is_instance_valid(ball) and ball.has_method("set_control_state"):
			ball.set_control_state(control_type, enabled)

func _on_parameter_changed(param_name: String, value: float) -> void:
	var method_name = "set_" + param_name
	
	for ball in score_manager.active_balls:
		if not is_instance_valid(ball):
			continue
		
		if ball.has_method(method_name):
			ball.call(method_name, value)
		else:
			print("Warning: Ball " + str(ball.ball_id) + " missing method: "
			 + method_name)

var dragging_panel: Panel = null
var drag_offset = Vector2.ZERO

func _on_panel_gui_input(event: InputEvent, panel: Panel,
 _panel_type: String) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			dragging_panel = panel
			drag_offset = panel.get_global_mouse_position(
			 ) - panel.global_position
		else:
			dragging_panel = null
	
	if event is InputEventMouseMotion and dragging_panel == panel:
		panel.global_position = panel.get_global_mouse_position() - drag_offset

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			scroll_accumulator += 1.0
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			scroll_accumulator -= 1.0
	
	if event.is_action_pressed("ui_cancel"):
		score_manager.reset_all_scores()
		print("Scores reset")
