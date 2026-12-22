class_name CMMotionPlayer
extends Node
## Plays the CMU-baked motion-capture clips on the P90 character.
##
## The clips live inside models/P90_Character_Runtime/P90_Character_CMU.glb
## (baked by tools/mocap/cmu_retarget.py from real CMU mocap): cm_walk /
## cm_jog / cm_run are in-place loops, cm_kick is a one-shot. This component
## picks the locomotion clip from the player's current speed and crossfades
## between them; movement itself stays in the game's locomotion code.
##
## Usage: attach under the character root, then call set_speed() every frame
## with the player's planar speed, and play_kick() when they strike the ball.
##
## Speed bands align with data/match.json locomotion states (walk 1.01,
## jog 3.07, sprint 5.84 m/s).

@export var animation_player: AnimationPlayer
@export var crossfade_time: float = 0.18
## walk/jog boundary and jog/run boundary, m/s
@export var walk_max_speed: float = 1.9
@export var jog_max_speed: float = 3.4

var _current := ""
var _last_locomotion := "cm_walk"
var _last_speed := 0.0


func _ready() -> void:
	if animation_player == null:
		animation_player = get_parent().find_child("AnimationPlayer", true, false)
	if animation_player == null:
		push_error("CMMotionPlayer: no AnimationPlayer found")
		return
	for anim_name in ["cm_walk", "cm_jog", "cm_run", "cm_kick"]:
		_set_loop(anim_name, anim_name != "cm_kick")
	animation_player.animation_finished.connect(_on_animation_finished)


func _set_loop(anim_name: String, loop: bool) -> void:
	for lib_name in animation_player.get_animation_library_list():
		var lib := animation_player.get_animation_library(lib_name)
		if lib.has_animation(anim_name):
			lib.get_animation(anim_name).loop_mode = \
				Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE


## Pick and play the locomotion clip for the current speed (m/s, planar).
func set_speed(speed_mps: float) -> void:
	_last_speed = speed_mps
	if _current == "cm_kick":
		return
	var target := "cm_run"
	if speed_mps <= walk_max_speed:
		target = "cm_walk"
	elif speed_mps <= jog_max_speed:
		target = "cm_jog"
	if target == _current:
		return
	_last_locomotion = target
	_current = target
	animation_player.play(target, crossfade_time)


## One-shot kick; locomotion resumes automatically when the clip ends.
func play_kick() -> void:
	if animation_player == null:
		return
	_current = "cm_kick"
	animation_player.play("cm_kick", crossfade_time)


func _on_animation_finished(_anim_name: StringName) -> void:
	if _current == "cm_kick":
		_current = ""
		set_speed(_last_speed)
