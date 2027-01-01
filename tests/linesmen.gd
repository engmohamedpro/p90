extends SceneTree
## Assistant referees stay on their touchlines, track the offside line and raise the flag.
## Run: godot --headless --path . --script res://tests/linesmen.gd   -> LINESMEN-PASS
const MatchSim := preload("res://scripts/sim/match_sim.gd")
var fails := 0

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 4)
	var seen := {}
	var moved := [0.0, 0.0]
	var last_x := [sim.linesmen[0].pos.x, sim.linesmen[1].pos.x]
	for f in 30 * 60 * 6:
		sim.step(1.0 / 30.0)
		sim.events.clear()
		for i in 2:
			var ar = sim.linesmen[i]
			if absf(absf(ar.pos.y) - 35.4) > 0.5 and ar.action != "flag_signal" and absf(ar.pos.y) < 34.5:
				fails += 1; print("FAIL AR%d left the touchline: %s" % [i, ar.pos]); break
			moved[i] += absf(ar.pos.x - last_x[i]); last_x[i] = ar.pos.x
			if ar.action == "flag_signal":
				seen[String(ar.act.get("variant", ""))] = true
	print("flag variants seen: ", seen.keys(), " travelled ", moved)
	if moved[0] < 30.0 or moved[1] < 30.0: fails += 1; print("FAIL assistants did not follow play")
	if not seen.has("flag_up"): fails += 1; print("FAIL no flag raised")
	print("LINESMEN-PASS" if fails == 0 else "LINESMEN-FAIL")
	quit(0 if fails == 0 else 1)
