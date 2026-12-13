extends Node2D

@export var fall_limit_y: float = 950.0

@onready var player: CharacterBody2D = $Player
@onready var spawn_point: Marker2D = $SpawnPoint
@onready var fall_zone: Area2D = $FallZone


func _ready() -> void:
	if fall_zone:
		fall_zone.body_entered.connect(_on_fall_zone_body_entered)


func _physics_process(_delta: float) -> void:
	if player and player.global_position.y > fall_limit_y:
		_respawn_player()


func _on_fall_zone_body_entered(body: Node2D) -> void:
	if body == player:
		_respawn_player()


func _respawn_player() -> void:
	if not player or not spawn_point:
		return
	if player.has_method("respawn_at"):
		player.respawn_at(spawn_point.global_position)
	else:
		player.global_position = spawn_point.global_position
		player.velocity = Vector2.ZERO
