class_name CMMotionPlayer
extends Node
## Plays the CMU-baked motion-capture clips on the P90 character.
##
## The clips live inside models/P90_Character_Runtime/P90_Character_CMU.glb
## (baked by tools/mocap/cmu_retarget.py from real CMU mocap): cm_walk /
## cm_jog / cm_run are in-place loops, cm_kick is a one-shot. This component
## picks the locomotion clip from the player's current speed, crossfades
## between clips, and time-scales the kick so it spans the simulation's
## action window.
##
## The AnimationPlayer runs in MANUAL callback mode and is stepped from
## tick(), so the clip is applied at one deterministic point in the frame —
## the caller ticks it exactly where the base pose belongs, and the light
## polish layers (head tracking, soft joints, ...) write after it.
##
## Usage (see PlayerView._cm_decide for the match integration):
##   cm.set_speed(speed, phase)   # every frame the clips own the body
##   cm.play_kick(action_length)   # on a strike action
##   cm.tick(delta)                # apply the frame's pose
##   cm.suspend()                  # the procedural rig takes the body back
##
## Speed bands align with data/match.json locomotion states (walk 1.01,
## jog 3.07, sprint 5.84 m/s).

@export var animation_player: AnimationPlayer
@export var crossfade_time: float = 0.18
## walk/jog boundary and jog/run boundary, m/s
@export var walk_max_speed: float = 1.9
@export var jog_max_speed: float = 3.4
## Ground speeds represented by the baked in-place clips, measured by the
## retarget report. The selected clip is time-scaled to match simulation speed.
@export var walk_reference_speed_mps: float = 1.1134
@export var jog_reference_speed_mps: float = 3.0086
@export var run_reference_speed_mps: float = 4.3855
## seconds into cm_kick where the captured boot speed peaks
@export var kick_peak_time: float = 0.5

var _current := ""
var _kicking := false
var _suspended := true
var _kick_elapsed := 0.0
var _kick_action_length := 0.0
var _kick_contact_time := 0.0
var _active_kick_peak_time := 0.0


func _ready() -> void:
	if animation_player == null:
		animation_player = get_parent().find_child("AnimationPlayer", true, false)
	if animation_player == null:
		push_error("CMMotionPlayer: no AnimationPlayer found")
		return
	# Manual stepping: tick() is the only place the clip is applied, so the
	# frame's bone-write order is deterministic instead of tree-order luck.
	animation_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for anim_name in ["cm_walk", "cm_jog", "cm_run", "cm_kick"]:
		_set_loop(anim_name, anim_name != "cm_kick")


func _set_loop(anim_name: String, loop: bool) -> void:
	for lib_name in animation_player.get_animation_library_list():
		var lib := animation_player.get_animation_library(lib_name)
		if lib.has_animation(anim_name):
			lib.get_animation(anim_name).loop_mode = \
				Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE


## Validate every clip used by the runtime before the match instantiates
## its 23 players. Checking only walk/kick lets a partial GLB import pass,
## then fails later when the speed selector requests jog or run.
func has_clips() -> bool:
	if animation_player == null:
		return false
	for anim_name in ["cm_walk", "cm_jog", "cm_run", "cm_kick"]:
		if _clip(anim_name) == null:
			return false
	return true


func _clip(anim_name: String) -> Animation:
	for lib_name in animation_player.get_animation_library_list():
		var lib := animation_player.get_animation_library(lib_name)
		if lib.has_animation(anim_name):
			return lib.get_animation(anim_name)
	return null


## Pick and play the locomotion clip for the current planar speed (m/s).
## `phase` [0..1) is the gait cycle phase: on the first play after a
## suspend the clip starts there, so the footfall pattern continues from
## the procedural gait instead of restarting mid-stride.
func set_speed(speed_mps: float, phase := -1.0) -> void:
	if animation_player == null or _kicking:
		return
	var target := "cm_run"
	if speed_mps <= walk_max_speed:
		target = "cm_walk"
	elif speed_mps <= jog_max_speed:
		target = "cm_jog"

	# The clips are in-place. Their authored cadence must follow the simulation
	# root speed or the feet visibly skate even though the pose itself is valid.
	var reference_speed := run_reference_speed_mps
	if target == "cm_walk":
		reference_speed = walk_reference_speed_mps
	elif target == "cm_jog":
		reference_speed = jog_reference_speed_mps
	if reference_speed > 0.01:
		animation_player.speed_scale = speed_mps / reference_speed

	if target == _current:
		return
	var from_procedural := _suspended
	_current = target
	if from_procedural and phase >= 0.0:
		# Hand-over from the rig: land on the matching footfall. The visual
		# dissolve is the caller's capture/blend; no clip-to-clip fade needed.
		animation_player.play(target)
		var clip := _clip(target)
		if clip != null:
			animation_player.seek(clampf(phase, 0.0, 0.999) * clip.length)
	else:
		animation_player.play(target, crossfade_time)
	_suspended = false


## Time-warp the captured kick around its measured boot-speed peak so
## that peak lands exactly on the simulation action's contact fraction.
## The clip is piecewise-linear in time: wind-up -> contact, then follow-through.
func play_kick(action_length := 1.2, contact_fraction := 0.533) -> void:
	if animation_player == null or action_length <= 0.0:
		return
	var clip := _clip("cm_kick")
	if clip == null:
		return
	_kick_action_length = action_length
	_kick_contact_time = action_length * clampf(contact_fraction, 0.05, 0.95)
	_active_kick_peak_time = clampf(kick_peak_time, 0.01, clip.length - 0.01)
	_kick_elapsed = 0.0
	_kicking = true
	_current = "cm_kick"
	animation_player.speed_scale = _active_kick_peak_time / _kick_contact_time
	animation_player.play("cm_kick", crossfade_time)


## Step and apply the frame's pose. Manual mode makes this the only apply.
func tick(delta: float) -> void:
	if animation_player == null:
		return
	if _kicking:
		if not animation_player.is_playing():
			_kicking = false
			animation_player.speed_scale = 1.0
			_current = ""
		else:
			var remaining := _kick_action_length - _kick_contact_time
			if _kick_elapsed < _kick_contact_time:
				animation_player.speed_scale = _active_kick_peak_time / _kick_contact_time
			else:
				animation_player.speed_scale = (animation_player.current_animation_length - _active_kick_peak_time) / maxf(remaining, 0.001)
			animation_player.advance(delta)
			_kick_elapsed += delta
			if _kick_elapsed >= _kick_action_length:
				_kicking = false
				animation_player.speed_scale = 1.0
				_current = ""
			return
	animation_player.advance(delta)


## Hand the body back to the procedural rig. The caller captures the pose
## for the crossfade (RagdollBody.capture + blend) before or right after.
func suspend() -> void:
	if animation_player == null:
		return
	if animation_player.is_playing() or _current != "":
		animation_player.stop()
	animation_player.speed_scale = 1.0
	_current = ""
	_kicking = false
	_kick_elapsed = 0.0
	_kick_action_length = 0.0
	_kick_contact_time = 0.0
	_suspended = true


func is_kicking() -> bool:
	return _kicking


func current_clip() -> String:
	return _current
