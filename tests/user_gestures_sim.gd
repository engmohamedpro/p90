extends SceneTree
## Run: godot --headless --path . --script res://tests/user_gestures_sim.gd   -> USER-GESTURES-PASS
const MatchSim := preload("res://scripts/sim/match_sim.gd")
const UserControl := preload("res://scripts/sim/user_control.gd")
var fails := 0

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 5)
	sim.user = UserControl.new()
	sim.user.team = 0
	sim.user.enabled = true
	var did := {"pass": 0, "shot": 0, "switch": 0, "tackle": 0}
	var queued_pass := false
	var queued_shot := false
	var queued_sw := false
	var queued_tk := false
	for f in 30 * 150:
		var u = sim.user
		if u.mode(sim) == "ball":
			var p = sim.players[u.active_id]
			if not queued_pass and f % 90 == 0:
				u.queue_data("tap_pass", {"point": p.pos + Vector2(12, 6), "lofted": f % 180 == 0})
			elif not queued_shot and f % 400 == 0:
				u.queue_data("swipe_shot", {"shot_type": "placed", "aim": 0.8, "power": 0.8})
		else:
			if f % 120 == 0:
				u.queue("switch_nearest")
			if f % 150 == 0:
				u.queue("tackle")
			u.press = (f / 200) % 2 == 0
			u.sprint = u.press
		sim.step(1.0 / 30.0)
		sim.events.clear()
	var st: Dictionary = sim.user.stats
	print("stats ", st)
	if int(st["passes"]) < 1: fails += 1; print("FAIL no tap pass executed")
	if int(st["switches"]) < 1: fails += 1; print("FAIL no switch")
	print("USER-GESTURES-PASS" if fails == 0 else "USER-GESTURES-FAIL")
	quit(0 if fails == 0 else 1)
