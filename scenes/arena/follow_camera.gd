extends Camera2D
class_name FollowCamera

@export var target_path: NodePath
@export var snap_distance: float = 220.0

var target: Node2D = null


func _ready() -> void:
	if target == null and not target_path.is_empty():
		target = get_node_or_null(target_path) as Node2D
	snap_to_target()


func set_target(new_target: Node2D) -> void:
	target = new_target
	snap_to_target()


func set_bounds(bounds: Rect2) -> void:
	if not bounds.has_area():
		return
	limit_left = int(floor(bounds.position.x))
	limit_top = int(floor(bounds.position.y))
	limit_right = int(ceil(bounds.end.x))
	limit_bottom = int(ceil(bounds.end.y))


func snap_to_target() -> void:
	if not is_instance_valid(target):
		return
	global_position = target.global_position
	reset_smoothing()


func _process(_delta: float) -> void:
	if not is_instance_valid(target):
		return
	if global_position.distance_to(target.global_position) > snap_distance:
		global_position = target.global_position
		reset_smoothing()
	else:
		global_position = target.global_position
