extends Node2D
# JUMP
const POWERY = 1000
const POWERX = 750
#const POWER = 1000

# BALLQUALZ
const RADIUS = 20.0
const GRAV = 981.0*3.0
const BOUNCE_LOSS = .9
const AIR_RESIST = (1 - .01) #.01 is the resis; total is the multiplier
const BORDER_WIDTH = 0
const SEGMENTS = 64

var velocity = Vector2(0.0, 0.0)
var local_boundary : PackedVector2Array = []

# ROPE TRAITS
const ROPE_LENGTH = 100.0
const ROPE_STIFFNESS = 20000.0
const ROPE_CATCH_BONUS = 25

var is_roped = false

# MOUSE GRAV TRAITS
const PULLPOWER = 50000

var grav_prep = 0
var pull_grav_state = 0
#func check_intersect()
	
	



func _ready():
	for side in range(SEGMENTS - 1):
		var angle = TAU * side / SEGMENTS
		local_boundary.append(Vector2(
			cos(angle) * RADIUS,
			sin(angle) * RADIUS
		))
	local_boundary.append(local_boundary[0])
	return local_boundary

func _physics_process(delta: float) -> void:
	
	var mouse_pos = get_global_mouse_position()
	var vect_to_mouse = mouse_pos - position
	var dist_to_mouse = max(vect_to_mouse.length(),1)
	var normalized_vect_to_mouse = vect_to_mouse.normalized()
	
	# tick timers
	if grav_prep > 0:
		grav_prep -= 1 * delta
		
	### HANDLE INPUTS (LOOK HERE!!!) ###
	if Input.is_action_just_pressed("Up"): # Replace with your WASD map names
		velocity.y -= POWERY
	if Input.is_action_just_pressed("Down"):
		velocity.y += POWERY
	if Input.is_action_just_pressed("Left"):
		velocity.x -= POWERX
	if Input.is_action_just_pressed("Right"):
		velocity.x += POWERX
		
		# CLICK CHECK!
	if Input.is_action_just_pressed("ClickL"):
		
		#if click while prepped, grav state
		if grav_prep > 0 :
			pull_grav_state = true
	
		# set .s timer
		grav_prep = 0.25 
		
			
		# PUSH 
	if Input.is_action_pressed("ClickR"):
		velocity += -PULLPOWER * normalized_vect_to_mouse * delta / sqrt(dist_to_mouse)
		
		# ROPE
	if Input.is_action_pressed("ClickL"):
		# attach rope if within roping distance
		if dist_to_mouse < ROPE_LENGTH + ROPE_CATCH_BONUS:
			is_roped = true
			pull_grav_state = false
		
		if dist_to_mouse > ROPE_LENGTH and is_roped: 
			# V2. State-Dependent Damping
			# Damp based on stretch (As stretch -> 0, pull -> 0.)
			var stretch = dist_to_mouse - ROPE_LENGTH
			var pull_magnitude = ROPE_STIFFNESS * (stretch / ROPE_LENGTH)
			velocity += normalized_vect_to_mouse * pull_magnitude * delta
			
			# DOT PRODUCT!!!!
			var v_along_rope = velocity.dot(normalized_vect_to_mouse)
			
			if v_along_rope > 0:
				var max_damp = 0.025
				var stretch_ratio = clamp(stretch / (RADIUS * 2.0), 0.0, 1.0)
				
				# Apply the damping
				velocity -= normalized_vect_to_mouse * v_along_rope * max_damp * stretch_ratio
		
			
	else:
		is_roped = false # unropes when unclicked
		
		
		
		# GRAV PULL
	if Input.is_action_pressed("ClickL"):
		if pull_grav_state == true:
			#pull
			velocity += PULLPOWER * normalized_vect_to_mouse * delta / sqrt(dist_to_mouse)
	else:
		pull_grav_state = false # degravs when unclicked (i don't wanna attach it to grav func because on click type)
			
			
	
	
	# perf GRAV
	velocity.y += GRAV * delta
	# perf AIR_RESIST
	velocity = velocity * AIR_RESIST
	# perf motion
	position += velocity * delta
	
	# collide with floor
	var screen_floor = get_viewport_rect().size.y
	if position.y + RADIUS > screen_floor:
		position.y = screen_floor - RADIUS
		velocity.y = -velocity.y * BOUNCE_LOSS
	# collide with roof
	var screen_roof = 0
	if position.y - RADIUS < screen_roof:
		position.y = screen_roof + RADIUS
		velocity.y = -velocity.y * BOUNCE_LOSS
		
	#collide with left border
	var screen_left = 0
	if position.x - RADIUS < screen_left:
		position.x = screen_left + RADIUS
		velocity.x = -velocity.x * BOUNCE_LOSS
		# collide with roof
	var screen_right = get_viewport_rect().size.x 
	if position.x + RADIUS > screen_right:
		position.x = screen_right - RADIUS
		velocity.x = -velocity.x * BOUNCE_LOSS
		
	# collide with wallz
	
	
	queue_redraw()
	

func _draw():
	
	#draw ball
	draw_circle(Vector2.ZERO, RADIUS, Color(0.0, 0.702, 0.659, 1.0), true)
	draw_polyline(local_boundary, Color(0.0, 0.702, 0.659, 1.0), BORDER_WIDTH, true)
	
	#draw ROPE if roped
	if is_roped: 
		var mouse_pos = get_local_mouse_position()
		var dist = Vector2.ZERO.distance_to(mouse_pos)
		#SAG MODIFIER
		var slack =  pow(max(0, ROPE_LENGTH - dist) / ROPE_LENGTH, 1.5) * 150.0 # dist * SLACK_CONST / ROPE_LENGTH # alt slack type?
		var sag_vector = Vector2(0,slack)
		
		var mid_point = (Vector2.ZERO + mouse_pos) / 2.0 
		var sag_point = mid_point + sag_vector
		
		var rope_segments  = 15
		var rope_points = PackedVector2Array() 
		for segment in range(rope_segments + 1):
			# Standard Quadratic Bézier Formula: 
			# (1-t)^2*A + 2(1-t)t*C + t^2*B
			var t = segment / float(rope_segments)
			var q0 = Vector2.ZERO.lerp(sag_point, t)
			var q1 = sag_point.lerp(mouse_pos, t)
			rope_points.append(q0.lerp(q1, t))
			
		draw_polyline(rope_points, Color(0.529, 0.306, 0.063, 1.0), 2.0, true)
		#draw_line(Vector2.ZERO, get_local_mouse_position(), Color(0.529, 0.306, 0.063, 1.0), 2.0)
		
	pass
