@tool
extends Area2D
class_name Ladder

@export var ladder_size: Vector2 = Vector2(28.0, 140.0):
	set(value):
		ladder_size = Vector2(maxf(value.x, 8.0), maxf(value.y, 16.0))
		_apply_layout()

@export var cutout_width: float = 26.0
@export var top_grab_margin: float = 8.0
@export var top_cutout_clearance: float = 10.0
@export var one_way_cap_height: float = 8.0
@export var one_way_cap_offsets_y: PackedFloat32Array = PackedFloat32Array([8.0])
@export var draw_debug_overlay: bool = false:
	set(value):
		draw_debug_overlay = value
		queue_redraw()

@onready var collision_shape: CollisionShape2D = get_node_or_null("CollisionShape2D")


func _ready() -> void:
	add_to_group("ladders")
	collision_layer = 0
	collision_mask = 1
	monitoring = true
	monitorable = true
	_apply_layout()


func _apply_layout() -> void:
	if not is_node_ready():
		return
	if collision_shape:
		var rect_shape := collision_shape.shape as RectangleShape2D
		if rect_shape == null:
			rect_shape = RectangleShape2D.new()
			rect_shape.resource_local_to_scene = true
			collision_shape.shape = rect_shape
		elif not rect_shape.resource_local_to_scene:
			rect_shape = rect_shape.duplicate() as RectangleShape2D
			rect_shape.resource_local_to_scene = true
			collision_shape.shape = rect_shape
		rect_shape.size = ladder_size
		collision_shape.position = Vector2.ZERO
	queue_redraw()


func get_ladder_world_rect() -> Rect2:
	return Rect2(global_position - ladder_size * 0.5, ladder_size)


func get_top_y() -> float:
	return global_position.y - ladder_size.y * 0.5 + top_grab_margin


func get_bottom_y() -> float:
	return global_position.y + ladder_size.y * 0.5


func get_cutout_world_rect() -> Rect2:
	var half_w := cutout_width * 0.5
	var top_y := get_top_y() - top_cutout_clearance
	var bottom_y := get_bottom_y()
	return Rect2(Vector2(global_position.x - half_w, top_y), Vector2(cutout_width, maxf(bottom_y - top_y, 0.0)))


func get_one_way_cap_world_rects() -> Array[Rect2]:
	var caps: Array[Rect2] = []
	var half_w := cutout_width * 0.5
	var area_top := global_position.y - ladder_size.y * 0.5
	for offset_y in one_way_cap_offsets_y:
		var cap_y := area_top + offset_y
		caps.append(Rect2(Vector2(global_position.x - half_w, cap_y), Vector2(cutout_width, one_way_cap_height)))
	return caps


func _draw() -> void:
	if not draw_debug_overlay:
		return
	var r := Rect2(-ladder_size * 0.5, ladder_size)
	draw_rect(r, Color(0.2, 0.9, 0.3, 0.2), true)
	draw_rect(r, Color(0.2, 0.9, 0.3, 0.8), false, 1.5)
	var area_top := -ladder_size.y * 0.5
	for offset_y in one_way_cap_offsets_y:
		var cap := Rect2(-cutout_width * 0.5, area_top + offset_y, cutout_width, one_way_cap_height)
		draw_rect(cap, Color(1.0, 0.85, 0.1, 0.7), false, 1.5)
