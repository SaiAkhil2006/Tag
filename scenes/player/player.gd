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
@export_range(1, 5) var max_jumps: int = 2
@export var double_jump_velocity: float = -400.0

# Ladder configuration
@export_group("Ladder")
@export var climb_speed: float = 190.0
@export var climb_horizontal_factor: float = 0.65
@export var climb_center_pull: float = 6.0
@export var ladder_regrab_cooldown: float = 0.16
@export var one_way_cap_mask_bit: int = 2

# Network synchronization
@export_group("Network")
@export var sync_position: Vector2 = Vector2.ZERO
@export var sync_velocity: Vector2 = Vector2.ZERO
@export var interpolation_speed: float = 18.0
@export var snap_distance: float = 150.0

var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _jumps_remaining: int = 2
var _is_climbing: bool = false
var _active_ladder: Area2D = null
var _ladder_regrab_timer: float = 0.0

@onready var tag_detector: Area2D = get_node_or_null("TagDetector")
@onready var body_collision: CollisionShape2D = get_node_or_null("CollisionShape2D")
@onready var movement_synchronizer: MultiplayerSynchronizer = get_node_or_null("MovementSynchronizer")
@onready var visual_synchronizer: MultiplayerSynchronizer = get_node_or_null("VisualSynchronizer")
@onready var player_camera: Camera2D = get_node_or_null("Camera2D")


func _enter_tree() -> void:
	_configure_synchronizers()


func _ready() -> void:
	sync_position = global_position
	_jumps_remaining = max_jumps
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
	_ladder_regrab_timer = maxf(_ladder_regrab_timer - delta, 0.0)

	_update_ladder_state()
	if _is_climbing:
		_process_climbing(delta)
		move_and_slide()
		_check_ladder_top_exit()
	else:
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


func _read_vertical_direction() -> float:
	if not is_local_controlled:
		return 0.0
	var up := _action_name("move_up")
	var down := _action_name("move_down")
	var has_up := InputMap.has_action(up)
	var has_down := InputMap.has_action(down)
	if not has_up and not has_down:
		return 0.0
	var dir := 0.0
	if has_up and Input.is_action_pressed(up):
		dir -= 1.0
	if has_down and Input.is_action_pressed(down):
		dir += 1.0
	return dir


func is_climbing() -> bool:
	return _is_climbing


func _get_overlapping_ladder() -> Area2D:
	var best: Area2D = null
	var best_dist := INF
	var feet_half_h := _get_half_height()
	var player_rect := Rect2(global_position - Vector2(10.0, feet_half_h), Vector2(20.0, feet_half_h * 2.0))
	for node in get_tree().get_nodes_in_group("ladders"):
		var ladder := node as Area2D
		if ladder == null or not is_instance_valid(ladder):
			continue
		var lr: Rect2 = ladder.get_ladder_world_rect() if ladder.has_method("get_ladder_world_rect") else Rect2(ladder.global_position - Vector2(14.0, 70.0), Vector2(28.0, 140.0))
		if player_rect.intersects(lr):
			var dist := absf(global_position.x - ladder.global_position.x)
			if dist < best_dist:
				best_dist = dist
				best = ladder
	return best


func _get_half_height() -> float:
	if body_collision and body_collision.shape is CapsuleShape2D:
		return (body_collision.shape as CapsuleShape2D).height * 0.5
	if body_collision and body_collision.shape is RectangleShape2D:
		return (body_collision.shape as RectangleShape2D).size.y * 0.5
	return 15.0


func _set_climbing(value: bool, ladder: Area2D = null) -> void:
	_is_climbing = value
	_active_ladder = ladder if value else null
	set_collision_mask_value(one_way_cap_mask_bit, not value)
	if value:
		_coyote_timer = 0.0
		_jump_buffer_timer = 0.0
		_jumps_remaining = max_jumps


func _update_ladder_state() -> void:
	var ladder := _get_overlapping_ladder()
	var vdir := _read_vertical_direction()

	if _is_climbing:
		if ladder == null:
			_set_climbing(false)
			return
		_active_ladder = ladder
		return

	if ladder != null and _ladder_regrab_timer <= 0.0 and vdir != 0.0:
		var feet_y := global_position.y + _get_half_height()
		var top_y: float = ladder.get_top_y() if ladder.has_method("get_top_y") else ladder.global_position.y
		# Allow grabbing upward while below the top, or downward from the top platform.
		if vdir < 0.0 and feet_y > top_y + 2.0:
			_set_climbing(true, ladder)
			velocity.y = vdir * climb_speed
		elif vdir > 0.0:
			_set_climbing(true, ladder)
			velocity.y = vdir * climb_speed


func _process_climbing(delta: float) -> void:
	var hdir := _read_move_direction()
	var vdir := _read_vertical_direction()

	# Allow jumping off the ladder when jump is a separate key from move_up.
	if _is_jump_just_pressed() and not _jump_shares_move_up():
		_set_climbing(false)
		_ladder_regrab_timer = ladder_regrab_cooldown
		_jumps_remaining = maxi(max_jumps - 1, 0)
		velocity.y = jump_velocity
		if hdir != 0.0:
			velocity.x = hdir * move_speed
		return

	velocity.y = vdir * climb_speed

	if hdir != 0.0:
		velocity.x = move_toward(velocity.x, hdir * move_speed * climb_horizontal_factor, acceleration * delta)
	elif _active_ladder != null and vdir != 0.0:
		var dx := _active_ladder.global_position.x - global_position.x
		velocity.x = clampf(dx * climb_center_pull, -move_speed * 0.5, move_speed * 0.5)
	else:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)


func _check_ladder_top_exit() -> void:
	if not _is_climbing or _active_ladder == null:
		return
	var vdir := _read_vertical_direction()
	if vdir < 0.0:
		var top_y: float = _active_ladder.get_top_y() if _active_ladder.has_method("get_top_y") else _active_ladder.global_position.y
		var feet_y := global_position.y + _get_half_height()
		if feet_y <= top_y + 2.0:
			global_position.y = top_y - _get_half_height()
			velocity.y = 0.0
			_set_climbing(false)
			_ladder_regrab_timer = 0.05


func _jump_shares_move_up() -> bool:
	var jump_act := _action_name("jump")
	var up_act := _action_name("move_up")
	if not InputMap.has_action(jump_act) or not InputMap.has_action(up_act):
		return false
	for ev in InputMap.action_get_events(jump_act):
		for up_ev in InputMap.action_get_events(up_act):
			if ev.is_match(up_ev):
				return true
	return false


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
		_jumps_remaining = max_jumps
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
	if _jump_buffer_timer > 0.0:
		if _coyote_timer > 0.0:
			velocity.y = jump_velocity
			_jumps_remaining = maxi(max_jumps - 1, 0)
			_jump_buffer_timer = 0.0
			_coyote_timer = 0.0
		elif _jumps_remaining > 0:
			velocity.y = double_jump_velocity
			_jumps_remaining -= 1
			_jump_buffer_timer = 0.0

	# Releasing jump early cuts upward velocity.
	if _is_jump_just_released() and velocity.y < 0.0:
		velocity.y *= jump_cut_multiplier


func apply_gravity(delta: float) -> void:
	if not is_on_floor() or velocity.y < 0.0:
		velocity.y = minf(velocity.y + gravity * delta, max_fall_speed)


func _handle_landing(was_on_floor: bool) -> void:
	if is_on_floor():
		velocity.y = 0.0
		_jumps_remaining = max_jumps
		if not was_on_floor and _jump_buffer_timer > 0.0:
			# Execute buffered jump immediately on the landing frame for consistent height.
			velocity.y = jump_velocity
			_jumps_remaining = maxi(max_jumps - 1, 0)
			_jump_buffer_timer = 0.0
			_coyote_timer = 0.0


func respawn_at(target_position: Vector2) -> void:
	global_position = target_position
	sync_position = target_position
	velocity = Vector2.ZERO
	sync_velocity = Vector2.ZERO
	_coyote_timer = 0.0
	_jump_buffer_timer = 0.0
	_jumps_remaining = max_jumps
	_ladder_regrab_timer = 0.0
	_set_climbing(false)
	if player_camera and player_camera.enabled:
		player_camera.reset_smoothing()


func enable_camera(bounds: Rect2 = Rect2(), target_zoom: Vector2 = Vector2.ZERO) -> void:
	if player_camera == null:
		return
	if target_zoom.x > 0.0 and target_zoom.y > 0.0:
		player_camera.zoom = target_zoom
	set_camera_limits(bounds)
	player_camera.enabled = true
	player_camera.make_current()
	player_camera.reset_smoothing()


func disable_camera() -> void:
	if player_camera == null:
		return
	player_camera.enabled = false


func set_camera_limits(bounds: Rect2) -> void:
	if player_camera == null or not bounds.has_area():
		return
	player_camera.limit_left = int(floor(bounds.position.x))
	player_camera.limit_top = int(floor(bounds.position.y))
	player_camera.limit_right = int(ceil(bounds.end.x))
	player_camera.limit_bottom = int(ceil(bounds.end.y))


func get_camera() -> Camera2D:
	return player_camera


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
