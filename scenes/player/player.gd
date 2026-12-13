
extends CharacterBody2D

# Movement configuration
@export_group("Movement")
@export var move_speed: float = 260.0
@export var acceleration: float = 1800.0
@export var deceleration: float = 2200.0

# Jump configuration
@export_group("Jump")
@export var jump_velocity: float = -420.0
@export var gravity: float = 1200.0
@export var jump_cut_multiplier: float = 0.45


func _physics_process(delta: float) -> void:
	handle_horizontal_movement(delta)
	handle_jump()
	apply_gravity(delta)

	move_and_slide()


func handle_horizontal_movement(delta: float) -> void:
	var direction := Input.get_axis("move_left", "move_right")

	if direction != 0:
		velocity.x = move_toward(
			velocity.x,
			direction * move_speed,
			acceleration * delta
		)
	else:
		velocity.x = move_toward(
			velocity.x,
			0.0,
			deceleration * delta
		)


func handle_jump() -> void:
	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = jump_velocity

	# Releasing jump early cuts upward velocity.
	if Input.is_action_just_released("jump") and velocity.y < 0:
		velocity.y *= jump_cut_multiplier


func apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y += gravity * delta

func _draw() -> void:
	draw_rect(
		Rect2(-10, -16, 20, 32),
		Color("#35B8E8")
	)
