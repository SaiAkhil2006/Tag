extends Sprite2D
class_name SolidForeground

@export var generate_collision: bool = true
@export_range(0.0, 1.0, 0.05) var alpha_threshold: float = 0.5
@export_range(1, 16, 1) var cell_size: int = 4
@export_flags_2d_physics var collision_layer: int = 1
@export_flags_2d_physics var collision_mask: int = 0
@export_flags_2d_physics var one_way_cap_layer: int = 2
@export var ladders_container_path: NodePath
@export var pass_through_rects: Array[Rect2] = []

var _collision_body: StaticBody2D = null
var _caps_body: StaticBody2D = null
var _generated_rect_count: int = 0
var _generated_cap_count: int = 0


func _ready() -> void:
	if generate_collision:
		rebuild_collision()


func get_world_rect() -> Rect2:
	if texture == null:
		return Rect2(global_position, Vector2.ZERO)
	var tex_size := texture.get_size()
	var scaled_size := tex_size * scale.abs()
	if centered:
		return Rect2(global_position - scaled_size * 0.5, scaled_size)
	return Rect2(global_position, scaled_size)


func get_generated_rect_count() -> int:
	return _generated_rect_count


func get_generated_cap_count() -> int:
	return _generated_cap_count


func _collect_ladder_geometry(w: int, h: int) -> Dictionary:
	var cutouts: Array[Rect2] = []
	var caps: Array[Rect2] = []
	var local_offset := -Vector2(w, h) * 0.5 if centered else Vector2.ZERO

	var container: Node = null
	if not ladders_container_path.is_empty():
		container = get_node_or_null(ladders_container_path)
	if container == null:
		return {"cutouts": cutouts, "caps": caps}

	for child in container.get_children():
		if child.has_method("get_cutout_world_rect"):
			var world_cutout: Rect2 = child.get_cutout_world_rect()
			cutouts.append(_world_rect_to_image_rect(world_cutout, local_offset))
		if child.has_method("get_one_way_cap_world_rects"):
			var world_caps: Array[Rect2] = child.get_one_way_cap_world_rects()
			for wc in world_caps:
				caps.append(_world_rect_to_image_rect(wc, local_offset))

	return {"cutouts": cutouts, "caps": caps}


func _world_rect_to_image_rect(world_rect: Rect2, local_offset: Vector2) -> Rect2:
	var p0 := to_local(world_rect.position) - local_offset
	var p1 := to_local(world_rect.end) - local_offset
	var min_p := Vector2(minf(p0.x, p1.x), minf(p0.y, p1.y))
	var max_p := Vector2(maxf(p0.x, p1.x), maxf(p0.y, p1.y))
	return Rect2(min_p, max_p - min_p)


func rebuild_collision() -> void:
	if _collision_body != null and is_instance_valid(_collision_body):
		_collision_body.queue_free()
		_collision_body = null
	if _caps_body != null and is_instance_valid(_caps_body):
		_caps_body.queue_free()
		_caps_body = null
	_generated_rect_count = 0
	_generated_cap_count = 0

	if texture == null:
		return

	var img := texture.get_image()
	if img == null or img.is_empty():
		push_warning("SolidForeground: Could not extract image from texture '%s'." % texture.resource_path)
		return

	var w := img.get_width()
	var h := img.get_height()
	var step := maxi(cell_size, 1)
	var ladder_geo := _collect_ladder_geometry(w, h)
	var cutouts: Array[Rect2] = []
	for c in ladder_geo["cutouts"]:
		cutouts.append(c)
	for pr in pass_through_rects:
		if pr.size.x > 0.0 and pr.size.y > 0.0:
			cutouts.append(pr)
	var caps: Array[Rect2] = ladder_geo["caps"]

	var rects := _build_merged_rects(img, w, h, step, alpha_threshold, cutouts)

	_collision_body = StaticBody2D.new()
	_collision_body.name = "ForegroundCollision"
	_collision_body.collision_layer = collision_layer
	_collision_body.collision_mask = collision_mask
	add_child(_collision_body)

	var local_offset := -Vector2(w, h) * 0.5 if centered else Vector2.ZERO
	for r in rects:
		var shape_node := CollisionShape2D.new()
		var rect_shape := RectangleShape2D.new()
		rect_shape.size = r.size
		shape_node.shape = rect_shape
		shape_node.position = local_offset + r.position + r.size * 0.5
		_collision_body.add_child(shape_node)

	_generated_rect_count = rects.size()

	if not caps.is_empty():
		_caps_body = StaticBody2D.new()
		_caps_body.name = "LadderCapsCollision"
		_caps_body.collision_layer = one_way_cap_layer
		_caps_body.collision_mask = 0
		add_child(_caps_body)

		for cap in caps:
			if cap.size.x <= 0.0 or cap.size.y <= 0.0:
				continue
			var cap_shape_node := CollisionShape2D.new()
			var cap_rect_shape := RectangleShape2D.new()
			cap_rect_shape.size = cap.size
			cap_shape_node.shape = cap_rect_shape
			cap_shape_node.position = local_offset + cap.position + cap.size * 0.5
			cap_shape_node.one_way_collision = true
			cap_shape_node.one_way_collision_margin = 4.0
			_caps_body.add_child(cap_shape_node)
			_generated_cap_count += 1


func _is_point_in_cutouts(pt: Vector2, cutouts: Array[Rect2]) -> bool:
	for c in cutouts:
		if c.has_point(pt):
			return true
	return false


func _subtract_rect(rect: Rect2, cut: Rect2) -> Array[Rect2]:
	var inter := rect.intersection(cut)
	if not inter.has_area():
		return [rect]
	var out: Array[Rect2] = []
	# Top strip
	if inter.position.y > rect.position.y:
		out.append(Rect2(rect.position.x, rect.position.y, rect.size.x, inter.position.y - rect.position.y))
	# Bottom strip
	if inter.end.y < rect.end.y:
		out.append(Rect2(rect.position.x, inter.end.y, rect.size.x, rect.end.y - inter.end.y))
	# Left strip (within intersection Y band)
	if inter.position.x > rect.position.x:
		out.append(Rect2(rect.position.x, inter.position.y, inter.position.x - rect.position.x, inter.size.y))
	# Right strip (within intersection Y band)
	if inter.end.x < rect.end.x:
		out.append(Rect2(inter.end.x, inter.position.y, rect.end.x - inter.end.x, inter.size.y))
	return out


func _subtract_cutouts(rects: Array[Rect2], cutouts: Array[Rect2]) -> Array[Rect2]:
	if cutouts.is_empty():
		return rects
	var current := rects
	for cut in cutouts:
		var next_list: Array[Rect2] = []
		for r in current:
			for part in _subtract_rect(r, cut):
				if part.size.x > 0.5 and part.size.y > 0.5:
					next_list.append(part)
		current = next_list
	return current


func _build_merged_rects(img: Image, w: int, h: int, step: int, threshold: float, cutouts: Array[Rect2]) -> Array[Rect2]:
	var gw := int(ceil(float(w) / float(step)))
	var gh := int(ceil(float(h) / float(step)))
	var active: Dictionary = {} # Vector2i(x0, x1) -> y0
	var rects: Array[Rect2] = []

	for gy in range(gh):
		var sy := mini(gy * step + step / 2, h - 1)
		var row_runs: Dictionary = {}
		var in_run := false
		var x0 := 0

		for gx in range(gw):
			var sx := mini(gx * step + step / 2, w - 1)
			var solid := img.get_pixel(sx, sy).a >= threshold
			if solid and not cutouts.is_empty():
				if _is_point_in_cutouts(Vector2(float(sx), float(sy)), cutouts):
					solid = false
			if solid and not in_run:
				in_run = true
				x0 = gx
			elif not solid and in_run:
				in_run = false
				row_runs[Vector2i(x0, gx)] = true

		if in_run:
			row_runs[Vector2i(x0, gw)] = true

		var finished_keys: Array[Vector2i] = []
		for key in active.keys():
			if not row_runs.has(key):
				var y0: int = active[key]
				var rx := float(key.x * step)
				var ry := float(y0 * step)
				var rw := minf(float(key.y * step), float(w)) - rx
				var rh := minf(float(gy * step), float(h)) - ry
				if rw > 0.0 and rh > 0.0:
					rects.append(Rect2(rx, ry, rw, rh))
				finished_keys.append(key)

		for key in finished_keys:
			active.erase(key)

		for key in row_runs.keys():
			if not active.has(key):
				active[key] = gy

	for key in active.keys():
		var y0: int = active[key]
		var rx := float(key.x * step)
		var ry := float(y0 * step)
		var rw := minf(float(key.y * step), float(w)) - rx
		var rh := minf(float(gh * step), float(h)) - ry
		if rw > 0.0 and rh > 0.0:
			rects.append(Rect2(rx, ry, rw, rh))

	# Exact pixel clip against ladder cutout rects so shafts never snag on cell boundaries.
	return _subtract_cutouts(rects, cutouts)
