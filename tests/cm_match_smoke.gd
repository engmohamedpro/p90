extends SceneTree
## Headless test: the CMU-baked clips drive a match PlayerView end to end.
##
## data/match.json > cm_mocap switches the match model to player.glb
## and CMMotionPlayer takes the body during plain locomotion and strikes. This
## test pins the runtime contract:
##   - enabled cm_mocap loads the CMU variant (53-bone P90 skeleton) and
##     attaches CMMotionPlayer,
##   - speed bands pick cm_jog / cm_run and the captured pose advances,
##   - a strike action plays cm_kick time-scaled to the sim action length,
##   - after the action locomotion resumes on its own,
##   - idle / celebrate / ball carry hand the body back to the procedural rig
##     and the CMU player suspends (the rig is the fallback, never gone),
##   - plain running afterwards takes the body back.
##
## Run: godot --headless --path . --script res://tests/cm_match_smoke.gd
## Exit 0 on pass. Last line: CM-MATCH-SMOKE-PASS / -FAIL.

const View := preload("res://scripts/player_view.gd")
const KICK_LEN := 1.1333333333333333
const CLIP_LEN := 1.2

var fails := 0
var _started := false


func check(ok: bool, what: String) -> void:
	if not ok:
		print("  FAIL: %s" % what)
		fails += 1
	else:
		print("  OK: %s" % what)


func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false


func _run() -> void:
	print("== P90 CMU runtime switch ==")
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	check(cfg is Dictionary and cfg.has("cm_mocap"), "match.json carries a cm_mocap section")
	if not (cfg is Dictionary and cfg.has("cm_mocap")):
		_finish()
		return
	check(bool(cfg["cm_mocap"].get("enabled", false)), "cm_mocap is enabled")

	print("STEP 1: loading config")
	var view := View.new()
	print("STEP 2: created view")
	root.add_child(view)
	print("STEP 3: added view to root")
	view.cm_mocap = cfg["cm_mocap"]
	view.setup("01", load("res://textures/home_0.png"), cfg.locomotion, meta, false, 0.3)
	print("STEP 4: setup view done")
	view.set_procedural(cfg.get("procedural_locomotion", {}))
	print("STEP 5: set_procedural done")
	check(view._cm != null, "CMMotionPlayer attached to the match body")
	if view._cm == null:
		_finish()
		return
	var cm = view._cm
	check(cm.has_clips(), "all four CMU clips (walk/jog/run/kick) are present")
	print("STEP 6: checked clips")
	var skel: Skeleton3D = view.skeleton_node()
	check(skel != null and skel.get_bone_count() >= 53 and skel.find_bone("Bip01 Pelvis") >= 0,
		"CMU model carries the P90 skeleton, 53+ bones (got %d)" % (skel.get_bone_count() if skel else -1))
	var pelvis: int = skel.find_bone("Bip01 Pelvis")

	# Plain forward run: the jog band owns the body and the capture moves.
	_frames(view, 30, 2.6)
	check(cm.current_clip() in ["cm_jog", "soc_dribble_02"], "jog band at 2.6 m/s (got '%s')" % cm.current_clip())
	check(absf(cm.animation_player.speed_scale - (2.6 / 3.0086)) < 0.01,
		"jog cadence scales to 2.6 m/s root speed (got %.3f)" % cm.animation_player.speed_scale)
	var p0: float = cm.animation_player.current_animation_position
	_frames(view, 20, 2.6)
	var p1: float = cm.animation_player.current_animation_position
	check(p1 > p0, "captured jog pose advances (time %.4f s -> %.4f s)" % [p0, p1])

	# Sprint band.
	_frames(view, 10, 4.6)
	check(cm.current_clip() in ["cm_run", "soc_dribble_03"], "run band at 4.6 m/s (got '%s')" % cm.current_clip())
	# PlayerView intentionally smooths root speed. First verify the CMU
	# cadence follows that live filtered value, then verify it converges to the
	# requested 4.6 m/s after the speed filter settles.
	check(absf(cm.animation_player.speed_scale - (view._speed / 4.3855)) < 0.01,
		"run cadence follows filtered root speed (scale %.3f, speed %.3f m/s)" % [cm.animation_player.speed_scale, view._speed])
	_frames(view, 60, 4.6)
	check(absf(cm.animation_player.speed_scale - (4.6 / 4.3855)) < 0.01,
		"run cadence converges to 4.6 m/s after speed smoothing (got %.3f)" % cm.animation_player.speed_scale)

	# Strike: the kick clip, time-scaled to the simulation's shot window.
	var s := _state(4.0)
	s.action = "shot"
	s.serial = 7
	s.action_time = 0.1
	for i in 5:
		view.advance(1.0 / 30.0, s)
	check(cm.current_clip() in ["cm_kick", "soc_power_kick"], "kick clip on a shot action (got '%s')" % cm.current_clip())
	var scale: float = cm.animation_player.speed_scale
	var expected_windup_scale := 0.5 / (KICK_LEN * 0.533)
	check(absf(scale - expected_windup_scale) < 0.01,
		"kick wind-up rate aligns the captured foot-speed peak with shot contact (got %.3f, want %.3f)" % [scale, expected_windup_scale])
	for i in 20:
		view.advance(1.0 / 30.0, s)
	check(cm.animation_player.speed_scale > 1.0,
		"kick follow-through rate changes after contact (got %.3f)" % cm.animation_player.speed_scale)

	# After the action: locomotion resumes on its own.
	_frames(view, 50, 3.2)
	check(cm.current_clip() in ["cm_walk", "cm_jog", "cm_run", "soc_dribble_01", "soc_dribble_02", "soc_dribble_03"],
		"locomotion resumes after the kick (got '%s')" % cm.current_clip())

	# Stopping: the procedural idle takes the body back when speed <= min_speed.
	_frames(view, 10, 0.05)
	check(not view._cm_own, "idle returns the body to procedural rest state")
	check(not cm.animation_player.is_playing(), "CMU player suspended when idle")

	# Celebrating: played using Mocap_Pack_05_Soccer celebration clip.
	s = _state(3.0)
	s.celebrate = true
	s.serial = 12
	for i in 10:
		view.advance(1.0 / 30.0, s)
	check(view._cm_own, "celebration uses soccer mocap clip")
	check(cm.current_clip() in ["soc_celebration_01", "soc_celebration_02", "soc_celebration_03"], "celebration clip is a soc_celebration variant (got '%s')" % cm.current_clip())

	# Throw-in / ball carry: played using Mocap_Pack_05_Soccer throw_in clip.
	s = _state(3.0)
	s.throw_hold = true
	s.serial = 13
	for i in 10:
		view.advance(1.0 / 30.0, s)
	check(view._cm_own, "throw_hold uses soccer mocap clip")
	check(cm.current_clip() == "soc_throw_in", "throw_in clip is soc_throw_in (got '%s')" % cm.current_clip())

	# Plain running again: the capture takes the body back.
	_frames(view, 10, 3.0)
	check(view._cm_own, "plain running takes the body back")
	check(cm.current_clip() in ["cm_walk", "cm_jog", "cm_run", "soc_dribble_01", "soc_dribble_02", "soc_dribble_03"],
		"a locomotion clip is playing again (got '%s')" % cm.current_clip())

	_finish()


func _state(speed: float) -> Dictionary:
	return {
		"velocity": Vector2(speed, 0.0),
		"face": Vector2(1.0, 0.0),
		"alert": 0.4,
		"holding": false,
		"action": "",
		"serial": 0,
		"action_time": 0.0,
		"action_rate": 1.0,
		"throw_hold": false,
		"celebrate": false,
		"dribbling": false,
		"look": true,
		"ball": Vector3(3.0, 0.2, 0.0),
		"flinch": 0.0,
		"fatigue": 0.0,
		"loco": null,
	}


func _frames(view, n: int, speed: float) -> void:
	var s := _state(speed)
	for i in n:
		view.advance(1.0 / 30.0, s)


func _finish() -> void:
	if fails == 0:
		print("CM-MATCH-SMOKE-PASS")
		quit(0)
	else:
		print("CM-MATCH-SMOKE-FAIL (%d)" % fails)
		quit(1)
