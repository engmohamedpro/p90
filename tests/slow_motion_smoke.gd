extends SceneTree
## Presentation-layer smoke test for the match scene: slow-motion sub-stepping.
##
## Run: godot --headless --path . --script res://tests/slow_motion_smoke.gd
## Exit 0 on pass. Last line: SLOW-MOTION-PASS / SLOW-MOTION-FAIL.
##
## What it proves:
##   - the full match scene builds headless (stadium, 23 player views, HUD)
##   - main.gd's fractional-step slow motion advances the fixed-step simulation
##     at the requested rate: at speed 0.25 the match clock gains exactly a
##     quarter of the per-frame gain measured at speed 1
##   - render() runs at both speeds without NaN transforms or script errors
##
## It drives main._physics_process()/main._process() manually with a fixed
## 1/30 s delta (the tree's own scheduling is disabled), so the frame counts
## are exact and the expected clock gains are exact numbers.

const DT := 1.0 / 30.0
const SPEED_1_FRAMES := 90        # -> 90 sim steps -> 3.000 s of match clock
const SPEED_SLOW_FRAMES := 120     # at 0.25x -> 30 sim steps -> 1.000 s
const SLOW := 0.25

var _fails: Array[String] = []

func _process(_delta: float) -> bool:
	var main: Node = load("res://scenes/match.tscn").instantiate()
	root.add_child(main)
	# Drive the presentation deterministically from this test.
	main.set_physics_process(false)
	main.set_process(false)

	# Warm-up: let the match leave any setup state before measuring.
	for i in 10:
		main._physics_process(DT)
		main._process(DT)

	var c0: float = main.sim.clock
	for i in SPEED_1_FRAMES:
		main._physics_process(DT)
		main._process(DT)
	var gain_fast: float = main.sim.clock - c0

	main.speed = SLOW
	var c1: float = main.sim.clock
	for i in SPEED_SLOW_FRAMES:
		main._physics_process(DT)
		main._process(DT)
	var gain_slow: float = main.sim.clock - c1

	_check(main.views.size() == 23, "match scene spawns 23 body views (got %d)" % main.views.size())
	_check(absf(gain_fast - float(SPEED_1_FRAMES) * DT) < 0.001, "speed 1x advances the clock 90/30 s (measured %.4f s)" % gain_fast)
	_check(absf(gain_slow - float(SPEED_SLOW_FRAMES) * SLOW * DT) < 0.001, "speed 0.25x advances the clock 30/30 s (measured %.4f s)" % gain_slow)
	var per_frame_fast := gain_fast / float(SPEED_1_FRAMES)
	var per_frame_slow := gain_slow / float(SPEED_SLOW_FRAMES)
	var ratio: float = per_frame_slow / maxf(0.0001, per_frame_fast)
	_check(absf(ratio - SLOW) < 0.02, "slow-motion rate is %.2fx of normal (measured %.4f)" % [SLOW, ratio])

	var nan_count := 0
	for v in main.views:
		if v == null:
			nan_count += 1
			continue
		var xf: Transform3D = v.global_transform
		if not (is_finite(xf.origin.x) and is_finite(xf.origin.y) and is_finite(xf.origin.z)):
			nan_count += 1
	_check(nan_count == 0, "no NaN/missing view transforms after slow-motion frames (bad %d)" % nan_count)

	main.queue_free()
	if _fails.is_empty():
		print("SLOW-MOTION-PASS")
		quit(0)
	else:
		print("SLOW-MOTION-FAIL: %d check(s): %s" % [_fails.size(), ", ".join(_fails)])
		quit(1)
	return false

func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails.append(what)
