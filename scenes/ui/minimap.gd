extends Control
class_name Minimap

@export var background_color: Color = Color(0.05, 0.06, 0.09, 0.78)
@export var border_color: Color = Color(0.85, 0.88, 0.96, 0.6)
@export var border_width: float = 1.5
@export var terrain_modulate: Color = Color(0.88, 0.62, 0.56, 0.82)
@export var camera_rect_color: Color = Color(1.0, 1.0, 1.0, 0.45)
@export var dot_radius: float = 3.5
@export var focused_dot_radius: float = 4.5
@export var show_camera_rect: bool = false

var map_texture: Texture2D = null
var map_world_rect: Rect2 = Rect2()
var players_provider: Callable = Callable()
var focused_player: Node2D = null
var focused_camera: Camera2D = null
var _static_players: Array = []
var _pulse_time: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true


func configure(
	texture: Texture2D,
	world_rect: Rect2,
	provider: Callable = Callable(),
	focus_player: Node2D = null,
	focus_camera: Camera2D = null
) -> void:
	map_texture = texture
	map_world_rect = world_rect
	if provider.is_valid():
		players_provider = provider
	focused_player = focus_player
	focused_camera = focus_camera
	queue_redraw()


func set_players(players_list: Array) -> void:
	_static_players = players_list


func set_focus(focus_player: Node2D, focus_camera: Camera2D = null) -> void:
	focused_player = focus_player
	if focus_camera != null:
		focused_camera = focus_camera
	queue_redraw()


func _process(delta: float) -> void:
	if not visible:
		return
	_pulse_time += delta * 5.0
	queue_redraw()


func _get_players() -> Array:
	if players_provider.is_valid():
		var result = players_provider.call()
		if result is Array:
			return result
	return _static_players


func _world_to_minimap(world_pos: Vector2, draw_rect: Rect2) -> Vector2:
	if not map_world_rect.has_area():
		return draw_rect.position + draw_rect.size * 0.5
	var nx := clampf((world_pos.x - map_world_rect.position.x) / map_world_rect.size.x, 0.0, 1.0)
	var ny := clampf((world_pos.y - map_world_rect.position.y) / map_world_rect.size.y, 0.0, 1.0)
	return draw_rect.position + Vector2(nx * draw_rect.size.x, ny * draw_rect.size.y)


func _compute_content_rect() -> Rect2:
	var pad := 3.0
	var inner := Rect2(Vector2(pad, pad), Vector2(maxf(size.x - pad * 2.0, 1.0), maxf(size.y - pad * 2.0, 1.0)))
	if not map_world_rect.has_area():
		return inner
	var map_aspect := map_world_rect.size.x / maxf(map_world_rect.size.y, 1.0)
	var box_aspect := inner.size.x / maxf(inner.size.y, 1.0)
	var fit_size := inner.size
	if map_aspect > box_aspect:
		fit_size.y = inner.size.x / map_aspect
	else:
		fit_size.x = inner.size.y * map_aspect
	var offset := (inner.size - fit_size) * 0.5
	return Rect2(inner.position + offset, fit_size)


func _draw() -> void:
	if size.x <= 2.0 or size.y <= 2.0:
		return

	var outer := Rect2(Vector2.ZERO, size)
	draw_rect(outer, background_color, true)

	var content := _compute_content_rect()
	if map_texture != null:
		draw_texture_rect(map_texture, content, false, terrain_modulate)

	if show_camera_rect and is_instance_valid(focused_camera) and map_world_rect.has_area():
		var vp := focused_camera.get_viewport()
		if vp != null:
			var vp_size := vp.get_visible_rect().size
			var zoom := focused_camera.zoom
			var safe_zoom := Vector2(maxf(zoom.x, 0.01), maxf(zoom.y, 0.01))
			var view_world_size := vp_size / safe_zoom
			var cam_center := focused_camera.get_screen_center_position()
			var view_tl := cam_center - view_world_size * 0.5
			var view_br := cam_center + view_world_size * 0.5
			var p0 := _world_to_minimap(view_tl, content)
			var p1 := _world_to_minimap(view_br, content)
			var view_rect := Rect2(p0, p1 - p0).intersection(content)
			if view_rect.has_area():
				draw_rect(view_rect, Color(1.0, 1.0, 1.0, 0.06), true)
				draw_rect(view_rect, camera_rect_color, false, 1.0)

	var pulse := 0.5 + 0.5 * sin(_pulse_time)
	var player_list := _get_players()
	var focused_drawn_last := false

	for pass_idx in range(2):
		for p in player_list:
			if not is_instance_valid(p):
				continue
			var is_focus: bool = (p == focused_player)
			if pass_idx == 0 and is_focus:
				focused_drawn_last = true
				continue
			if pass_idx == 1 and not is_focus:
				continue

			var pos := _world_to_minimap((p as Node2D).global_position, content)
			var color: Color = p.get("player_color") if p.get("player_color") != null else Color.WHITE
			var is_it := bool(p.get("is_it")) if p.get("is_it") != null else false
			var is_immune := bool(p.get("is_immune")) if p.get("is_immune") != null else false
			var r := focused_dot_radius if is_focus else dot_radius

			if is_it:
				var ring_r := r + 2.5 + pulse * 2.5
				var ring_color := Color(1.0, 0.22, 0.18, 0.65 + pulse * 0.35)
				draw_arc(pos, ring_r, 0.0, TAU, 16, ring_color, 1.6)

			if is_immune:
				draw_arc(pos, r + 1.5, 0.0, TAU, 16, Color(1.0, 1.0, 1.0, 0.8), 1.2)

			draw_circle(pos, r + 1.0, Color(0.0, 0.0, 0.0, 0.75))
			draw_circle(pos, r, color)
			if is_focus:
				draw_arc(pos, r + 0.8, 0.0, TAU, 16, Color.WHITE, 1.3)

		if pass_idx == 0 and not focused_drawn_last:
			break

	draw_rect(outer.grow(-border_width * 0.5), border_color, false, border_width)
