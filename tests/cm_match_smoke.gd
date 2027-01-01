extends SceneTree
## Headless test: the captured clips are triggered by the right match situations.
##
## PlayerView._cm_pick maps a body's state to a clip (see data/mocap/clip_plan.json for what each clip is):
##   speed bands            -> cm_walk / cm_jog / cm_run, cadence = filtered root speed / captured speed
##   ball carried, slow     -> soc_dribble_a / soc_dribble_b
##   pressing a ball carrier-> soc_jockey
##   strikes                -> soc_pass / soc_power_kick / soc_penalty_0x, the mirrored twin for the other boot
##   throw-in               -> soc_throw_hold, then soc_throw_in
##   tackle, keeper saves   -> soc_tackle, soc_gk_jump / soc_gk_catch / soc_gk_low
##   celebration            -> soc_celebrate_0x then its hold loop
##   referee card           -> soc_yellow_card / soc_red_card
##   anything else (falls, skills, headers, slides, dives, idle) stays with the procedural rig.
##
## Run: godot --headless --path . --script res://tests/cm_match_smoke.gd
## Exit 0 on pass. Last line: CM-MATCH-SMOKE-PASS / -FAIL.

const View := preload("res://scripts/player_view.gd")

var fails := 0
var _started := false
var cfg: Dictionary
var meta: Dictionary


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


func _view(keeper: bool, referee: bool) -> Node:
	var view := View.new()
	root.add_child(view)
	view.cm_mocap = cfg["cm_mocap"]
	view.is_referee = referee
	view.setup("01", load("res://textures/home_0.png"), cfg.locomotion, meta, keeper, 0.3)
	view.set_procedural(cfg.get("procedural_locomotion", {}))
	return view


func _state(speed: float, extra := {}) -> Dictionary:
	var s := {
		"velocity": Vector2(speed, 0.0), "face": Vector2(1.0, 0.0), "alert": 0.4, "holding": false, "action": "",
		"serial": 0, "action_time": 0.0, "action_rate": 1.0, "throw_hold": false, "celebrate": false,
		"dribbling": false, "press": false, "penalty": false, "look": true, "ball": Vector3(3.0, 0.2, 0.0),
		"flinch": 0.0, "fatigue": 0.0, "loco": null, "act_foot": 1.0, "act_variant": "",
	}
	s.merge(extra, true)
	return s


func _run_state(view, s: Dictionary, n: int) -> void:
	for i in n:
		view.advance(1.0 / 30.0, s)


func _run() -> void:
	print("== P90 captured clip triggers ==")
	cfg = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	meta = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var view = _view(false, false)
	var cm = view._cm
	check(cm != null and cm.has_clips(), "every clip named in clip_meta.json is on the model")
	if cm == null:
		_finish()
		return
	var skel: Skeleton3D = view.skeleton_node()
	check(skel != null and skel.get_bone_count() >= 53 and skel.find_bone("Bip01 Pelvis") >= 0, "P90 skeleton present")

	# Speed bands.
	_run_state(view, _state(2.6), 30)
	check(cm.current_clip() == "cm_jog", "jog at 2.6 m/s (got '%s')" % cm.current_clip())
	var p0: float = cm.animation_player.current_animation_position
	_run_state(view, _state(2.6), 10)
	check(cm.animation_player.current_animation_position != p0, "the captured pose advances")
	_run_state(view, _state(4.4), 90)
	check(cm.current_clip() == "cm_run", "run at 4.4 m/s (got '%s')" % cm.current_clip())
	check(absf(cm.animation_player.speed_scale - 4.4 / 4.3855) < 0.02, "run cadence follows root speed (%.3f)" % cm.animation_player.speed_scale)
	_run_state(view, _state(5.84), 90)
	check(cm.current_clip() == "cm_sprint", "sprint at 5.84 m/s (got '%s')" % cm.current_clip())
	check(absf(cm.animation_player.speed_scale - 5.84 / 5.7) < 0.02, "sprint cadence follows root speed (%.3f)" % cm.animation_player.speed_scale)
	_run_state(view, _state(1.3), 90)
	check(cm.current_clip() == "cm_walk", "walk at 1.3 m/s (got '%s')" % cm.current_clip())

	# Ball carried at a walk / jog, and jockeying.
	_run_state(view, _state(0.8, {"dribbling": true}), 30)
	check(cm.current_clip() == "soc_dribble_a", "slow carry uses soc_dribble_a (got '%s')" % cm.current_clip())
	_run_state(view, _state(1.6, {"dribbling": true}), 60)
	check(cm.current_clip() == "soc_dribble_b", "faster carry uses soc_dribble_b (got '%s')" % cm.current_clip())
	_run_state(view, _state(2.5, {"dribbling": true}), 60)
	check(cm.current_clip() == "cm_jog", "a carry beyond jog pace is plain running (got '%s')" % cm.current_clip())
	_run_state(view, _state(1.5, {"press": true}), 30)
	check(cm.current_clip() == "soc_jockey", "pressing a carrier jockeys (got '%s')" % cm.current_clip())

	# Strikes, with the kicking boot picking the clip or its mirrored twin.
	var serial := 10
	var cases := [
		["pass", 1.0, "soc_pass"], ["pass", -1.0, "soc_pass_m"],
		["shot", -1.0, "soc_power_kick"], ["shot", 1.0, "soc_power_kick_m"],
		["cross", 1.0, "soc_power_kick_m"], ["punt", -1.0, "soc_power_kick"],
		["throw_in", 1.0, "soc_throw_in"], ["tackle", 1.0, "soc_tackle"],
		["gk_jump", 1.0, "soc_gk_jump"], ["gk_punch", 1.0, "soc_gk_jump"],
		["gk_catch", 1.0, "soc_gk_catch"], ["gk_scoop", 1.0, "soc_gk_low"],
	]
	for c in cases:
		serial += 1
		var keeper: bool = String(c[0]).begins_with("gk_")
		var v = _view(keeper, false)
		_run_state(v, _state(3.0), 10)
		_run_state(v, _state(3.0, {"action": c[0], "serial": serial, "act_foot": c[1]}), 4)
		check(v._cm.current_clip() == c[2], "%s (foot %+d) plays %s (got '%s')" % [c[0], int(c[1]), c[2], v._cm.current_clip()])
		v.queue_free()
	# A penalty uses the penalty takes.
	var v2 = _view(false, false)
	_run_state(v2, _state(0.0, {"action": "shot", "serial": 41, "penalty": true}), 4)
	check(v2._cm.current_clip().begins_with("soc_penalty_0"), "a penalty plays a soc_penalty take (got '%s')" % v2._cm.current_clip())

	# The strike lands at the simulation's contact time: clip contact -> action contact.
	var v3 = _view(false, false)
	var pm: Dictionary = meta["pass"]
	_run_state(v3, _state(2.0, {"action": "pass", "serial": 50}), 1)
	var want := float(v3._cm.meta()["soc_pass"]["contact"]) / (float(pm.contact) * float(pm.length))
	check(absf(v3._cm.animation_player.speed_scale - want) < 0.05, "wind-up rate puts the clip contact on the action contact (%.3f vs %.3f)" % [v3._cm.animation_player.speed_scale, want])
	_run_state(v3, _state(2.0), 80)
	check(v3._cm.current_clip() in ["cm_jog", "cm_walk", "cm_run"], "locomotion resumes after the strike (got '%s')" % v3._cm.current_clip())

	# Throw-in: hold overhead, then throw.
	var v4 = _view(false, false)
	_run_state(v4, _state(0.0, {"throw_hold": true}), 10)
	check(v4._cm.current_clip() == "soc_throw_hold", "throw hold (got '%s')" % v4._cm.current_clip())

	# Celebration: entry clip, then the hold loop.
	var v5 = _view(false, false)
	_run_state(v5, _state(0.5, {"celebrate": true, "serial": 3}), 6)
	check(v5._cm.current_clip().begins_with("soc_celebrate_0") and not v5._cm.current_clip().ends_with("hold"), "celebration entry (got '%s')" % v5._cm.current_clip())
	_run_state(v5, _state(0.5, {"celebrate": true, "serial": 3}), 150)
	var cur: String = v5._cm.current_clip()
	check(cur == "soc_celebrate_03" or cur.ends_with("_hold"), "celebration settles in its hold (got '%s')" % cur)

	# Referee cards.
	var ref = _view(false, true)
	_run_state(ref, _state(0.0, {"action": "ref_signal", "serial": 5, "act_variant": "yellow"}), 4)
	check(ref._cm.current_clip() == "soc_yellow_card", "yellow card clip (got '%s')" % ref._cm.current_clip())
	var ref2 = _view(false, true)
	_run_state(ref2, _state(0.0, {"action": "ref_signal", "serial": 6, "act_variant": "red"}), 4)
	check(ref2._cm.current_clip() == "soc_red_card", "red card clip (got '%s')" % ref2._cm.current_clip())
	var ref3 = _view(false, true)
	_run_state(ref3, _state(4.0), 10)
	check(ref3._cm_own and ref3._cm.current_clip().begins_with("cm_"), "the referee runs with the captured loops (got '%s')" % ref3._cm.current_clip())
	var ref4 = _view(false, true)
	_run_state(ref4, _state(3.0, {"action": "ref_signal", "serial": 7, "act_variant": "advantage"}), 10)
	check(not ref4._cm_own, "other referee signals stay procedural")

	# Everything without a clip stays procedural.
	for a in ["header", "slide", "stumble_l", "stepover_r", "feint_l", "dragback", "chest", "control", "fall", "getup", "gk_dive_low_l", "cut_l", "stop"]:
		var vp = _view(a.begins_with("gk_"), false)
		_run_state(vp, _state(3.0), 6)
		_run_state(vp, _state(3.0, {"action": a, "serial": 90}), 6)
		check(not vp._cm_own, "%s stays with the procedural rig" % a)
		vp.queue_free()
	var vi = _view(false, false)
	_run_state(vi, _state(0.05), 20)
	check(not vi._cm_own, "standing still stays procedural")

	_finish()


func _finish() -> void:
	if fails == 0:
		print("CM-MATCH-SMOKE-PASS")
		quit(0)
	else:
		print("CM-MATCH-SMOKE-FAIL (%d)" % fails)
		quit(1)
