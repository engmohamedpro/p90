class_name CMMotionPlayer
extends Node
## Plays the motion-capture clips baked into models/player/player.glb.
##
## Where the clips come from (tools/mocap/build_clips.py, data/mocap/clip_plan.json, data/mocap/clip_meta.json):
##   cm_walk / cm_jog / cm_run / cm_sprint   CMU in-place loops, chosen by ground speed (the sprint is the run with
##                               a longer stride, higher knee drive and more lean, built in build_clips.py)
##   soc_*                       cut from Mocap_Pack_05_Soccer: ball-carry loops, strikes, throw-in, keeper saves,
##                               tackle, jockeying, celebrations, referee cards
##
## Three kinds of play:
##   set_speed(speed)             a loop whose cadence follows the simulation's ground speed
##   play_loop(name)              a looping stance or hold (throw hold, jockeying, celebration hold)
##   play_action(name, len, t)    a one-shot laid over the simulation's action: the clip's own contact moment (see
##                                clip_meta.json) is time-warped onto the simulation's contact time and the clip's end
##                                onto the action's end, so the strike lands when the ball is struck
## A one-shot with a "next" entry in the metadata (celebration -> celebration hold) continues into that loop.
##
## The AnimationPlayer runs in manual callback mode and is stepped from tick(), so the clip is applied at one
## deterministic point of the frame and the light layers (head tracking, soft joints) write after it.

const META_PATH := "res://data/mocap/clip_meta.json"
const MIN_WARP := 0.45
const MAX_WARP := 3.0
static var _meta: Dictionary = {}

@export var animation_player: AnimationPlayer
@export var crossfade_time: float = 0.18
## walk/jog and jog/run boundaries, m/s
@export var walk_max_speed: float = 1.9
@export var jog_max_speed: float = 3.4
## run/sprint boundary, m/s: above it the sprint clip (longer stride, knee drive, forward lean) takes over
@export var run_max_speed: float = 5.0
## Ground speed of the baked in-place CMU loops; the clip is time-scaled so the feet do not skate.
@export var walk_reference_speed_mps: float = 1.1134
@export var jog_reference_speed_mps: float = 3.0086
@export var run_reference_speed_mps: float = 4.3855
@export var sprint_reference_speed_mps: float = 5.7

var _current := ""
var _one_shot := false
var _suspended := true
var _elapsed := 0.0
var _act_len := 0.0
var _act_contact := 0.0
var _clip_contact := 0.0
var _clip_len := 0.0


static func meta() -> Dictionary:
	if _meta.is_empty():
		var f := FileAccess.open(META_PATH, FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				_meta = parsed
	return _meta


func _ready() -> void:
	if animation_player == null:
		animation_player = get_parent().find_child("AnimationPlayer", true, false)
	if animation_player == null:
		push_error("CMMotionPlayer: no AnimationPlayer found")
		return
	animation_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	animation_player.active = true
	for lib_name in animation_player.get_animation_library_list():
		var lib := animation_player.get_animation_library(lib_name)
		for anim_name in lib.get_animation_list():
			var m: Dictionary = meta().get(String(anim_name), {})
			var loops: bool = bool(m.get("loop", false)) or String(anim_name).begins_with("cm_")
			lib.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR if loops else Animation.LOOP_NONE


## Every clip the runtime asks for must exist, or a partial import would only fail later, mid-match.
func has_clips() -> bool:
	if animation_player == null:
		return false
	for anim_name in meta().keys():
		if not animation_player.has_animation(String(anim_name)):
			return false
	return animation_player.has_animation("cm_walk") and animation_player.has_animation("cm_run") and animation_player.has_animation("cm_sprint")


func has_clip(anim_name: String) -> bool:
	return animation_player != null and animation_player.has_animation(anim_name)


func clip_length(anim_name: String) -> float:
	var a := animation_player.get_animation(anim_name) if has_clip(anim_name) else null
	return a.length if a != null else 0.0


func clip_foot(anim_name: String) -> String:
	return String(meta().get(anim_name, {}).get("foot", ""))


func current_clip() -> String:
	return _current


func is_action() -> bool:
	return _one_shot


func is_suspended() -> bool:
	return _suspended


## The CMU gait loop for a ground speed (m/s). `phase` [0..1) is the procedural gait phase: the first play after a
## hand-over starts there so the footfalls continue instead of restarting mid-stride.
func set_speed(speed_mps: float, phase := -1.0) -> void:
	if animation_player == null:
		return
	# Hysteresis: a band is left only once the speed is clearly past its edge, so a body hovering on a boundary does
	# not flip clips every few frames.
	var hold := 0.18
	var w_max := walk_max_speed + (hold if _current == "cm_walk" else -hold if _current == "cm_jog" else 0.0)
	var j_max := jog_max_speed + (hold if _current == "cm_jog" else -hold if _current == "cm_run" else 0.0)
	var r_max := run_max_speed + (hold if _current == "cm_run" else -hold if _current == "cm_sprint" else 0.0)
	var target := "cm_sprint"
	var reference := sprint_reference_speed_mps
	if speed_mps <= w_max:
		target = "cm_walk"
		reference = walk_reference_speed_mps
	elif speed_mps <= j_max:
		target = "cm_jog"
		reference = jog_reference_speed_mps
	elif speed_mps <= r_max:
		target = "cm_run"
		reference = run_reference_speed_mps
	_loop(target, speed_mps / maxf(reference, 0.01), phase)


## A looping clip at a given playback rate. Plain loops are re-requested every frame; only a change of clip restarts.
func play_loop(anim_name: String, rate := 1.0, phase := -1.0) -> void:
	_loop(anim_name, rate, phase)


## A looping clip whose cadence follows the ground speed (the clip's metadata speed is its captured ground speed).
func play_loop_at_speed(anim_name: String, speed_mps: float, phase := -1.0) -> void:
	var captured := float(meta().get(anim_name, {}).get("speed", 0.0))
	_loop(anim_name, clampf(speed_mps / captured, 0.6, 1.7) if captured > 0.2 else 1.0, phase)


func _loop(anim_name: String, rate: float, phase: float) -> void:
	if animation_player == null or not has_clip(anim_name):
		return
	if _one_shot:
		_one_shot = false
		_current = ""
	animation_player.speed_scale = rate
	if anim_name == _current:
		if not animation_player.is_playing():
			animation_player.play(anim_name)
		return
	var from_rig := _suspended
	_current = anim_name
	_suspended = false
	if from_rig and phase >= 0.0:
		animation_player.play(anim_name)
		animation_player.seek(clampf(phase, 0.0, 0.999) * clip_length(anim_name))
	else:
		animation_player.play(anim_name, crossfade_time)


## A one-shot over a simulation action of `action_length` seconds whose contact is at `contact_time` seconds
## (0 when the action has none). The clip's own contact (clip_meta.json) lands there.
func play_action(anim_name: String, action_length: float, contact_time := 0.0) -> void:
	if animation_player == null or not has_clip(anim_name) or action_length <= 0.0:
		return
	var m: Dictionary = meta().get(anim_name, {})
	_clip_len = clip_length(anim_name)
	_clip_contact = clampf(float(m.get("contact", 0.0)), 0.0, _clip_len)
	_act_len = action_length
	_act_contact = clampf(contact_time, 0.0, action_length)
	_elapsed = 0.0
	_one_shot = true
	_current = anim_name
	_suspended = false
	animation_player.speed_scale = _warp_rate()
	animation_player.play(anim_name, crossfade_time)


# Rate that puts the clip's contact on the action's contact, and the clip's end on the action's end.
func _warp_rate() -> float:
	var before := _clip_contact > 0.05 and _act_contact > 0.05
	var rate := _clip_len / maxf(_act_len, 0.05)
	if before and _elapsed < _act_contact:
		rate = _clip_contact / _act_contact
	elif before:
		rate = (_clip_len - _clip_contact) / maxf(_act_len - _act_contact, 0.05)
	return clampf(rate, MIN_WARP, MAX_WARP)


## Step and apply the frame's pose. Manual mode makes this the only apply.
func tick(delta: float) -> void:
	if animation_player == null:
		return
	if _one_shot:
		animation_player.speed_scale = _warp_rate()
		_elapsed += delta
		var nxt := String(meta().get(_current, {}).get("next", ""))
		if not animation_player.is_playing() or _elapsed >= _act_len:
			if nxt != "" and has_clip(nxt):
				_one_shot = false
				_current = nxt
				animation_player.speed_scale = 1.0
				animation_player.play(nxt, crossfade_time)
			else:
				_one_shot = false
				_current = ""
	animation_player.advance(delta)
	var parent := get_parent()
	if parent != null:
		var skel := parent.find_child("Skeleton3D", true, false) as Skeleton3D
		if skel != null:
			skel.force_update_all_bone_transforms()


## Hand the body back to the procedural rig (the caller dissolves from the pose captured just before).
func suspend() -> void:
	if animation_player == null:
		return
	if animation_player.is_playing() or _current != "":
		animation_player.stop(true)     # keep the pose: a plain stop snaps to rest (T pose)
	animation_player.speed_scale = 1.0
	_current = ""
	_one_shot = false
	_elapsed = 0.0
	_suspended = true
