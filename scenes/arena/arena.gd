extends Node2D

const MIN_PLAYERS := 2
const MAX_PLAYERS := 10
const FOLLOW_CAMERA_SCRIPT := preload("res://scenes/arena/follow_camera.gd")
const MINIMAP_SCRIPT := preload("res://scenes/ui/minimap.gd")

const PLAYER_COLORS: Array[Color] = [
	Color("#35B8E8"), # P1: Cyan
	Color("#FF5C5C"), # P2: Coral Red
	Color("#4ADE80"), # P3: Green
	Color("#FACC15"), # P4: Amber
	Color("#C084FC"), # P5: Purple
	Color("#FB923C"), # P6: Orange
	Color("#F472B6"), # P7: Pink
	Color("#2DD4BF"), # P8: Teal
	Color("#A3E635"), # P9: Lime
	Color("#E2E8F0"), # P10: Silver
]

@export_range(2, 10) var player_count: int = 4
@export var player_scene: PackedScene = preload("res://scenes/player/player.tscn")
@export var fall_limit_y: float = 1120.0
@export var camera_zoom: Vector2 = Vector2(1.25, 1.25)
@export var split_screen_camera_zoom: Vector2 = Vector2(1.0, 1.0)
@export var enable_split_screen_for_local: bool = true

@onready var map_background: Control = get_node_or_null("MapBackground")
@onready var map_foreground: Sprite2D = get_node_or_null("MapForeground")
@onready var spawn_points_container: Node2D = $SpawnPoints
@onready var players_container: Node2D = $Players
@onready var fall_zone: Area2D = $FallZone
@onready var player_spawner: MultiplayerSpawner = get_node_or_null("MultiplayerSpawner")
@onready var hud: CanvasLayer = get_node_or_null("HUD")

var players: Array[CharacterBody2D] = []
var map_rect: Rect2 = Rect2(0.0, 0.0, 1280.0, 720.0)
var _split_screen_layer: CanvasLayer = null
var _local_focus_player: CharacterBody2D = null


func _ready() -> void:
	var am := get_node_or_null("/root/AudioManager")
	if am and am.has_method("stop_menu_music"):
		am.stop_menu_music()

	_update_map_bounds()

	if fall_zone:
		fall_zone.body_entered.connect(_on_fall_zone_body_entered)

	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.is_network_active():
		_setup_networked_arena(nm)
	else:
		spawn_players(player_count)


func get_map_rect() -> Rect2:
	return map_rect


func get_players() -> Array[CharacterBody2D]:
	return players


func _update_map_bounds() -> void:
	if map_foreground != null:
		if map_foreground.has_method("get_world_rect"):
			map_rect = map_foreground.get_world_rect()
		elif map_foreground.texture != null:
			var sz := map_foreground.texture.get_size() * map_foreground.scale.abs()
			map_rect = Rect2(map_foreground.global_position - sz * 0.5, sz) if map_foreground.centered else Rect2(map_foreground.global_position, sz)

	if map_background != null and map_rect.has_area():
		map_background.position = map_rect.position
		map_background.size = map_rect.size

	if map_rect.has_area():
		fall_limit_y = map_rect.end.y + 180.0
		if fall_zone != null:
			fall_zone.position = Vector2(map_rect.get_center().x, map_rect.end.y + 100.0)
			var fall_shape := fall_zone.get_node_or_null("CollisionShape2D") as CollisionShape2D
			if fall_shape != null:
				var rect_shape := fall_shape.shape as RectangleShape2D
				if rect_shape != null:
					rect_shape.size = Vector2(maxf(map_rect.size.x * 2.0, 4000.0), 120.0)


func _physics_process(_delta: float) -> void:
	var networked := _is_network_active()
	for p in players:
		if not is_instance_valid(p):
			continue
		if networked and not p.is_multiplayer_authority():
			continue
		if p.global_position.y > fall_limit_y:
			_respawn_player(p)


func spawn_players(count: int) -> void:
	if not players_container or not player_scene:
		return

	_clear_split_screen()
	for child in players_container.get_children():
		child.queue_free()
	players.clear()
	_local_focus_player = null

	var clamped_count := clampi(count, MIN_PLAYERS, MAX_PLAYERS)
	for i in range(clamped_count):
		var p := player_scene.instantiate() as CharacterBody2D
		if p == null:
			continue
		var id := i + 1
		var prefix := "" if id == 1 else "p%d_" % id
		var color := PLAYER_COLORS[i % PLAYER_COLORS.size()]
		players_container.add_child(p)
		if p.has_method("configure"):
			p.configure(id, color, prefix, true)
		p.global_position = get_spawn_position(i)
		players.append(p)

	var game_manager := get_node_or_null("/root/GameManager")
	if game_manager:
		game_manager.register_players(players)
		game_manager.select_random_it()
		game_manager.start_match()

	if enable_split_screen_for_local and players.size() > 1:
		_setup_split_screen_views()
	elif not players.is_empty():
		_activate_single_player_camera(players[0])


func _activate_single_player_camera(player: CharacterBody2D) -> void:
	if not is_instance_valid(player):
		return
	if _local_focus_player == player:
		return
	_local_focus_player = player
	if player.has_method("enable_camera"):
		player.enable_camera(map_rect, camera_zoom)
	var cam: Camera2D = player.get_camera() if player.has_method("get_camera") else null
	if hud and hud.has_method("configure_minimap"):
		var tex: Texture2D = map_foreground.texture if map_foreground else null
		hud.configure_minimap(tex, map_rect, get_players, player, cam)


func _clear_split_screen() -> void:
	if _split_screen_layer != null and is_instance_valid(_split_screen_layer):
		_split_screen_layer.queue_free()
		_split_screen_layer = null


func _setup_split_screen_views() -> void:
	_clear_split_screen()
	if players.is_empty():
		return

	for p in players:
		if is_instance_valid(p) and p.has_method("disable_camera"):
			p.disable_camera()

	if hud and hud.has_method("set_minimap_visible"):
		hud.set_minimap_visible(false)

	var count := players.size()
	var cols := 2 if count <= 4 else int(ceil(sqrt(float(count))))
	var rows := int(ceil(float(count) / float(cols)))

	_split_screen_layer = CanvasLayer.new()
	_split_screen_layer.name = "SplitScreenLayer"
	_split_screen_layer.layer = 0
	add_child(_split_screen_layer)

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.06, 0.06, 0.08, 1.0)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_split_screen_layer.add_child(backdrop)

	var grid := GridContainer.new()
	grid.columns = cols
	grid.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	grid.add_theme_constant_override("h_separation", 2)
	grid.add_theme_constant_override("v_separation", 2)
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_split_screen_layer.add_child(grid)

	var shared_world: World2D = get_viewport().world_2d
	var tex: Texture2D = map_foreground.texture if map_foreground else null
	var minimap_size := Vector2(140.0, 79.0) if rows >= 2 else Vector2(176.0, 99.0)

	for p in players:
		if not is_instance_valid(p):
			continue

		var cell := Control.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.size_flags_vertical = Control.SIZE_EXPAND_FILL
		cell.clip_contents = true
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		grid.add_child(cell)

		var vp_container := SubViewportContainer.new()
		vp_container.stretch = true
		vp_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		vp_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(vp_container)

		var sv := SubViewport.new()
		sv.world_2d = shared_world
		sv.handle_input_locally = false
		sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		vp_container.add_child(sv)

		var cam := FOLLOW_CAMERA_SCRIPT.new() as Camera2D
		cam.name = "PlayerCamera"
		cam.position_smoothing_enabled = true
		cam.position_smoothing_speed = 8.0
		cam.zoom = split_screen_camera_zoom
		cam.enabled = true
		sv.add_child(cam)
		cam.set_bounds(map_rect)
		cam.set_target(p)
		cam.make_current()

		var minimap := MINIMAP_SCRIPT.new() as Control
		minimap.name = "Minimap"
		minimap.position = Vector2(10.0, 10.0)
		minimap.size = minimap_size
		minimap.dot_radius = 2.8
		minimap.focused_dot_radius = 3.8
		cell.add_child(minimap)
		minimap.configure(tex, map_rect, get_players, p, cam)

		var badge := Label.new()
		var pid: int = p.get("player_id") if p.get("player_id") != null else 0
		badge.text = "P%d" % pid
		badge.position = Vector2(12.0, 12.0 + minimap_size.y)
		badge.modulate = p.get("player_color") if p.get("player_color") != null else Color.WHITE
		badge.add_theme_font_size_override("font_size", 14)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(badge)


func get_spawn_position(index: int) -> Vector2:
	if not spawn_points_container:
		return Vector2(120.0 + float(index) * 100.0, 620.0)
	var markers := spawn_points_container.get_children()
	if markers.is_empty():
		return Vector2(120.0 + float(index) * 100.0, 620.0)
	var marker := markers[index % markers.size()] as Node2D
	return marker.global_position if marker else Vector2(120.0, 620.0)


func get_player(id: int) -> CharacterBody2D:
	for p in players:
		if is_instance_valid(p) and p.get("player_id") == id:
			return p
	return null


func _is_network_active() -> bool:
	var nm := get_node_or_null("/root/NetworkManager")
	return nm != null and nm.is_network_active()


func _setup_networked_arena(nm: Node) -> void:
	_clear_split_screen()
	if players_container:
		players_container.child_entered_tree.connect(_on_players_child_entered)
		players_container.child_exiting_tree.connect(_on_players_child_exiting)

	if player_spawner:
		player_spawner.spawn_function = _spawn_network_player

	nm.peer_disconnected.connect(_on_network_peer_disconnected)
	nm.server_disconnected.connect(_on_network_server_disconnected)
	nm.network_disconnected.connect(_on_network_server_disconnected)

	if nm.is_host():
		if not nm.all_peers_arena_ready.is_connected(spawn_network_players):
			nm.all_peers_arena_ready.connect(spawn_network_players, CONNECT_ONE_SHOT)

	nm.notify_arena_ready()


func spawn_network_players() -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm == null or not nm.is_host() or not player_spawner or not players_container:
		return

	for child in players_container.get_children():
		child.queue_free()
	players.clear()
	_local_focus_player = null

	var peer_ids: Array = nm.peer_player_ids.keys()
	peer_ids.sort_custom(func(a: int, b: int) -> bool:
		return nm.get_player_id_for_peer(a) < nm.get_player_id_for_peer(b)
	)

	for pid in peer_ids:
		var net_peer_id := int(pid)
		var assigned_id: int = nm.get_player_id_for_peer(net_peer_id)
		if assigned_id <= 0:
			continue
		var spawn_idx := assigned_id - 1
		var spawn_data := {
			"peer_id": net_peer_id,
			"player_id": assigned_id,
			"color_index": spawn_idx % PLAYER_COLORS.size(),
			"position": get_spawn_position(spawn_idx),
		}
		player_spawner.spawn(spawn_data)

	var game_manager := get_node_or_null("/root/GameManager")
	if game_manager:
		game_manager.register_players(players)
		game_manager.select_random_it()
		game_manager.start_match()


func _spawn_network_player(data: Dictionary) -> Node:
	var p := player_scene.instantiate() as CharacterBody2D
	if p == null:
		return null

	var net_peer_id: int = int(data.get("peer_id", 1))
	var assigned_id: int = int(data.get("player_id", 1))
	var color_idx: int = int(data.get("color_index", 0))
	var spawn_pos: Vector2 = data.get("position", Vector2(120.0, 620.0))
	var color := PLAYER_COLORS[color_idx % PLAYER_COLORS.size()]
	var is_local := (net_peer_id == multiplayer.get_unique_id())

	if p.has_method("configure"):
		p.configure(assigned_id, color, "", is_local, net_peer_id)
	p.global_position = spawn_pos
	p.set("sync_position", spawn_pos)
	if is_local:
		call_deferred("_activate_single_player_camera", p)
	return p


func _on_players_child_entered(node: Node) -> void:
	var body := node as CharacterBody2D
	if body != null and not (body in players):
		players.append(body)
	if body != null and _is_network_active():
		var local_peer := multiplayer.get_unique_id()
		var body_peer_id := int(body.get("peer_id"))
		if body_peer_id > 0 and body_peer_id == local_peer:
			call_deferred("_activate_single_player_camera", body)


func _on_players_child_exiting(node: Node) -> void:
	var body := node as CharacterBody2D
	if body != null:
		players.erase(body)
		if body == _local_focus_player:
			_local_focus_player = null


func _on_network_peer_disconnected(net_peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	var game_manager := get_node_or_null("/root/GameManager")
	for p in players.duplicate():
		if is_instance_valid(p) and p.get("peer_id") == net_peer_id:
			var pid: int = p.get("player_id") if p.get("player_id") != null else 0
			if game_manager and game_manager.has_method("unregister_player"):
				game_manager.unregister_player(pid)
			players.erase(p)
			p.queue_free()


func _on_network_server_disconnected() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree and tree.current_scene == self:
		tree.change_scene_to_file("res://scenes/ui/network_menu.tscn")


func _on_fall_zone_body_entered(body: Node2D) -> void:
	if body in players:
		if _is_network_active() and not body.is_multiplayer_authority():
			return
		_respawn_player(body as CharacterBody2D)


func _respawn_player(p: CharacterBody2D) -> void:
	if not is_instance_valid(p):
		return
	var id: int = p.get("player_id") if p.get("player_id") != null else 1
	var target_pos := get_spawn_position(maxi(id - 1, 0))
	if p.has_method("respawn_at"):
		p.respawn_at(target_pos)
	else:
		p.global_position = target_pos
		p.velocity = Vector2.ZERO
	var am := get_node_or_null("/root/AudioManager")
	if am and am.has_method("play_respawn"):
		am.play_respawn()
