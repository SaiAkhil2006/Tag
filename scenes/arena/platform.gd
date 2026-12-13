@tool
extends StaticBody2D

@export var platform_size: Vector2 = Vector2(200.0, 20.0):
	set(value):
		platform_size = Vector2(maxf(value.x, 1.0), maxf(value.y, 1.0))
		_apply_layout()

@export var platform_color: Color = Color(0.34902, 0.392157, 0.501961, 1.0):
	set(value):
		platform_color = value
		_apply_layout()

@onready var collision_shape: CollisionShape2D = $CollisionShape2D
@onready var color_rect: ColorRect = $ColorRect


func _ready() -> void:
	_apply_layout()


func _apply_layout() -> void:
	if not is_node_ready():
		return

	if collision_shape:
		var rect_shape := collision_shape.shape as RectangleShape2D
		if rect_shape == null:
			rect_shape = RectangleShape2D.new()
			collision_shape.shape = rect_shape
		elif not rect_shape.resource_local_to_scene:
			rect_shape = rect_shape.duplicate() as RectangleShape2D
			rect_shape.resource_local_to_scene = true
			collision_shape.shape = rect_shape
		rect_shape.size = platform_size

	if color_rect:
		var half := platform_size * 0.5
		color_rect.offset_left = -half.x
		color_rect.offset_top = -half.y
		color_rect.offset_right = half.x
		color_rect.offset_bottom = half.y
		color_rect.color = platform_color
