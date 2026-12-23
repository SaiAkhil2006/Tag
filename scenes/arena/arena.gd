extends Node2D

const MIN_PLAYERS := 2
const MAX_PLAYERS := 10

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
@export var fall_limit_y: float = 950.0

@onready var spawn_points_container: Node2D = $SpawnPoints
@onready var players_container: Node2D = $Players
@onready var fall_zone: Area2D = $FallZone
@onready var player_spawner: MultiplayerSpawner = get_node_or_null("MultiplayerSpawner")

var players: Array[CharacterBody2D] = []


func _ready() -> void:
	var am := get_node_or_null("/root/AudioManager")
	if am and am.has_method("stop_menu_music"):
		am.stop_menu_music()

	if fall_zone:
		fall_zone.body_entered.connect(_on_fall_zone_body_entered)

	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.is_network_active():
		_setup_networked_arena(nm)
	else:
		spawn_players(player_count)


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

	for child in players_container.get_children():
		child.queue_free()
	players.clear()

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
	return p


func _on_players_child_entered(node: Node) -> void:
	var body := node as CharacterBody2D
	if body != null and not (body in players):
		players.append(body)


func _on_players_child_exiting(node: Node) -> void:
	var body := node as CharacterBody2D
	if body != null:
		players.erase(body)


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
