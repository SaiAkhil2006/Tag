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

var players: Array[CharacterBody2D] = []


func _ready() -> void:
	if fall_zone:
		fall_zone.body_entered.connect(_on_fall_zone_body_entered)
	spawn_players(player_count)


func _physics_process(_delta: float) -> void:
	for p in players:
		if is_instance_valid(p) and p.global_position.y > fall_limit_y:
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


func _on_fall_zone_body_entered(body: Node2D) -> void:
	if body in players:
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
