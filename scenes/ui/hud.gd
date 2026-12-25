extends CanvasLayer

@onready var timer_label: Label = $TimerLabel
@onready var minimap: Control = get_node_or_null("Minimap")
@onready var results_panel: PanelContainer = $ResultsPanel
@onready var winner_label: Label = $ResultsPanel/VBoxContainer/WinnerLabel
@onready var stats_label: Label = $ResultsPanel/VBoxContainer/StatsLabel
@onready var return_to_lobby_button: Button = get_node_or_null("ResultsPanel/VBoxContainer/ReturnToLobbyButton")

var update_count: int = 0


func _ready() -> void:
	if results_panel:
		results_panel.visible = false
	if return_to_lobby_button:
		return_to_lobby_button.pressed.connect(_on_return_to_lobby_pressed)

	var gm := get_node_or_null("/root/GameManager")
	if gm:
		gm.match_timer_updated.connect(_on_match_timer_updated)
		gm.match_ended.connect(_on_match_ended)
		gm.match_results_ready.connect(_on_match_results_ready)
		_update_label(ceili(gm.match_time_remaining))
		if not gm.match_active and not gm.last_match_results.is_empty():
			_on_match_results_ready(gm.last_match_results)
	else:
		_update_label(180)


func configure_minimap(
	texture: Texture2D,
	world_rect: Rect2,
	players_provider: Callable = Callable(),
	focus_player: Node2D = null,
	focus_camera: Camera2D = null
) -> void:
	if minimap == null:
		return
	if minimap.has_method("configure"):
		minimap.configure(texture, world_rect, players_provider, focus_player, focus_camera)
	minimap.visible = true


func set_minimap_visible(value: bool) -> void:
	if minimap:
		minimap.visible = value


func set_minimap_focus(focus_player: Node2D, focus_camera: Camera2D = null) -> void:
	if minimap and minimap.has_method("set_focus"):
		minimap.set_focus(focus_player, focus_camera)


func _on_match_timer_updated(seconds_remaining: int) -> void:
	update_count += 1
	_update_label(seconds_remaining)
	var gm := get_node_or_null("/root/GameManager")
	if gm and gm.match_active and results_panel and results_panel.visible:
		results_panel.visible = false


func _on_match_ended() -> void:
	if timer_label:
		timer_label.text = "00:00"


func _on_match_results_ready(results: Dictionary) -> void:
	if not results_panel:
		return

	var winner_ids: Array = results.get("winner_ids", [])
	if winner_label:
		if winner_ids.size() == 1:
			winner_label.text = "Winner: Player %d" % winner_ids[0]
		elif winner_ids.size() > 1:
			var names: Array[String] = []
			for id in winner_ids:
				names.append("P%d" % id)
			winner_label.text = "Tie: %s" % ", ".join(names)
		else:
			winner_label.text = "Match Over"

	if stats_label:
		var lines: Array[String] = []
		var player_stats: Array = results.get("player_stats", [])
		for entry in player_stats:
			var id: int = entry.get("player_id", 0)
			var it_time: float = entry.get("it_time", 0.0)
			var tags: int = entry.get("tags_given", 0)
			var tag_word := "tag" if tags == 1 else "tags"
			var crown := " [WIN]" if entry.get("is_winner", false) else ""
			lines.append("P%d: %.1fs IT | %d %s%s" % [id, it_time, tags, tag_word, crown])
		stats_label.text = "\n".join(lines)

	if return_to_lobby_button:
		var nm := get_node_or_null("/root/NetworkManager")
		if nm and nm.is_network_active():
			if nm.is_host():
				return_to_lobby_button.text = "Return to Lobby"
				return_to_lobby_button.disabled = false
			else:
				return_to_lobby_button.text = "Waiting for host..."
				return_to_lobby_button.disabled = true
		else:
			return_to_lobby_button.text = "Back to Menu"
			return_to_lobby_button.disabled = false

	results_panel.visible = true


func _on_return_to_lobby_pressed() -> void:
	var am := get_node_or_null("/root/AudioManager")
	if am and am.has_method("play_button_click"):
		am.play_button_click()
	var nm := get_node_or_null("/root/NetworkManager")
	if nm and nm.is_network_active():
		if nm.is_host():
			nm.return_to_lobby()
		return
	var gm := get_node_or_null("/root/GameManager")
	if gm and gm.has_method("reset_match_state"):
		gm.reset_match_state()
	get_tree().change_scene_to_file("res://scenes/ui/network_menu.tscn")


func _update_label(seconds_remaining: int) -> void:
	if not timer_label:
		return
	var clamped := maxi(seconds_remaining, 0)
	@warning_ignore("integer_division")
	var mins := clamped / 60
	var secs := clamped % 60
	timer_label.text = "%02d:%02d" % [mins, secs]
