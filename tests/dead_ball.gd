extends SceneTree
## Every dead ball is fetched, carried to its spot and put back in play by a player.
const MatchSim := preload("res://scripts/sim/match_sim.gd")

var fails := 0

func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var HL := 52.5
	var HW := 34.0
	var cases := [
		["throwin", Vector2(10, HW), Vector3(12, 0.11, HW + 1.0)],
		["corner", Vector2(HL - 0.3, HW - 0.3), Vector3(HL + 1.2, 0.11, 12)],
		["goalkick", Vector2(HL - 5.5, 5), Vector3(HL + 1.5, 0.11, -9)],
		["freekick", Vector2(20, -8), Vector3(27, 0.11, -12)],
		["penalty", Vector2(HL - 11.0, 0), Vector3(HL - 20, 0.11, 9)],
		["kickoff", Vector2.ZERO, Vector3(HL + 1.4, 0.11, 1.0)],
	]
	for c in cases:
		var sim = MatchSim.new()
		sim.setup(cfg.duplicate(true), meta, 5)
		for i in 300:
			sim.step(1.0 / 30.0)
		sim.phase = "play"
		for p in sim.players:
			sim.end_action(p)
		sim.ball.pos = c[2]
		sim.ball.vel = Vector3.ZERO
		var team := 0
		if c[0] == "goalkick":
			team = 0 if sim.dir(0) < 0.0 else 1
		elif c[0] != "throwin" and c[0] != "freekick":
			team = 0 if sim.dir(0) > 0.0 else 1
		sim.start_restart(c[0], team, c[1])
		var taker = sim.players[sim.restart.taker]
		var seen: Array = []
		var picked_at := -1.0
		var t := 0.0
		while sim.phase == "restart" and t < 45.0:
			var stage := String(sim.restart.stage)
			if seen.is_empty() or seen[-1] != stage:
				seen.append(stage)
				if stage == "carry":
					picked_at = taker.pos.distance_to(Vector2(c[2].x, c[2].z))
			sim.step(1.0 / 30.0)
			sim.events.clear()
			t += 1.0 / 30.0
		var want: Array = ["fetch", "pickup", "carry"] + ([] if c[0] == "throwin" else ["place"]) + ["retreat", "ready"]
		check(seen == want, "%s: %s" % [c[0], " > ".join(PackedStringArray(seen))])
		check(picked_at >= 0.0 and picked_at < 1.5, "%s: picked up where it lay (%.1f m)" % [c[0], picked_at])
		check(sim.phase != "restart", "%s: put back in play after %.1f s" % [c[0], t])
	print("DEAD-BALL-%s (%d)" % ["OK" if fails == 0 else "FAIL", fails])
	quit(1 if fails else 0)
