extends Node

const DEFAULT_PORT: int = 7777
const DEFAULT_ADDRESS: String = "127.0.0.1"
const MAX_PLAYERS: int = 10
const SERVER_PEER_ID: int = 1
const ARENA_SCENE_PATH: String = "res://scenes/arena/arena.tscn"
const MENU_SCENE_PATH: String = "res://scenes/ui/network_menu.tscn"
const ROOM_ID_LENGTH: int = 6
const ROOM_ID_CHARS: String = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const MAX_PLAYER_NAME_LENGTH: int = 16
const MIN_MATCH_PLAYERS: int = 2

enum RoomState {
	NONE,
	LOBBY,
	IN_MATCH,
}

signal server_started(port: int)
signal connection_succeeded(local_peer_id: int)
signal connection_failed()
signal server_disconnected()
signal network_disconnected()
signal peer_connected(peer_id: int)
signal peer_disconnected(peer_id: int)
signal peers_updated(peer_ids: Array[int])
signal player_map_updated(peer_map: Dictionary)
signal all_peers_arena_ready()
signal status_changed(status_text: String)
signal room_created(room_id: String)
signal room_joined(room_id: String)
signal room_join_rejected(reason: String)
signal room_updated(room_info: Dictionary)
signal lobby_updated(members: Array[Dictionary])

@export var connection_timeout_sec: float = 5.0

var connected_peers: Dictionary = {}
var peer_player_ids: Dictionary = {}
var peer_names: Dictionary = {}
var peer_ready: Dictionary = {}
var current_room_id: String = ""
var host_peer_id: int = 0
var room_state: RoomState = RoomState.NONE
var last_status_message: String = "Idle"

var _peer: ENetMultiplayerPeer = null
var _is_connecting: bool = false
var _awaiting_room_response: bool = false
var _connect_elapsed: float = 0.0
var _pending_room_id: String = ""
var _pending_player_name: String = ""
var _pending_peers: Dictionary = {}
var _arena_ready_peers: Dictionary = {}
var _match_spawn_started: bool = false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	status_changed.connect(func(msg: String) -> void: last_status_message = msg)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _process(delta: float) -> void:
	if not _is_connecting and not _awaiting_room_response:
		return
	_connect_elapsed += delta
	if _connect_elapsed >= connection_timeout_sec:
		_cleanup_peer()
		connection_failed.emit()
		peers_updated.emit(get_connected_peer_ids())
		player_map_updated.emit(peer_player_ids.duplicate())
		room_updated.emit(get_room_info())
		lobby_updated.emit(get_lobby_members())
		status_changed.emit("Connection timed out.")


func host_game(port: int = DEFAULT_PORT, room_id: String = "", player_name: String = "") -> Error:
	if port < 1 or port > 65535:
		status_changed.emit("Invalid port: %d" % port)
		return ERR_INVALID_PARAMETER

	var normalized_room_id := _normalize_room_id(room_id)
	if not room_id.strip_edges().is_empty() and not _is_valid_room_id_format(normalized_room_id):
		status_changed.emit("Invalid Room ID format. Must be %d alphanumeric characters." % ROOM_ID_LENGTH)
		return ERR_INVALID_PARAMETER

	if is_network_active() or _is_connecting:
		disconnect_game()

	var peer := ENetMultiplayerPeer.new()
	# Allow extra transport slots so rejected joiners can receive rejection RPCs cleanly.
	var err := peer.create_server(port, MAX_PLAYERS + 4)
	if err != OK:
		status_changed.emit("Failed to host on port %d (error %d)" % [port, err])
		return err

	_peer = peer
	_is_connecting = false
	multiplayer.multiplayer_peer = _peer

	current_room_id = normalized_room_id if not normalized_room_id.is_empty() else _generate_room_id()
	host_peer_id = SERVER_PEER_ID
	room_state = RoomState.LOBBY

	connected_peers.clear()
	connected_peers[SERVER_PEER_ID] = true
	peer_player_ids.clear()
	peer_player_ids[SERVER_PEER_ID] = 1
	peer_names.clear()
	peer_names[SERVER_PEER_ID] = _sanitize_player_name(player_name, 1)
	peer_ready.clear()
	peer_ready[SERVER_PEER_ID] = false
	_pending_peers.clear()

	server_started.emit(port)
	room_created.emit(current_room_id)
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	status_changed.emit("Hosting Room %s on port %d (Peer ID: %d)" % [current_room_id, port, SERVER_PEER_ID])
	return OK


func join_game(address: String = DEFAULT_ADDRESS, port: int = DEFAULT_PORT, room_id: String = "", player_name: String = "") -> Error:
	var target_address := address.strip_edges()
	var normalized_room_id := _normalize_room_id(room_id)
	if target_address.is_empty() or port < 1 or port > 65535:
		status_changed.emit("Invalid IP address or port.")
		connection_failed.emit()
		return ERR_INVALID_PARAMETER

	if not _is_valid_room_id_format(normalized_room_id):
		var msg := "Room ID is required (%d alphanumeric characters)." % ROOM_ID_LENGTH
		status_changed.emit(msg)
		room_join_rejected.emit(msg)
		connection_failed.emit()
		return ERR_INVALID_PARAMETER

	if is_network_active() or is_connecting():
		disconnect_game()

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(target_address, port)
	if err != OK:
		status_changed.emit("Failed to connect to %s:%d (error %d)" % [target_address, port, err])
		connection_failed.emit()
		return err

	_peer = peer
	_is_connecting = true
	_awaiting_room_response = false
	_connect_elapsed = 0.0
	_pending_room_id = normalized_room_id
	_pending_player_name = player_name.strip_edges()
	connected_peers.clear()
	peer_player_ids.clear()
	peer_names.clear()
	peer_ready.clear()
	_pending_peers.clear()
	multiplayer.multiplayer_peer = _peer

	status_changed.emit("Connecting to %s:%d (Room %s)..." % [target_address, port, normalized_room_id])
	return OK


func disconnect_game() -> void:
	var was_active := (
		is_network_active()
		or is_connecting()
		or not connected_peers.is_empty()
		or not current_room_id.is_empty()
	)
	_cleanup_peer()
	if was_active:
		peers_updated.emit(get_connected_peer_ids())
		player_map_updated.emit(peer_player_ids.duplicate())
		room_updated.emit(get_room_info())
		lobby_updated.emit(get_lobby_members())
		network_disconnected.emit()
		status_changed.emit("Disconnected")


func is_connecting() -> bool:
	return _is_connecting or _awaiting_room_response


func is_network_active() -> bool:
	return (
		_peer != null
		and multiplayer.multiplayer_peer != null
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
	)


func is_host() -> bool:
	return is_network_active() and multiplayer.is_server()


func get_local_peer_id() -> int:
	return multiplayer.get_unique_id() if is_network_active() else 0


func get_connected_peer_ids() -> Array[int]:
	var ids: Array[int] = []
	for id in connected_peers.keys():
		ids.append(int(id))
	ids.sort()
	return ids


func get_peer_count() -> int:
	return connected_peers.size()


func get_player_id_for_peer(peer_id: int) -> int:
	return int(peer_player_ids.get(peer_id, 0))


func get_player_name_for_peer(peer_id: int) -> String:
	var pid := get_player_id_for_peer(peer_id)
	var fallback := "Player %d" % pid if pid > 0 else "Peer %d" % peer_id
	return str(peer_names.get(peer_id, fallback))


func is_peer_ready(peer_id: int) -> bool:
	return bool(peer_ready.get(peer_id, false))


func is_local_ready() -> bool:
	return is_peer_ready(get_local_peer_id())


func are_all_players_ready() -> bool:
	if connected_peers.is_empty():
		return false
	for pid in connected_peers.keys():
		if not bool(peer_ready.get(int(pid), false)):
			return false
	return true


func can_start_match() -> bool:
	return (
		is_host()
		and room_state == RoomState.LOBBY
		and connected_peers.size() >= MIN_MATCH_PLAYERS
		and are_all_players_ready()
	)


func get_lobby_members() -> Array[Dictionary]:
	var members: Array[Dictionary] = []
	for pid in get_connected_peer_ids():
		var player_id := get_player_id_for_peer(pid)
		members.append({
			"peer_id": pid,
			"player_id": player_id,
			"name": get_player_name_for_peer(pid),
			"is_host": pid == host_peer_id,
			"is_ready": is_peer_ready(pid),
		})
	members.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["player_id"]) < int(b["player_id"])
	)
	return members


func set_local_ready(ready: bool) -> void:
	if not is_network_active() or room_state != RoomState.LOBBY:
		return
	var local_id := get_local_peer_id()
	if not connected_peers.has(local_id):
		return
	if is_host():
		_apply_peer_ready(SERVER_PEER_ID, ready)
	else:
		_rpc_set_ready.rpc_id(SERVER_PEER_ID, ready)


func toggle_local_ready() -> void:
	set_local_ready(not is_local_ready())


func reset_lobby() -> void:
	if not is_host() or room_state != RoomState.LOBBY:
		return
	_reset_all_ready_states()
	_broadcast_room_sync()
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("Lobby readiness reset.")


func get_room_state_name() -> String:
	match room_state:
		RoomState.LOBBY:
			return "LOBBY"
		RoomState.IN_MATCH:
			return "IN_MATCH"
		_:
			return "NONE"


func get_room_info() -> Dictionary:
	return {
		"room_id": current_room_id,
		"host_peer_id": host_peer_id,
		"room_state": room_state,
		"room_state_name": get_room_state_name(),
		"member_count": connected_peers.size(),
		"max_players": MAX_PLAYERS,
		"members": get_connected_peer_ids(),
		"peer_player_ids": peer_player_ids.duplicate(),
		"peer_names": peer_names.duplicate(),
		"peer_ready": peer_ready.duplicate(),
		"all_ready": are_all_players_ready(),
		"can_start": can_start_match(),
	}


func start_network_match() -> void:
	if not can_start_match():
		return
	room_state = RoomState.IN_MATCH
	_arena_ready_peers.clear()
	_match_spawn_started = false
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())

	for pid in connected_peers.keys():
		var target_id := int(pid)
		if target_id != SERVER_PEER_ID:
			_rpc_enter_arena.rpc_id(target_id, peer_player_ids, current_room_id)
	_enter_arena_local(peer_player_ids, current_room_id)


func return_to_lobby() -> void:
	if not is_host() or room_state != RoomState.IN_MATCH:
		return
	room_state = RoomState.LOBBY
	_reset_all_ready_states()
	_arena_ready_peers.clear()
	_match_spawn_started = false
	var snapshot := get_room_info()
	for pid in connected_peers.keys():
		var target_id := int(pid)
		if target_id != SERVER_PEER_ID:
			_rpc_return_to_lobby.rpc_id(target_id, snapshot)
	_return_to_lobby_local(snapshot)


func notify_arena_ready() -> void:
	if not is_network_active():
		return
	_rpc_confirm_arena_ready.rpc_id(SERVER_PEER_ID)


func _check_all_peers_ready() -> void:
	if not is_host() or _match_spawn_started or connected_peers.is_empty():
		return
	for peer_id in connected_peers.keys():
		if not _arena_ready_peers.has(peer_id):
			return
	_match_spawn_started = true
	all_peers_arena_ready.emit()


func _allocate_player_id() -> int:
	for candidate in range(1, MAX_PLAYERS + 1):
		if not peer_player_ids.values().has(candidate):
			return candidate
	return 0


func _generate_room_id() -> String:
	var result := ""
	for i in range(ROOM_ID_LENGTH):
		var idx := _rng.randi_range(0, ROOM_ID_CHARS.length() - 1)
		result += ROOM_ID_CHARS[idx]
	return result


func _normalize_room_id(room_id: String) -> String:
	return room_id.strip_edges().to_upper()


func _is_valid_room_id_format(room_id: String) -> bool:
	if room_id.length() != ROOM_ID_LENGTH:
		return false
	for i in range(room_id.length()):
		var c := room_id.unicode_at(i)
		var is_upper := c >= 65 and c <= 90
		var is_digit := c >= 48 and c <= 57
		if not is_upper and not is_digit:
			return false
	return true


func _sanitize_player_name(raw_name: String, player_id: int) -> String:
	var cleaned := raw_name.strip_edges()
	if cleaned.is_empty():
		return "Player %d" % player_id
	if cleaned.length() > MAX_PLAYER_NAME_LENGTH:
		cleaned = cleaned.substr(0, MAX_PLAYER_NAME_LENGTH)
	return cleaned


func _reset_all_ready_states() -> void:
	for pid in connected_peers.keys():
		peer_ready[int(pid)] = false


func _apply_peer_ready(peer_id: int, ready: bool) -> void:
	if not is_host() or room_state != RoomState.LOBBY or not connected_peers.has(peer_id):
		return
	peer_ready[peer_id] = ready
	_broadcast_room_sync()
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	var state_text := "Ready" if ready else "Not Ready"
	status_changed.emit("%s is %s" % [get_player_name_for_peer(peer_id), state_text])


func _cleanup_peer() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer = null
	_is_connecting = false
	_awaiting_room_response = false
	_connect_elapsed = 0.0
	_pending_room_id = ""
	_pending_player_name = ""
	current_room_id = ""
	host_peer_id = 0
	room_state = RoomState.NONE
	_pending_peers.clear()
	connected_peers.clear()
	peer_player_ids.clear()
	peer_names.clear()
	peer_ready.clear()
	_arena_ready_peers.clear()
	_match_spawn_started = false
	var gm := get_node_or_null("/root/GameManager")
	if gm and gm.has_method("reset_match_state"):
		gm.reset_match_state()


func _broadcast_room_sync() -> void:
	if not is_host():
		return
	var snapshot := get_room_info()
	for pid in connected_peers.keys():
		var target_id := int(pid)
		if target_id != SERVER_PEER_ID:
			_rpc_sync_room_state.rpc_id(target_id, snapshot)


func _reject_pending_peer(peer_id: int, reason: String) -> void:
	_pending_peers.erase(peer_id)
	_rpc_join_room_rejected.rpc_id(peer_id, reason)
	var tree := get_tree()
	if tree != null:
		tree.create_timer(0.15).timeout.connect(func() -> void:
			if _peer != null and is_host() and peer_id in multiplayer.get_peers():
				_peer.disconnect_peer(peer_id)
		)


func _enter_arena_local(final_map: Dictionary, room_id: String) -> void:
	peer_player_ids = final_map.duplicate()
	if not room_id.is_empty():
		current_room_id = room_id
	room_state = RoomState.IN_MATCH
	room_updated.emit(get_room_info())
	var tree := get_tree()
	if tree == null:
		return
	var cur := tree.current_scene
	if cur != null and cur.scene_file_path == ARENA_SCENE_PATH:
		return
	tree.change_scene_to_file(ARENA_SCENE_PATH)


func _return_to_lobby_local(room_info: Dictionary) -> void:
	var gm := get_node_or_null("/root/GameManager")
	if gm and gm.has_method("reset_match_state"):
		gm.reset_match_state()
	_apply_room_snapshot(room_info)
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("Returned to Room %s lobby." % current_room_id)
	var tree := get_tree()
	if tree == null:
		return
	var cur := tree.current_scene
	if cur != null and cur.scene_file_path == MENU_SCENE_PATH:
		return
	tree.change_scene_to_file(MENU_SCENE_PATH)


func _on_peer_connected(id: int) -> void:
	if not is_host():
		return
	if connected_peers.has(id):
		return
	_pending_peers[id] = true


func _on_peer_disconnected(id: int) -> void:
	if _pending_peers.has(id):
		_pending_peers.erase(id)
		return

	if not connected_peers.has(id):
		return

	var disconnected_name := get_player_name_for_peer(id)
	connected_peers.erase(id)
	peer_player_ids.erase(id)
	peer_names.erase(id)
	peer_ready.erase(id)
	_arena_ready_peers.erase(id)
	if is_host():
		if room_state == RoomState.LOBBY:
			_reset_all_ready_states()
		_broadcast_room_sync()
	peer_disconnected.emit(id)
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("%s disconnected (%d/%d)" % [disconnected_name, connected_peers.size(), MAX_PLAYERS])
	if is_host() and not _match_spawn_started and not _arena_ready_peers.is_empty():
		_check_all_peers_ready()


func _on_connected_to_server() -> void:
	_is_connecting = false
	_awaiting_room_response = true
	_connect_elapsed = 0.0
	status_changed.emit("Validating Room %s..." % _pending_room_id)
	_rpc_request_join_room.rpc_id(SERVER_PEER_ID, _pending_room_id, _pending_player_name)


func _on_connection_failed() -> void:
	_cleanup_peer()
	connection_failed.emit()
	peers_updated.emit(get_connected_peer_ids())
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("Connection failed.")


func _on_server_disconnected() -> void:
	_cleanup_peer()
	server_disconnected.emit()
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("Host disconnected. Room closed.")


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_join_room(requested_room_id: String, player_name: String = "") -> void:
	if not is_host():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 0:
		return

	if connected_peers.has(sender_id):
		_rpc_join_room_rejected.rpc_id(sender_id, "Peer %d is already in the room." % sender_id)
		return

	if room_state != RoomState.LOBBY:
		_reject_pending_peer(sender_id, "Cannot join: match already in progress.")
		return

	var normalized := _normalize_room_id(requested_room_id)
	if normalized.is_empty() or normalized != current_room_id:
		_reject_pending_peer(sender_id, "Invalid Room ID.")
		return

	if connected_peers.size() >= MAX_PLAYERS:
		_reject_pending_peer(sender_id, "Room %s is full (%d/%d)." % [current_room_id, connected_peers.size(), MAX_PLAYERS])
		return

	var assigned_id := _allocate_player_id()
	if assigned_id <= 0:
		_reject_pending_peer(sender_id, "Room %s is full." % current_room_id)
		return

	_pending_peers.erase(sender_id)
	connected_peers[sender_id] = true
	peer_player_ids[sender_id] = assigned_id
	peer_names[sender_id] = _sanitize_player_name(player_name, assigned_id)
	peer_ready[sender_id] = false

	var snapshot := get_room_info()
	_rpc_join_room_accepted.rpc_id(sender_id, snapshot)
	_broadcast_room_sync()

	peer_connected.emit(sender_id)
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	room_updated.emit(snapshot)
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("%s joined Room %s (%d/%d)" % [peer_names[sender_id], current_room_id, connected_peers.size(), MAX_PLAYERS])


@rpc("authority", "call_remote", "reliable")
func _rpc_join_room_accepted(room_info: Dictionary) -> void:
	_awaiting_room_response = false
	_apply_room_snapshot(room_info)
	var local_id := multiplayer.get_unique_id()
	connection_succeeded.emit(local_id)
	room_joined.emit(current_room_id)
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit("Joined Room %s (Peer ID: %d)" % [current_room_id, local_id])


@rpc("authority", "call_remote", "reliable")
func _rpc_join_room_rejected(reason: String) -> void:
	_cleanup_peer()
	room_join_rejected.emit(reason)
	connection_failed.emit()
	peers_updated.emit(get_connected_peer_ids())
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())
	status_changed.emit(reason)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_room_state(room_info: Dictionary) -> void:
	if current_room_id.is_empty():
		return
	_apply_room_snapshot(room_info)
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	room_updated.emit(get_room_info())
	lobby_updated.emit(get_lobby_members())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_set_ready(ready: bool) -> void:
	if not is_host():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id <= 0:
		return
	_apply_peer_ready(sender_id, ready)


func _apply_room_snapshot(room_info: Dictionary) -> void:
	current_room_id = str(room_info.get("room_id", ""))
	host_peer_id = int(room_info.get("host_peer_id", SERVER_PEER_ID))
	room_state = int(room_info.get("room_state", RoomState.LOBBY)) as RoomState
	peer_player_ids = (room_info.get("peer_player_ids", {}) as Dictionary).duplicate()
	peer_names = (room_info.get("peer_names", {}) as Dictionary).duplicate()
	peer_ready = (room_info.get("peer_ready", {}) as Dictionary).duplicate()
	connected_peers.clear()
	for pid in room_info.get("members", []):
		connected_peers[int(pid)] = true


@rpc("authority", "call_remote", "reliable")
func _rpc_enter_arena(final_map: Dictionary, room_id: String = "") -> void:
	if current_room_id.is_empty():
		return
	_enter_arena_local(final_map, room_id)


@rpc("authority", "call_remote", "reliable")
func _rpc_return_to_lobby(room_info: Dictionary) -> void:
	if current_room_id.is_empty():
		return
	_return_to_lobby_local(room_info)


@rpc("any_peer", "call_local", "reliable")
func _rpc_confirm_arena_ready() -> void:
	if not is_host():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if sender_id == 0:
		sender_id = SERVER_PEER_ID
	if not connected_peers.has(sender_id):
		return
	_arena_ready_peers[sender_id] = true
	_check_all_peers_ready()
