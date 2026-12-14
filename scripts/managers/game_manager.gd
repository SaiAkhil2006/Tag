extends Node

signal it_changed(new_it_player_id: int, previous_it_player_id: int)
signal player_tagged(tagger_id: int, target_id: int)
signal score_updated(player_id: int, new_score: int)
signal scores_changed(scores: Dictionary)
signal immunity_started(player_id: int, duration: float)
signal immunity_expired(player_id: int)
signal match_timer_updated(seconds_remaining: int)
signal match_ended()
signal match_results_ready(results: Dictionary)

@export var immunity_duration: float = 2.0
@export var match_duration: float = 180.0

var current_it_player_id: int = -1
var scores: Dictionary = {}
var it_time_by_player: Dictionary = {}
var immunity_timers: Dictionary = {}
var match_time_remaining: float = 180.0
var match_active: bool = false
var last_match_results: Dictionary = {}

var _registered_players: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _last_tag_physics_frame: int = -1
var _last_displayed_second: int = -1


func _ready() -> void:
	_rng.randomize()


func _physics_process(delta: float) -> void:
	if _is_network_active() and not multiplayer.is_server():
		return
	_update_immunity_timers(delta)
	_update_match_timer(delta)


func _is_network_active() -> bool:
	var nm := get_node_or_null("/root/NetworkManager")
	return nm != null and nm.is_network_active()


func _update_immunity_timers(delta: float) -> void:
	if immunity_timers.is_empty():
		return

	var expired_ids: Array[int] = []
	for id in immunity_timers.keys():
		var remaining: float = immunity_timers[id] - delta
		if remaining <= 0.0:
			expired_ids.append(id)
		else:
			immunity_timers[id] = remaining

	for id in expired_ids:
		immunity_timers.erase(id)
		var p: Node = _registered_players.get(id, null)
		if is_instance_valid(p) and p.has_method("set_immune"):
			p.set_immune(false)
		immunity_expired.emit(id)


func _update_match_timer(delta: float) -> void:
	if not match_active:
		return

	var step := minf(delta, match_time_remaining)
	if current_it_player_id != -1:
		it_time_by_player[current_it_player_id] = it_time_by_player.get(current_it_player_id, 0.0) + step

	match_time_remaining = maxf(match_time_remaining - step, 0.0)
	var display_second := ceili(match_time_remaining)
	if display_second != _last_displayed_second:
		_last_displayed_second = display_second
		match_timer_updated.emit(display_second)
		if _is_network_active() and multiplayer.is_server():
			_rpc_sync_match_timer.rpc(display_second, match_time_remaining)

	if match_time_remaining <= 0.0:
		match_active = false
		last_match_results = calculate_match_results()
		match_ended.emit()
		match_results_ready.emit(last_match_results)
		if _is_network_active() and multiplayer.is_server():
			_rpc_sync_match_ended.rpc(last_match_results)


func start_match() -> void:
	match_time_remaining = match_duration
	match_active = true
	last_match_results.clear()
	for id in it_time_by_player.keys():
		it_time_by_player[id] = 0.0
	_last_displayed_second = ceili(match_time_remaining)
	match_timer_updated.emit(_last_displayed_second)
	if _is_network_active() and multiplayer.is_server():
		_rpc_sync_match_started.rpc(match_duration)


func register_players(player_list: Array) -> void:
	_registered_players.clear()
	scores.clear()
	it_time_by_player.clear()
	immunity_timers.clear()
	last_match_results.clear()
	current_it_player_id = -1
	_last_tag_physics_frame = -1

	for p in player_list:
		if not is_instance_valid(p):
			continue
		var id: int = p.get("player_id")
		_registered_players[id] = p
		scores[id] = 0
		it_time_by_player[id] = 0.0
		if p.has_method("set_it"):
			p.set_it(false)
		if p.has_method("set_immune"):
			p.set_immune(false)

	scores_changed.emit(scores.duplicate())


func select_random_it() -> int:
	if _registered_players.is_empty():
		return -1

	var ids := _registered_players.keys()
	var chosen_id: int = ids[_rng.randi_range(0, ids.size() - 1)]
	set_it_player(chosen_id)
	return chosen_id


func set_it_player(new_it_id: int) -> void:
	if new_it_id != -1 and not _registered_players.has(new_it_id):
		push_warning("GameManager: Attempted to set IT to unknown player_id %d" % new_it_id)
		return

	var previous_id := current_it_player_id
	current_it_player_id = new_it_id

	for id in _registered_players:
		var p: Node = _registered_players[id]
		if is_instance_valid(p) and p.has_method("set_it"):
			p.set_it(id == current_it_player_id)

	if current_it_player_id != previous_id:
		it_changed.emit(current_it_player_id, previous_id)


func try_tag(tagger_id: int, target_id: int) -> bool:
	if _is_network_active() and not multiplayer.is_server():
		return false
	if not match_active:
		return false
	if tagger_id == target_id:
		return false
	if current_it_player_id != tagger_id:
		return false
	if not _registered_players.has(target_id) or is_player_it(target_id):
		return false
	if is_player_immune(tagger_id) or is_player_immune(target_id):
		return false

	var frame := Engine.get_physics_frames()
	if _last_tag_physics_frame == frame:
		return false

	_last_tag_physics_frame = frame
	set_it_player(target_id)

	scores[tagger_id] = scores.get(tagger_id, 0) + 1
	score_updated.emit(tagger_id, scores[tagger_id])
	scores_changed.emit(scores.duplicate())

	_grant_immunity(target_id)
	player_tagged.emit(tagger_id, target_id)
	return true


func _grant_immunity(player_id: int) -> void:
	if immunity_duration <= 0.0:
		return
	immunity_timers[player_id] = immunity_duration
	var p: Node = _registered_players.get(player_id, null)
	if is_instance_valid(p) and p.has_method("set_immune"):
		p.set_immune(true)
	immunity_started.emit(player_id, immunity_duration)


func is_player_it(id: int) -> bool:
	return id != -1 and current_it_player_id == id


func is_player_immune(id: int) -> bool:
	return immunity_timers.get(id, 0.0) > 0.0


func get_immunity_remaining(id: int) -> float:
	return maxf(immunity_timers.get(id, 0.0), 0.0)


func get_score(id: int) -> int:
	return scores.get(id, 0)


func get_scores() -> Dictionary:
	return scores.duplicate()


func get_it_time(id: int) -> float:
	return it_time_by_player.get(id, 0.0)


func get_it_times() -> Dictionary:
	return it_time_by_player.duplicate()


func calculate_match_results() -> Dictionary:
	var stats: Array[Dictionary] = []
	var min_it_time := INF

	for id in _registered_players.keys():
		var t: float = it_time_by_player.get(id, 0.0)
		if t < min_it_time:
			min_it_time = t

	var winner_ids: Array[int] = []
	for id in _registered_players.keys():
		var t: float = it_time_by_player.get(id, 0.0)
		var is_win := absf(t - min_it_time) <= 0.001
		if is_win:
			winner_ids.append(id)
		var p: Node = _registered_players[id]
		var color: Color = p.get("player_color") if is_instance_valid(p) and p.get("player_color") != null else Color.WHITE
		stats.append({
			"player_id": id,
			"player_color": color,
			"it_time": t,
			"tags_given": scores.get(id, 0),
			"is_winner": is_win,
		})

	stats.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if not is_equal_approx(a["it_time"], b["it_time"]):
			return a["it_time"] < b["it_time"]
		if a["tags_given"] != b["tags_given"]:
			return a["tags_given"] > b["tags_given"]
		return a["player_id"] < b["player_id"]
	)

	winner_ids.sort()
	return {
		"winner_id": winner_ids[0] if not winner_ids.is_empty() else -1,
		"winner_ids": winner_ids,
		"player_stats": stats,
	}


func get_it_player() -> CharacterBody2D:
	if current_it_player_id == -1:
		return null
	var p: Node = _registered_players.get(current_it_player_id, null)
	return p as CharacterBody2D if is_instance_valid(p) else null


func set_random_seed(seed_value: int) -> void:
	_rng.seed = seed_value


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_match_started(duration: float) -> void:
	match_duration = duration
	match_time_remaining = duration
	match_active = true
	last_match_results.clear()
	_last_displayed_second = ceili(match_time_remaining)
	match_timer_updated.emit(_last_displayed_second)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_sync_match_timer(seconds_remaining: int, exact_remaining: float) -> void:
	match_time_remaining = exact_remaining
	_last_displayed_second = seconds_remaining
	match_timer_updated.emit(seconds_remaining)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_match_ended(results: Dictionary) -> void:
	match_active = false
	match_time_remaining = 0.0
	last_match_results = results
	match_ended.emit()
	match_results_ready.emit(last_match_results)
