extends CanvasLayer

@onready var timer_label: Label = $TimerLabel
@onready var results_panel: PanelContainer = $ResultsPanel
@onready var winner_label: Label = $ResultsPanel/VBoxContainer/WinnerLabel
@onready var stats_label: Label = $ResultsPanel/VBoxContainer/StatsLabel

var update_count: int = 0


func _ready() -> void:
	if results_panel:
		results_panel.visible = false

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

	results_panel.visible = true


func _update_label(seconds_remaining: int) -> void:
	if not timer_label:
		return
	var clamped := maxi(seconds_remaining, 0)
	@warning_ignore("integer_division")
	var mins := clamped / 60
	var secs := clamped % 60
	timer_label.text = "%02d:%02d" % [mins, secs]
