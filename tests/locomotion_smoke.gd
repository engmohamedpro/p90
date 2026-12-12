extends SceneTree
## Procedural locomotion smoke test.
## Run: godot --headless --path . --script res://tests/locomotion_smoke.gd
## Checks vertical pelvis excursion for walk, jog and sprint at the simulation's 30 Hz.

const LocomotionCore := preload("res://scripts/locomotion_core.gd")

var _started := false
var _fails: Array[String] = []

func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false

func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails.append(what)

func _run() -> void:
	var dt := 1.0 / 30.0
	for speed in [1.5, 3.5, 7.0]:
		var core = LocomotionCore.new()
		core.bob_max = 0.10
		core.stretch_limit = 0.98
		core.reset(Vector2.ZERO, Vector2.RIGHT)
		var min_height := INF
		for tick in 900:
			var position := Vector2(speed * float(tick) * dt, 0.0)
			core.step(dt, position, Vector2(speed, 0.0), Vector2.RIGHT)
			if tick >= 90:
				min_height = minf(min_height, core.pelvis_h)
		var sprint_crouch := core.crouch_fast * smoothstep(0.3, 7.0, speed)
		var allowed_floor := core.stand_height() - sprint_crouch - core.bob_max - 0.015
		_check(is_finite(min_height), "speed %.1f m/s keeps a finite pelvis height" % speed)
		_check(min_height >= allowed_floor, "speed %.1f m/s pelvis drop stays within %.0f mm (min %.3f m)" % [speed, core.bob_max * 1000.0, min_height])
	if _fails.is_empty():
		print("LOCOMOTION-SMOKE-PASS")
		quit(0)
	else:
		print("LOCOMOTION-SMOKE-FAIL: %d check(s): %s" % [_fails.size(), ", ".join(_fails)])
		quit(1)
