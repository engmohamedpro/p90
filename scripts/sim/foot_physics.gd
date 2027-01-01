# Simulation side of the procedural feet: one LocomotionCore per body, stepped with the match at
# 30 Hz (headless too, no views needed), and every contact between a boot and the ball.
#
# - Kicks and dribbling touches: the AI still decides what it wants (target, pace, spin). The boot is
#   swung into the ball by the core (wind-up, accelerating swing; or an aimed landing for a touch), and
#   the ball takes a real impulse from a boot with a mass and a velocity (FootContact). The boot speed is
#   solved so the AI's intent is met, and capped at what a leg can swing (`max_foot_speed`, `kick_power`).
# - Everything else: boots are swept spheres. A ball that meets a planted or swinging boot is bounced
#   by the same impulse, with restitution, the boot's measured velocity and friction that spins it.
extends RefCounted

const Core := preload("res://scripts/locomotion_core.gd")
const FootContact := preload("res://scripts/foot_contact.gd")
const Ball := preload("res://scripts/sim/ball.gd")

const KICKS := ["pass", "shot", "cross"]
const REFEREE := 22
const LEG_PER_STATURE := 0.44          # hip to ankle, as a share of height (0.795 m for the 1.80 m avatar)

var enabled := false                   # switched on by setup() from data/match.json
var passive_contacts := true           # boots bump a ball that nobody is playing
var touch_surfaces := true             # dribbling touches use the inside / outside of the boot
var restitution := 0.55                # boot against ball
var friction := 0.45                   # passive contacts; spins the ball
var strike_friction := 0.0             # kicks keep the AI's intended direction exactly
var approach_min := 0.6                # m/s; slower meetings are resting contact, not impacts
var cores: Array = []
var stats := {"strikes": 0, "touches": 0, "bumps": 0, "capped": 0}
var _prev := PackedVector3Array()
var _tuning: Dictionary = {}
var _style_enabled := true

func setup(sim, cfg: Dictionary) -> void:
	_tuning = cfg.get("procedural_locomotion", {})
	enabled = bool(_tuning.get("enabled", true))
	passive_contacts = bool(_tuning.get("passive_contacts", true))
	touch_surfaces = bool(_tuning.get("touch_surfaces", true))
	restitution = float(_tuning.get("restitution", restitution))
	friction = float(_tuning.get("friction", friction))
	strike_friction = float(_tuning.get("strike_friction", strike_friction))
	cores.clear()
	var reference := float(cfg.get("anthropometry", {}).get("reference_height_m", 1.82))
	var style: Dictionary = cfg.get("movement_style", {})
	_style_enabled = bool(style.get("enabled", true)) and enabled
	for i in 25:
		var c := Core.new()
		apply_tuning(c, _tuning)
		cores.append(c)
		_size(c, reference * (float(sim.players[i].r.get("height", 1.0)) if i < 22 else 0.99))
		if i < 22:
			_style(c, sim.players[i], style, i)
	_prev.resize(22 * 4)

# ---- per-player movement style (PLAYER_REALISM_PLAN Phase 6) --------------------------
# Bodies already differ (height, mass); this gives each player a movement signature
# built from his build and attributes plus a stable per-player jitter - every knob
# lives in data/match.json movement_style. A tall heavy man lopes: longer stride,
# slower cadence, more bob; a compact agile one takes light quick steps. Deterministic
# per player id, so replays of the same match are identical, and the view renders the
# same core the simulation steps, so what you see is what touched the ball.
func _style(c, p, style: Dictionary, id: int) -> void:
	if not _style_enabled or id >= 22:
		return
	var height := float(p.r.get("height", 1.0))
	var mass := float(p.r.get("mass", 78.0)) / 78.0
	var agility := clampf(float(p.r.get("accel", 4.5)) / 7.0, 0.0, 1.0)
	var build := clampf((height - 1.0) * 6.0 + (mass - 1.0) * 0.6, -1.0, 1.0)
	var j := clampf(float(style.get("jitter_gain", 0.5)), 0.0, 1.0)
	var rnd := RandomNumberGenerator.new()
	rnd.seed = hash("gait-style|%d" % id)
	var j_stride := (rnd.randf() * 2.0 - 1.0) * j
	var j_swing := (rnd.randf() * 2.0 - 1.0) * j
	var j_arm := (rnd.randf() * 2.0 - 1.0) * j
	var j_twist := (rnd.randf() * 2.0 - 1.0) * j
	var j_bob := (rnd.randf() * 2.0 - 1.0) * j
	var j_lean := (rnd.randf() * 2.0 - 1.0) * j
	var stride := 1.0 + (build + j_stride) * float(style.get("stride_gain", 0.06))
	var swing := 1.0 + (build - agility + 0.5 + j_swing) * float(style.get("cadence_gain", 0.05))
	var arm := 1.0 + (j_arm - build * 0.3) * float(style.get("arm_gain", 0.16))
	var twist := 1.0 + j_twist * float(style.get("twist_gain", 0.12))
	var bob := 1.0 + (j_bob + build) * float(style.get("bob_gain", 0.10))
	var lean := 1.0 + (agility - 0.5 + j_lean) * float(style.get("lean_gain", 0.10))
	# Safety: every multiplier stays within 25% of the tuned value the data gave,
	# whatever match.json carries (absolute ceilings here would flatten the style on
	# retuned data - the Phase 6 build tried that and every stride collapsed to one).
	for key in ["stance_base", "land_lead_per_speed", "land_lead_max", "swing_time_slow", "swing_time_fast",
			"swing_time_stop", "arm_swing_amount", "twist_amount", "bob_max", "lean_per_speed"]:
		var tuned: float = float(c.get(key))
		var factor: float = stride if key in ["stance_base", "land_lead_per_speed", "land_lead_max"] else (
				swing if key.begins_with("swing") else (arm if key == "arm_swing_amount" else (
				twist if key == "twist_amount" else (bob if key == "bob_max" else lean))))
		c.set(key, clampf(tuned * factor, tuned * 0.75, tuned * 1.25))
	# CMU curve blend: with gait_ref on, the flat amplitudes above are replaced by
	# measured human baselines, so the same style factors ride on top of the HUMAN
	# values instead (a signature is a deviation from a real human, not from a
	# hand-tuned constant). Same +/-25% safety bound as the legacy fields.
	c.arm_style = clampf(arm, 0.75, 1.25)
	c.twist_style = clampf(twist, 0.75, 1.25)
	c.lean_style = clampf(lean, 0.75, 1.25)


# Leg proportions from stature, the same ones the picture measures from the skeleton.
func _size(c, stature: float) -> void:
	c.leg_length = stature * LEG_PER_STATURE
	c.ankle_height = stature * 0.047
	c.hip_half_width = stature * 0.048
	c.stance_half_width = c.hip_half_width * 1.1

# A substitute is another body.
func refresh_body(sim, p, cfg: Dictionary) -> void:
	if enabled and p.id >= 0 and p.id < 22:
		_size(cores[p.id], float(cfg.get("anthropometry", {}).get("reference_height_m", 1.82)) * float(p.r.get("height", 1.0)))
		_style(cores[p.id], p, cfg.get("movement_style", {}), p.id)
	# Phase 5: the keeper's cores carry the set stance (feet ~75% of leg length apart
	# whenever he is on his feet and slow); the blend itself lives in the core.
	cores[p.id].keeper_set = 1.0 if p.is_gk else 0.0

# Copies every tuning value that the core has (speeds, leg lengths, step logic, kick power...).
static func apply_tuning(core, tuning: Dictionary) -> void:
	for key in tuning:
		if key in ["enabled", "passive_contacts", "restitution", "friction", "strike_friction", "leg_length", "ankle_height", "hip_half_width"]:
			continue
		if key in core:
			core.set(key, tuning[key])

func core_for(id: int):
	return cores[id if id >= 0 else (REFEREE if id == -9 else 23 + (-10 - id))]

# One match step, after players have moved and the ball has been integrated.
func step(sim, dt: float, ball_before: Vector3) -> void:
	if not enabled or cores.is_empty():
		return
	var ball = sim.ball
	for i in 22:
		var c = cores[i]
		var o := i * 4
		_prev[o] = c.sphere_centre(0, 0)
		_prev[o + 1] = c.sphere_centre(0, 1)
		_prev[o + 2] = c.sphere_centre(1, 0)
		_prev[o + 3] = c.sphere_centre(1, 1)
	for i in 25:
		var p = sim.person(i)
		var c = cores[i]
		c.set_ball(ball.pos, ball.vel)
		c.dribbling = i < 22 and ball.owner == p.id and not ball.held and p.action == ""
		c.step(dt, p.pos, p.vel, p.face)
	if passive_contacts and sim.phase == "play" and not ball.held:
		_bumps(sim, dt, ball_before)

# ---- planned contacts --------------------------------------------------------------------------
func _side_foot(sim, p) -> int:
	return 0 if strong_side(sim, p) > 0.0 else 1

# The foot a player plays the ball with: +1 left, -1 right. Everybody uses their strong foot (the
# individual's dominant foot) for carrying, passing and shooting, and only goes to the other boot when
# the ball is well out on that side, further for a player whose weak foot is poor.
func strong_side(sim, p) -> float:
	var left := Vector2(-p.face.y, p.face.x)
	var lat: float = (sim.ball.ground() - p.pos).dot(left)
	var strong := 1.0 if String(p.individual.get("dominant_foot", "right")) == "left" else -1.0
	var weak: float = float(p.technical.get("weak_foot", 0.55))
	var limit: float = lerpf(0.42, 0.24, clampf(weak, 0.0, 1.0))
	if lat * strong < -limit:
		return -strong
	return strong

# Called when a kick action starts: the boot starts its wind-up and arrives at the ball on the clip's
# contact frame, so the timing of the whole body still agrees with the animation metadata.
func begin_kick_action(sim, p, name: String, data: Dictionary) -> void:
	if not enabled or p.id < 0 or p.is_gk:
		return
	var c = cores[p.id]
	var ball = sim.ball
	var foot: int = (0 if float(data.get("foot", 1.0)) < 0.0 else 1) if data.has("foot") else _side_foot(sim, p)
	var to: Vector2 = data.get("point", p.pos + p.face)
	if name == "shot":
		to = sim.goal_of(p.team)
	var dir: Vector2 = to - ball.ground()
	if dir.length_squared() < 0.01:
		dir = p.face
	var hint := 12.0
	var rise := 0.0
	var wind := 0.38
	var surface := 1 if name == "pass" else 0
	var technique := String(data.get("variant", data.get("shot_type", "")))
	match name:
		"shot":
			hint = 20.0
			rise = 0.12
			wind = 0.62
			match technique:
				"placed":
					hint = 14.0
					wind = 0.48
					surface = 1
				"driven", "low", "one_timer":
					hint = 24.0
					wind = 0.68
				"finesse":
					hint = 18.0
					wind = 0.56
					rise = 0.24
				"chip":
					hint = 12.0
					wind = 0.42
					rise = 0.58
				"volley", "half_volley", "first_time":
					hint = 19.0
					wind = 0.55
					rise = 0.2
		"cross":
			hint = 17.0
			rise = 0.38
			wind = 0.5
			match technique:
				"ground_cross", "cutback":
					hint = 13.0
					rise = 0.03
					wind = 0.44
					surface = 1
				"whipped":
					hint = 22.0
					rise = 0.28
					wind = 0.58
				"floated":
					hint = 14.0
					rise = 0.62
					wind = 0.43
		"pass":
			match technique:
				"lofted":
					hint = 17.0
					rise = 0.42
					wind = 0.48
					surface = 0
				"through", "driven":
					hint = 17.0
					wind = 0.5
					surface = 0
				"short", "one_two":
					hint = 11.0
					wind = 0.36
					surface = 1
	c.set_ball(ball.pos, ball.vel)
	# Technique now changes the procedural swing as well as the ball solver:
	# side-foot actions stay compact; laces and aerial deliveries use a longer swing.
	c.begin_kick(foot, dir, hint, p.act_contact, wind, 0.2, rise, surface)

func end_action(p) -> void:
	if enabled and p.id >= 0:
		var c = cores[p.id]
		if c.kick_active() and not c.kick_done:
			c.cancel_kick()

# A dribbling touch is about to happen in `time` seconds: the boot goes to the ball.
# surface 1 = inside of the foot, 2 = outside of the foot (0 = toe, the old look); dir_hint is the
# direction the ball is about to be pushed, so the boot comes at the ball from the side.
func begin_touch(sim, p, time: float, surface: int = 0, dir_hint: Vector2 = Vector2.ZERO) -> void:
	if not enabled or p.is_gk or p.id < 0:
		return
	var c = cores[p.id]
	if c.kick_active():
		return
	c.set_ball(sim.ball.pos, sim.ball.vel)
	var dir: Vector2 = p.vel.normalized() if p.vel.length() > 0.5 else p.face
	if touch_surfaces and surface != 0 and dir_hint.length_squared() > 0.0001:
		dir = dir_hint.normalized()
	else:
		surface = 0
	c.begin_kick(_side_foot(sim, p), dir, 4.0, time, 0.0, 0.12, 0.0, surface)

# The boot meets the ball: returns the velocity the ball actually leaves with.
#   wanted: the velocity the AI asked for. The ball takes a real impulse from the boot.
func strike(sim, p, wanted: Vector3, touch: bool = false) -> Vector3:
	if not enabled or p.id < 0:
		return wanted
	var ball = sim.ball
	var c = cores[p.id]
	var change: Vector3 = wanted - ball.vel
	if change.length() < 0.05:
		return wanted
	var n: Vector3 = change.normalized()
	# The sphere of the boot meets the ball on the far side of the line of the change.
	var centre: Vector3 = ball.pos - n * (Ball.R + c.sphere_radius(1))
	var v_boot: Vector3 = FootContact.boot_velocity(ball.vel, wanted, c.foot_mass, restitution, c.max_foot_speed * c.kick_power)
	var spin_before: Vector3 = ball.spin
	FootContact.resolve(ball, centre, v_boot, c.foot_mass, restitution, strike_friction)
	ball.spin = spin_before                      # callers set the spin they intend (curl, backspin, rolling)
	var got: Vector3 = ball.vel
	if got.distance_to(wanted) > 0.5:
		stats.capped += 1
	stats.touches += 1 if touch else 0
	stats.strikes += 0 if touch else 1
	return got

# ---- unplanned contacts ---------------------------------------------------------------------------
func _bumps(sim, dt: float, ball_before: Vector3) -> void:
	var ball = sim.ball
	if ball.pos.y > 0.6 and ball_before.y > 0.6:
		return
	for i in 22:
		var p = sim.players[i]
		if p.is_gk or p.dismissed or p.touch_cd > 0.0 or ball.owner == i or p.action != "":
			continue
		if p.pos.distance_squared_to(ball.ground()) > 2.25:
			continue
		var c = cores[i]
		for f in 2:
			for k in 2:
				var c1: Vector3 = c.sphere_centre(f, k)
				var c0: Vector3 = _prev[i * 4 + f * 2 + k]
				var t := FootContact.sweep(c0, c1, ball_before, ball.pos, c.sphere_radius(k))
				if t < 0.0:
					continue
				var at_c: Vector3 = c0.lerp(c1, t)
				var at_b: Vector3 = ball_before.lerp(ball.pos, t)
				var n: Vector3 = at_b - at_c
				if n.length_squared() < 0.000001:
					continue
				var v_foot: Vector3 = c.foot_vel[f]
				if (ball.vel - v_foot).dot(n.normalized()) > -approach_min:
					continue
				ball.pos = at_b
				FootContact.resolve(ball, at_c, v_foot, c.foot_mass, restitution, friction)
				ball.pos = at_b + ball.vel * (1.0 - t) * dt
				ball.pos.y = maxf(ball.pos.y, Ball.R)
				if ball.owner >= 0:
					ball.owner = -1
					ball.held = false
				sim._after_touch(p)
				stats.bumps += 1
				return
