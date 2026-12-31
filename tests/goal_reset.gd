extends SceneTree
## After a goal, kick-off waits until the scoring side has stopped celebrating and is back in its own half.
## Run: godot --headless --path . --script res://tests/goal_reset.gd   -> GOAL-RESET-PASS
const MatchSim := preload("res://scripts/sim/match_sim.gd")
var fails := 0

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	cfg.tuning["half_minutes"] = 20
	var goals := 0
	for seed in [2, 5, 9]:
		var sim = MatchSim.new()
		sim.setup(cfg, meta, seed)
		var was_goal := false
		var guard := 0
		while sim.phase != "fulltime" and guard < 30 * 60 * 25 and goals < 6:
			sim.step(1.0 / 30.0); guard += 1
			sim.events.clear()
			if sim.phase == "goal": was_goal = true
			elif was_goal and sim.phase == "restart":
				was_goal = false
				goals += 1
				for p in sim.players:
					if p.is_gk: continue
					if p.celebrate or sim.local(p.pos, p.team).x > 0.6:
						fails += 1; print("FAIL seed %d: player %d celebrating=%s x=%.1f at kickoff" % [seed, p.id, p.celebrate, sim.local(p.pos, p.team).x])
	print("goals checked: ", goals)
	if goals == 0: print("WARN no goals scored")
	print("GOAL-RESET-PASS" if fails == 0 else "GOAL-RESET-FAIL")
	quit(0 if fails == 0 else 1)
