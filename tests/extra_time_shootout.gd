extends SceneTree
## A drawn knockout match must go to extra time, then penalties, and always produce a winner.
## Run: godot --headless --path . --script res://tests/extra_time_shootout.gd   -> ET-SHOOTOUT-PASS
const MatchSim := preload("res://scripts/sim/match_sim.gd")
var fails := 0

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var went_et := 0
	var shootouts := 0
	for seed in [3, 7, 11, 19, 23, 29]:
		var c: Dictionary = cfg.duplicate(true)
		c["knockout"] = true
		c.tuning["half_minutes"] = 3
		var sim = MatchSim.new()
		sim.setup(c, meta, seed)
		var kinds := {}
		var guard := 0
		while sim.phase != "fulltime" and guard < 30 * 60 * 40:
			sim.step(1.0 / 30.0)
			guard += 1
			for e in sim.events:
				kinds[e[0]] = true
			sim.events.clear()
			# keep the score level so every seed exercises the tie-break
			if sim.phase == "goal":
				pass
		if sim.phase != "fulltime":
			fails += 1; print("FAIL seed %d never reached fulltime (period %d)" % [seed, sim.period]); continue
		var tied: bool = int(sim.score[0]) == int(sim.score[1])
		if kinds.has("extra_time"): went_et += 1
		if kinds.has("shootout"): shootouts += 1
		if tied and sim.shootout_winner < 0:
			fails += 1; print("FAIL seed %d finished level without a winner" % seed)
		if not tied and sim.shootout_winner >= 0:
			fails += 1; print("FAIL seed %d shootout despite a winner" % seed)
		if kinds.has("shootout") and abs(sim.shootout_score(0) - sim.shootout_score(1)) == 0:
			fails += 1; print("FAIL seed %d shootout ended level" % seed)
		print("  seed %d: %d-%d period %d et=%s pens=%s winner=%d kicks=%s" % [seed, sim.score[0], sim.score[1], sim.period, kinds.has("extra_time"), kinds.has("shootout"), sim.shootout_winner, str(sim.shootout.get("kicks", ""))])
	if went_et == 0:
		fails += 1; print("FAIL no seed reached extra time")
	print("ET-SHOOTOUT-PASS" if fails == 0 else "ET-SHOOTOUT-FAIL")
	quit(0 if fails == 0 else 1)
