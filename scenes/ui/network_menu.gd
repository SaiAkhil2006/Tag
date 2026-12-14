extends Control

const ARENA_SCENE_PATH := "res://scenes/arena/arena.tscn"

@onready var play_local_button: Button = $CenterContainer/PanelContainer/VBoxContainer/PlayLocalButton
@onready var ip_input: LineEdit = $CenterContainer/PanelContainer/VBoxContainer/AddressRow/IpInput
@onready var port_input: LineEdit = $CenterContainer/PanelContainer/VBoxContainer/AddressRow/PortInput
@onready var host_button: Button = $CenterContainer/PanelContainer/VBoxContainer/NetworkButtons/HostButton
@onready var join_button: Button = $CenterContainer/PanelContainer/VBoxContainer/NetworkButtons/JoinButton
@onready var disconnect_button: Button = $CenterContainer/PanelContainer/VBoxContainer/DisconnectButton
@onready var start_match_button: Button = $CenterContainer/PanelContainer/VBoxContainer/StartMatchButton
@onready var status_label: Label = $CenterContainer/PanelContainer/VBoxContainer/StatusLabel
@onready var peers_label: Label = $CenterContainer/PanelContainer/VBoxContainer/PeersLabel


func _ready() -> void:
	ip_input.text = NetworkManager.DEFAULT_ADDRESS
	port_input.text = str(NetworkManager.DEFAULT_PORT)

	play_local_button.pressed.connect(_on_play_local_pressed)
	host_button.pressed.connect(_on_host_pressed)
	join_button.pressed.connect(_on_join_pressed)
	disconnect_button.pressed.connect(_on_disconnect_pressed)
	start_match_button.pressed.connect(_on_start_match_pressed)

	NetworkManager.status_changed.connect(_on_status_changed)
	NetworkManager.peers_updated.connect(_on_peers_updated)
	NetworkManager.server_started.connect(_on_network_state_changed)
	NetworkManager.connection_succeeded.connect(_on_network_state_changed)
	NetworkManager.connection_failed.connect(_on_connection_failed)
	NetworkManager.server_disconnected.connect(_on_network_reset)
	NetworkManager.network_disconnected.connect(_on_network_reset)

	_refresh_ui("Idle")


func _on_play_local_pressed() -> void:
	NetworkManager.disconnect_game()
	get_tree().change_scene_to_file(ARENA_SCENE_PATH)


func _on_host_pressed() -> void:
	var port := _parse_port()
	if port == -1:
		_on_status_changed("Invalid port number.")
		return
	var err := NetworkManager.host_game(port)
	if err == OK:
		_update_button_states(true)


func _on_join_pressed() -> void:
	var port := _parse_port()
	if port == -1:
		_on_status_changed("Invalid port number.")
		return
	var address := ip_input.text.strip_edges()
	var err := NetworkManager.join_game(address, port)
	if err == OK:
		_update_button_states(true)


func _on_disconnect_pressed() -> void:
	NetworkManager.disconnect_game()


func _on_start_match_pressed() -> void:
	NetworkManager.start_network_match()


func _parse_port() -> int:
	var text := port_input.text.strip_edges()
	if not text.is_valid_int():
		return -1
	var port := text.to_int()
	if port < 1 or port > 65535:
		return -1
	return port


func _on_status_changed(status_text: String) -> void:
	status_label.text = "Status: %s" % status_text


func _on_peers_updated(peer_ids: Array[int]) -> void:
	if peer_ids.is_empty():
		peers_label.text = "Peers: None"
		return
	var parts: Array[String] = []
	for id in peer_ids:
		parts.append(str(id))
	var role := "Host" if NetworkManager.is_host() else "Client"
	var local_id := NetworkManager.get_local_peer_id()
	peers_label.text = "Role: %s (Local ID: %d) | Peers (%d/%d): %s" % [
		role,
		local_id,
		peer_ids.size(),
		NetworkManager.MAX_PLAYERS,
		", ".join(parts),
	]


func _on_network_state_changed(_arg: int = 0) -> void:
	_update_button_states(true)


func _on_connection_failed() -> void:
	_update_button_states(false)


func _on_network_reset() -> void:
	_update_button_states(false)


func _refresh_ui(initial_status: String) -> void:
	_on_status_changed(initial_status)
	_on_peers_updated(NetworkManager.get_connected_peer_ids())
	_update_button_states(NetworkManager.is_network_active())


func _update_button_states(network_busy: bool) -> void:
	host_button.disabled = network_busy
	join_button.disabled = network_busy
	disconnect_button.disabled = not network_busy
	start_match_button.disabled = not NetworkManager.is_host()
	ip_input.editable = not network_busy
	port_input.editable = not network_busy
