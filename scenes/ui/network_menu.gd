extends Control

const ARENA_SCENE_PATH := "res://scenes/arena/arena.tscn"

enum MenuView {
	MAIN,
	HOST_SETUP,
	JOIN_SETUP,
	LOBBY,
}

@onready var play_local_button: Button = $CenterContainer/PanelContainer/VBoxContainer/PlayLocalButton
@onready var separator: HSeparator = $CenterContainer/PanelContainer/VBoxContainer/HSeparator
@onready var name_row: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/NameRow
@onready var player_name_input: LineEdit = $CenterContainer/PanelContainer/VBoxContainer/NameRow/PlayerNameInput
@onready var address_row: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/AddressRow
@onready var ip_input: LineEdit = $CenterContainer/PanelContainer/VBoxContainer/AddressRow/IpInput
@onready var port_input: LineEdit = $CenterContainer/PanelContainer/VBoxContainer/AddressRow/PortInput
@onready var room_row: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/RoomRow
@onready var room_id_input: LineEdit = $CenterContainer/PanelContainer/VBoxContainer/RoomRow/RoomIdInput
@onready var join_setup_actions: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/JoinSetupActions
@onready var connect_button: Button = $CenterContainer/PanelContainer/VBoxContainer/JoinSetupActions/ConnectButton
@onready var back_button: Button = $CenterContainer/PanelContainer/VBoxContainer/JoinSetupActions/BackButton
@onready var room_info_row: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/RoomInfoRow
@onready var room_code_label: Label = $CenterContainer/PanelContainer/VBoxContainer/RoomInfoRow/RoomCodeLabel
@onready var copy_room_id_button: Button = $CenterContainer/PanelContainer/VBoxContainer/RoomInfoRow/CopyRoomIdButton
@onready var network_buttons: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/NetworkButtons
@onready var host_button: Button = $CenterContainer/PanelContainer/VBoxContainer/NetworkButtons/HostButton
@onready var join_button: Button = $CenterContainer/PanelContainer/VBoxContainer/NetworkButtons/JoinButton
@onready var disconnect_button: Button = $CenterContainer/PanelContainer/VBoxContainer/DisconnectButton
@onready var lobby_header_label: Label = $CenterContainer/PanelContainer/VBoxContainer/LobbyHeaderLabel
@onready var lobby_scroll: ScrollContainer = $CenterContainer/PanelContainer/VBoxContainer/LobbyScroll
@onready var player_list_container: VBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/LobbyScroll/PlayerListContainer
@onready var lobby_actions: HBoxContainer = $CenterContainer/PanelContainer/VBoxContainer/LobbyActions
@onready var ready_button: Button = $CenterContainer/PanelContainer/VBoxContainer/LobbyActions/ReadyButton
@onready var start_match_button: Button = $CenterContainer/PanelContainer/VBoxContainer/LobbyActions/StartMatchButton
@onready var status_label: Label = $CenterContainer/PanelContainer/VBoxContainer/StatusLabel
@onready var peers_label: Label = $CenterContainer/PanelContainer/VBoxContainer/PeersLabel

var _current_view: MenuView = MenuView.MAIN


func _ready() -> void:
	ip_input.text = NetworkManager.DEFAULT_ADDRESS
	port_input.text = str(NetworkManager.DEFAULT_PORT)

	play_local_button.pressed.connect(_on_play_local_pressed)
	host_button.pressed.connect(_on_host_pressed)
	join_button.pressed.connect(_on_join_pressed)
	connect_button.pressed.connect(_on_connect_pressed)
	back_button.pressed.connect(_on_back_pressed)
	disconnect_button.pressed.connect(_on_disconnect_pressed)
	ready_button.pressed.connect(_on_ready_pressed)
	start_match_button.pressed.connect(_on_start_match_pressed)
	copy_room_id_button.pressed.connect(_on_copy_room_id_pressed)

	for button in [
		play_local_button,
		host_button,
		join_button,
		connect_button,
		back_button,
		disconnect_button,
		ready_button,
		start_match_button,
		copy_room_id_button,
	]:
		button.pressed.connect(_on_menu_button_pressed)

	var am := get_node_or_null("/root/AudioManager")
	if am and am.has_method("play_menu_music"):
		am.play_menu_music()

	NetworkManager.status_changed.connect(_on_status_changed)
	NetworkManager.peers_updated.connect(_on_peers_updated)
	NetworkManager.room_created.connect(_on_room_entered)
	NetworkManager.room_joined.connect(_on_room_entered)
	NetworkManager.room_join_rejected.connect(_on_room_join_rejected)
	NetworkManager.room_updated.connect(_on_room_updated)
	NetworkManager.lobby_updated.connect(_on_lobby_updated)
	NetworkManager.server_started.connect(_on_network_state_changed)
	NetworkManager.connection_succeeded.connect(_on_network_state_changed)
	NetworkManager.connection_failed.connect(_on_connection_failed)
	NetworkManager.server_disconnected.connect(_on_network_reset)
	NetworkManager.network_disconnected.connect(_on_network_reset)

	_refresh_ui(NetworkManager.last_status_message)


func _on_menu_button_pressed() -> void:
	var am := get_node_or_null("/root/AudioManager")
	if am and am.has_method("play_button_click"):
		am.play_button_click()


func _on_play_local_pressed() -> void:
	NetworkManager.disconnect_game()
	get_tree().change_scene_to_file(ARENA_SCENE_PATH)


func _on_host_pressed() -> void:
	_set_view(MenuView.HOST_SETUP)
	_update_button_states(false)
	player_name_input.grab_focus()


func _on_join_pressed() -> void:
	_set_view(MenuView.JOIN_SETUP)
	_update_button_states(false)
	player_name_input.grab_focus()


func _on_connect_pressed() -> void:
	var port := _parse_port()
	if port == -1:
		if _current_view == MenuView.HOST_SETUP:
			port = NetworkManager.DEFAULT_PORT
			port_input.text = str(port)
		else:
			_on_status_changed("Invalid port number.")
			return
	var player_name := player_name_input.text.strip_edges()
	if _current_view == MenuView.HOST_SETUP:
		var err := NetworkManager.host_game(port, "", player_name)
		if err == OK:
			_set_view(MenuView.LOBBY)
			_update_button_states(true)
		return
	var address := ip_input.text.strip_edges()
	var room_id := room_id_input.text.strip_edges().to_upper()
	room_id_input.text = room_id
	var join_err := NetworkManager.join_game(address, port, room_id, player_name)
	if join_err == OK:
		_update_button_states(true)


func _on_back_pressed() -> void:
	if NetworkManager.is_network_active() or NetworkManager.is_connecting():
		NetworkManager.disconnect_game()
	_set_view(MenuView.MAIN)
	_update_button_states(false)


func _on_disconnect_pressed() -> void:
	NetworkManager.disconnect_game()


func _on_ready_pressed() -> void:
	NetworkManager.toggle_local_ready()


func _on_start_match_pressed() -> void:
	NetworkManager.start_network_match()


func _on_copy_room_id_pressed() -> void:
	if NetworkManager.current_room_id.is_empty():
		return
	DisplayServer.clipboard_set(NetworkManager.current_room_id)
	_on_status_changed("Copied Room ID: %s" % NetworkManager.current_room_id)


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
		peers_label.text = "Players (0/%d): None" % NetworkManager.MAX_PLAYERS
		return
	var parts: Array[String] = []
	for id in peer_ids:
		var player_id := NetworkManager.get_player_id_for_peer(id)
		if player_id > 0:
			parts.append("P%d (Peer %d)" % [player_id, id])
		else:
			parts.append("Peer %d" % id)
	var role := "Host" if NetworkManager.is_host() else "Client"
	var local_id := NetworkManager.get_local_peer_id()
	peers_label.text = "Role: %s (Local ID: %d) | Players (%d/%d): %s" % [
		role,
		local_id,
		peer_ids.size(),
		NetworkManager.MAX_PLAYERS,
		", ".join(parts),
	]


func _on_room_entered(_room_id: String) -> void:
	_set_view(MenuView.LOBBY)
	_on_room_updated(NetworkManager.get_room_info())
	_update_button_states(true)


func _on_room_join_rejected(_reason: String) -> void:
	if _current_view == MenuView.LOBBY:
		_set_view(MenuView.JOIN_SETUP)
	_on_room_updated(NetworkManager.get_room_info())
	_update_button_states(false)


func _on_room_updated(room_info: Dictionary) -> void:
	var room_id: String = str(room_info.get("room_id", ""))
	var state_name: String = str(room_info.get("room_state_name", "NONE"))
	var member_count: int = int(room_info.get("member_count", 0))
	var max_players: int = int(room_info.get("max_players", NetworkManager.MAX_PLAYERS))
	if room_id.is_empty():
		room_code_label.text = "Room: None"
		copy_room_id_button.disabled = true
		lobby_header_label.text = "Lobby Players (0/%d):" % max_players
	else:
		room_code_label.text = "Room: %s | %s (%d/%d)" % [room_id, state_name, member_count, max_players]
		copy_room_id_button.disabled = false
		lobby_header_label.text = "Lobby Players (%d/%d):" % [member_count, max_players]
	_update_button_states(NetworkManager.is_network_active() or NetworkManager.is_connecting())


func _on_lobby_updated(members: Array[Dictionary]) -> void:
	for child in player_list_container.get_children():
		child.queue_free()

	if members.is_empty():
		var empty_label := Label.new()
		empty_label.text = "No players in lobby."
		empty_label.modulate = Color(0.7, 0.75, 0.85, 0.8)
		player_list_container.add_child(empty_label)
		return

	var local_peer_id := NetworkManager.get_local_peer_id()
	for entry in members:
		var row := Label.new()
		var pid: int = int(entry.get("player_id", 0))
		var p_name: String = str(entry.get("name", "Player %d" % pid))
		var is_entry_host: bool = bool(entry.get("is_host", false))
		var is_entry_ready: bool = bool(entry.get("is_ready", false))
		var peer_id: int = int(entry.get("peer_id", 0))

		var badges: Array[String] = []
		if is_entry_host:
			badges.append("HOST")
		if peer_id == local_peer_id:
			badges.append("YOU")
		var badge_text := " [%s]" % ", ".join(badges) if not badges.is_empty() else ""
		var ready_text := "READY" if is_entry_ready else "NOT READY"
		row.text = "P%d  %s%s  —  %s" % [pid, p_name, badge_text, ready_text]
		row.modulate = Color("#4ADE80") if is_entry_ready else Color("#E2E8F0")
		player_list_container.add_child(row)


func _on_network_state_changed(_arg: int = 0) -> void:
	_update_button_states(true)


func _on_connection_failed() -> void:
	if _current_view == MenuView.LOBBY:
		_set_view(MenuView.JOIN_SETUP)
	_update_button_states(false)


func _on_network_reset() -> void:
	_set_view(MenuView.MAIN)
	_on_room_updated(NetworkManager.get_room_info())
	_update_button_states(false)


func _refresh_ui(initial_status: String) -> void:
	var in_room := NetworkManager.is_network_active() and not NetworkManager.current_room_id.is_empty()
	_set_view(MenuView.LOBBY if in_room else MenuView.MAIN)
	_on_status_changed(initial_status)
	_on_peers_updated(NetworkManager.get_connected_peer_ids())
	_on_room_updated(NetworkManager.get_room_info())
	_on_lobby_updated(NetworkManager.get_lobby_members())
	_update_button_states(NetworkManager.is_network_active() or NetworkManager.is_connecting())


func _set_view(view: MenuView) -> void:
	_current_view = view
	var is_main := view == MenuView.MAIN
	var is_host_setup := view == MenuView.HOST_SETUP
	var is_join := view == MenuView.JOIN_SETUP
	var is_lobby := view == MenuView.LOBBY

	play_local_button.visible = is_main
	separator.visible = not is_main
	network_buttons.visible = is_main

	name_row.visible = is_host_setup or is_join
	address_row.visible = is_join
	room_row.visible = is_join
	join_setup_actions.visible = is_host_setup or is_join
	connect_button.text = "Create Room" if is_host_setup else "Connect"

	room_info_row.visible = is_lobby
	disconnect_button.visible = is_lobby
	lobby_header_label.visible = is_lobby
	lobby_scroll.visible = is_lobby
	lobby_actions.visible = is_lobby
	peers_label.visible = is_lobby


func _update_button_states(network_busy: bool) -> void:
	var in_lobby := NetworkManager.is_network_active() and NetworkManager.room_state == NetworkManager.RoomState.LOBBY
	host_button.disabled = network_busy
	join_button.disabled = network_busy
	connect_button.disabled = network_busy
	back_button.text = "Cancel" if network_busy else "Back"
	disconnect_button.disabled = not network_busy
	ready_button.disabled = not in_lobby
	ready_button.text = "Not Ready" if NetworkManager.is_local_ready() else "Ready"
	start_match_button.disabled = not NetworkManager.can_start_match()
	player_name_input.editable = not network_busy
	ip_input.editable = not network_busy
	port_input.editable = not network_busy
	room_id_input.editable = not network_busy
