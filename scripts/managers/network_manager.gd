extends Node

const DEFAULT_PORT: int = 7777
const DEFAULT_ADDRESS: String = "127.0.0.1"
const MAX_PLAYERS: int = 10
const SERVER_PEER_ID: int = 1
const ARENA_SCENE_PATH: String = "res://scenes/arena/arena.tscn"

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

var connected_peers: Dictionary = {}
var peer_player_ids: Dictionary = {}

var _peer: ENetMultiplayerPeer = null
var _is_connecting: bool = false
var _arena_ready_peers: Dictionary = {}
var _match_spawn_started: bool = false


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func host_game(port: int = DEFAULT_PORT) -> Error:
	if port < 1 or port > 65535:
		status_changed.emit("Invalid port: %d" % port)
		return ERR_INVALID_PARAMETER

	if is_network_active() or _is_connecting:
		disconnect_game()

	var peer := ENetMultiplayerPeer.new()
	# MAX_PLAYERS includes the host; ENet max_clients counts remote peers only.
	var err := peer.create_server(port, MAX_PLAYERS - 1)
	if err != OK:
		status_changed.emit("Failed to host on port %d (error %d)" % [port, err])
		return err

	_peer = peer
	_is_connecting = false
	multiplayer.multiplayer_peer = _peer

	connected_peers.clear()
	connected_peers[SERVER_PEER_ID] = true
	peer_player_ids.clear()
	peer_player_ids[SERVER_PEER_ID] = 1

	server_started.emit(port)
	peers_updated.emit(get_connected_peer_ids())
	player_map_updated.emit(peer_player_ids.duplicate())
	status_changed.emit("Hosting on port %d (Peer ID: %d)" % [port, SERVER_PEER_ID])
	return OK


func join_game(address: String = DEFAULT_ADDRESS, port: int = DEFAULT_PORT) -> Error:
	var target_address := address.strip_edges()
	if target_address.is_empty() or port < 1 or port > 65535:
		status_changed.emit("Invalid IP address or port.")
		connection_failed.emit()
		return ERR_INVALID_PARAMETER

	if is_network_active() or _is_connecting:
		disconnect_game()

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(target_address, port)
	if err != OK:
		status_changed.emit("Failed to connect to %s:%d (error %d)" % [target_address, port, err])
		connection_failed.emit()
		return err

	_peer = peer
	_is_connecting = true
	connected_peers.clear()
	multiplayer.multiplayer_peer = _peer

	status_changed.emit("Connecting to %s:%d..." % [target_address, port])
	return OK


func disconnect_game() -> void:
	var was_active := is_network_active() or _is_connecting or not connected_peers.is_empty()
	_cleanup_peer()
	if was_active:
		peers_updated.emit(get_connected_peer_ids())
		network_disconnected.emit()
		status_changed.emit("Disconnected")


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


func start_network_match() -> void:
	if not is_host():
		return
	_arena_ready_peers.clear()
	_match_spawn_started = false
	_rpc_enter_arena.rpc(peer_player_ids)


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


func _cleanup_peer() -> void:
	if _peer != null:
		_peer.close()
		_peer = null
	if multiplayer.multiplayer_peer != null and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer = null
	_is_connecting = false
	connected_peers.clear()
	peer_player_ids.clear()
	_arena_ready_peers.clear()
	_match_spawn_started = false


func _on_peer_connected(id: int) -> void:
	if connected_peers.has(id):
		return

	if is_host() and connected_peers.size() >= MAX_PLAYERS:
		if _peer != null:
			_peer.disconnect_peer(id)
		return

	connected_peers[id] = true
	if is_host():
		var assigned_id := _allocate_player_id()
		if assigned_id > 0:
			peer_player_ids[id] = assigned_id
		_rpc_sync_peer_map.rpc(peer_player_ids)
	peer_connected.emit(id)
	peers_updated.emit(get_connected_peer_ids())
	status_changed.emit("Peer %d connected (%d/%d)" % [id, connected_peers.size(), MAX_PLAYERS])


func _on_peer_disconnected(id: int) -> void:
	if not connected_peers.has(id):
		return

	connected_peers.erase(id)
	peer_player_ids.erase(id)
	_arena_ready_peers.erase(id)
	if is_host():
		_rpc_sync_peer_map.rpc(peer_player_ids)
	peer_disconnected.emit(id)
	peers_updated.emit(get_connected_peer_ids())
	status_changed.emit("Peer %d disconnected (%d/%d)" % [id, connected_peers.size(), MAX_PLAYERS])
	if is_host() and not _match_spawn_started and not _arena_ready_peers.is_empty():
		_check_all_peers_ready()


func _on_connected_to_server() -> void:
	_is_connecting = false
	var local_id := multiplayer.get_unique_id()
	if not connected_peers.has(local_id):
		connected_peers[local_id] = true
	connection_succeeded.emit(local_id)
	peers_updated.emit(get_connected_peer_ids())
	status_changed.emit("Connected to server (Peer ID: %d)" % local_id)


func _on_connection_failed() -> void:
	_cleanup_peer()
	connection_failed.emit()
	peers_updated.emit(get_connected_peer_ids())
	status_changed.emit("Connection failed.")


func _on_server_disconnected() -> void:
	_cleanup_peer()
	server_disconnected.emit()
	peers_updated.emit(get_connected_peer_ids())
	status_changed.emit("Server disconnected.")


@rpc("authority", "call_local", "reliable")
func _rpc_sync_peer_map(updated_map: Dictionary) -> void:
	peer_player_ids = updated_map.duplicate()
	player_map_updated.emit(peer_player_ids.duplicate())


@rpc("authority", "call_local", "reliable")
func _rpc_enter_arena(final_map: Dictionary) -> void:
	peer_player_ids = final_map.duplicate()
	get_tree().change_scene_to_file(ARENA_SCENE_PATH)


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
