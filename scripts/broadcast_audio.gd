# Procedural TV broadcast audio engine: warm vocal-chorus pro stadium crowd
# (human chant murmur, attack tension swell, shot/save "OOOOH" reactions,
# foul murmurs, applause, and goal eruptions — zero white-noise static),
# plus ball kick/bounce foley, goalpost clang, net swish, referee whistles, and replay stingers.
extends Node

const SAMPLE_RATE := 22050
const KICK_POOL := 4

var muted := false
var _cheer := 0.0
var _tension := 0.0
var _last_flight := -1

var _bed_player: AudioStreamPlayer
var _crowd_fx_player: AudioStreamPlayer
var _kick_players: Array[AudioStreamPlayer] = []
var _kick_idx := 0
var _fx_player: AudioStreamPlayer
var _whistle_player: AudioStreamPlayer
var _stinger_player: AudioStreamPlayer

var _goal_cheer_wav: AudioStreamWAV
var _ooh_cheer_wav: AudioStreamWAV
var _boo_murmur_wav: AudioStreamWAV
var _applause_wav: AudioStreamWAV
var _post_wav: AudioStreamWAV
var _net_wav: AudioStreamWAV
var _whistle_short_wav: AudioStreamWAV
var _whistle_double_wav: AudioStreamWAV
var _whistle_triple_wav: AudioStreamWAV
var _stinger_wav: AudioStreamWAV

func _ready() -> void:
	name = "BroadcastAudio"
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242

	# Prefer the compressed Ogg Vorbis recording; keep MP3 as a migration fallback.
	# Missing/invalid audio remains silent rather than synthesizing a replacement crowd bed.
	_bed_player = AudioStreamPlayer.new()
	_bed_player.volume_db = -23.0
	add_child(_bed_player)
	var ambience_paths := [
		"res://assets/audio/stadium_ambience.ogg",
		"res://assets/audio/stadium_ambience.mp3"
	]
	for ambience_path in ambience_paths:
		if not ResourceLoader.exists(ambience_path):
			continue
		var ambience := load(ambience_path) as AudioStream
		if ambience == null:
			push_warning("P90: Could not load stadium ambience: %s" % ambience_path)
			continue
		if ambience is AudioStreamOggVorbis:
			(ambience as AudioStreamOggVorbis).loop = true
		elif ambience is AudioStreamMP3:
			(ambience as AudioStreamMP3).loop = true
		else:
			push_warning("P90: Unsupported stadium ambience format: %s" % ambience_path)
			continue
		_bed_player.stream = ambience
		break
	if _bed_player.stream == null:
		push_warning("P90: No valid stadium_ambience.ogg or stadium_ambience.mp3 found.")

	_crowd_fx_player = AudioStreamPlayer.new()
	add_child(_crowd_fx_player)

	var kick_wav := _synth_kick(rng)
	for i in KICK_POOL:
		var p := AudioStreamPlayer.new()
		p.stream = kick_wav
		add_child(p)
		_kick_players.append(p)

	_fx_player = AudioStreamPlayer.new()
	add_child(_fx_player)
	_whistle_player = AudioStreamPlayer.new()
	add_child(_whistle_player)
	_stinger_player = AudioStreamPlayer.new()
	add_child(_stinger_player)

	_goal_cheer_wav = _synth_goal_eruption(rng)
	_ooh_cheer_wav = _synth_ooh_swell(rng)
	_boo_murmur_wav = _synth_boo_murmur(rng)
	_applause_wav = _synth_applause(rng)
	_post_wav = _synth_post(rng)
	_net_wav = _synth_net(rng)
	_whistle_short_wav = _synth_whistle(rng, [0.24])
	_whistle_double_wav = _synth_whistle(rng, [0.20, 0.34], 0.14)
	_whistle_triple_wav = _synth_whistle(rng, [0.18, 0.18, 0.46], 0.13)
	_stinger_wav = _synth_stinger(rng)

	if DisplayServer.get_name() != "headless":
		_bed_player.play()

func set_muted(on: bool) -> void:
	muted = on
	for child in get_children():
		if child is AudioStreamPlayer:
			(child as AudioStreamPlayer).stream_paused = on

func on_ball_impact(strength: float) -> void:
	if muted or strength < 1.8:
		return
	var p := _kick_players[_kick_idx]
	_kick_idx = (_kick_idx + 1) % KICK_POOL
	var norm := clampf((strength - 1.8) / 24.0, 0.0, 1.0)
	p.volume_db = lerpf(-22.0, -4.5, norm)
	p.pitch_scale = lerpf(1.18, 0.86, norm) + randf_range(-0.04, 0.04)
	p.play()

func on_ball_flight(kind: String, flight_id: int) -> void:
	if flight_id == _last_flight:
		return
	_last_flight = flight_id
	if muted:
		return
	if kind == "shot":
		_cheer = maxf(_cheer, 0.65)
		_play_crowd_fx(_ooh_cheer_wav, -8.5)
	elif kind == "cross":
		_cheer = maxf(_cheer, 0.35)

func on_net_hit(speed: float) -> void:
	if muted:
		return
	_fx_player.stream = _net_wav
	_fx_player.volume_db = lerpf(-16.0, -5.0, clampf(speed / 22.0, 0.0, 1.0))
	_fx_player.pitch_scale = randf_range(0.95, 1.08)
	_fx_player.play()

func on_event(kind: String) -> void:
	match kind:
		"goal":
			_cheer = 1.0
			_play_crowd_fx(_goal_cheer_wav, -4.5)
		"save", "post":
			_cheer = maxf(_cheer, 0.72)
			_play_crowd_fx(_ooh_cheer_wav, -6.5)
			if kind == "post" and not muted:
				_fx_player.stream = _post_wav
				_fx_player.volume_db = -5.5
				_fx_player.pitch_scale = 1.0
				_fx_player.play()
		"foul", "yellow", "red", "handball":
			_play_whistle(_whistle_short_wav, -10.5)
			_cheer = maxf(_cheer, 0.36)
			_play_crowd_fx(_boo_murmur_wav, -9.5)
		"offside":
			_play_whistle(_whistle_short_wav, -11.0)
		"penalty":
			_play_whistle(_whistle_short_wav, -10.0)
			_cheer = maxf(_cheer, 0.75)
			_play_crowd_fx(_ooh_cheer_wav, -6.5)
		"half":
			_cheer = maxf(_cheer, 0.42)
			_play_whistle(_whistle_double_wav, -9.5)
			_play_crowd_fx(_applause_wav, -10.0)
		"full":
			_cheer = maxf(_cheer, 0.78)
			_play_whistle(_whistle_triple_wav, -9.0)
			_play_crowd_fx(_goal_cheer_wav, -7.0)
		"substitution":
			_cheer = maxf(_cheer, 0.32)
			_play_crowd_fx(_applause_wav, -10.0)

func on_phase_changed(prev_phase: String, new_phase: String) -> void:
	if prev_phase == "restart" and new_phase == "play":
		_play_whistle(_whistle_short_wav, -13.0)

func on_stinger() -> void:
	if muted:
		return
	_stinger_player.stream = _stinger_wav
	_stinger_player.volume_db = -10.5
	_stinger_player.play()

func advance(delta: float, ball_x: float, ball_speed: float, paused: bool, replaying: bool) -> void:
	if muted:
		return
	_cheer = maxf(0.0, _cheer - delta * (0.14 if _cheer > 0.55 else 0.32))
	var box_pull := smoothstep(24.0, 44.0, absf(ball_x)) * 0.48
	var pace_pull := smoothstep(12.0, 26.0, ball_speed) * 0.22
	var target_tension := clampf(box_pull + pace_pull, 0.0, 0.68)
	_tension = lerpf(_tension, target_tension, 1.0 - exp(-delta * 2.2))

	var energy := clampf(maxf(_cheer, _tension), 0.0, 1.0)
	var duck := -18.0 if paused else (-4.0 if replaying else 0.0)
	_bed_player.volume_db = lerpf(-23.5, -16.0, energy) + duck

func _play_crowd_fx(wav: AudioStreamWAV, db: float) -> void:
	if muted:
		return
	_crowd_fx_player.stream = wav
	_crowd_fx_player.volume_db = db
	_crowd_fx_player.pitch_scale = randf_range(0.97, 1.03)
	_crowd_fx_player.play()

func _play_whistle(wav: AudioStreamWAV, db: float) -> void:
	if muted:
		return
	_whistle_player.stream = wav
	_whistle_player.volume_db = db
	_whistle_player.pitch_scale = randf_range(0.98, 1.02)
	_whistle_player.play()

func _loop_player(wav: AudioStreamWAV, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = wav
	p.volume_db = db
	add_child(p)
	return p

# ---- Procedural 16-bit PCM synthesis --------------------------------------------------------

func _make_wav(samples: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		var v := clampi(int(round(samples[i] * 32767.0)), -32768, 32767)
		bytes[i * 2] = v & 0xFF
		bytes[i * 2 + 1] = (v >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = bytes
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = samples.size()
	return wav

func _make_stereo_wav(left: PackedFloat32Array, right: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var n := mini(left.size(), right.size())
	var bytes := PackedByteArray()
	bytes.resize(n * 4)
	for i in n:
		var vl := clampi(int(round(left[i] * 32767.0)), -32768, 32767)
		var vr := clampi(int(round(right[i] * 32767.0)), -32768, 32767)
		bytes[i * 4] = vl & 0xFF
		bytes[i * 4 + 1] = (vl >> 8) & 0xFF
		bytes[i * 4 + 2] = vr & 0xFF
		bytes[i * 4 + 3] = (vr >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = true
	wav.data = bytes
	if loop:
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = n
	return wav

func _bandpass_step(x: float, y1: float, y2: float, freq: float, q: float) -> Vector2:
	var w0 := TAU * freq / float(SAMPLE_RATE)
	var alpha := sin(w0) / (2.0 * q)
	var a0 := 1.0 + alpha
	var y := (alpha * x + 2.0 * cos(w0) * y1 - (1.0 - alpha) * y2) / a0
	return Vector2(y, y1)

# Builds a warm multi-voice human chorus (no harsh white noise hiss).
func _add_vocal_chorus(rng: RandomNumberGenerator, out_l: PackedFloat32Array, out_r: PackedFloat32Array,
		voice_count: int, f_min: float, f_max: float, loop_seconds: float = 0.0, pitch_rise: float = 1.0) -> void:
	var n := out_l.size()
	for v in voice_count:
		var base_f := rng.randf_range(f_min, f_max)
		if loop_seconds > 0.0:
			# Quantize to integer cycles so loops have zero phase discontinuity.
			base_f = maxf(65.0, round(base_f * loop_seconds) / loop_seconds)
		var pan := rng.randf_range(0.15, 0.85)
		var gl := (1.0 - pan) * 1.2
		var gr := pan * 1.2
		var ph := rng.randf_range(0.0, TAU)
		var vib_f := rng.randf_range(3.2, 5.8)
		var vib_ph := rng.randf_range(0.0, TAU)
		var swell_f := rng.randf_range(0.4, 1.3)
		var swell_ph := rng.randf_range(0.0, TAU)
		var gain := 1.0 / sqrt(float(voice_count))
		for i in n:
			var t := float(i) / float(SAMPLE_RATE)
			var f := base_f * lerpf(1.0, pitch_rise, minf(1.0, t / 0.8))
			f *= 1.0 + 0.015 * sin(TAU * vib_f * t + vib_ph)
			ph += TAU * f / float(SAMPLE_RATE)
			# Soft glottal pulse (fundamental + 2nd + 3rd + gentle 4th harmonic).
			var voice := sin(ph) * 0.55 + sin(ph * 2.0) * 0.28 + sin(ph * 3.0) * 0.14 + sin(ph * 4.0) * 0.06
			var env := 0.72 + 0.28 * sin(TAU * swell_f * t + swell_ph)
			var s := voice * env * gain
			out_l[i] += s * gl
			out_r[i] += s * gr

# Warm, subtle background stadium murmur + distant terrace chant cadence.
func _synth_stadium_bed(rng: RandomNumberGenerator, seconds: float) -> AudioStreamWAV:
	var n := int(seconds * SAMPLE_RATE)
	var out_l := PackedFloat32Array()
	var out_r := PackedFloat32Array()
	out_l.resize(n)
	out_r.resize(n)
	_add_vocal_chorus(rng, out_l, out_r, 32, 95.0, 175.0, seconds, 1.0)
	# Very soft low-frequency stadium air rumble (< 240 Hz, zero hiss).
	var lp_l := 0.0
	var lp_r := 0.0
	var lp2_l := 0.0
	var lp2_r := 0.0
	var f_l := Vector2.ZERO
	var f_r := Vector2.ZERO
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		lp_l = lp_l * 0.965 + rng.randf_range(-1.0, 1.0) * 0.035
		lp_r = lp_r * 0.965 + rng.randf_range(-1.0, 1.0) * 0.035
		lp2_l = lp2_l * 0.94 + lp_l * 0.06
		lp2_r = lp2_r * 0.94 + lp_r * 0.06
		f_l = _bandpass_step(out_l[i], f_l.x, f_l.y, 340.0, 1.1)
		f_r = _bandpass_step(out_r[i], f_r.x, f_r.y, 355.0, 1.1)
		var wave := 0.80 + 0.20 * sin(TAU * 1.0 * t / seconds)
		out_l[i] = clampf((f_l.x * 0.55 + out_l[i] * 0.25 + lp2_l * 1.6) * wave, -0.9, 0.9)
		out_r[i] = clampf((f_r.x * 0.55 + out_r[i] * 0.25 + lp2_r * 1.6) * wave, -0.9, 0.9)
	return _make_stereo_wav(out_l, out_r, true)

# Swelling stadium vocal crowd roar (triggered dynamically during attacks & cheers).
func _synth_stadium_roar(rng: RandomNumberGenerator, seconds: float) -> AudioStreamWAV:
	var n := int(seconds * SAMPLE_RATE)
	var out_l := PackedFloat32Array()
	var out_r := PackedFloat32Array()
	out_l.resize(n)
	out_r.resize(n)
	_add_vocal_chorus(rng, out_l, out_r, 40, 115.0, 235.0, seconds, 1.0)
	var f1_l := Vector2.ZERO
	var f1_r := Vector2.ZERO
	var f2_l := Vector2.ZERO
	var f2_r := Vector2.ZERO
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		f1_l = _bandpass_step(out_l[i], f1_l.x, f1_l.y, 460.0, 1.4)
		f1_r = _bandpass_step(out_r[i], f1_r.x, f1_r.y, 480.0, 1.4)
		f2_l = _bandpass_step(out_l[i], f2_l.x, f2_l.y, 880.0, 1.6)
		f2_r = _bandpass_step(out_r[i], f2_r.x, f2_r.y, 910.0, 1.6)
		var wave := 0.85 + 0.15 * sin(TAU * t / seconds + 0.6)
		out_l[i] = clampf((f1_l.x * 0.72 + f2_l.x * 0.35 + out_l[i] * 0.22) * wave, -0.92, 0.92)
		out_r[i] = clampf((f1_r.x * 0.72 + f2_r.x * 0.35 + out_r[i] * 0.22) * wave, -0.92, 0.92)
	return _make_stereo_wav(out_l, out_r, true)

# Explosive pro stadium goal eruption: 48 rising vocal voices + bowl reverb + warm terrace drum/claps.
func _synth_goal_eruption(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var dur := 4.2
	var n := int(dur * SAMPLE_RATE)
	var out_l := PackedFloat32Array()
	var out_r := PackedFloat32Array()
	out_l.resize(n)
	out_r.resize(n)
	_add_vocal_chorus(rng, out_l, out_r, 48, 130.0, 255.0, 0.0, 1.18)
	var f1_l := Vector2.ZERO
	var f1_r := Vector2.ZERO
	var f2_l := Vector2.ZERO
	var f2_r := Vector2.ZERO
	var clap_lp_l := 0.0
	var clap_lp_r := 0.0
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var env := minf(1.0, t / 0.14) * exp(-maxf(0.0, t - 0.85) * 0.52) * minf(1.0, (dur - t) / 0.45)
		f1_l = _bandpass_step(out_l[i], f1_l.x, f1_l.y, 520.0, 1.5)
		f1_r = _bandpass_step(out_r[i], f1_r.x, f1_r.y, 540.0, 1.5)
		f2_l = _bandpass_step(out_l[i], f2_l.x, f2_l.y, 1020.0, 1.7)
		f2_r = _bandpass_step(out_r[i], f2_r.x, f2_r.y, 1060.0, 1.7)
		# Soft low-passed terrace clap texture (cut cleanly below ~1.2 kHz).
		clap_lp_l = clap_lp_l * 0.78 + rng.randf_range(-1.0, 1.0) * 0.22
		clap_lp_r = clap_lp_r * 0.78 + rng.randf_range(-1.0, 1.0) * 0.22
		var clap_env := maxf(0.0, sin(TAU * 4.2 * t)) * 0.28
		out_l[i] = clampf((f1_l.x * 0.85 + f2_l.x * 0.48 + out_l[i] * 0.26 + clap_lp_l * clap_env) * env, -0.95, 0.95)
		out_r[i] = clampf((f1_r.x * 0.85 + f2_r.x * 0.48 + out_r[i] * 0.26 + clap_lp_r * clap_env) * env, -0.95, 0.95)
	_add_bowl_reverb(out_l, out_r)
	return _make_stereo_wav(out_l, out_r, false)

# Collective "OOOOOH!" vocal swell on shots, saves, woodwork, penalties.
func _synth_ooh_swell(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var dur := 1.9
	var n := int(dur * SAMPLE_RATE)
	var out_l := PackedFloat32Array()
	var out_r := PackedFloat32Array()
	out_l.resize(n)
	out_r.resize(n)
	_add_vocal_chorus(rng, out_l, out_r, 34, 125.0, 220.0, 0.0, 0.90)
	var f1_l := Vector2.ZERO
	var f1_r := Vector2.ZERO
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var env := sin(minf(1.0, t / 0.26) * PI * 0.5) * exp(-maxf(0.0, t - 0.26) * 1.45) * minf(1.0, (dur - t) / 0.25)
		var formant := lerpf(560.0, 340.0, minf(1.0, t / 1.2))
		f1_l = _bandpass_step(out_l[i], f1_l.x, f1_l.y, formant, 2.2)
		f1_r = _bandpass_step(out_r[i], f1_r.x, f1_r.y, formant * 1.02, 2.2)
		out_l[i] = clampf((f1_l.x * 0.92 + out_l[i] * 0.22) * env, -0.95, 0.95)
		out_r[i] = clampf((f1_r.x * 0.92 + out_r[i] * 0.22) * env, -0.95, 0.95)
	_add_bowl_reverb(out_l, out_r)
	return _make_stereo_wav(out_l, out_r, false)

# Low crowd groan / boo reaction on fouls & bookings.
func _synth_boo_murmur(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var dur := 1.6
	var n := int(dur * SAMPLE_RATE)
	var out_l := PackedFloat32Array()
	var out_r := PackedFloat32Array()
	out_l.resize(n)
	out_r.resize(n)
	_add_vocal_chorus(rng, out_l, out_r, 26, 95.0, 155.0, 0.0, 0.88)
	var f1_l := Vector2.ZERO
	var f1_r := Vector2.ZERO
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var env := minf(1.0, t / 0.20) * exp(-maxf(0.0, t - 0.25) * 1.8) * minf(1.0, (dur - t) / 0.25)
		f1_l = _bandpass_step(out_l[i], f1_l.x, f1_l.y, 380.0, 1.8)
		f1_r = _bandpass_step(out_r[i], f1_r.x, f1_r.y, 395.0, 1.8)
		out_l[i] = clampf((f1_l.x * 0.85 + out_l[i] * 0.25) * env, -0.9, 0.9)
		out_r[i] = clampf((f1_r.x * 0.85 + out_r[i] * 0.25) * env, -0.9, 0.9)
	_add_bowl_reverb(out_l, out_r)
	return _make_stereo_wav(out_l, out_r, false)

# Warm muffled crowd applause (low-passed claps + vocal cheer).
func _synth_applause(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var dur := 2.0
	var n := int(dur * SAMPLE_RATE)
	var out_l := PackedFloat32Array()
	var out_r := PackedFloat32Array()
	out_l.resize(n)
	out_r.resize(n)
	_add_vocal_chorus(rng, out_l, out_r, 20, 120.0, 200.0, 0.0, 1.04)
	var bp_l := Vector2.ZERO
	var bp_r := Vector2.ZERO
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var env := minf(1.0, t / 0.25) * minf(1.0, (dur - t) / 0.55)
		var claps_l := rng.randf_range(-1.0, 1.0) * (0.65 + 0.35 * sin(TAU * 10.5 * t))
		var claps_r := rng.randf_range(-1.0, 1.0) * (0.65 + 0.35 * cos(TAU * 9.8 * t))
		bp_l = _bandpass_step(claps_l, bp_l.x, bp_l.y, 820.0, 1.5)
		bp_r = _bandpass_step(claps_r, bp_r.x, bp_r.y, 860.0, 1.5)
		out_l[i] = clampf((bp_l.x * 0.32 + out_l[i] * 0.45) * env, -0.9, 0.9)
		out_r[i] = clampf((bp_r.x * 0.32 + out_r[i] * 0.45) * env, -0.9, 0.9)
	_add_bowl_reverb(out_l, out_r)
	return _make_stereo_wav(out_l, out_r, false)

func _add_bowl_reverb(l: PackedFloat32Array, r: PackedFloat32Array) -> void:
	var d1 := int(0.052 * SAMPLE_RATE)
	var d2 := int(0.115 * SAMPLE_RATE)
	var d3 := int(0.195 * SAMPLE_RATE)
	for i in range(d3, l.size()):
		var wl := r[i - d1] * 0.26 + l[i - d2] * 0.18 + r[i - d3] * 0.12
		var wr := l[i - d1] * 0.26 + r[i - d2] * 0.18 + l[i - d3] * 0.12
		l[i] = clampf(l[i] + wl, -0.98, 0.98)
		r[i] = clampf(r[i] + wr, -0.98, 0.98)

func _synth_kick(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var n := int(0.18 * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var noise_lp := 0.0
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var freq := lerpf(135.0, 44.0, minf(1.0, t / 0.065))
		phase += TAU * freq / float(SAMPLE_RATE)
		var body := sin(phase) * exp(-t * 28.0)
		noise_lp = noise_lp * 0.65 + rng.randf_range(-1.0, 1.0) * 0.35
		var slap := noise_lp * exp(-t * 95.0) * 0.85
		out[i] = clampf((body * 0.82 + slap) * 0.95, -1.0, 1.0)
	return _make_wav(out, false)

func _synth_post(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var n := int(0.65 * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var env := exp(-t * 7.5)
		var ring := sin(TAU * 418.0 * t) * 0.45 + sin(TAU * 684.0 * t) * 0.30 + sin(TAU * 1135.0 * t) * 0.16
		var hit := rng.randf_range(-1.0, 1.0) * exp(-t * 140.0) * 0.6
		out[i] = clampf(ring * env + hit, -1.0, 1.0) * 0.85
	return _make_wav(out, false)

func _synth_net(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var n := int(0.24 * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var prev := 0.0
	var hp := 0.0
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var w := rng.randf_range(-1.0, 1.0)
		hp = 0.78 * (hp + w - prev)
		prev = w
		var env := sin(minf(1.0, t / 0.025) * PI * 0.5) * exp(-t * 14.0)
		out[i] = clampf(hp * env * 0.75, -1.0, 1.0)
	return _make_wav(out, false)

func _synth_whistle(rng: RandomNumberGenerator, durations: Array, gap: float = 0.12) -> AudioStreamWAV:
	var total := 0.20
	for d in durations:
		total += float(d) + gap
	var n := int(total * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var cursor := 0.0
	for idx in durations.size():
		var dur := float(durations[idx])
		var s0 := int(cursor * SAMPLE_RATE)
		var s1 := mini(n, int((cursor + dur) * SAMPLE_RATE))
		for i in range(s0, s1):
			var t := float(i - s0) / float(SAMPLE_RATE)
			var env := minf(1.0, t / 0.015) * minf(1.0, (dur - t) / 0.025)
			var trill := 1.0 + 0.18 * sin(TAU * 46.0 * t)
			var tone := sin(TAU * 2840.0 * t) * 0.55 + sin(TAU * 3130.0 * t) * 0.45
			var air := rng.randf_range(-1.0, 1.0) * 0.12
			out[i] += (tone * trill + air) * env * 0.55
		cursor += dur + gap
	return _make_wav(out, false)

func _synth_stinger(rng: RandomNumberGenerator) -> AudioStreamWAV:
	var n := int(0.38 * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var phase := 0.0
	for i in n:
		var t := float(i) / float(SAMPLE_RATE)
		var u := t / 0.38
		var env := sin(u * PI)
		lp = lp * 0.84 + rng.randf_range(-1.0, 1.0) * 0.16
		phase += TAU * lerpf(110.0, 48.0, u) / float(SAMPLE_RATE)
		var sub := sin(phase) * exp(-t * 9.0) * 0.55
		out[i] = clampf(lp * env * 0.65 + sub, -1.0, 1.0)
	return _make_wav(out, false)
