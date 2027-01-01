# ActionPoses: procedural poses for every action the simulation can start. There are no recorded clips:
# each generator turns the action's timing (seconds since it started, the contact time, its length),
# the real ball position and the sim's numbers (jump height, foot, variant, dive reach) into TARGETS for
# the PoseRig, whose springs give the poses mass and continuity.
#
# Frame: metres, (forward, up, left) from the ground under the character. `k` scales every length to the
# body (1.0 = a body whose standing pelvis is 0.9 m high). Arm / leg index 0 = left, 1 = right.
# Jumps and dives are ballistic: the hips follow a parabola whose apex is the contact time.
# Falling to the ground is NOT handled here: see ragdoll_body.gd.
extends RefCounted

const Rig := preload("res://scripts/pose_rig.gd")

var rig                                  # PoseRig
var k := 1.0
var _b := Vector3.ZERO                   # the ball in the body frame
var _clock := 0.0
var alert := 0.0                         # set by the view: how ready-for-action the player is, 0..1
var keeper := false
var yaw0 := 0.0                          # heading the body lay in when the ragdoll ended; the get-up turns it back to 0

func _init(p_rig) -> void:
	rig = p_rig

# s: the view's state dictionary (see PlayerView.advance). `core`: the gait core (kick state), may be null.
func generate(s: Dictionary, action: String, t: float, length: float, contact: float, core, clock: float, run: float) -> void:
	_clock = clock
	k = clampf(rig.stand_h / 0.9, 0.7, 1.3)
	_b = rig.to_frame(s.ball)
	rig.clear_targets()
	var side: float = -1.0 if float(s.get("act_foot", 1.0)) < 0.0 else 1.0      # -1 left boot, +1 right boot
	var variant: String = String(s.get("act_variant", ""))
	match action:
		"":
			_stance(s, run)
			_touch_react(core, run)
		"pass", "shot", "cross", "fake_shot":
			_kick(action, side, t, contact, core != null and core.kick_active())
		"corner_runup":
			_corner_runup(t, length)
		"ref_signal":
			_referee_signal(variant, t, length)
		"flag_signal":
			_flag_signal(variant, float(s.get("act_lat", 0.0)), t)
		"punt":
			_punt(t, contact, length)
		"header":
			_header(variant, float(s.get("act_jump", 0.25)), t, contact, length, side)
		"tackle":
			_tackle(variant, side, t, contact, length)
		"slide":
			_slide(variant, side, t, contact, length)
		"control", "chest":
			_receive(action, variant, side, t, contact, length)
		"stepover_l", "stepover_r", "feint_l", "feint_r", "dragback":
			_skill(action, t, contact, length)
		"stumble_l", "stumble_r", "stumble_fwd", "stumble_back":
			_stumble(action, t, length)
		"cut_l", "cut_r", "stop":
			_stance(s, run)
			_touch_react(core, run)
		"gk_catch", "gk_scoop", "gk_jump", "gk_punch":
			_gk_claim(action, s, t, contact, length)
		"gk_dive_low_l", "gk_dive_low_r", "gk_dive_high_l", "gk_dive_high_r":
			_gk_dive(action, s, t, contact, length)
		"gk_throw":
			_gk_throw(t, contact, length)
		"throw_in":
			_throw_in(t, contact, length)
		"throw_hold":
			_throw_hold()
		"getup", "getup_back":
			_getup(action == "getup_back", s, t, length)
		"cheer":
			_celebrate(int(s.get("celebrate_style", 0)), float(s.get("celebrate_phase", 0.0)))
		_:
			push_error("ActionPoses: unsupported action '%s'; refusing to substitute a standing pose." % action)
			rig.clear_targets()
			return

# ---- helpers ---------------------------------------------------------------------------------------------------
func free_lat(free: int) -> float:
	return 1.0 if free == 0 else -1.0

func _ramp(t: float, a: float, b: float) -> float:
	return smoothstep(a, b, t)

# 0 -> 1 -> 0 parabola over [t0, t1]: a ballistic hop. Zero outside.
func _hop(t: float, t0: float, t1: float) -> float:
	if t <= t0 or t >= t1:
		return 0.0
	var u := (t - t0) / (t1 - t0)
	return 4.0 * u * (1.0 - u)

# A leg's foot hanging from the pelvis at (lift, side offset) with the body pitched and rolled:
# the pelvis-local foot position is rotated the way PoseRig rotates the pelvis (pitch, then roll).
func _hang(i: int, h: float, off: float, pitch: float, roll: float, spread: float, fwd: float, bend: float, planted: bool = false) -> void:
	var lat := (1.0 if i == 0 else -1.0) * spread
	var down := -(0.86 * k) * (1.0 - bend)
	var f := fwd
	var u := down
	var f2 := f * cos(pitch) + u * sin(pitch)
	var u2 := -f * sin(pitch) + u * cos(pitch)
	var l2 := lat * cos(roll) + u2 * sin(roll)
	var u3 := -lat * sin(roll) + u2 * cos(roll)
	var sole := maxf(0.0, h + u3 - 0.09 * k)
	rig.foot(i, f2, sole, off + l2, 1.0, 0.0, planted)

# ---- standing, ready, carrying, running ------------------------------------------------------------------------
func _stance(s: Dictionary, run: float) -> void:
	var idle := 1.0 - run
	rig.body(-0.05 * k * alert * idle, 0.0, 0.0, 0.0, 0.0, 0.0)
	rig.trunk(0.10 * alert * idle, 0.0, 0.0)
	if bool(s.get("holding", false)):
		# Both hands round the ball at the chest.
		var pop := 0.5 + 0.5 * sin(_clock * 1.7)
		rig.hand(0, 0.36 * k, 1.22 * k, 0.12 * k, 1.0)
		rig.hand(1, 0.36 * k, 1.22 * k, -0.12 * k, 1.0)
		rig.trunk(0.06, 0.0, 0.0)
		return
	if alert > 0.05 and run < 0.7:
		# Goalkeeper set: low centre of gravity, weight slightly forward, hands
		# separated and visible, with tiny non-looping-in-place readiness shifts.
		var a := alert * idle
		if keeper:
			# The low goalkeeper set is a stationary readiness pose. Fade it out
			# with actual movement speed; the normalized run blend stays near zero
			# throughout a walk and must not keep the keeper crouched while moving.
			var movement_speed: float = Vector2(s.get("velocity", Vector2.ZERO)).length()
			var set_weight := a * (1.0 - smoothstep(0.35, 1.5, movement_speed))
			var sway := sin(_clock * 2.7) * 0.035 * set_weight
			var bounce := (0.5 + 0.5 * sin(_clock * 5.4)) * 0.018 * set_weight
			rig.body(-0.12 * k * set_weight + bounce, 0.0, sway, 0.035 * set_weight, sin(_clock * 2.7) * 0.025 * set_weight, 0.0)
			rig.trunk(0.18 * set_weight, 0.0, 0.0, 0.04 * set_weight)
			rig.hand(0, 0.34 * k, 1.12 * k, 0.43 * k, set_weight)
			rig.hand(1, 0.34 * k, 1.12 * k, -0.43 * k, set_weight)
			rig.foot(0, -0.025 * k, 0.0, 0.14 * k, set_weight, 0.02)
			rig.foot(1, -0.025 * k, 0.0, -0.14 * k, set_weight, 0.02)
		else:
			# Outfield players keep a narrower ready position.
			var wide := 0.26
			rig.hand(0, 0.30 * k, 1.02 * k, wide * k, a * 0.9)
			rig.hand(1, 0.30 * k, 1.02 * k, -wide * k, a * 0.9)
	if bool(s.get("despair", 0.0) > 0.0) and run < 0.4:
		rig.hand(0, 0.12 * k, 1.70 * k, 0.10 * k, 1.0)
		rig.hand(1, 0.12 * k, 1.70 * k, -0.10 * k, 1.0)
		rig.trunk(0.14, 0.0, 0.0, 0.35, 0.0)


# A dribbling touch moves the whole body: the trunk and head dip over the ball as the boot reaches for it, the hips
# roll toward the touching side, the far arm goes out for balance, and it all settles after the contact.
func _touch_react(core, run: float) -> void:
	if core == null or core.kick_foot < 0:
		return
	var i: int = core.kick_foot
	var lat := 1.0 if i == 0 else -1.0                 # + the player's left
	var reach := clampf(core.kick_t / maxf(0.03, core.kick_contact_t), 0.0, 1.0)
	var a := smoothstep(0.0, 1.0, reach)
	if core.kick_done:
		a *= 1.0 - smoothstep(0.0, 0.22, core.kick_t - core.kick_contact_t)
	var pace := 0.55 + 0.45 * run
	rig.tgt[Rig.CH_LIFT] += -0.025 * k * a * pace
	rig.tgt[Rig.CH_ROLL] += lat * 0.05 * a * pace
	rig.tgt[Rig.CH_YAW] += lat * 0.06 * a * pace
	rig.tgt[Rig.CH_SPITCH] += 0.09 * a * pace
	rig.tgt[Rig.CH_SROLL] += -lat * 0.06 * a * pace
	rig.tgt[Rig.CH_SYAW] += -lat * 0.10 * a * pace
	rig.tgt[Rig.CH_HPITCH] += 0.22 * a
	var far := 1 - i
	var out := (-lat) * (0.50 + 0.12 * a) * k
	if run < 0.5:
		rig.hand(far, 0.10 * k, 1.08 * k, out, 0.55 * a)

# ---- kicking (legs come from the gait core's wind-up and swing; this is the rest of the body) ------------------
func _corner_runup(t: float, length: float) -> void:
	# The restart taker starts several strides behind the ball. The sim moves the root;
	# the gait core supplies alternating foot plants while the shoulders counter-rotate.
	var u := clampf(t / maxf(0.05, length), 0.0, 1.0)
	var drive := smoothstep(0.0, 0.42, u)
	var settle := 1.0 - smoothstep(0.72, 1.0, u)
	var stride := sin(t * 10.5) * drive
	rig.body(-0.045 * k * drive, 0.0, 0.0, 0.08 * drive, 0.0, 0.0)
	rig.trunk(0.12 * drive, 0.0, -0.10 * stride, 0.05 * settle)
	rig.hand(0, 0.08 * k + 0.13 * stride, 1.08 * k, 0.42 * k, drive)
	rig.hand(1, 0.08 * k - 0.13 * stride, 1.08 * k, -0.42 * k, drive)

func _kick(action: String, side: float, t: float, c: float, core_leg: bool) -> void:
	var kicking := 1 if side > 0.0 else 0
	var free := 1 - kicking
	var lat_free := 1.0 if free == 0 else -1.0
	var wind := _ramp(t, 0.02, c * 0.82) * (1.0 - _ramp(t, c * 0.9, c + 0.035))
	var strike := _ramp(t, c * 0.78, c + 0.035)
	var follow := _ramp(t, c + 0.015, c + 0.34) * (1.0 - _ramp(t, c + 0.34, c + 0.62))
	var power := 1.0 if action == "shot" else (0.86 if action == "cross" else 0.58)
	var is_shot := action == "shot"
	var is_cross := action == "cross"
	# Wind-up loads the hip and opposite shoulder. Contact releases the pelvis first,
	# then the trunk; the free arm opens to counterbalance the swinging leg.
	var coil := 0.18 if is_shot else (0.15 if is_cross else 0.09)
	var release := 0.28 if is_shot else (0.23 if is_cross else 0.13)
	var lean := 0.10 if is_shot else (0.08 if is_cross else 0.035)
	var arm_open := 0.58 if is_shot else (0.72 if is_cross else 0.42)
	var body_yaw := side * (-coil * wind + release * strike + 0.08 * follow)
	var trunk_yaw := side * (-0.42 * wind + 0.58 * strike + 0.30 * follow)
	var load := wind * (1.0 - strike)
	var finish := follow
	rig.body(-0.045 * k * load - 0.025 * k * finish, 0.0, 0.0,
		-lean * load + 0.055 * finish, 0.10 * free_lat(free) * load,
		body_yaw * power)
	rig.trunk(0.08 * load + (0.12 if is_shot else 0.08) * strike + 0.18 * finish,
		-0.12 * side * load + 0.06 * side * finish, trunk_yaw * power,
		0.05 * finish, -0.08 * side * strike)
	# Both arms participate: the non-kicking arm opens wide; the kicking-side arm
	# bends across the body during the strike, then trails naturally through.
	var arm_blend := clampf(load + strike + finish, 0.0, 1.0)
	rig.hand(free, 0.08 * k + 0.10 * strike, 1.16 * k + 0.05 * strike,
		lat_free * arm_open * k * (0.65 + 0.35 * load), arm_blend)
	rig.hand(kicking, -0.12 * k + 0.12 * finish, 1.08 * k,
		-lat_free * (0.22 + 0.12 * strike) * k, arm_blend * 0.82)
	if not core_leg:
		_swing_leg(kicking, side, t, c, power)

# Fallback boot swing (fake shot, keeper punt, or a core that is not stepped): back, accelerate, through.
# The lateral ball chase is clamped: a side-foot swing stays compact even when the ball sits wide of the
# body — sweeping the boot a metre sideways while the torso faces forward is the "not facing its motion"
# artifact the integration test flags. Real ball contact is owned by the gait core, not this fallback.
func _swing_leg(i: int, side: float, t: float, c: float, power: float) -> void:
	var lat := (1.0 if i == 0 else -1.0) * 0.10 * k
	var reach := clampf(_b.z, -0.34 * k, 0.34 * k)
	var back := _ramp(t, 0.0, c * 0.75)
	var through := _ramp(t, c * 0.72, c)
	var out := _ramp(t, c, c + 0.3)
	var f: float = lerpf(-0.45 * k * back, clampf(_b.x, -0.2 * k, 1.2 * k) - 0.05, through)
	f = lerpf(f, 0.85 * k * power, out)
	var u: float = lerpf(0.30 * k * back, maxf(0.06, _b.y - 0.02), through)
	u = lerpf(u, 0.75 * k * power, out)
	rig.foot(i, f, u, lat + (reach - lat) * through, clampf(back + through, 0.0, 1.0) * (1.0 - _ramp(t, c + 0.45, c + 0.7)), 0.0)

# Keeper punt: the ball is dropped from both hands and met on the volley.
func _punt(t: float, c: float, length: float) -> void:
	var drop := _ramp(t, c * 0.45, c)
	var hold := 1.0 - _ramp(t, c * 0.55, c * 0.9)
	rig.hand(0, 0.38 * k, lerpf(1.30, 0.75, drop) * k, 0.14 * k, hold + 0.3)
	rig.hand(1, 0.38 * k, lerpf(1.30, 0.75, drop) * k, -0.14 * k, hold + 0.3)
	rig.trunk(0.08 + 0.12 * _ramp(t, c, c + 0.15), 0.0, 0.0)
	# Plant the support foot before the drop and let the kicking leg follow through.
	var plant := _ramp(t, 0.0, c * 0.32) * (1.0 - _ramp(t, c + 0.18, c + 0.48))
	rig.foot(0, 0.04 * k, 0.0, 0.12 * k, plant, 0.0, true)
	_swing_leg(1, 1.0, t, c, 1.15)

# ---- aerial: header --------------------------------------------------------------------------------------------
func _header(variant: String, jump: float, t: float, c: float, length: float, side: float) -> void:
	var j := clampf(jump, 0.10, 0.60) * k
	var crouch := _ramp(t, 0.0, c * 0.35) * (1.0 - _ramp(t, c * 0.35, c * 0.5))
	var air := _hop(t, c * 0.45, c * 1.55)
	var windup := _ramp(t, c * 0.35, c * 0.9) * (1.0 - _ramp(t, c * 0.9, c + 0.03))
	var snap := _ramp(t, c * 0.9, c + 0.05) * (1.0 - _ramp(t, c + 0.15, c + 0.45))
	var diving := variant == "diving"
	var h := j * air - 0.10 * k * crouch
	var pitch := 0.0
	if diving:
		pitch = 1.15 * _ramp(t, c * 0.4, c + 0.05) * (1.0 - _ramp(t, c + 0.2, c + 0.5))
		rig.hand(0, 0.55 * k, 1.35 * k - 0.25 * k * air, 0.20 * k, 0.9 * air)
		rig.hand(1, 0.55 * k, 1.35 * k - 0.25 * k * air, -0.20 * k, 0.9 * air)
	else:
		# Arms out for balance, flung back with the head.
		rig.hand(0, -0.05 * k, 1.28 * k, 0.46 * k, 0.85 * air)
		rig.hand(1, -0.05 * k, 1.28 * k, -0.46 * k, 0.85 * air)
	rig.body(h, 0.0, 0.0, pitch, 0.0, 0.0)
	var arch := -0.34 * windup + 0.55 * snap
	if variant == "down":
		arch = -0.10 * windup + 0.35 * snap
	rig.trunk(arch, 0.0, (0.25 * snap * side) if variant == "glance" else 0.0, 0.35 * snap, 0.3 * snap * side if variant == "glance" else 0.0)
	# In the air the legs leave the grass: knees tuck, one leg a little ahead.
	var fly := clampf(air * 4.0, 0.0, 1.0)
	for i in 2:
		var sgn := 1.0 if i == 0 else -1.0
		rig.foot(i, (-0.10 + 0.12 * sgn * side) * k, maxf(0.0, h + 0.15 * k), sgn * 0.12 * k, fly, 0.25 * fly)

# ---- duels -------------------------------------------------------------------------------------------------------
func _tackle(variant: String, side: float, t: float, c: float, length: float) -> void:
	var leg := 1 if side > 0.0 else 0
	var other := 1 - leg
	var lat := 1.0 if leg == 0 else -1.0
	var reach := _ramp(t, 0.04, c) * (1.0 - _ramp(t, c + 0.1, c + 0.38))
	var lunge := 1.0 if variant == "lunge" else (0.55 if variant == "block" else 0.7)
	var tx := clampf(_b.x, 0.35 * k, 1.1 * k)
	var tz := clampf(_b.z, -0.4 * k, 0.4 * k)
	rig.body(-(0.07 + 0.12 * lunge) * k * reach, 0.10 * k * reach * lunge, 0.0, 0.30 * reach * lunge, 0.0, 0.0)
	rig.trunk(0.12 * reach, 0.0, 0.0, 0.12 * reach)
	rig.foot(leg, tx, 0.10 * k, tz + lat * 0.05 * k, reach, 0.0)
	# Hands out to the sides for balance, or up for a block.
	var out := 0.42 if variant != "block" else 0.28
	rig.hand(0, 0.20 * k, 0.95 * k, out * k, 0.8 * reach)
	rig.hand(1, 0.20 * k, 0.95 * k, -out * k, 0.8 * reach)
	# The standing boot is planted beside the ball while the other leg goes through.
	rig.foot(other, 0.0, 0.0, -lat * 0.2 * k, reach, 0.0, true)

# Feet-first slide: the sim carries the root along the ground; the body goes down, leans back on a hand,
# the tackling leg reaches along the grass, the other is folded under, then he gets up.
func _slide(variant: String, side: float, t: float, c: float, length: float) -> void:
	var leg := 1 if side > 0.0 else 0
	var other := 1 - leg
	var lat := 1.0 if leg == 0 else -1.0
	var down := _ramp(t, 0.0, c)
	var up := _ramp(t, length - 0.75, length - 0.1)
	var d := down * (1.0 - up)
	var hook := variant == "hook"
	var h := lerpf(0.9 * k, 0.24 * k, d)
	var pitch := -1.05 * d                                 # leaning back
	var roll := lat * (0.5 if hook else 0.25) * d
	rig.body(h - 0.9 * k, -0.15 * k * d, 0.0, pitch, roll, 0.0)
	rig.trunk(0.25 * d, 0.0, 0.0, 0.35 * d, 0.0)
	rig.foot(leg, 0.95 * k * d + 0.1, 0.11 * k * (1.0 - 0.5 * d) + 0.02, lat * 0.12 * k, d, -0.2)
	rig.foot(other, 0.10 * k, 0.24 * k * d + 0.02, -lat * (0.30 * k) * d, d, 0.0)
	# One hand drags on the ground behind, the other is up for balance.
	rig.hand(other, -0.30 * k, 0.12 * k + 0.05, -lat * 0.40 * k, d)
	rig.hand(leg, 0.30 * k, 0.95 * k, lat * 0.55 * k, d)

# ---- receiving --------------------------------------------------------------------------------------------------
func _receive(action: String, variant: String, side: float, t: float, c: float, length: float) -> void:
	var active := _ramp(t, 0.0, maxf(0.05, c)) * (1.0 - _ramp(t, c + 0.08, c + 0.36))
	if action == "chest" or variant in ["chest", "chest_turn", "chest_cushion"]:
		var wide := 0.45
		rig.body(-0.10 * k * active, -0.03 * k * active, 0.0, -0.05 * active, 0.0, 0.0)
		rig.trunk(-0.34 * active, 0.0, 0.0, 0.25 * active, 0.0)
		rig.hand(0, 0.05 * k, 1.28 * k, wide * k, 0.9 * active)
		rig.hand(1, 0.05 * k, 1.28 * k, -wide * k, 0.9 * active)
		return
	var foot := 1 if side > 0.0 else 0
	var lat := 1.0 if foot == 0 else -1.0
	# The boot goes to the ball and gives with it: it meets it, then draws back a hand's breadth.
	var meet := _ramp(t, 0.0, c)
	var give := _ramp(t, c, c + 0.12)
	var fx: float = lerpf(0.25 * k, _b.x, meet) - 0.12 * k * give
	var fu := maxf(0.05 * k, lerpf(0.20 * k, _b.y - 0.02, meet))
	rig.foot(foot, fx, fu, lerpf(lat * 0.12 * k, _b.z, meet), active, 0.0)
	rig.body(-0.09 * k * active, 0.0, 0.0, 0.08 * active, lat * 0.05 * active, lat * 0.10 * active)
	rig.trunk(0.14 * active, -lat * 0.06 * active, -lat * 0.12 * active, 0.3 * active)
	rig.hand(1 - foot, 0.05 * k, 1.05 * k, -lat * 0.55 * k, 0.8 * active)
	rig.hand(foot, 0.05 * k, 1.00 * k, lat * 0.35 * k, 0.5 * active)

# ---- skills ------------------------------------------------------------------------------------------------------
func _skill(action: String, t: float, c: float, length: float) -> void:
	var sgn := -1.0 if action.ends_with("_r") else 1.0                # + the player's left
	var active := _ramp(t, 0.0, c * 0.5) * (1.0 - _ramp(t, c + 0.1, length))
	var over := _ramp(t, c * 0.3, c * 0.9)
	if action.begins_with("stepover"):
		var foot := 1 if sgn < 0.0 else 0
		var lat := 1.0 if foot == 0 else -1.0
		# The boot circles the ball from one side to the other without touching it.
		var u := clampf(t / maxf(0.1, c * 1.8), 0.0, 1.0)
		var arc := sin(u * PI)
		rig.foot(foot, _b.x + 0.04, _b.y + 0.20 * k * arc + 0.03, lerpf(lat * 0.20 * k, -lat * 0.25 * k, u) + _b.z * 0.2, active, 0.0)
		rig.body(-0.03 * k * active, 0.0, lat * 0.04 * k * (1.0 - u) , 0.08 * active, lat * 0.12 * (1.0 - u) * active, 0.0)
		rig.trunk(0.10 * active, lat * 0.1 * u, 0.0)
		rig.hand(0, 0.10 * k, 1.05 * k, 0.55 * k, active * 0.8)
		rig.hand(1, 0.10 * k, 1.05 * k, -0.55 * k, active * 0.8)
	elif action.begins_with("feint"):
		# Weight dropped to one side, shoulder dips, boots stay near the ball: the defender goes the wrong way.
		var shift := sin(clampf(t / maxf(0.1, length * 0.8), 0.0, 1.0) * PI)
		rig.body(-0.05 * k * shift, 0.0, sgn * 0.14 * k * shift, 0.10 * shift, sgn * 0.20 * shift, 0.0)
		rig.trunk(0.10 * shift, sgn * 0.14 * shift, -sgn * 0.3 * shift, 0.0, sgn * 0.25 * shift)
		rig.hand(0, 0.15 * k, 1.05 * k, (0.5 + 0.2 * sgn * shift) * k, 0.7 * shift)
		rig.hand(1, 0.15 * k, 1.05 * k, -(0.5 - 0.2 * sgn * shift) * k, 0.7 * shift)
	else:
		# Dragback: the sole comes down on top of the ball and rolls it back under the body.
		var back := _ramp(t, 0.04, c + 0.06)
		var foot := 1 if _b.z < 0.0 else 0
		rig.foot(foot, lerpf(_b.x + 0.02, -0.05 * k, back), _b.y + 0.07 * k * (1.0 - back) + 0.05, lerpf(_b.z, 0.0, back) , active, -0.35 * (1.0 - back))
		rig.body(-0.06 * k * active, -0.05 * k * back, 0.0, 0.14 * active, 0.0, 0.0)
		rig.trunk(0.18 * active, 0.0, 0.0, 0.3 * active)
		rig.hand(0, 0.10 * k, 1.05 * k, 0.5 * k, active * 0.8)
		rig.hand(1, 0.10 * k, 1.05 * k, -0.5 * k, active * 0.8)

func _stumble(action: String, t: float, length: float) -> void:
	var u := clampf(t / maxf(0.1, length), 0.0, 1.0)
	var lurch := sin(u * PI) * (1.0 - 0.4 * u)
	var dir := 1.0
	var roll := 0.0
	if action == "stumble_back":
		dir = -1.0
	elif action == "stumble_l":
		roll = 0.3
	elif action == "stumble_r":
		roll = -0.3
	var flail := sin(u * 11.0) * 0.12
	rig.body(-0.10 * k * lurch, 0.05 * k * dir * lurch, 0.0, 0.30 * dir * lurch, roll * lurch, 0.0)
	rig.trunk(0.15 * dir * lurch, 0.0, 0.0, 0.0)
	rig.hand(0, (0.10 + flail) * k, (1.25 + 0.2 * lurch) * k, 0.75 * k, lurch)
	rig.hand(1, (0.10 - flail) * k, (1.25 + 0.2 * lurch) * k, -0.75 * k, lurch)

# ---- assistant referee: the flag arm (right hand holds the flag). t = seconds since the signal began ---------------
func _flag_signal(variant: String, lat: float, t: float) -> void:
	var w := smoothstep(0.0, 0.3, t)
	rig.body(0.0, 0.0, 0.0, 0.01 * w, 0.0, 0.0)
	rig.trunk(0.01 * w, 0.0, 0.0, 0.0)
	rig.hand(0, 0.0, 1.0 * k, 0.17 * k, 0.0)                    # left hand rests at the side
	match variant:
		"flag_up":                                               # straight overhead
			rig.hand(1, 0.03 * k, 2.10 * k, -0.14 * k, w)
		"off_far":                                               # offside far from him: up and out, 45 degrees
			rig.hand(1, 0.55 * k, 1.95 * k, -0.18 * k, w)
		"off_mid":                                               # level: horizontal, straight at the pitch
			rig.hand(1, 0.78 * k, 1.42 * k, -0.15 * k, w)
		"off_near":                                              # near him: down 45 degrees
			rig.hand(1, 0.62 * k, 0.95 * k, -0.15 * k, w)
		"flag_goalkick":                                         # horizontal, at the six-yard box
			rig.hand(1, 0.80 * k, 1.40 * k, -0.12 * k, w)
		"flag_corner":                                           # 45 degrees down toward the corner arc
			rig.hand(1, 0.60 * k, 0.98 * k, -0.10 * k, w)
		"flag_throw":                                            # along the touchline the way the attack goes
			var side := signf(lat) if lat != 0.0 else 1.0
			rig.hand(1, 0.22 * k, 1.50 * k, 0.72 * k * side, w)
		_:
			rig.hand(1, 0.0, 1.0 * k, -0.17 * k, 0.0)

# ---- referee: compact, recognisable signals (not exaggerated theatrical gestures) -----------------------------
func _referee_signal(variant: String, t: float, length: float) -> void:
	var u := clampf(t / maxf(0.1, length), 0.0, 1.0)
	var weight := smoothstep(0.0, 0.16, u) * (1.0 - smoothstep(0.82, 1.0, u))
	rig.body(0.0, 0.0, 0.0, 0.015 * weight, 0.0, 0.0)
	rig.trunk(0.015 * weight, 0.0, 0.0, 0.0)
	match variant:
		"whistle_forward", "whistle_back", "whistle_left", "whistle_right":
			# Whistle hand at the mouth; the free arm points along the awarded direction.
			var forward := 0.0
			var lateral := 0.0
			match variant:
				"whistle_forward": forward = 0.86
				"whistle_back": forward = -0.86
				"whistle_left": lateral = 0.86
				"whistle_right": lateral = -0.86
			rig.hand(1, 0.16 * k, 1.52 * k, -0.13 * k, weight)
			rig.hand(0, forward * k, 1.28 * k, lateral * k, weight)
		"advantage":
			# Both arms sweep forward and slightly up, held briefly.
			rig.hand(0, 0.22 * k, 1.30 * k, 0.52 * k, weight)
			rig.hand(1, 0.22 * k, 1.30 * k, -0.52 * k, weight)
		"yellow", "red":
			# Card is raised clearly above the head; the free arm remains down.
			rig.hand(1, 0.02 * k, 2.02 * k, -0.12 * k, weight)
			rig.hand(0, 0.0, 1.00 * k, 0.20 * k, weight * 0.18)
		"goal":
			# Points toward the centre circle after a goal.
			rig.hand(0, 0.86 * k, 1.28 * k, 0.0, weight)
			rig.hand(1, 0.0, 1.00 * k, -0.16 * k, weight * 0.18)
		"indirect":
			# IFAB indirect-free-kick signal: arm held vertically overhead.
			rig.hand(1, 0.0, 2.08 * k, -0.10 * k, weight)
			rig.hand(0, 0.0, 1.00 * k, 0.16 * k, weight * 0.18)
		_:
			rig.hand(0, 0.0, 1.0 * k, 0.0, 0.0)
			rig.hand(1, 0.0, 1.0 * k, 0.0, 0.0)

# ---- goalkeeper ---------------------------------------------------------------------------------------------------
# Catching, scooping, jumping for a high ball, punching. The hands go to the real ball point (`ik_point`),
# the body rises and falls ballistically with the ball's height, the grip is drawn into the chest after contact.
func _gk_claim(action: String, s: Dictionary, t: float, c: float, length: float) -> void:
	var p: Vector3 = rig.to_frame(s.get("ik_point", s.ball))
	var reach := _ramp(t, 0.0, c)
	var hold := _ramp(t, c, c + 0.18)
	var settle := _ramp(t, c + 0.18, length)
	var tx: float = lerpf(0.35 * k, p.x - 0.09, reach)
	var ty: float = lerpf(1.1 * k, p.y, reach)
	var tz: float = p.z
	# Hands finish at the chest once the ball is in them.
	tx = lerpf(tx, 0.34 * k, hold)
	ty = lerpf(ty, 1.20 * k, hold)
	tz = lerpf(tz, 0.0, hold)
	var gap := 0.10 * k * (1.0 - hold)
	var w := 1.0 - 0.2 * settle
	var lift := 0.0
	var pitch := 0.0
	if action == "gk_jump" or action == "gk_punch":
		var up := clampf((p.y - 1.9 * k) / (0.9 * k), 0.0, 1.0) + 0.25
		lift = 0.45 * k * up * _hop(t, c * 0.2, c * 1.75)
		pitch = -0.15 * _hop(t, c * 0.2, c * 1.75)
		for i in 2:
			rig.foot(i, (-0.12 + 0.14 * (1.0 if i == 0 else -1.0)) * k, maxf(0.0, lift * 0.95), (1.0 if i == 0 else -1.0) * 0.12 * k, _ramp(lift, 0.02, 0.1), 0.3)
	elif action == "gk_scoop":
		var low := _ramp(t, 0.0, c) * (1.0 - _ramp(t, c + 0.15, length))
		lift = -0.32 * k * low
		pitch = 0.75 * low
	else:
		lift = -0.04 * k * reach * (1.0 - hold)
		pitch = 0.08 * reach
	rig.body(lift, 0.0, 0.0, pitch, 0.0, 0.0)
	rig.trunk(0.08, 0.0, 0.0, 0.2 * reach)
	if action == "gk_punch":
		rig.hand(0, tx, ty, tz + gap, w)
		rig.hand(1, tx, ty, tz - gap, w)
	else:
		rig.hand(0, tx, ty, tz + gap, w)
		rig.hand(1, tx, ty, tz - gap, w)

# A diving save. The sim moves the root to the point where the dive would be if the keeper only stretched
# his body; the pose supplies the rest: crouch and push, roll into the air towards the ball, hands at the
# ball, land on the side, slide, then get back to his feet.
func _gk_dive(action: String, s: Dictionary, t: float, c: float, length: float) -> void:
	var sg := 1.0 if action.ends_with("_l") else -1.0           # + = dive to his left
	var high := action.begins_with("gk_dive_high")
	var p: Vector3 = rig.to_frame(s.get("ik_point", s.ball))
	var load_ := _ramp(t, 0.0, c * 0.45)
	var fly := _ramp(t, c * 0.35, c)
	var land := _ramp(t, c, c + 0.35)
	# Long lateral extensions spend longer on the ground; compact saves recover sooner.
	var recovery_start := length - lerpf(0.58, 0.92, clampf(absf(p.z) / 1.8, 0.0, 1.0))
	var rise := _ramp(t, recovery_start, length - 0.05)
	var flat := fly * (1.0 - rise)
	var ground := land * (1.0 - rise)
	var roll := sg * (1.25 * fly + 0.3 * land) * (1.0 - rise)
	var lift := -0.14 * k * load_ * (1.0 - fly)
	var arc := _hop(t, c * 0.35, c + 0.35)
	lift += (0.40 if high else 0.10) * k * arc
	var h := 0.9 * k + lift
	h = lerpf(h, 0.24 * k, ground)
	var off := sg * clampf(absf(p.z) - 0.8 * k, 0.0, 0.9 * k) * flat
	rig.body(h - 0.9 * k, 0.0, off, -0.10 * fly + 0.0, roll, 0.0)
	rig.trunk(0.10 * load_ * (1.0 - fly), -sg * 0.25 * fly, 0.0, 0.2 * flat, sg * 0.4 * flat)
	# Hands to the ball point: both for a catch, the far one trailing.
	var near := 0 if sg > 0.0 else 1
	var far := 1 - near
	var reach_x: float = clampf(p.x, 0.1 * k, 0.9 * k)
	var reach_y: float = clampf(p.y, 0.1, 2.2 * k)
	var reach_z: float = clampf(p.z, -1.8 * k, 1.8 * k)
	var hand_w := fly * (1.0 - rise * 1.0)
	rig.hand(near, reach_x, reach_y, reach_z, hand_w)
	rig.hand(far, reach_x, reach_y, reach_z - sg * 0.12 * k, hand_w * 0.9)
	# Legs trail the body, then lie along the ground.
	var bend := 0.25 * fly
	_hang(0, h, off, -0.10 * fly, roll, 0.10 * k, -0.10 * k * flat, bend)
	_hang(1, h, off, -0.10 * fly, roll, 0.10 * k, 0.10 * k * flat, bend + 0.15 * fly)
	# Phase 5 (PLAYER_REALISM_PLAN): the drive is the FAR leg - he steps toward the
	# ball with the near foot, then pushes off the far one; the near foot yields into
	# the flight. The old version pushed off the near-side leg.
	var near_leg := 0 if sg > 0.0 else 1
	var far_leg := 1 - near_leg
	var push_off := 1.0 - _ramp(t, 0.0, c * 0.62)
	rig.foot(far_leg, -0.12 * k, 0.10 * k * push_off, -sg * 0.16 * k, push_off, 0.12 * sg * push_off)
	rig.foot(near_leg, 0.10 * k, 0.04 * k * fly, sg * 0.12 * k, fly, -0.08 * fly)
	rig.tgt[Rig.CH_LEG + 3] = flat
	rig.tgt[Rig.CH_LEG + 5 + 3] = flat

func _gk_throw(t: float, c: float, length: float) -> void:
	var back := _ramp(t, 0.0, c * 0.7)
	var through := _ramp(t, c * 0.7, c + 0.03)
	var after := _ramp(t, c + 0.05, c + 0.35)
	# Right arm: ball held low, swung back, bowled forward past the hip.
	var hx: float = lerpf(0.35 * k, -0.45 * k, back)
	hx = lerpf(hx, 0.75 * k, through)
	hx = lerpf(hx, 0.25 * k, after)
	var hy: float = lerpf(1.20 * k, 0.95 * k, back)
	hy = lerpf(hy, 1.05 * k, through)
	rig.hand(1, hx, hy, -0.30 * k, 1.0)
	rig.hand(0, 0.30 * k, 1.05 * k, 0.45 * k, 0.8 * (back + through))
	# Step through the throw: front foot accepts the weight as the arm releases.
	rig.foot(0, 0.20 * k * through, 0.0, 0.13 * k, through, 0.02, true)
	rig.foot(1, -0.10 * k * back, 0.0, -0.13 * k, back, -0.02)
	rig.body(-0.05 * k * back, 0.0, 0.0, 0.12 * through, 0.0, 0.0)
	rig.trunk(0.05 + 0.18 * through, 0.0, (0.5 * back - 0.8 * through) * 0.8 + 0.3 * after)

func _throw_in(t: float, c: float, length: float) -> void:
	var back := _ramp(t, 0.1, c * 0.75)
	var through := _ramp(t, c * 0.75, c + 0.02)
	var after := _ramp(t, c + 0.05, c + 0.4)
	var hx: float = lerpf(0.0, -0.28 * k, back)
	hx = lerpf(hx, 0.55 * k, through)
	hx = lerpf(hx, 0.30 * k, after)
	var hy: float = lerpf(2.00 * k, 2.12 * k, back)
	hy = lerpf(hy, 1.85 * k, through)
	hy = lerpf(hy, 1.20 * k, after)
	rig.hand(0, hx, hy, 0.12 * k, 1.0)
	rig.hand(1, hx, hy, -0.12 * k, 1.0)
	rig.body(-0.03 * k * back, 0.04 * k * through, 0.0, 0.0, 0.0, 0.0)
	rig.trunk(-0.45 * back + 0.85 * through - 0.4 * after, 0.0, 0.0, -0.3 * back + 0.5 * through)

func _throw_hold() -> void:
	rig.hand(0, 0.0, 2.02 * k, 0.12 * k, 1.0)
	rig.hand(1, 0.0, 2.02 * k, -0.12 * k, 1.0)
	rig.trunk(-0.16, 0.0, 0.0, -0.2)

# ---- celebrations ---------------------------------------------------------------------------------------------------
func _celebrate(style: int, phase_off: float) -> void:
	var ph := _clock + phase_off * 4.0
	match style:
		0:
			# Arms out like wings, banking left and right.
			var bank := sin(ph * 3.2)
			rig.body(0.0, 0.0, 0.0, 0.08, bank * 0.22, 0.0)
			rig.hand(0, 0.0, (1.40 + 0.12 * bank) * k, 0.95 * k, 1.0)
			rig.hand(1, 0.0, (1.40 - 0.12 * bank) * k, -0.95 * k, 1.0)
			rig.trunk(0.10, 0.0, 0.0, -0.1)
		1:
			# Jumping fist pump.
			var hop := pow(maxf(0.0, sin(ph * 4.2)), 2.0)
			rig.body(0.32 * k * hop, 0.0, 0.0, 0.0, 0.0, 0.0)
			rig.hand(1, 0.12 * k, (1.85 + 0.12 * hop) * k, -0.18 * k, 1.0)
			rig.hand(0, 0.25 * k, 1.20 * k, 0.30 * k, 1.0)
			rig.trunk(0.1 * hop, 0.0, 0.2, -0.1)
			for i in 2:
				rig.foot(i, 0.0, maxf(0.0, 0.32 * k * hop * 0.9), (1.0 if i == 0 else -1.0) * 0.12 * k, clampf(hop * 4.0, 0.0, 1.0), 0.3)
		2:
			# Both arms to the sky, chest out, head back.
			var pulse := 0.5 + 0.5 * sin(ph * 2.6)
			rig.hand(0, 0.05 * k, (2.00 + 0.10 * pulse) * k, 0.30 * k, 1.0)
			rig.hand(1, 0.05 * k, (2.00 + 0.10 * pulse) * k, -0.30 * k, 1.0)
			rig.trunk(-0.12, 0.0, 0.0, -0.35)
		_:
			# Low roar: knees dipping, arms out and fists up.
			var dip := 0.5 + 0.5 * sin(ph * 3.5)
			rig.body(-0.16 * k * dip, 0.0, 0.0, 0.1, 0.0, 0.0)
			rig.hand(0, 0.15 * k, 1.35 * k, 0.55 * k, 1.0)
			rig.hand(1, 0.15 * k, 1.35 * k, -0.55 * k, 1.0)
			rig.trunk(0.16, 0.0, 0.0, -0.2)

# Getting up after a fall: gather the hands and feet, push the hips up, rise. Face down (`getup`) he pushes
# up on his hands; face up (`getup_back`) he sits up and rolls onto his feet.
func _getup(on_back: bool, s: Dictionary, t: float, length: float) -> void:
	var sg := -1.0 if on_back else 1.0
	# Light trips recover quickly; a heavy impact takes longer. A tiny deterministic
	# per-fall offset avoids every player rising on the same metronome.
	var impact: Vector2 = s.get("jolt", Vector2.ZERO)
	var effort := clampf(impact.length() / 3.5, 0.0, 1.0)
	var serial := int(s.get("serial", 0))
	var variation := 1.0 + sin(float(serial * 17 + 5)) * 0.045
	var recovery_length := clampf(length * lerpf(0.70, 1.02, effort) * variation, 1.15, length * 1.08)
	if on_back:
		recovery_length *= 1.04
	var p1 := _ramp(t, 0.0, recovery_length * 0.24)
	var p2 := _ramp(t, recovery_length * 0.20, recovery_length * 0.55)
	var p3 := _ramp(t, recovery_length * 0.48, recovery_length * 0.86)
	var pitch := sg * (1.50 * (1.0 - p2) + 0.80 * p2 * (1.0 - p3))
	var h := lerpf(lerpf(0.20 * k, 0.55 * k, p2), 0.9 * k, p3)
	rig.body(h - 0.9 * k, 0.0, 0.0, pitch, 0.0, yaw0 * (1.0 - p3))
	rig.trunk(0.0, 0.0, 0.0, -0.3 * sg * (1.0 - p3), 0.0)
	var hand_w := (0.2 + 0.8 * p1) * (1.0 - p3)
	var hx := (0.50 * k) if not on_back else (-0.28 * k)
	rig.hand(0, hx, 0.05 + 0.10 * k * p2, 0.28 * k, hand_w, true)
	rig.hand(1, hx, 0.05 + 0.10 * k * p2, -0.28 * k, hand_w, true)
	var bend := 0.5 * (1.0 - p3)
	_hang(0, h, 0.0, pitch, 0.0, 0.10 * k, 0.0, bend, true)
	_hang(1, h, 0.0, pitch, 0.0, 0.10 * k, 0.0, bend, true)
	var legw := 1.0 - _ramp(t, length * 0.85, length)
	rig.tgt[Rig.CH_LEG + 3] = legw
	rig.tgt[Rig.CH_LEG + 5 + 3] = legw
