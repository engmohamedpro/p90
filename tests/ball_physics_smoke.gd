extends SceneTree
## Ball physics regression test.
## Run: godot --headless --path . --script res://tests/ball_physics_smoke.gd
## Checks a controlled grass skip, side-spin curvature, backspin lift and rolling resistance.

const Ball := preload("res://scripts/sim/ball.gd")
var _fails: Array[String] = []

func _initialize() -> void:
	_run()

func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails.append(what)

func _run() -> void:
	var dt := 1.0 / 120.0

	# A firm, short grass pass should make one small skip, then settle into a roll.
	var pass_ball = Ball.new()
	pass_ball.pos = Vector3(0.0, Ball.R, 0.0)
	pass_ball.vel = Vector3(14.0, 0.90, 0.0)
	pass_ball.spin = pass_ball.spin_for(Vector2(18.0, 0.0), 5.0, 0.0)
	var bounces := 0
	var previous_y: float = pass_ball.pos.y
	var peak: float = previous_y
	for _i in 240:
		pass_ball.integrate(dt)
		peak = maxf(peak, pass_ball.pos.y)
		if previous_y > Ball.R + 0.002 and pass_ball.pos.y <= Ball.R + 0.001 and pass_ball.vel.y > 0.1:
			bounces += 1
		previous_y = pass_ball.pos.y
	_check(bounces == 1, "firm short pass makes one controlled first skip")
	_check(peak > Ball.R + 0.025 and peak < Ball.R + 0.12, "grass pass hop stays low (2.5–12 cm)")

	# Same launch, opposite aerodynamic condition: sidespin must create a lateral curve.
	var straight = Ball.new()
	var curved = Ball.new()
	for b in [straight, curved]:
		b.pos = Vector3(0.0, 1.0, 0.0)
		b.vel = Vector3(18.0, 3.0, 0.0)
	curved.spin = curved.spin_for(Vector2(20.0, 0.0), 0.0, 32.0)
	for _i in 72:
		straight.integrate(dt)
		curved.integrate(dt)
	_check(absf(curved.pos.z - straight.pos.z) > 0.20, "sidespin bends the flight path laterally")

	# Backspin produces lift compared with an otherwise identical unspun ball.
	var no_back = Ball.new()
	var backspin = Ball.new()
	for b in [no_back, backspin]:
		b.pos = Vector3(0.0, 1.0, 0.0)
		b.vel = Vector3(18.0, 1.0, 0.0)
	backspin.spin = backspin.spin_for(Vector2(20.0, 0.0), 15.0, 0.0)
	for _i in 60:
		no_back.integrate(dt)
		backspin.integrate(dt)
	_check(backspin.pos.y > no_back.pos.y + 0.08, "backspin adds measurable lift")

	# A rolling ball must lose pace on grass rather than glide indefinitely.
	var roller = Ball.new()
	roller.pos = Vector3(0.0, Ball.R, 0.0)
	roller.vel = Vector3(8.0, 0.0, 0.0)
	for _i in 240:
		roller.integrate(dt)
	_check(roller.vel.length() < 6.0, "rolling resistance reduces grass-roll speed")

	if _fails.is_empty():
		print("BALL-PHYSICS-SMOKE-PASS")
		quit(0)
	else:
		print("BALL-PHYSICS-SMOKE-FAIL: %d check(s): %s" % [_fails.size(), ", ".join(_fails)])
		quit(1)
