extends CharacterBody2D

# Movement configuration
@export_group("Movement")
@export var move_speed: float = 260.0
@export var acceleration: float = 1800.0
@export var deceleration: float = 2200.0
@export var air_acceleration: float = 1600.0
@export var air_deceleration: float = 800.0

# Jump configuration
@export_group("Jump")
@export var jump_velocity: float = -420.0
@export var gravity: float = 1200.0
@export var max_fall_speed: float = 900.0
@export var jump_cut_multiplier: float = 0.45
@export var coyote_time: float = 0.12
@export var jump_buffer_time: float = 0.12

var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0


func _physics_process(delta: float) -> void:
	var was_on_floor := is_on_floor()

	_update_timers(delta, was_on_floor)
	handle_horizontal_movement(delta)
	handle_jump()
	apply_gravity(delta * 0.5)

	move_and_slide()
	apply_gravity(delta * 0.5)
	_handle_landing(was_on_floor)


func _update_timers(delta: float, on_floor: bool) -> void:
	if on_floor:
		_coyote_timer = coyote_time
	else:
		_coyote_timer = maxf(_coyote_timer - delta, 0.0)

	if Input.is_action_just_pressed("jump"):
		_jump_buffer_timer = jump_buffer_time
	else:
		_jump_buffer_timer = maxf(_jump_buffer_timer - delta, 0.0)

func handle_horizontal_movement(delta: float) -> void:
	var direction := Input.get_axis("move_left", "move_right")
	var on_floor := is_on_floor()
	var accel := acceleration if on_floor else air_acceleration
	var decel := deceleration if on_floor else air_deceleration

	if direction != 0.0:
		velocity.x = move_toward(velocity.x, direction * move_speed, accel * delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, decel * delta)


func handle_jump() -> void:
	if _jump_buffer_timer > 0.0 and _coyote_timer > 0.0:
		velocity.y = jump_velocity
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0

	# Releasing jump early cuts upward velocity.
	if Input.is_action_just_released("jump") and velocity.y < 0.0:
		velocity.y *= jump_cut_multiplier


func apply_gravity(delta: float) -> void:
	if not is_on_floor() or velocity.y < 0.0:
		velocity.y = minf(velocity.y + gravity * delta, max_fall_speed)


func _handle_landing(was_on_floor: bool) -> void:
	if is_on_floor():
		velocity.y = 0.0
		if not was_on_floor and _jump_buffer_timer > 0.0:
			# Execute buffered jump immediately on the landing frame for consistent height.
			velocity.y = jump_velocity
			_jump_buffer_timer = 0.0
			_coyote_timer = 0.0


func respawn_at(target_position: Vector2) -> void:
	global_position = target_position
	velocity = Vector2.ZERO
	_coyote_timer = 0.0
	_jump_buffer_timer = 0.0


func _draw() -> void:
	draw_rect(
		Rect2(-10, -16, 20, 32),
		Color("#35B8E8")
	)
