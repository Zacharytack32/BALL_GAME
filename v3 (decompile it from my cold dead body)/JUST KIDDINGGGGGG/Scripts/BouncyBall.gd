# BouncyBall.gd - OPTIMIZED VERSION
# Key optimizations:
# 1. Uses spatial hash for collision checks instead of linear iteration
# 2. Caches inputs from scene manager instead of polling
# 3. Pre-allocates current_forces_buffer dictionary
# 4. Rope rendering only updates when dirty (state change)
# 5. Short-circuits disabled controls early

extends Node2D

# Physics
var POWERY: float
var POWERX: float
var GRAV: float
var BOUNCE_LOSS: float
var AIR_RESIST: float
var RADIUS = 20.0
const SEGMENTS = 64
var ball_prev_position = Vector2.ZERO

var velocity = Vector2.ZERO
var local_boundary: PackedVector2Array = []

# Rope
var ROPE_LENGTH: float
var ROPE_STIFFNESS: float
var ROPE_CATCH_BONUS: float
var is_roped = false
var rope_frame_cache = false

# OPTIMIZATION: Rope rendering cache
var rope_polyline_cache: PackedVector2Array = []
var rope_cache_dirty = true

# Gravity pull
var PULLPOWER: float 
var PUSHPOWER: float 
var ORBITPOWER: float 
const ORBITCONSTANT = 10.0
var grav_prep: float
var orbit_grav_prep: float
const ORBIT_GRAV_PREP_TIMER = .10
var pull_grav_state = false
var orbit_grav_state = false

# Scoring
var total_score = 0.0
var force_scores = {
	"jump": 0.0,
	"rope": 0.0,
	"push": 0.0,
	"gravity_pull": 0.0,
	"bounce": 0.0,
	"ball_collision": 0.0,
	"ball_on_ball_action": 0.0
}
var last_bounce_impulse = 0.0

# OPTIMIZATION: Pre-allocated forces buffer to reduce GC pressure
var current_forces_buffer = {
	"jump": Vector2.ZERO,
	"rope": Vector2.ZERO,
	"push": Vector2.ZERO,
	"gravity_pull": Vector2.ZERO,
	"bounce": Vector2.ZERO,
	"ball_collision": Vector2.ZERO,
	"ball_on_ball_action": Vector2.ZERO
}

# Controls
var controls_enabled = {
	"wasd": true,
	"rope": true,
	"push": true,
	"gravity_pull": true
}

# OPTIMIZATION: Cached inputs from scene manager
var cached_inputs: Dictionary = {}

# OPTIMIZATION: Spatial hash references
var spatial_hash: Dictionary = {}
var spatial_grid_size: float = 25.0

# Identity
var ball_id: int
var other_balls: Array = []

func _ready():
	print("Ball " + str(ball_id) + " initialized at position: " + str(
	 position))
	
	# DEBUG
	await get_tree().process_frame
	print("Ball " + str(ball_id) + " - POWERX: " + str(POWERX) + ", POWERY: " + 
	 str(POWERY) + ", GRAV: " + str(GRAV))
	print("Ball " + str(ball_id) + " - controls_enabled: " + str(
	 controls_enabled))
	
	for side in range(SEGMENTS):
		var angle = TAU * side / SEGMENTS
		local_boundary.append(Vector2(cos(angle) * RADIUS,
		 sin(angle) * RADIUS))
	local_boundary.append(local_boundary[0])
	
	var parent = get_parent()
	for child in parent.get_children():
		if child != self and child.has_method("get_ball_id"):
			other_balls.append(child)
	
	for side in range(SEGMENTS):
		var angle = TAU * side / SEGMENTS
		local_boundary.append(Vector2(cos(angle) * RADIUS,
		 sin(angle) * RADIUS))
	local_boundary.append(local_boundary[0])
	

# OPTIMIZATION: Setter for spatial hash (called from scene manager)
func set_spatial_hash(new_hash: Dictionary, grid_size: float) -> void:
	spatial_hash = new_hash
	spatial_grid_size = grid_size

# OPTIMIZATION: Setter for cached inputs (called from scene manager)
func set_cached_inputs(inputs: Dictionary) -> void:
	cached_inputs = inputs

func _physics_process(delta: float) -> void:
	var mouse_pos = get_global_mouse_position()
	var vect_to_mouse = mouse_pos - position
	var dist_to_mouse = max(vect_to_mouse.length(), 1.0)
	var normalized_vect_to_mouse = vect_to_mouse.normalized()
	var tangent_of_vect_to_mouse = Vector2(-vect_to_mouse.y, vect_to_mouse.x)
	
	if not has_meta("debug_printed"):
		set_meta("debug_printed", true)
		print("First physics frame - cached_inputs: " + str(
		 cached_inputs.keys()))
		
	for force_key in current_forces_buffer.keys():
		current_forces_buffer[force_key] = Vector2.ZERO
	var current_forces = current_forces_buffer
	
	# Update timers
	if grav_prep > 0:
		grav_prep -= delta
	if orbit_grav_prep > 0:
		orbit_grav_prep -= delta
	
	# OPTIMIZATION: Short-circuit disabled controls
	if controls_enabled.wasd:
		if cached_inputs.get("Up", false):
			velocity.y -= POWERY
			current_forces.jump += Vector2(0, POWERY)
		if cached_inputs.get("Down", false):
			velocity.y += POWERY
			current_forces.jump += Vector2(0, POWERY)
		if cached_inputs.get("Left", false):
			velocity.x -= POWERX
			current_forces.jump += Vector2(POWERX, 0)
		if cached_inputs.get("Right", false):
			velocity.x += POWERX
			current_forces.jump += Vector2(POWERX, 0)
	
	# Click prep for grav pull (double-click detection)
	if controls_enabled.gravity_pull and cached_inputs.get("ClickL_just_pressed", false):
		if grav_prep > 0:  # Second click within time window
			pull_grav_state = true
		else:  # First click, start timer
			grav_prep = 0.25
	
	# Gravity pull (only active after double-click)
	if controls_enabled.gravity_pull and cached_inputs.get("ClickL_pressed", false):
		if pull_grav_state:
			var force = PULLPOWER * 1000 * normalized_vect_to_mouse * delta / sqrt(dist_to_mouse)
			velocity += force
			current_forces.gravity_pull += force.abs()
	else:
		pull_grav_state = false
	
	# Push (right click)
	if controls_enabled.push and cached_inputs.get("ClickR_pressed", false):
		var force = -PUSHPOWER * 1000 * normalized_vect_to_mouse * delta / sqrt(dist_to_mouse)
		velocity += force
		current_forces.push += force.abs()
	
	# Click prep for orbit
	if controls_enabled.gravity_pull and cached_inputs.get("WheelUp", false):
		if orbit_grav_prep > 0 and controls_enabled.gravity_pull:
			orbit_grav_state = true
		orbit_grav_prep = ORBIT_GRAV_PREP_TIMER
	
	if controls_enabled.gravity_pull and cached_inputs.get("WheelDown", false):
		if orbit_grav_prep > 0 and controls_enabled.gravity_pull:
			orbit_grav_state = true
		orbit_grav_prep = ORBIT_GRAV_PREP_TIMER
	
		# Orbit (scroll up / down)
	var scroll_amount = cached_inputs.get("scroll_amount", 0.0)

	if controls_enabled.gravity_pull and scroll_amount != 0.0:
		if orbit_grav_prep > 0:
			orbit_grav_state = true
		orbit_grav_prep = ORBIT_GRAV_PREP_TIMER
	
				# Apply orbit force scaled by scroll magnitude
		var orbit_direction = sign(scroll_amount)
		var scroll_magnitude = abs(scroll_amount)
		var force = (ORBITPOWER * ORBITCONSTANT * orbit_direction * 
					 tangent_of_vect_to_mouse * scroll_magnitude * delta / sqrt(dist_to_mouse))
		velocity += force
		current_forces.gravity_pull += force.abs()
	else:
		if orbit_grav_prep <= 0:
			orbit_grav_state = false
	
	# Rope (left click)
	if controls_enabled.rope and cached_inputs.get("ClickL_pressed", false):
		if dist_to_mouse < ROPE_LENGTH + ROPE_CATCH_BONUS:
			is_roped = true
			pull_grav_state = false
		
		# OPTIMIZATION: Mark dirty every frame while rope is active
		if is_roped:
			rope_cache_dirty = true
		
		if is_roped and dist_to_mouse > ROPE_LENGTH:
			var stretch = dist_to_mouse - ROPE_LENGTH
			var pull_magnitude = ROPE_STIFFNESS * 1000 * (stretch / ROPE_LENGTH)
			var force = normalized_vect_to_mouse * pull_magnitude * delta
			velocity += force
			current_forces.rope += force.abs()
			
			var v_along_rope = velocity.dot(normalized_vect_to_mouse)
			if v_along_rope > 0:
				var stretch_ratio = clamp(stretch / (RADIUS * 2.0), 0.0, 1.0)
				var damp_force = normalized_vect_to_mouse * v_along_rope * 0.025 * stretch_ratio
				velocity -= damp_force
				current_forces.rope += damp_force.abs()
	else:
		is_roped = false
	
	# Apply gravity and air resistance
	velocity.y += GRAV * 100 * 3 * delta
	velocity *= AIR_RESIST
	
	# Update position
	position += velocity * delta
	
	# OPTIMIZATION: Use spatial hash for collision culling
	_check_ball_collisions_optimized(current_forces)
	_check_wall_collisions(current_forces)
	
	_update_score(current_forces)
	if is_roped or rope_frame_cache != is_roped:
		queue_redraw()
	
	rope_frame_cache = is_roped

# OPTIMIZATION: Uses spatial hash instead of linear iteration
func _check_ball_collisions_optimized(current_forces: Dictionary) -> void:
	var FRICTION_COEFF = 0.1
	var delta = get_physics_process_delta_time()
	
	var my_cell = (position / spatial_grid_size).floor()
	var my_cell_key = Vector2i(int(my_cell.x), int(my_cell.y))

# Keep the fixed 3×3 grid but use Vector2i
	var nearby_cells = [
	my_cell_key,
	my_cell_key + Vector2i(1, 0), my_cell_key + Vector2i(-1, 0),
	my_cell_key + Vector2i(0, 1), my_cell_key + Vector2i(0, -1),
	my_cell_key + Vector2i(1, 1), my_cell_key + Vector2i(1, -1),
	my_cell_key + Vector2i(-1, 1), my_cell_key + Vector2i(-1, -1)
]

	for cell_coords in nearby_cells:
		if not spatial_hash.has(cell_coords):  # Use Vector2i directly
			continue
	
		var nearby_balls = spatial_hash[cell_coords]
		
		for other_ball in nearby_balls:
			if other_ball == self or not is_instance_valid(other_ball):
				continue
			
			var rel_vel = velocity - other_ball.velocity
			var frame_offset = rel_vel * delta
			var dist_vec = position - other_ball.position
			var combined_radius = RADIUS + other_ball.RADIUS
			var current_dist = dist_vec.length()
			
			# OPTIMIZATION: Early exit if definitely too far
			if current_dist > combined_radius + frame_offset.length() * 1.5:
				continue
			
			var is_colliding = false
			var impact_normal = Vector2.ZERO
			
			if current_dist < combined_radius:
				is_colliding = true
				impact_normal = dist_vec / max(current_dist, 0.001)
			elif frame_offset.length() > 0.1:
				var a_param = frame_offset.dot(frame_offset)
				var b_param = 2.0 * dist_vec.dot(frame_offset)
				var c_param = dist_vec.dot(dist_vec) - (combined_radius * combined_radius)
				
				var discriminant = b_param * b_param - 4.0 * a_param * c_param
				if discriminant >= 0:
					var t_val = (-b_param - sqrt(discriminant)) / (2.0 * a_param)
					if t_val >= 0.0 and t_val <= 1.0:
						is_colliding = true
						position += velocity * delta * t_val
						impact_normal = (position - other_ball.position).normalized()
			
			if is_colliding:
				var normal_vec = impact_normal
				var relative_vel = velocity - other_ball.velocity
				var rel_speed_normal = relative_vel.dot(normal_vec)
				
				if rel_speed_normal < 0:
					var impulse_mag = (1.0 + BOUNCE_LOSS) * rel_speed_normal / 2.0
					var impulse_vec = impulse_mag * normal_vec
					
					var tangent_vec = Vector2(-normal_vec.y, normal_vec.x)
					var friction_vec = tangent_vec * (relative_vel.dot(tangent_vec) * FRICTION_COEFF)
					
					var total_impulse = impulse_vec + friction_vec
					velocity -= total_impulse
					other_ball.velocity += total_impulse
					
					current_forces.ball_on_ball_action += total_impulse.abs()
					
					var overlap = combined_radius - (position - other_ball.position).length()
					if overlap > 0:
						position += normal_vec * overlap * 0.5
						other_ball.position -= normal_vec * overlap * 0.5

func _check_wall_collisions(current_forces: Dictionary) -> void:
	var screen_size = get_viewport_rect().size
	var bounce_impulse = 0.0
	
	if position.y + RADIUS > screen_size.y:
		position.y = screen_size.y - RADIUS
		bounce_impulse = abs(velocity.y * (1.0 + BOUNCE_LOSS))
		velocity.y = -velocity.y * BOUNCE_LOSS
		current_forces.bounce += Vector2(0, bounce_impulse)
		last_bounce_impulse = bounce_impulse
	
	if position.y - RADIUS < 0:
		position.y = RADIUS
		bounce_impulse = abs(velocity.y * (1.0 + BOUNCE_LOSS))
		velocity.y = -velocity.y * BOUNCE_LOSS
		current_forces.bounce += Vector2(0, bounce_impulse)
		last_bounce_impulse = bounce_impulse
	
	if position.x - RADIUS < 0:
		position.x = RADIUS
		bounce_impulse = abs(velocity.x * (1.0 + BOUNCE_LOSS))
		velocity.x = -velocity.x * BOUNCE_LOSS
		current_forces.bounce += Vector2(bounce_impulse, 0)
		last_bounce_impulse = bounce_impulse
	
	if position.x + RADIUS > screen_size.x:
		position.x = screen_size.x - RADIUS
		bounce_impulse = abs(velocity.x * (1.0 + BOUNCE_LOSS))
		velocity.x = -velocity.x * BOUNCE_LOSS
		current_forces.bounce += Vector2(bounce_impulse, 0)
		last_bounce_impulse = bounce_impulse

func _update_score(forces: Dictionary) -> void:
	for force_type in forces.keys():
		var magnitude = forces[force_type].length()
		
		if force_type == "bounce" and magnitude < 1500.0:
			continue
		if force_type == "ball_on_ball_action" and magnitude < 750.0:
			continue
		
		force_scores[force_type] += magnitude
		total_score += magnitude

func get_ball_id() -> int:
	return ball_id

func get_score_breakdown() -> Dictionary:
	return {
		"total_score": total_score,
		"force_breakdown": force_scores.duplicate(),
		"ball_id": ball_id
	}

func set_control_state(control_type: String, enabled: bool) -> void:
	if controls_enabled.has(control_type):
		controls_enabled[control_type] = enabled
		
func set_radius(value: float) -> void:
	RADIUS = value
	queue_redraw()

func set_powerx(value: float) -> void:
	POWERX = value

func set_powery(value: float) -> void:
	POWERY = value

func set_grav(value: float) -> void:
	GRAV = value

func set_bounce_loss(value: float) -> void:
	BOUNCE_LOSS = value

func set_AIR_RESIST(value: float) -> void:
	AIR_RESIST = value

func set_rope_length(value: float) -> void:
	ROPE_LENGTH = value

func set_rope_stiffness(value: float) -> void:
	ROPE_STIFFNESS = value

func set_rope_catch_bonus(value: float) -> void:
	ROPE_CATCH_BONUS = value

func set_pullpower(value: float) -> void:
	PULLPOWER = value

func set_pushpower(value: float) -> void:
	PUSHPOWER = value
	
func set_orbitpower(value: float) -> void:
	ORBITPOWER = value
	
func reset_score() -> void:
	total_score = 0.0
	for force_type in force_scores.keys():
		force_scores[force_type] = 0.0

func _draw():
	draw_circle(Vector2.ZERO, RADIUS, Color(0.0, 0.702, 0.659, 1.0), true)
	#draw_polyline(local_boundary, Color(0.0, 0.702, 0.659, 1.0), 0, true)
	
	if is_roped:
		# OPTIMIZATION: Only recalculate rope polyline if dirty
		if rope_cache_dirty:
			rope_polyline_cache = _calculate_rope_curve()
			rope_cache_dirty = false
		
		draw_polyline(rope_polyline_cache, Color(0.529, 0.306, 0.063, 1.0),
		 2.0, true)

func _calculate_rope_curve() -> PackedVector2Array:
	var mouse_local = get_local_mouse_position()
	var dist = mouse_local.length()
	var slack = pow(max(0, ROPE_LENGTH - dist) / ROPE_LENGTH, 1.5) * 150.0
	var mid = mouse_local / 2.0
	var sag = mid + Vector2(0, slack)
	
	var rope_points = PackedVector2Array()
	for i in range(16):
		var t = i / 15.0
		var q0 = Vector2.ZERO.lerp(sag, t)
		var q1 = sag.lerp(mouse_local, t)
		rope_points.append(q0.lerp(q1, t))
	
	return rope_points
