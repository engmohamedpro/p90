extends SceneTree
## The referee keeps clear of the ball and out of the lanes. Run: godot --headless --path . --script res://tests/referee_position.gd
const MatchSim := preload("res://scripts/sim/match_sim.gd")
var fails := 0

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 6)
	var frames := 0
	var close := 0            # frames within 6 m of the ball
	var mind := 1e9
	var lane := 0             # frames with a fast ball about to pass within 1.5 m of him
	var fast := 0
	var central := 0          # frames inside the central 8 m channel in open play
	var play := 0
	var outside := 0
	for f in 30 * 60 * 5:
		sim.step(1.0 / 30.0)
		sim.events.clear()
		frames += 1
		var r: Vector2 = sim.referee.pos
		var b: Vector2 = sim.ball.ground()
		var d := r.distance_to(b)
		if absf(r.x) > 52.5 or absf(r.y) > 34.0: outside += 1
		if sim.phase == "play":
			play += 1
			mind = minf(mind, d)
			if d < 6.0: close += 1
			if absf(r.y) < 6.0: central += 1
			var v := Vector2(sim.ball.vel.x, sim.ball.vel.z)
			if v.length() > 8.0:
				fast += 1
				if sim._dist_to_segment(r, b, b + v.normalized() * 30.0) < 1.5 and (r - b).dot(v) > 0.0:
					lane += 1
	print("play frames %d  closest %.1f m  within 6 m: %d  central channel: %d  fast-ball frames %d in lane %d  outside %d" % [play, mind, close, central, fast, lane, outside])
	if close > play * 0.04: fails += 1; print("FAIL referee too often within 6 m of the ball")
	if fast > 0 and lane > fast * 0.02: fails += 1; print("FAIL referee often in the ball's lane")
	if outside > 0: fails += 1; print("FAIL referee left the pitch")
	print("REFEREE-POSITION-PASS" if fails == 0 else "REFEREE-POSITION-FAIL")
	quit(0 if fails == 0 else 1)
