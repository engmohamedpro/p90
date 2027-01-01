# Ball state, physics and kick solvers.
#
# Flight: gravity, air drag with the drag crisis, and the Magnus force from spin.
# Ground: a bounce that exchanges speed and spin through friction, a skid until
# the ball rolls, then rolling resistance of the grass. Posts and bar are solid.
# Everything is in simulation space (x along the pitch, y up, z across).
extends RefCounted

const R := 0.11              # size 5: 68-70 cm round
const G := 9.81
const AIR := 0.053           # 0.5 * air density * cross-section / 0.43 kg
const SKID := 0.55           # sliding friction on grass
const GRIP := 0.55           # friction during a bounce
const POST := 0.06           # radius of the goal frame
const POST_Z := 3.72         # centres of the posts: 7.32 m between them
const BAR_Y := 2.50          # centre of the bar: 2.44 m under it
const GOAL_X := 52.5

var pos := Vector3(0, R, 0)
var vel := Vector3.ZERO
var spin := Vector3.ZERO     # angular velocity, rad/s
var owner := -1
var held := false            # in a keeper's or thrower's hands
var last_id := -1
var last_team := 0
var from_id := -1
var target_id := -1
var kind := "loose"          # pass, cross, shot, header, throw, clear, loose
var flight := 0
var age := 0.0               # seconds since the last release
var roll_resistance := 1.4   # grass, m/s2 at rolling pace
var woodwork := 0.0          # speed of the last hit on the frame, 0 once handled
var impact := 0.0            # speed of the latest bounce or strike (for the view)
var impact_serial := 0
# Surface coefficients are simulation data, not rendering material settings.
# Defaults preserve the existing natural-grass tuning.
var surface := "grass"
var surface_roll := 1.0
var surface_skid := 1.0
var surface_grip := 1.0
var surface_bounce := 1.0

func set_surface(kind: String) -> void:
	surface = kind
	match kind:
		"wet_grass":
			surface_roll = 0.62
			surface_skid = 0.78
			surface_grip = 0.72
			surface_bounce = 0.92
		"dry_turf":
			surface_roll = 0.82
			surface_skid = 0.9
			surface_grip = 0.88
			surface_bounce = 1.04
		_:
			surface = "grass"
			surface_roll = 1.0
			surface_skid = 1.0
			surface_grip = 1.0
			surface_bounce = 1.0

# Apply a physical impulse (m/s) while keeping spin independently controllable.
func apply_impulse(impulse: Vector3, spin_impulse: Vector3 = Vector3.ZERO) -> void:
	vel += impulse
	spin += spin_impulse
	owner = -1
	held = false
	struck(impulse.length())

# Shared contact response for posts, players and other solid surfaces.
func rebound(normal: Vector3, restitution: float, tangential_retention: float = 0.96) -> float:
	var n := normal.normalized()
	if n.length_squared() < 0.99:
		return 0.0
	var into := vel.dot(n)
	if into >= 0.0:
		return 0.0
	var tangent := vel - n * into
	vel = tangent * tangential_retention - n * into * restitution
	spin *= 0.72
	var hit := -into
	struck(hit)
	return hit

func ground() -> Vector2:
	return Vector2(pos.x, pos.z)

func state() -> Array:
	return [pos, vel, spin]

static func drag(speed: float) -> float:
	# Laminar below about 10 m/s, turbulent (half the drag) above about 18 m/s.
	return lerpf(0.47, 0.22, smoothstep(9.0, 18.0, speed))

func rolling_spin(v: Vector3) -> Vector3:
	return Vector3(v.z / R, 0.0, -v.x / R)

# Spin for a ball struck towards `to`: backspin in rad/s (negative = topspin),
# sidespin in rad/s (positive curls it to the striker's right).
func spin_for(to: Vector2, back: float, side: float) -> Vector3:
	var d := (to - ground()).normalized()
	return Vector3(-d.y * back, side, d.x * back)

func _fly(p: Vector3, v: Vector3, w: Vector3, dt: float) -> Array:
	var speed := v.length()
	var a := Vector3(0.0, -G, 0.0)
	if speed > 0.3:
		a -= v * (AIR * drag(speed) * speed)
		var turn := w.length()
		if turn > 0.5:
			var lift := minf(0.36, R * turn / speed)
			a += w.cross(v) / (turn * speed) * (AIR * lift * speed * speed)
	v += a * dt
	p += v * dt
	return [p, v, w * (1.0 - dt / 5.5)]

# One integration step of a free ball, shared with every prediction.
func advance(p: Vector3, v: Vector3, w: Vector3, dt: float) -> Array:
	if p.y > R + 0.001 or v.y > 0.0:
		var s := _fly(p, v, w, dt)
		p = s[0]
		v = s[1]
		w = s[2]
		if p.y <= R:
			p.y = R
			if v.y < -0.55:
				var down := -v.y
				var slip := Vector2(v.x + w.z * R, v.z - w.x * R)
				var grip := minf(GRIP * surface_grip * 1.6 * down, 0.4 * slip.length())
				# Turf gives under the ball: the harder it lands, the more pace it loses.
				var keep := clampf(0.965 - 0.011 * down, 0.82, 0.96)
				var j := -slip.normalized() * grip
				v = Vector3((v.x + j.x) * keep, down * clampf((0.74 - 0.009 * down) * surface_bounce, 0.45, 0.76), (v.z + j.y) * keep)
				w = Vector3(w.x - j.y * 1.5 / R, w.y * 0.7, w.z + j.x * 1.5 / R)
				if v.y < 0.30:
					v.y = 0.0
			else:
				v.y = 0.0
	else:
		var flat := Vector2(v.x, v.z)
		var slip := Vector2(v.x + w.z * R, v.z - w.x * R)
		if slip.length() > 0.3:
			var j := -slip.normalized() * minf(SKID * surface_skid * G * dt, 0.4 * slip.length())
			flat += j
			w = Vector3(w.x - j.y * 1.5 / R, w.y, w.z + j.x * 1.5 / R)
		else:
			var speed := flat.length()
			if speed > 0.0:
				flat *= maxf(0.0, speed - (roll_resistance * surface_roll + AIR * drag(speed) * speed * speed) * dt) / speed
			w = Vector3(flat.y / R, w.y, -flat.x / R)
		w.y *= maxf(0.0, 1.0 - dt / 0.8)
		v = Vector3(flat.x, 0.0, flat.y)
		p += v * dt
	return [p, v, w]

func integrate(dt: float) -> void:
	# Adaptive substeps keep fast flight, low bounces and frame collisions stable at the
	# match's 30 Hz tick without paying for tiny steps on a slowly rolling ball.
	var near_frame := absf(absf(pos.x) - GOAL_X) < 2.0 and absf(pos.z) < POST_Z + 2.0
	var steps := clampi(ceili(vel.length() * dt / 0.22), 1, 8)
	if near_frame:
		steps = maxi(steps, clampi(ceili(vel.length() * dt / 0.07), 1, 12))
	for i in steps:
		var fall := vel.y
		var state := advance(pos, vel, spin, dt / steps)
		pos = state[0]
		vel = state[1]
		spin = state[2]
		if fall < -1.5 and vel.y >= 0.0:
			struck(-fall)
		if near_frame:
			_frame()
	age += dt

func struck(speed: float) -> void:
	impact = speed
	impact_serial += 1

# Posts and bar: the ball bounces off a round tube.
func _frame() -> void:
	for side in [-1.0, 1.0]:
		var line: float = side * GOAL_X
		if absf(pos.x - line) > R + POST:
			continue
		if pos.y < BAR_Y:
			for z in [-POST_Z, POST_Z]:
				var d := Vector2(pos.x - line, pos.z - z)
				if d.length() < R + POST:
					_rebound(Vector3(d.x, 0.0, d.y).normalized(), Vector3(line, pos.y, z))
		if absf(pos.z) <= POST_Z:
			var d := Vector2(pos.x - line, pos.y - BAR_Y)
			if d.length() < R + POST:
				_rebound(Vector3(d.x, d.y, 0.0).normalized(), Vector3(line, BAR_Y, pos.z))

func _rebound(n: Vector3, centre: Vector3) -> void:
	pos = centre + n * (R + POST + 0.002)
	var spin_before := spin
	var hit := rebound(n, 0.72, 0.93)
	if hit > 0.5:
		# Friction at the contact point: a spinning ball kicks off the post or bar.
		var surface_v := spin_before.cross(-n * R)
		var slip := surface_v + vel - n * vel.dot(n)
		var grip := slip.limit_length(0.35 * hit)
		vel -= grip * 0.3
		spin += n.cross(grip) * (0.45 / R)
	if hit > 2.0:
		woodwork = hit

# Positions every 0.1 s for the next `seconds`.
func predict(seconds: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var s := state()
	out.append(pos)
	for i in int(seconds * 10.0):
		for j in 2:
			s = advance(s[0], s[1], s[2], 0.05)
		out.append(s[0])
	return out

# Launch speed of a ground pass that arrives `length` metres away at `arrive` m/s.
func pass_speed(length: float, arrive: float) -> float:
	var v := arrive
	var left := length
	while left > 0.0:
		var step := minf(1.5, left)
		v = sqrt(v * v + 2.0 * (roll_resistance * surface_roll + AIR * drag(v) * v * v) * step)
		left -= step
		if v > 30.0:
			return 30.0
	return v

func solve_ground(to: Vector2, arrive_speed: float) -> Vector3:
	var d := to - ground()
	var speed := pass_speed(d.length(), arrive_speed)
	var dir := d.normalized()
	return Vector3(dir.x * speed, 0.0, dir.y * speed)

# Launch velocity that puts the ball at height `to_y` over `to` after `time`
# seconds, allowing for the air and the spin it is given.
func solve_air(to: Vector2, to_y: float, time: float, w: Vector3 = Vector3.ZERO) -> Vector3:
	var d := (to - ground()) / time
	var v := Vector3(d.x, (to_y - pos.y + 0.5 * G * time * time) / time, d.y)
	var goal := Vector3(to.x, to_y, to.y)
	for attempt in 5:
		var s := [pos, v, w]
		var t := 0.0
		while t < time - 0.0001:
			var h := minf(1.0 / 30.0, time - t)
			s = _fly(s[0], s[1], s[2], h)
			t += h
		v += (goal - (s[0] as Vector3)) / time * 1.15
		v = v.limit_length(38.0)
	return v
