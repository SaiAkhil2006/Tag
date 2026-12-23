extends Node

const SFX_POOL_SIZE: int = 8

const MENU_MUSIC_STREAM: AudioStream = preload("res://assets/sound/background_music.mp3")
const BUTTON_CLICK_STREAM: AudioStream = preload("res://assets/sound/button_click.mp3")
const RESPAWN_SOUND_STREAM: AudioStream = preload("res://assets/sound/respawn_sound.mp3")
const SHIELD_SOUND_STREAM: AudioStream = preload("res://assets/sound/shield.mp3")
const TAG_SOUND_STREAM: AudioStream = preload("res://assets/sound/tag_sound.mp3")
const TAGGED_SOUND_STREAM: AudioStream = preload("res://assets/sound/tagged_sound.mp3")
const WIN_SOUND_STREAM: AudioStream = preload("res://assets/sound/win_sound.mp3")

@export var menu_music_volume_db: float = -8.0
@export var button_click_volume_db: float = 0.0
@export var respawn_volume_db: float = 0.0
@export var shield_volume_db: float = 0.0
@export var tag_volume_db: float = 0.0
@export var tagged_volume_db: float = 0.0
@export var spectator_tag_volume_db: float = -8.0
@export var win_volume_db: float = 0.0

var _music_player: AudioStreamPlayer
var _sfx_players: Array[AudioStreamPlayer] = []
var _next_sfx_index: int = 0


func _ready() -> void:
	_setup_players()
	_connect_game_manager()


func _setup_players() -> void:
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "MenuMusicPlayer"
	_music_player.stream = _prepare_looping_stream(MENU_MUSIC_STREAM)
	_music_player.volume_db = menu_music_volume_db
	add_child(_music_player)

	for i in range(SFX_POOL_SIZE):
		var player := AudioStreamPlayer.new()
		player.name = "SfxPlayer%d" % i
		add_child(player)
		_sfx_players.append(player)


func _connect_game_manager() -> void:
	var gm := get_node_or_null("/root/GameManager")
	if gm == null:
		return
	if gm.has_signal("player_tagged") and not gm.player_tagged.is_connected(_on_player_tagged):
		gm.player_tagged.connect(_on_player_tagged)
	if gm.has_signal("match_results_ready") and not gm.match_results_ready.is_connected(_on_match_results_ready):
		gm.match_results_ready.connect(_on_match_results_ready)


func _prepare_looping_stream(stream: AudioStream) -> AudioStream:
	if stream == null:
		return null
	if stream is AudioStreamMP3:
		var mp3 := stream.duplicate() as AudioStreamMP3
		mp3.loop = true
		return mp3
	return stream


func play_menu_music() -> void:
	if _music_player == null or _music_player.stream == null:
		return
	_music_player.volume_db = menu_music_volume_db
	if not _music_player.playing:
		_music_player.play()


func stop_menu_music() -> void:
	if _music_player != null and _music_player.playing:
		_music_player.stop()


func play_button_click() -> void:
	_play_sfx(BUTTON_CLICK_STREAM, button_click_volume_db)


func play_respawn() -> void:
	_play_sfx(RESPAWN_SOUND_STREAM, respawn_volume_db)


func play_shield() -> void:
	_play_sfx(SHIELD_SOUND_STREAM, shield_volume_db)


func play_tag(volume_offset_db: float = 0.0) -> void:
	_play_sfx(TAG_SOUND_STREAM, tag_volume_db + volume_offset_db)


func play_tagged() -> void:
	_play_sfx(TAGGED_SOUND_STREAM, tagged_volume_db)


func play_win() -> void:
	_play_sfx(WIN_SOUND_STREAM, win_volume_db)


func _play_sfx(stream: AudioStream, volume_db: float = 0.0) -> void:
	if stream == null or _sfx_players.is_empty():
		return
	var player := _acquire_sfx_player()
	player.stream = stream
	player.volume_db = volume_db
	player.play()


func _acquire_sfx_player() -> AudioStreamPlayer:
	for player in _sfx_players:
		if not player.playing:
			return player
	var fallback := _sfx_players[_next_sfx_index]
	_next_sfx_index = (_next_sfx_index + 1) % _sfx_players.size()
	return fallback


func _on_player_tagged(tagger_id: int, target_id: int) -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.is_network_active():
		var local_peer_id: int = nm.get_local_peer_id()
		var local_player_id: int = nm.get_player_id_for_peer(local_peer_id)
		if local_player_id == target_id:
			play_tagged()
		elif local_player_id == tagger_id:
			play_tag()
		else:
			_play_sfx(TAG_SOUND_STREAM, spectator_tag_volume_db)
	else:
		# Local shared-keyboard mode: play tag feedback without layering both tracks.
		play_tag()


func _on_match_results_ready(results: Dictionary) -> void:
	var winner_ids: Array = results.get("winner_ids", [])
	if not winner_ids.is_empty():
		play_win()
