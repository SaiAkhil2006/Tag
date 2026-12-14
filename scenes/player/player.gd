extends CharacterBody2D

# Player identity & input configuration
@export_group("Player")
@export var player_id: int = 1
@export var peer_id: int = 0
@export var player_color: Color = Color("#35B8E8"):
	set(value):
		player_color = value
		queue_redraw()
@export var input_prefix: String = ""
@export var is_local_controlled: bool = true
@export var is_it: bool = false:
	set(value):
		if is_it != value:
			is_it = value
			queue_redraw()
@export var is_immune: bool = false:
	set(value):
		if is_immune != value:
			is_immune = value
			queue_redraw()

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

# Network synchronization
@export_group("Network")
@export var sync_position: Vector2 = Vector2.ZERO
@export var sync_velocity: Vector2 = Vector2.ZERO
@export var interpolation_speed: float = 18.0
@export var snap_distance: float = 150.0

var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0

@onready var tag_detector: Area2D = get_node_or_null("TagDetector")
@onready var movement_synchronizer: MultiplayerSynchronizer = get_node_or_null("MovementSynchronizer")
@onready var visual_synchronizer: MultiplayerSynchronizer = get_node_or_null("VisualSynchronizer")


func _enter_tree() -> void:
	_configure_synchronizers()


func _ready() -> void:
	sync_position = global_position
	_configure_synchronizers()
	if tag_detector:
		tag_detector.area_entered.connect(_on_tag_detector_area_entered)


func configure(id: int, color: Color, prefix: String = "", local: bool = true, net_peer_id: int = 0) -> void:
	player_id = id
	peer_id = net_peer_id
	player_color = color
	input_prefix = prefix
	is_local_controlled = local
	name = "Player%d" % id
	if net_peer_id > 0:
		set_multiplayer_authority(net_peer_id)
		if visual_synchronizer:
			visual_synchronizer.set_multiplayer_authority(1)


func set_it(value: bool) -> void:
	is_it = value


func set_immune(value: bool) -> void:
	is_immune = value


func _physics_process(delta: float) -> void:
	var networked := _is_network_active()
	if networked and not is_multiplayer_authority():
		_interpolate_remote_state(delta)
		if multiplayer.is_server():
			_check_overlapping_tags()
		return

	var was_on_floor := is_on_floor()

	_update_timers(delta, was_on_floor)
	handle_horizontal_movement(delta)
	handle_jump()
	apply_gravity(delta * 0.5)

	move_and_slide()
	apply_gravity(delta * 0.5)
	_handle_landing(was_on_floor)

	if networked:
		sync_position = global_position
		sync_velocity = velocity
		if multiplayer.is_server():
			_check_overlapping_tags()
	else:
		_check_overlapping_tags()


func _is_network_active() -> bool:
	var nm := get_node_or_null("/root/NetworkManager")
	return nm != null and nm.is_network_active()


func _interpolate_remote_state(delta: float) -> void:
	if global_position.distance_to(sync_position) > snap_distance:
		global_position = sync_position
	else:
		global_position = global_position.lerp(sync_position, clampf(delta * interpolation_speed, 0.0, 1.0))
	velocity = sync_velocity


func _configure_synchronizers() -> void:
	var move_sync := get_node_or_null("MovementSynchronizer") as MultiplayerSynchronizer
	if move_sync:
		if move_sync.replication_config == null:
			var move_cfg := SceneReplicationConfig.new()
			for prop in [NodePath(".:sync_position"), NodePath(".:sync_velocity")]:
				move_cfg.add_property(prop)
				move_cfg.property_set_replication_mode(prop, SceneReplicationConfig.REPLICATION_MODE_ALWAYS)
				move_cfg.property_set_sync(prop, true)
				move_cfg.property_set_spawn(prop, true)
			move_sync.replication_config = move_cfg
		if peer_id > 0:
			move_sync.set_multiplayer_authority(peer_id)

	var vis_sync := get_node_or_null("VisualSynchronizer") as MultiplayerSynchronizer
	if vis_sync:
		if vis_sync.replication_config == null:
			var vis_cfg := SceneReplicationConfig.new()
			for prop in [NodePath(".:is_it"), NodePath(".:is_immune")]:
				vis_cfg.add_property(prop)
				vis_cfg.property_set_replication_mode(prop, SceneReplicationConfig.REPLICATION_MODE_ON_CHANGE)
				vis_cfg.property_set_sync(prop, true)
				vis_cfg.property_set_spawn(prop, true)
			vis_sync.replication_config = vis_cfg
		vis_sync.set_multiplayer_authority(1)


func _action_name(base: String) -> StringName:
	return StringName(input_prefix + base)


func _read_move_direction() -> float:
	if not is_local_controlled:
		return 0.0
	var left := _action_name("move_left")
	var right := _action_name("move_right")
	if not InputMap.has_action(left) or not InputMap.has_action(right):
		return 0.0
	return Input.get_axis(left, right)


func _is_jump_just_pressed() -> bool:
	if not is_local_controlled:
		return false
	var jump := _action_name("jump")
	return InputMap.has_action(jump) and Input.is_action_just_pressed(jump)


func _is_jump_just_released() -> bool:
	if not is_local_controlled:
		return false
	var jump := _action_name("jump")
	return InputMap.has_action(jump) and Input.is_action_just_released(jump)


func _update_timers(delta: float, on_floor: bool) -> void:
	if on_floor:
		_coyote_timer = coyote_time
	else:
		_coyote_timer = maxf(_coyote_timer - delta, 0.0)

	if _is_jump_just_pressed():
		_jump_buffer_timer = jump_buffer_time
	else:
		_jump_buffer_timer = maxf(_jump_buffer_timer - delta, 0.0)


func handle_horizontal_movement(delta: float) -> void:
	var direction := _read_move_direction()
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
	if _is_jump_just_released() and velocity.y < 0.0:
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
	sync_position = target_position
	velocity = Vector2.ZERO
	sync_velocity = Vector2.ZERO
	_coyote_timer = 0.0
	_jump_buffer_timer = 0.0


func _check_overlapping_tags() -> void:
	if not is_it or is_immune or tag_detector == null:
		return
	for area in tag_detector.get_overlapping_areas():
		_try_tag_area(area)


func _on_tag_detector_area_entered(area: Area2D) -> void:
	_try_tag_area(area)


func _try_tag_area(area: Area2D) -> void:
	if not is_it or is_immune or area == null:
		return
	var other := area.get_parent() as CharacterBody2D
	if other == null or other == self:
		return
	if not other.has_method("set_it") or other.get("is_it"):
		return
	var game_manager := get_node_or_null("/root/GameManager")
	if game_manager == null:
		return
	var target_id: int = other.get("player_id")
	if _is_network_active() and not multiplayer.is_server():
		if is_multiplayer_authority() and game_manager.has_method("request_tag"):
			game_manager.request_tag(target_id)
		return
	if game_manager.has_method("try_tag"):
		game_manager.try_tag(player_id, target_id)


func _draw() -> void:
	draw_rect(
		Rect2(-10, -16, 20, 32),
		player_color
	)

	if is_immune:
		draw_rect(Rect2(-10, -16, 20, 32), Color(1.0, 1.0, 1.0, 0.28))
		draw_rect(Rect2(-13, -19, 26, 38), Color("#FFFFFF"), false, 2.0)

	if is_it:
		var marker := PackedVector2Array([
			Vector2(-7, -34),
			Vector2(7, -34),
			Vector2(0, -22),
		])
		draw_colored_polygon(marker, Color("#FF3B30"))
		draw_polyline(
			PackedVector2Array([Vector2(-7, -34), Vector2(7, -34), Vector2(0, -22), Vector2(-7, -34)]),
			Color("#FFD700"),
			1.5
		)
