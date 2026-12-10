# Impact of a boot (a moving sphere with an effective mass) on the ball (a rigid sphere with mass,
# a hollow-shell moment of inertia, linear velocity and spin). Pure maths, no nodes.
#
# Normal impulse from the relative velocity, restitution and both masses; tangential impulse
# from the slip at the contact point, limited by Coulomb friction, which also spins the ball.
# Everything is in simulation space: x along the pitch, y up, z across (right-handed).
extends RefCounted

const BALL_MASS := 0.43
const BALL_R := 0.11

# Applies the impact in place. Returns the normal impulse in N*s (0 if the bodies were separating).
#   centre, v_foot: sphere centre and velocity of the boot
#   m_foot: effective striking mass (kg); e: restitution; mu: friction coefficient
static func resolve(ball, centre: Vector3, v_foot: Vector3, m_foot: float, e: float, mu: float) -> float:
	var n: Vector3 = ball.pos - centre
	if n.length_squared() < 0.000001:
		n = Vector3.UP
	n = n.normalized()
	var v_rel: Vector3 = ball.vel - v_foot
	var vn := v_rel.dot(n)
	if vn >= 0.0:
		return 0.0
	var inv := 1.0 / BALL_MASS + 1.0 / maxf(0.05, m_foot)
	var jn := -(1.0 + e) * vn / inv
	var dv := n * (jn / BALL_MASS)
	var dw := Vector3.ZERO
	# Slip of the ball's surface over the boot at the contact point (r from centre, towards the boot).
	var r_c := -n * BALL_R
	var slip: Vector3 = v_rel + ball.spin.cross(r_c)
	slip -= n * slip.dot(n)
	var slip_len := slip.length()
	if slip_len > 0.001 and mu > 0.0:
		var inertia := 0.6666667 * BALL_MASS * BALL_R * BALL_R
		var inv_t := 1.0 / BALL_MASS + BALL_R * BALL_R / inertia + 1.0 / maxf(0.05, m_foot)
		var jt := minf(mu * jn, slip_len / inv_t)
		var j_vec := -slip / slip_len * jt
		dv += j_vec / BALL_MASS
		dw = r_c.cross(j_vec) / inertia
	ball.vel += dv
	ball.spin += dw
	ball.struck(ball.vel.length())
	return jn

# The boot velocity that, through resolve() and with no slip, turns the ball's velocity into `wanted`.
# The boot moves along the line of the change, at the speed the restitution and the masses demand.
# Capped at `max_speed`: a boot can only be swung so fast, so the strongest kicks are limited.
# Returns the boot velocity; `reached` (if given) receives the fraction of the wanted change delivered.
static func boot_velocity(ball_v: Vector3, wanted: Vector3, m_foot: float, e: float, max_speed: float) -> Vector3:
	var dv := wanted - ball_v
	var mag := dv.length()
	if mag < 0.0001:
		return ball_v
	var n := dv / mag
	var vn_needed := -mag * (1.0 + BALL_MASS / maxf(0.05, m_foot)) / (1.0 + e)
	# Boot speed along n; its tangential part matches the ball's, so only the wanted change happens.
	var tangential := ball_v - n * ball_v.dot(n)
	var along := ball_v.dot(n) - vn_needed
	along = minf(along, max_speed)
	return n * along + tangential

# A moving sphere (boot) against the ball during one step: the time (0..1) the surfaces first meet,
# or -1. c0/c1 are the sphere centre at the start and end, b0/b1 the ball centre.
static func sweep(c0: Vector3, c1: Vector3, b0: Vector3, b1: Vector3, radius: float) -> float:
	var r := radius + BALL_R
	var d0 := b0 - c0
	var d1 := b1 - c1
	var m := d1 - d0
	var a := m.dot(m)
	var b := 2.0 * d0.dot(m)
	var c := d0.dot(d0) - r * r
	if c <= 0.0:
		return 0.0
	if a < 0.0000001:
		return -1.0
	var disc := b * b - 4.0 * a * c
	if disc < 0.0:
		return -1.0
	var t := (-b - sqrt(disc)) / (2.0 * a)
	return t if t >= 0.0 and t <= 1.0 else -1.0
