extends Node

# Global score tracking for all balls
var global_total_score = 0.0
var global_force_scores = {
	"jump": 0.0,
	"rope": 0.0,
	"push": 0.0,
	"gravity_pull": 0.0,
	"bounce": 0.0,
	"ball_on_ball_action": 0.0
}

var active_balls = []
var score_multiplier = 1.0

# Score thresholds for achievements/upgrades
var score_thresholds = {
	
}

# Achievement tracking
var achievements_unlocked = []
var upgrade_points = 0

func _ready():
	print("Score Manager initialized")
	
func register_ball(ball_node: Node2D) -> void:
	if ball_node.has_method("get_score_breakdown"):
		active_balls.append(ball_node)
		print("Ball " + str(ball_node.ball_id) + " registered with Score Manager")
	else:
		print("Warning: Ball node does not have scoring methods")

func unregister_ball(ball_node: Node2D) -> void:
	var index = active_balls.find(ball_node)
	if index != -1:
		active_balls.remove_at(index)
		print("Ball unregistered from Score Manager")

func update_global_scores() -> void:
	var old_global_score = global_total_score
	global_total_score = 0.0
	
	# Reset global force scores
	for force_type in global_force_scores.keys():
		global_force_scores[force_type] = 0.0
	
	# Aggregate scores from all active balls
	for ball in active_balls:
		if is_instance_valid(ball) and ball.has_method("get_score_breakdown"):
			var ball_scores = ball.get_score_breakdown()
			global_total_score += ball_scores.total_score
			
			for force_type in ball_scores.force_breakdown.keys():
				if global_force_scores.has(force_type):
					global_force_scores[force_type] += ball_scores.force_breakdown[force_type]
		else:
			print("Warning: Invalid ball node in active_balls")
	
	# Apply score multiplier
	global_total_score *= score_multiplier
	for force_type in global_force_scores.keys():
		global_force_scores[force_type] *= score_multiplier
	
	# Check for new achievements
	_check_achievements(old_global_score, global_total_score)

func get_global_score_breakdown() -> Dictionary:
	update_global_scores()
	return {
		"total_score": global_total_score,
		"force_breakdown": global_force_scores.duplicate(),
		"active_balls_count": active_balls.size(),
		"achievements": achievements_unlocked.duplicate(),
		"upgrade_points": upgrade_points
	}

func set_score_multiplier(multiplier: float) -> void:
	score_multiplier = max(0.1, multiplier)
	print("Score multiplier set to: " + str(score_multiplier))

func add_upgrade_points(points: int) -> void:
	upgrade_points += points
	print("Upgrade points increased by " + str(points) + ". Total: " + str(upgrade_points))

func _check_achievements(old_score: float, new_score: float) -> void:
	for achievement_name in score_thresholds.keys():
		var threshold = score_thresholds[achievement_name]
		if old_score < threshold and new_score >= threshold:
			if not achievements_unlocked.has(achievement_name):
				achievements_unlocked.append(achievement_name)
				unlock_achievement(achievement_name)
				add_upgrade_points(10)  # 10 points per achievement

func unlock_achievement(achievement_name: String) -> void:
	print("=== ACHIEVEMENT UNLOCKED: " + achievement_name.to_upper() + " ===")
	# Here you could trigger visual effects, sound, etc.

func get_force_category_percentage(force_type: String) -> float:
	if not global_force_scores.has(force_type):
		return 0.0
	
	var total_forces = 0.0
	for force in global_force_scores.values():
		total_forces += force
	
	if total_forces == 0:
		return 0.0
	
	return (global_force_scores[force_type] / total_forces) * 100

func reset_all_scores() -> void:
	global_total_score = 0.0
	for force_type in global_force_scores.keys():
		global_force_scores[force_type] = 0.0
	
	for ball in active_balls:
		if is_instance_valid(ball) and ball.has_method("reset_score"):
			ball.reset_score()
	
	print("All scores have been reset")

func get_upgrade_suggestions() -> Array:
	var suggestions = []
	
	var jump_percentage = get_force_category_percentage("jump")
	var rope_percentage = get_force_category_percentage("rope")
	var push_percentage = get_force_category_percentage("push")
	var gravity_pull_percentage = get_force_category_percentage("gravity_pull")
	var bounce_percentage = get_force_category_percentage("bounce")
	
	# Suggest upgrades based on most used mechanics
	if jump_percentage > 30:
		suggestions.append("Consider upgrading jump power and control")
	if rope_percentage > 25:
		suggestions.append("Rope mastery detected - upgrade rope length and stiffness")
	if push_percentage > 25:
		suggestions.append("Push force specialist - upgrade push power")
	if gravity_pull_percentage > 20:
		suggestions.append("Gravity manipulation detected - upgrade pull power")
	if bounce_percentage > 40:
		suggestions.append("Bounce master - upgrade bounce efficiency")
	
	return suggestions
