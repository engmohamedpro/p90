extends SceneTree
## Phase 6 exit: frame-rate headroom with all 22 players plus referee on the pitch.
## Headless can only measure the simulation half (fixed 30 Hz ticks, feet included);
## the render half is measured on-device (see the phase 6 report). The regression
## ceiling is generous - the printed numbers are the useful part.
## Run: godot --headless --path . --script res://tests/match_perf.gd
## Exit 0 on pass. Last line: PERF-PASS / PERF-FAIL.

const MatchSim := preload("res://scripts/sim/match_sim.gd")

var fails := 0


func _init() -> void:
	_run()
	quit(0 if fails == 0 else 1)


func _run() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 31)
	var dt := 1.0 / 30.0
	# Warm-up: caches, JIT-y paths, formation init.
	for i in 240:
		sim.step(dt)
	var n := 1800
	var t0 := Time.get_ticks_usec()
	for i in n:
		sim.step(dt)
	var total_us: int = Time.get_ticks_usec() - t0
	var avg_ms: float = float(total_us) / 1000.0 / float(n)
	var worst := 0.0
	# Second pass, per-tick, for the worst tick.
	for i in 240:
		var a := Time.get_ticks_usec()
		sim.step(dt)
		worst = maxf(worst, float(Time.get_ticks_usec() - a) / 1000.0)
	print("  22-player sim tick: avg %.2f ms, worst sampled %.2f ms (budget %.1f ms at 30 Hz)" % [avg_ms, worst, 1000.0 / 30.0])
	# The sim must fit well inside one 30 Hz tick so the view has the rest of the
	# frame. Headless numbers are CPU-only: assert a generous 20 ms ceiling and
	# report the real value for the on-device comparison.
	if avg_ms > 20.0:
		print("  FAIL: average sim tick %.2f ms exceeds the 20 ms ceiling" % avg_ms)
		fails += 1
	if fails == 0:
		print("PERF-PASS")
	else:
		print("PERF-FAIL")
