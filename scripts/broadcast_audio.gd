# The only audio source used by the P90 match.
extends Node

const AMBIENCE_VOLUME_DB := -14.0

var _bed_player: AudioStreamPlayer

func _ready() -> void:
	name = "BroadcastAudio"
	_bed_player = AudioStreamPlayer.new()
	_bed_player.name = "StadiumAmbience"
	# Keep the crowd bed clearly audible without overpowering match presentation.
	# The previous -23 dB setting attenuated it too aggressively.
	_bed_player.volume_db = AMBIENCE_VOLUME_DB
	add_child(_bed_player)

	const ambience_path := "res://assets/audio/stadium_ambience.ogg"
	if not ResourceLoader.exists(ambience_path):
		push_error("P90: Required stadium ambience is missing: %s" % ambience_path)
		return

	var ambience := load(ambience_path) as AudioStreamOggVorbis
	if ambience == null:
		push_error("P90: Stadium ambience is not a valid Ogg Vorbis stream: %s" % ambience_path)
		return

	ambience.loop = true
	_bed_player.stream = ambience
	if DisplayServer.get_name() != "headless":
		_bed_player.play()
