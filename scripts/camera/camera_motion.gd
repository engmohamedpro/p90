# Motion helpers: frame-rate independent damped springs.
extends RefCounted

# Critically damped spring with an optional speed limit (the classic SmoothDamp,
# stable for any dt). Returns Vector2(value, velocity).
static func smooth_damp(cur: float, target: float, vel: float, smooth_time: float, dt: float, max_speed: float = 1.0e9) -> Vector2:
	if dt <= 0.0:
		return Vector2(cur, vel)
	var st: float = maxf(0.0001, smooth_time)
	var omega: float = 2.0 / st
	var x: float = omega * dt
	var e: float = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var change: float = cur - target
	var limit: float = max_speed * st
	change = clampf(change, -limit, limit)
	var goal: float = cur - change
	var temp: float = (vel + omega * change) * dt
	var new_vel: float = (vel - omega * temp) * e
	var out: float = goal + (change + temp) * e
	if (target - cur > 0.0) == (out > target):
		out = target
		new_vel = (out - target) / dt
	return Vector2(out, new_vel)
