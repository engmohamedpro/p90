# On-the-ball behaviour: choosing and executing actions, ball carrying,
# tackles, headers and first touches. Role differences come from data/match.json.
extends RefCounted

const TacticalAwareness := preload("res://scripts/sim/tactical_awareness.gd")

const KICKS := ["pass", "shot", "cross", "punt", "gk_throw", "throw_in"]

var think_t := 0.0
var carry_point := Vector2.ZERO
var carry_sprint := false
var carry_dir := Vector2.ZERO
var _close_t := {}          # defender id -> seconds spent within reach of the carrier (tackle timing)
var since_think := 1.0
var _seen := {}             # player id -> [flight, ball age when he first read it]
var recv_stats := {"attempts": 0, "clean": 0, "heavy": 0, "scuff": 0, "miss": 0, "one_touch": 0,
		"dummy": 0, "backheel": 0, "flick_on": 0, "volley_ctl": 0, "header_down": 0, "first_cross": 0, "one_timer": 0, "jockey": 0, "tackle_timed": 0}   # outcomes of receiving actions

func _tactical(sim, team: int, key: String, fallback):
	var tactics: Dictionary = sim.cfg.teams[team].get("tactics", {})
	return tactics.get(key, fallback)

func on_gain(sim, p, incoming: Vector3 = Vector3.ZERO) -> void:
	p.pending = {}
	p.touch_prep = 0.0
	p.touch_since = 0.1
	p.arrived_t = 9.0 if sim.ball.held else 0.0
	since_think = 1.0
	carry_dir = Vector2.ZERO
	p.protect = 0.55
	p.run_t = 0.0
	p.target = p.pos + p.vel * 0.4
	carry_point = p.target
	carry_sprint = false
	if sim.ball.held:
		think_t = 1.6 + sim.rng.randf() * 1.8
	else:
		think_t = 0.08 + (1.0 - float(p.r.control)) * 0.55 + sim.rng.randf() * 0.14
		if sim.nearest_distance(p.pos, 1 - p.team) > 4.5:
			think_t += sim.rng.randf() * float(sim.tune.compose_time) * 0.65
	if not sim.ball.held and not p.is_gk:
		# Through on goal or closed down: no dwelling on the ball, play it off the first touch.
		if p.pos.distance_to(sim.goal_of(p.team)) < 24.0 and xg(sim, p, p.pos) > 0.09:
			think_t = minf(think_t, 0.06)
		elif sim.nearest_distance(p.pos, 1 - p.team) < 2.2:
			think_t = minf(think_t, 0.16)
	_first_touch(sim, p, incoming)
	_begin_receive(sim, p, incoming)

func _place_front_touch(ball, p, dir: Vector2, min_ahead: float) -> void:
	var rel: Vector2 = ball.ground() - p.pos
	var ahead: float = rel.dot(p.face)
	if rel.length() < min_ahead or ahead < 0.25:
		var spot: Vector2 = p.pos + dir * maxf(min_ahead, rel.length() * 0.65)
		ball.pos.x = spot.x
		ball.pos.z = spot.y

# A pass that arrives is received with a real touch: at the moment the foot meets
# the ball its velocity changes (killed, and steered a short way into the stride).
# After that the ball is free and only moves by physics until the next touch.
func _begin_receive(sim, p, incoming: Vector3) -> void:
	var ball = sim.ball
	if ball.held or sim.phase != "play" or p.is_gk or p.busy() or ball.pos.y > 0.45:
		return
	var rel: Vector2 = ball.ground() - p.pos
	if rel.length() > 1.3:
		return
	var arriving: Vector2 = Vector2(incoming.x, incoming.z) - p.vel
	var stuck_under: bool = rel.dot(p.face) < 0.40 or rel.length() < 0.46
	if arriving.length() < 2.0 and not stuck_under:
		return
	var control: float = float(p.r.control)
	var space: float = sim.nearest_distance(p.pos, 1 - p.team)
	var dir: Vector2 = _receive_dir(sim, p, space)
	var plan: Dictionary = _best_receive_exit(sim, p, p.pos, dir, space, false, ball.pos.y, arriving.length())
	dir = _keep_dir(sim, p.pos, plan.exit_dir)
	_place_front_touch(ball, p, dir, 0.50)
	var lead := clampf((0.55 + 0.35 * control) * clampf(space / 3.5, 0.65, 1.3) + 0.06 * p.vel.length(), 0.45, 1.2)
	if String(plan.variant) in ["open_turn", "burst_touch", "outside_foot"]:
		lead = maxf(lead, lerpf(1.05, 1.85, control))
		carry_point = _inside(sim, p.pos + dir * 3.8)
		p.target = carry_point
	var slowing: float = maxf(0.8, ball.roll_resistance * ball.surface_roll)
	var v: Vector2 = p.vel * 0.94 + arriving * (0.04 * (1.0 - control)) + dir * sqrt(2.0 * slowing * lead)
	v = v.rotated(sim.gauss((1.0 - control) * 0.14 + (0.07 if space < 1.5 else 0.0)))
	v *= 1.0 + sim.gauss((1.0 - control) * 0.08)
	ball.vel = sim.feet.strike(sim, p, Vector3(v.x, 0.0, v.y), true)
	ball.spin = ball.rolling_spin(ball.vel)
	p.touch_since = 0.0
	var left := Vector2(-p.face.y, p.face.x)
	p.touch_foot = sim.feet.strong_side(sim, p)

# Score open exit angles around the receiver so first touches accelerate into
# space away from pressing defenders and pick a realistic pro control style.
func _best_receive_exit(sim, p, at_pos: Vector2, look: Vector2, space: float, is_chest: bool, ball_y: float, ball_speed: float = -1.0, reaching: bool = false) -> Dictionary:
	var goal_dir := Vector2(sim.dir(p.team), 0.0)
	var base := look.normalized() if look.length_squared() > 0.001 else goal_dir
	var near_opp: Variant = null
	var best_opp_d := 1e9
	for o in sim.team_players(1 - p.team):
		var od: float = o.pos.distance_squared_to(at_pos)
		if od < best_opp_d:
			best_opp_d = od
			near_opp = o
	var away_dir := Vector2.ZERO
	if near_opp != null:
		away_dir = (at_pos - (near_opp.pos as Vector2)).normalized()
	var best_dir: Vector2 = goal_dir
	var best_score := -1e9
	for deg in [-150.0, -105.0, -55.0, 0.0, 55.0, 105.0, 150.0]:
		var cand: Vector2 = goal_dir.rotated(deg_to_rad(deg))
		var sample: Vector2 = at_pos + cand * 2.8
		var edge_pen: float = clampf(4.0 - _room(sim, at_pos, cand), 0.0, 4.0) * 2.2
		var gap: float = minf(sim.nearest_distance(sample, 1 - p.team), 8.0)
		var sc: float = gap * 1.35 + cand.dot(goal_dir) * (1.25 if space > 2.6 else 0.4) - edge_pen
		if away_dir != Vector2.ZERO and space < 4.0:
			sc += cand.dot(away_dir) * lerpf(1.8, 0.4, clampf(space / 4.0, 0.0, 1.0))
		if p.vel.length() > 1.8:
			sc += cand.dot(p.vel.normalized()) * 0.45
		if sc > best_score:
			best_score = sc
			best_dir = cand
	var yaw: float = clampf(base.angle_to(best_dir), -2.4, 2.4)
	var variant := "cushion"
	var run_speed: float = p.vel.length()
	var flair: float = TacticalAwareness.mental(p, "flair", 0.5)
	var touch: float = float(p.r.control)
	# A hard ball is smothered, a slow one is simply stopped: how fast it arrives matters.
	var hard_ball: bool = ball_speed > 9.0
	var soft_ball: bool = ball_speed >= 0.0 and ball_speed < 6.0
	if is_chest:
		if space > 2.5 and absf(yaw) > 0.65:
			variant = "chest_turn"
		elif hard_ball or space < 1.8:
			variant = "chest_cushion"     # absorbs the pace and drops it dead at his feet
		else:
			variant = "chest"
	elif ball_y > 0.36:
		variant = "thigh"
	elif ball_y > 0.2:
		variant = "instep_drop"           # dropping ball cushioned on the laces
	elif reaching:
		variant = "stretch_toe"           # wide or long ball: stab out a foot to keep it
	elif space < 2.15:
		variant = "shield_trap"
	elif absf(yaw) > 0.72 and (space > 3.2 or run_speed < 2.0):
		variant = "open_turn"             # time and room: open the body and turn
	elif absf(yaw) > 0.45 and space < 3.6 and (run_speed > 1.4 or flair > 0.55) and touch > 0.55:
		variant = "outside_foot"          # a marker close: outside of the boot, away from him
	elif space > 3.6 and (run_speed > 2.6 or p.role in ["W", "FB", "ST", "AM"]):
		variant = "burst_touch"
	elif absf(yaw) > 0.38:
		variant = "sole_roll"
	elif soft_ball and run_speed < 1.6 and space > 2.6:
		variant = "sole_stop"             # standing still, ball slow: stopped dead under the sole
	return {"exit_dir": best_dir, "exit_yaw": yaw, "variant": variant}

# Where a first touch should go: away from the nearest marker, otherwise on into
# the stride or half-turned towards goal, always inside the arc the body can cover.
func _receive_dir(sim, p, space: float) -> Vector2:
	var dir: Vector2 = carry_point - p.pos
	if dir.length() < 0.6:
		var goal := Vector2(sim.dir(p.team), 0.0)
		var onward: Vector2 = p.vel if p.vel.length() > 1.5 else p.face
		dir = (onward.normalized() * 0.55 + goal * 0.45) if space > 3.0 else onward
	dir = dir.normalized()
	if p.contact_id >= 0:
		var marker = sim.players[p.contact_id]
		var away: Vector2 = (p.pos - marker.pos).normalized()
		var weight := clampf((2.2 - space) / 2.2, 0.0, 0.7)
		dir = (dir * (1.0 - weight) + away * weight).normalized()
	return _keep_dir(sim, p.pos, p.face.rotated(clampf(p.face.angle_to(dir), -1.2, 1.2)), 3.0)

# A foot or the sole sets the ball rolling so that it stops at `to`, carried along
# with `carry` (the player's own pace). It only works if the ball is within reach.
func _roll_ball_to(sim, p, to: Vector2, carry: Vector2, reach: float = 1.3) -> void:
	var ball = sim.ball
	if ball.pos.y > 0.5 or ball.ground().distance_to(p.pos) > reach:
		return
	var way: Vector2 = to - ball.ground()
	var slowing: float = maxf(0.8, ball.roll_resistance * ball.surface_roll)
	var push := Vector2.ZERO
	if way.length() > 0.01:
		push = way.normalized() * sqrt(2.0 * slowing * way.length())
	var v: Vector2 = carry + push
	ball.vel = Vector3(v.x, 0.0, v.y)
	ball.spin = ball.rolling_spin(ball.vel)
	p.touch_since = 0.0

# A visible first touch for a ball that arrives hard or off the ground.
func _first_touch(sim, p, incoming: Vector3) -> void:
	var ball = sim.ball
	if ball.held or sim.phase != "play" or p.busy() or p.is_gk or p.vel.length() > 4.0:
		return
	var chest: bool = ball.pos.y > 0.9 and ball.pos.y < 1.7
	if not chest and (incoming - Vector3(p.vel.x, 0.0, p.vel.y)).length() < 6.0:
		return
	if sim.nearest_distance(p.pos, 1 - p.team) < 1.3:
		return
	var to: Vector2 = ball.ground() - p.pos
	var look: Vector2 = to.normalized() if to.length() > 0.2 and absf(p.face.angle_to(to)) < 2.0 else p.face
	var space: float = sim.nearest_distance(p.pos, 1 - p.team)
	var plan: Dictionary = _best_receive_exit(sim, p, p.pos, look, space, chest, ball.pos.y, (incoming - Vector3(p.vel.x, 0.0, p.vel.y)).length())
	var left := Vector2(-look.y, look.x)
	var r_foot := -1.0 if to.dot(left) > 0.0 else 1.0
	sim.start_action(p, "chest" if chest else "control", 1.0 if chest else 1.1, {
		"face": look, "foot": r_foot, "variant": plan.variant,
		"exit_dir": plan.exit_dir, "exit_yaw": plan.exit_yaw
	})

func update(sim, dt: float) -> void:
	var ball = sim.ball
	if ball.owner < 0:
		_aerials(sim)
		_anticipate(sim)
		return
	var p = sim.players[ball.owner]
	if not ball.held:
		_challenges(sim, p, dt)
		if sim.phase == "play" and ball.owner == p.id:
			_heavy_touch(sim, p)
	if sim.phase != "play" or ball.owner != p.id:
		return
	think_t -= dt
	since_think += dt
	if sim.user_controls(p) and not ball.held:
		sim.user.drive_carrier(sim, p, dt)      # a person is playing him
		return
	if p.busy():
		return
	if not p.pending.is_empty():
		_run_pending(sim, p, dt)
		return
	if not ball.held:
		# A decision is given time to play out before it is revisited.
		# An open look at goal must not run out while the carry decision plays out:
		# look again early so the shot is taken before he dribbles past the spot.
		if since_think >= 0.2 and think_t > 0.1 and not p.is_gk and p.pos.distance_to(sim.goal_of(p.team)) < 30.0:
			if xg(sim, p, p.pos) >= maxf(0.09, float(sim.tune.shot_min_xg) * 1.8):
				think_t = 0.1
		if since_think >= 0.45:
			if p.protect <= 0.2 and sim.nearest_distance(p.pos, 1 - p.team) < 2.2:
				think_t = minf(think_t, 0.12)
			if p.pos.distance_to(carry_point) < 0.8:
				think_t = minf(think_t, 0.0)
		if _try_skill(sim, p, dt):
			return
	if think_t <= 0.0:
		_choose(sim, p)
	if p.action == "" and p.pending.is_empty():
		p.target = carry_point
		p.sprint = carry_sprint
		p.pace = 1.0
		p.hurry = 2.75 + 1.5 * float(p.r.dribbling) if p.pos.distance_to(carry_point) > 1.6 else 0.0

# ------------------------------------------------------------------ evaluation
func value(l: Vector2) -> float:
	var d := l.distance_to(Vector2(52.5, 0.0))
	return 0.015 + 0.05 * (l.x + 52.5) / 105.0 + 0.3 * exp(-maxf(0.0, d - 7.0) / 11.0)

func pressure_on(sim, p) -> float:
	return float(TacticalAwareness.pressure_report(sim, p).pressure)

func xg(sim, p, from: Vector2) -> float:
	var goal: Vector2 = sim.goal_of(p.team)
	var d := from.distance_to(goal)
	var theta := absf((goal + Vector2(0, 3.66) - from).angle_to(goal - Vector2(0, 3.66) - from))
	var q := 1.0 / (1.0 + exp(1.1 + 0.095 * d - 1.6 * theta))
	for o in sim.team_players(1 - p.team):
		if o.is_gk:
			continue
		var seg := goal - from
		var t = (o.pos - from).dot(seg) / maxf(0.01, seg.length_squared())
		if t > 0.02 and t < 0.7 and o.pos.distance_to(from + seg * t) < 1.2:
			q *= 0.55
	return q

# Chance that a ball played from the carrier to `to` is not cut out.
func lane(sim, p, to: Vector2, lofted: bool, arrive: float) -> float:
	var from: Vector2 = sim.ball.ground()
	var seg := to - from
	var d := seg.length()
	if d < 1.0:
		return 1.0
	var v0: float = sim.ball.pass_speed(d, arrive)
	var a := maxf(0.5, (v0 * v0 - arrive * arrive) / (2.0 * d))
	var flight := 0.8 + 0.025 * d
	var ok := 1.0
	for o in sim.team_players(1 - p.team):
		var s := clampf((o.pos - from).dot(seg) / (d * d), 0.0, 1.0)
		if lofted and s > 0.12 and s < 0.82:
			continue
		var q := from + seg * s
		var tb := s * flight if lofted else (v0 - sqrt(maxf(0.0, v0 * v0 - 2.0 * a * s * d))) / a
		var reach := maxf(0.0, (o.pos + o.vel * 0.25).distance_to(q) - 0.75)
		var to_time := 0.28 + reach / (float(o.r.top_speed) * 0.75)
		var cut := clampf(0.5 + (tb - to_time) * 1.5, 0.0, 0.94)
		if s < 0.12:
			cut *= 0.5
		ok *= 1.0 - cut
	return ok

func _pass_options(sim, p) -> Array:
	var out: Array = []
	var t: Dictionary = sim.tune
	var bl: Vector2 = sim.local(p.pos, p.team)
	var in_defense: bool = bl.x < -16.0
	var in_midfield: bool = not in_defense and bl.x <= 18.0
	var in_attack: bool = bl.x > 18.0
	var pressure := pressure_on(sim, p)
	var line: float = sim.offside_line(p.team)
	var decision_reliability: float = TacticalAwareness.mental(p, "decisions")
	var directness := clampf(float(_tactical(sim, p.team, "passing_directness", 0.5)), 0.0, 1.0)
	var tempo := clampf(float(_tactical(sim, p.team, "tempo", 0.5)), 0.0, 1.0)
	var creativity := clampf(float(_tactical(sim, p.team, "creative_freedom", 0.5)), 0.0, 1.0)
	var zone_risk := 1.38 if in_defense else (0.96 if in_midfield else 0.78)
	var cost: float = float(t.turnover_cost) * float(p.r.risk) * zone_risk * (1.0 + clampf(-bl.x / 35.0, 0.0, 1.2)) * sim.style(p.team, "risk") * lerpf(0.84, 1.18, decision_reliability) * lerpf(1.3, 0.72, TacticalAwareness.mental(p, "risk_taking", 0.5))
	var keep: float = float(t.pass_keep_value) * sim.style(p.team, "keep") * (1.15 if in_defense else (1.0 if in_midfield else 0.75))
	for q in sim.team_players(p.team):
		if q == p or q.down():
			continue
		var rl: Vector2 = sim.local(q.pos, p.team)
		var d: float = p.pos.distance_to(q.pos)
		if d < 4.0 or d > 55.0:
			continue
		# Passers judge the offside line imperfectly.
		if rl.x + maxf(0.0, q.vel.x * sim.dir(p.team)) * 0.3 > line + absf(sim.gauss(1.1)):
			continue
		var point: Vector2 = q.pos + q.vel * clampf(d / 16.0, 0.2, 1.4)
		var tl: Vector2 = sim.local(point, p.team)
		var lofted := false
		var safe := lane(sim, p, point, false, 6.0)
		if d > 22.0:
			var high := lane(sim, p, point, true, 6.0) * 0.68
			if high > safe or d > 36.0:
				safe = high
				lofted = true
		var mental_accuracy: float = lerpf(0.91, 1.035, TacticalAwareness.mental(p, "vision")) * lerpf(0.94, 1.025, TacticalAwareness.mental(p, "concentration"))
		var accuracy := clampf((1.0 - (1.0 - float(p.r.passing)) * d / 40.0 - pressure * (1.0 - float(p.r.control)) * 0.7) * mental_accuracy, 0.32, 0.995)
		var ps := safe * accuracy
		var space := clampf(sim.nearest_distance(point, 1 - p.team) / 6.0, 0.25, 1.0)
		var u: float = ps * (keep * space + value(tl) * space) - (1.0 - ps) * cost
		u += ps * 0.0006 * (tl.x - bl.x) * lerpf(0.55, 1.65, directness) * sim.style(p.team, "direct")
		u += ps * (tempo - 0.5) * 0.006
		if d < 20.0:
			u += ps * 0.012 * (1.0 - directness) * sim.style(p.team, "short")      # patient circulation: short triangles
		elif d > 30.0:
			u -= 0.006 * sim.style(p.team, "short")
		if absf(tl.y - bl.y) > 24.0 and space > 0.68:
			u += 0.018 * (float(p.r.switch_w) - 0.35) * ps
		# Zone-specific passing style:
		if in_defense:
			# Cautious build-up: reward safe wide/pivot outlets, discourage risky central passes.
			if ps > 0.78 and (absf(tl.y) > 15.0 or q.role in ["DM", "FB"]):
				u += 0.014 * ps
			elif absf(tl.y) < 12.0 and tl.x > bl.x + 8.0 and ps < 0.75:
				u -= 0.016
		elif in_midfield:
			# Midfield control & line-breaking progression: find pockets ahead & open wings.
			if tl.x > bl.x + 8.0 and space > 0.52:
				u += 0.016 * ps * (1.15 if q.role in ["AM", "W", "ST"] else 0.85)
			elif absf(tl.y) > 19.0 and space > 0.68 and tl.x >= bl.x - 2.0:
				u += 0.014 * ps
			elif tl.x < bl.x - 6.0 and pressure < 0.48:
				u -= 0.012
		else:
			# Attacking third: seek incisive passes into box/assist zones; avoid passive back-passes.
			if tl.x > 33.0 and absf(tl.y) < 17.0 and space > 0.4:
				u += 0.024 * ps
			elif tl.x < bl.x - 5.0 and pressure < 0.55:
				u -= 0.018
		if q.is_gk:
			u -= 0.025 if pressure < 0.4 else 0.01
		out.append([u - _awkward(sim, p, point), "pass", {"receiver": q.id, "point": point, "lofted": lofted, "arrive": _arrive_for(sim, p, q, d)}])

		# A give-and-go (one-two) in midfield or final third when the passer has room to burst beyond.
		if d < 17.0 and d > 4.5 and tl.x > bl.x - 2.0 and bl.x > -14.0 and pressure < 0.76:
			var return_ok: bool = sim.local(p.pos, p.team).x < line - 1.2
			if return_ok and sim.nearest_distance(q.pos, 1 - p.team) > 1.6:
				var one_two_boost := 0.024 if in_attack else 0.015
				var give_go := u + one_two_boost * float(p.r.passing) * maxf(0.4, float(p.r.run_rate) + 0.35)
				out.append([give_go, "pass", {"receiver": q.id, "point": point, "arrive": 5.0, "one_two": true}])

		# Evaluate a short split pass and a longer channel pass separately.
		# The runner's movement and the defender's recovery decide which is selected.
		if q.role in ["W", "ST", "AM", "CM", "FB"] and rl.x > bl.x - 6.0 and rl.x > -15.0 and rl.x <= line + absf(sim.gauss(0.9)) and float(p.r.through_w) > 0.35:
			for lead in [4.5, 10.5]:
				var tl2 := Vector2(minf(rl.x + lead + (4.0 if q.run_t > 0.0 else 0.0), 47.5), rl.y * (0.78 if absf(rl.y) < 18.0 else 0.92))
				if tl2.x - rl.x < 2.8:
					continue
				var space_point: Vector2 = sim.world(tl2.x, tl2.y, p.team)
				var tr: float = q.pos.distance_to(space_point) / maxf(1.0, float(q.r.top_speed)) + (0.12 if q.run_t > 0.0 else 0.38)
				var td := 9.0
				for o in sim.team_players(1 - p.team):
					var react := 0.2 if o.is_gk else 0.45
					var predicted_o: Vector2 = o.pos + o.vel * 0.25
					td = minf(td, predicted_o.distance_to(space_point) / maxf(1.0, float(o.r.top_speed)) + react)
				var anticipation: float = TacticalAwareness.mental(p, "anticipation")
				var win := clampf(0.38 + (td - tr) * (0.58 + anticipation * 0.14), 0.0, 0.94)
				var dist: float = p.pos.distance_to(space_point)
				var over := dist > 24.0
				var arrive_time := 3.5 if lead < 7.0 else 4.1
				var ps2 := win * lane(sim, p, space_point, over, arrive_time) * accuracy * (0.7 if over else 1.0)
				var u2: float = ps2 * (value(tl2) * 1.15 + (0.025 if in_attack else 0.016)) - (1.0 - ps2) * cost
				u2 *= float(p.r.through_w) * sim.style(p.team, "direct") * lerpf(0.72, 1.35, directness) * lerpf(0.85, 1.15, creativity) if u2 > 0.0 else 1.0
				out.append([u2 - _awkward(sim, p, space_point), "pass", {"receiver": q.id, "point": space_point, "lofted": over, "arrive": arrive_time, "through": true, "through_length": lead}])
	return out

# How fast a pass should still be going when it gets there: soft into feet close by,
# firmer over distance and into a marked man, weighted for a man running onto it.
func _arrive_for(sim, p, q, d: float) -> float:
	var v := lerpf(5.0, 8.0, clampf((d - 6.0) / 20.0, 0.0, 1.0))
	var marked: float = clampf((3.5 - sim.nearest_distance(q.pos, 1 - p.team)) / 3.5, 0.0, 1.0)
	v += marked * 1.2
	var along: float = q.vel.dot((q.pos - p.pos).normalized())
	v -= clampf(along, -1.5, 4.0) * 0.35
	return clampf(v, 4.2, 9.0)

func _awkward(sim, p, point: Vector2) -> float:
	if sim.phase != "play" or sim.ball.held:
		return 0.0
	return 0.018 * maxf(0.0, absf(p.face.angle_to(point - p.pos)) - 1.6)

func _choose(sim, p) -> void:
	var t: Dictionary = sim.tune
	var ball = sim.ball
	since_think = 0.0
	if p.is_gk and ball.held:
		_distribute(sim, p)
		return
	var bl: Vector2 = sim.local(p.pos, p.team)
	var pressure := pressure_on(sim, p)
	var decision_reliability: float = TacticalAwareness.mental(p, "decisions")
	var cost: float = float(t.turnover_cost) * float(p.r.risk) * (1.0 + clampf(-bl.x / 35.0, 0.0, 1.2)) * lerpf(0.84, 1.18, decision_reliability) * lerpf(1.3, 0.72, TacticalAwareness.mental(p, "risk_taking", 0.5))
	var options := _pass_options(sim, p)

	# Shot: hungry to finish in the attacking third when a shooting lane opens.
	var goal: Vector2 = sim.goal_of(p.team)
	var shot_look := 0.0     # 0..1: how clear the look at goal is right now
	if p.pos.distance_to(goal) < 33.0 and not p.is_gk:
		var chance := xg(sim, p, p.pos)
		var shot_floor: float = float(t.shot_min_xg) * lerpf(1.3, 0.72, TacticalAwareness.mental(p, "risk_taking", 0.5))
		if chance > shot_floor:
			var composure: float = TacticalAwareness.mental(p, "composure")
			var box_hunger := 0.032 if (bl.x > 33.0 and absf(bl.y) < 18.0) else (0.014 if bl.x > 24.0 else 0.0)
			var u: float = chance * float(t.shot_value) * float(p.r.shoot_w) * (1.28 - 0.32 * pressure) * lerpf(0.88, 1.08, composure) + chance * 0.18 + box_hunger
			# A clear look from a good spot is taken, not dribbled closer to the keeper.
			shot_look = clampf((chance - 0.07) / 0.2, 0.0, 1.0) * (1.0 - 0.6 * clampf(pressure, 0.0, 1.0))
			u += shot_look * float(t.get("shot_look_bonus", 0.08))
			var shot_type := _select_shot_type(sim, p, chance, pressure)
			options.append([u, "shot", {"xg": chance, "shot_type": shot_type}])

	# Cutbacks: when the carrier reaches the byline, prefer a fast pass
	# behind the first defensive line instead of lofting a hopeful cross.
	if bl.x > 34.0 and absf(bl.y) > 22.0 and float(p.r.cross_w) > 0.35:
		var cut_best := -1.0
		var cut_data := {}
		for q in sim.team_players(p.team):
			if q == p or q.is_gk or q.down():
				continue
			var ql: Vector2 = sim.local(q.pos + q.vel * 0.45, p.team)
			if ql.x < 27.0 or ql.x > 48.0 or absf(ql.y) > 17.0:
				continue
			var cut_point: Vector2 = q.pos + q.vel * 0.55
			var cut_lane := lane(sim, p, cut_point, false, 4.2)
			var marker_gap: float = sim.nearest_distance(cut_point, 1 - p.team)
			var score := cut_lane * clampf(marker_gap / 4.0, 0.2, 1.0) * (0.02 + xg(sim, q, cut_point) * 0.9)
			if score > cut_best:
				cut_best = score
				cut_data = {"receiver": q.id, "point": cut_point, "arrive": 4.2, "driven": true, "cutback": true}
		if not cut_data.is_empty():
			options.append([cut_best * float(p.r.cross_w), "pass", cut_data])

	# Cross.
	if bl.x > 22.0 and absf(bl.y) > 13.0 and float(p.r.cross_w) > 0.05 and not p.is_gk:
		var side := signf(bl.y)
		var best_u := -1.0
		var best := {}
		for spot in [Vector2(46.5, -side * 3.5), Vector2(47.0, side * 3.0), Vector2(41.5, 0.0), Vector2(44.0, -side * 7.0)]:
			var point: Vector2 = sim.world(spot.x, spot.y, p.team)
			var mates := 0.0
			var receiver := -1
			var near := 1e9
			for q in sim.team_players(p.team):
				var d: float = (q.pos + q.vel * 0.8).distance_to(point)
				if q != p and d < (13.0 if bl.x > 36.0 else 9.0):
					mates += maxf(0.15, 1.0 - d / 10.0)
					if d < near:
						near = d
						receiver = q.id
			var markers := 0.0
			for o in sim.team_players(1 - p.team):
				markers += maxf(0.0, 1.0 - o.pos.distance_to(point) / 6.0)
			var u: float = float(p.r.cross_w) * 0.82 * (0.015 + 0.075 * mates - 0.016 * markers) * (1.0 if bl.x > 33.0 else 0.55)
			if receiver >= 0 and u > best_u:
				best_u = u
				best = {"receiver": receiver, "point": point}
		if not best.is_empty():
			# Out wide in the final third the job is to get it into the box.
			var wide := clampf((absf(bl.y) - 13.0) / 9.0, 0.0, 1.0)
			var deep := clampf((bl.x - 28.0) / 14.0, 0.0, 1.0)
			options.append([best_u + 0.075 * wide * deep * clampf(float(p.r.cross_w), 0.35, 1.2), "cross", best])
			# Ground delivery: only offer it when a runner attacks the near-post /
			# central corridor and the low passing lane is not already blocked.
			var ground_best_u := -1.0
			var ground_best := {}
			for q in sim.team_players(p.team):
				if q == p or q.is_gk or q.down():
					continue
				var ql: Vector2 = sim.local(q.pos + q.vel * 0.45, p.team)
				if ql.x < 34.0 or ql.x > 48.0 or absf(ql.y) > 16.0:
					continue
				var ground_point: Vector2 = q.pos + q.vel * 0.55
				var ground_lane := lane(sim, p, ground_point, false, 5.8)
				var marker_gap: float = sim.nearest_distance(ground_point, 1 - p.team)
				var score := ground_lane * clampf(marker_gap / 4.5, 0.18, 1.0) * (0.018 + xg(sim, q, ground_point) * 0.72)
				if score > ground_best_u:
					ground_best_u = score
					ground_best = {"receiver": q.id, "point": ground_point, "ground_cross": true, "driven": true, "arrive": 5.8}
			if not ground_best.is_empty() and ground_best_u > best_u * 0.58:
				options.append([ground_best_u, "cross", ground_best])

	# Carry the ball (drive dynamically into open space in midfield/wings, cautious in deep defense).
	var in_defense: bool = bl.x < -16.0
	var forward: Vector2 = (goal - p.pos).normalized()
	for degrees in [-110.0, -65.0, -32.0, 0.0, 32.0, 65.0, 110.0]:
		var dirv := forward.rotated(deg_to_rad(degrees))
		var step_dist := 11.5 if absf(degrees) <= 35.0 else 8.0
		var point: Vector2 = p.pos + dirv * step_dist
		var pl: Vector2 = sim.local(point, p.team)
		if absf(pl.x) > 50.0 or absf(pl.y) > 31.5:
			continue
		var gap := 12.0
		for o in sim.team_players(1 - p.team):
			var s := clampf((o.pos - p.pos).dot(dirv), 0.5, step_dist + 2.0)
			gap = minf(gap, o.pos.distance_to(p.pos + dirv * s))
		var awareness: float = TacticalAwareness.mental(p, "awareness")
		var flair: float = TacticalAwareness.mental(p, "flair")
		var ps := clampf(0.28 + 0.36 * float(p.r.dribbling) + (gap - 2.0) * 0.14 + (awareness - 0.5) * 0.08, 0.06, 0.985)
		var u: float = ps * (float(t.pass_keep_value) * 0.78 + value(pl)) - (1.0 - ps) * cost
		u += 0.016 * (float(p.r.dribble_w) - 1.0) * ps
		u += (flair - 0.5) * 0.012 * ps
		# Progressive open-lane carry: advance into empty grass to draw defenders instead of insta-passing sideways.
		if not p.is_gk and pl.x > bl.x + 2.0 and gap > 3.2 and pressure < 0.52:
			var space_gain := clampf((gap - 3.0) / 5.5, 0.0, 1.0)
			var cb_ok: bool = p.role != "CB" or pl.x < 4.0
			if cb_ok:
				u += (0.012 + 0.022 * space_gain) * ps * lerpf(0.75, 1.25, float(p.r.dribble_w))
		# Changing direction takes time and balance, so he sticks with his line.
		u -= 0.045 * absf(p.face.angle_to(dirv)) / PI * (0.6 + p.vel.length() / 6.0)
		if carry_dir != Vector2.ZERO and absf(carry_dir.angle_to(dirv)) < 0.35:
			u += 0.014
		u -= 0.012 * clampf((absf(pl.y) - 27.0) / 4.5, 0.0, 1.0)        # the touchline is a poor place to go
		# Attack the goal: ground gained towards it is worth having once past the halfway line.
		if bl.x > -5.0 and not p.is_gk and gap > 2.5:
			u += 0.0022 * clampf(p.pos.distance_to(goal) - point.distance_to(goal), 0.0, 11.5) * ps
		# Cautious in defensive third: avoid carrying into traffic.
		if in_defense and (gap < 4.5 or pressure > 0.38):
			u -= 0.024
		# Open wide flank space: drive and burst forward along the wing.
		var open_flank := (absf(bl.y) > 14.0 or absf(pl.y) > 16.5) and pl.x > bl.x + 2.5 and gap > 3.2
		if open_flank and bl.x < 43.0:
			u += 0.028 * ps
		if float(p.r.cross_w) > 1.0 and absf(bl.y) > 17.0 and pl.x > bl.x + 3.0 and bl.x < 42.0:
			u += 0.020 * ps                    # drive to the byline
		if p.role == "W" and bl.x > 18.0 and absf(pl.y) < absf(bl.y) - 2.0 and gap > 2.5:
			u += 0.018                         # cut inside toward goal
		if (p.role == "CB" and pl.x > -2.0) or (p.is_gk and pl.x > -36.0):
			u -= 0.06
		options.append([u, "carry", {"point": point, "gap": gap, "open_flank": open_flank, "forward_gain": pl.x - bl.x}])

	if bl.x < -22.0 and pressure > 0.4:
		var danger := clampf((-bl.x - 30.0) / 14.0, 0.0, 1.0) * clampf((24.0 - absf(bl.y)) / 10.0, 0.0, 1.0)
		options.append([pressure * 0.05 * float(p.r.clear_w) - 0.025 + danger * pressure * 0.06, "clear", {}])
	var hold_u := float(t.pass_keep_value) * 0.22 - pressure * 0.06
	if sim.nearest_distance(p.pos + Vector2(sim.dir(p.team), 0.0) * 3.0, 1 - p.team) > 2.4:
		hold_u -= 0.015 # don't stop to shield when there is open space ahead
	options.append([hold_u, "hold", {}])

	if shot_look > 0.0:
		for o in options:
			var kind := String(o[1])
			if kind == "carry":
				# Walking the ball closer to the keeper is only worth it if he is genuinely better placed.
				if float(o[2].get("forward_gain", 0.0)) > 1.0:
					o[0] = float(o[0]) - shot_look * 0.16
			elif kind == "hold":
				o[0] = float(o[0]) - shot_look * 0.08
			elif kind == "pass" and o[2].has("point") and not bool(o[2].get("cutback", false)):
				var mate_chance := xg(sim, p, o[2].point)
				if mate_chance < xg(sim, p, p.pos) * 1.25:
					o[0] = float(o[0]) - shot_look * 0.07

	var scored_options: Array = []
	var best_score := -1e9
	for o in options:
		var score: float = o[0] + TacticalAwareness.action_adjustment(sim, p, String(o[1]), o[2])
		score += sim.gauss(float(t.get("decision_noise", 0.012)))
		scored_options.append({"option": o, "score": score})
		best_score = maxf(best_score, score)

	# Players do not always pick the mathematically top-scored action. When two
	# options are nearly equal, creativity and tactical freedom allow a different
	# viable choice. Clear advantages remain dominant; this is not coin-flip AI.
	var creativity := TacticalAwareness.mental(p, "creativity", TacticalAwareness.mental(p, "flair", 0.5))
	var discipline := TacticalAwareness.mental(p, "decisions")
	var team_freedom := clampf(float(_tactical(sim, p.team, "creative_freedom", 0.5)), 0.0, 1.0)
	var temperature := float(t.get("decision_temperature", 0.008))
	temperature *= lerpf(0.55, 1.55, creativity)
	temperature *= lerpf(1.2, 0.72, discipline)
	temperature *= lerpf(0.75, 1.25, team_freedom)
	temperature = maxf(0.001, temperature)
	var margin := float(t.get("decision_margin", 0.025))
	var total_weight := 0.0
	var weights: Array[float] = []
	for entry in scored_options:
		var delta: float = float(entry.score) - best_score
		var weight := exp(clampf(delta / temperature, -12.0, 0.0)) if delta >= -margin else 0.0
		weights.append(weight)
		total_weight += weight
	var roll: float = sim.rng.randf() * total_weight
	var best_option: Array = scored_options[0].option
	for i in scored_options.size():
		roll -= weights[i]
		if roll <= 0.0 and weights[i] > 0.0:
			best_option = scored_options[i].option
			break
	_execute(sim, p, best_option[1], best_option[2])

func _execute(sim, p, type: String, data: Dictionary) -> void:
	var pressure := pressure_on(sim, p)
	var rate := 1.15 + 0.3 * pressure
	match type:
		"pass":
			_kick(sim, p, "pass", rate, "pass", data)
		"shot":
			# A placed finish is struck with the inside of the foot: use the side-foot kick animation.
			var shot_clip := "pass" if String(data.get("shot_type", "")) == "placed" else "shot"
			_kick(sim, p, shot_clip, rate if shot_clip == "shot" else rate * 0.92, "shot", data)
		"cross":
			_kick(sim, p, "cross", rate, "cross", data)
		"clear":
			var side := signf(sim.local(p.pos, p.team).y + 0.01)
			var l: Vector2 = sim.local(p.pos, p.team)
			var to: Vector2 = sim.world(minf(l.x + 32.0, 40.0), side * (10.0 + sim.rng.randf() * 13.0), p.team)
			# Facing his own goal near the byline the defender just puts it behind.
			if l.x < -39.0 and absf(l.y) > 7.0 and sim.rng.randf() < 0.08:
				to = sim.world(-60.0, side * (14.0 + sim.rng.randf() * 12.0), p.team)
			_kick(sim, p, "cross", rate + 0.15, "clear", {"point": to})
		"carry":
			carry_point = data.point
			var gap: float = data.gap
			var fg: float = float(data.get("forward_gain", 0.0))
			carry_sprint = bool(data.get("open_flank", false)) or (gap > 3.5 and fg > 2.0 and not p.is_gk and (p.role != "CB" or sim.local(p.pos, p.team).x < -8.0 or sim.since_turnover < 6.0))
			carry_dir = (carry_point - p.pos).normalized()
			var team_tempo := clampf(float(_tactical(sim, p.team, "tempo", 0.5)), 0.0, 1.0)
			think_t = lerpf(0.95, 0.55, team_tempo) + (0.28 if carry_sprint else 0.0) + sim.rng.randf_range(0.0, 0.35)
			sim.role_stats[p.role].dribbles += 1
		_:
			var near = null
			for o in sim.team_players(1 - p.team):
				if near == null or o.pos.distance_squared_to(p.pos) < near.pos.distance_squared_to(p.pos):
					near = o
			# Escape into the clearest lateral/forward angle instead of blindly turning toward own keeper.
			var fwd := Vector2(sim.dir(p.team), 0.0)
			var best_escape := fwd
			var best_gap := -1.0
			for deg in [-85.0, -45.0, 0.0, 45.0, 85.0]:
				var cand := fwd.rotated(deg_to_rad(deg))
				var pt := _inside(sim, p.pos + cand * 2.4)
				var g: float = sim.nearest_distance(pt, 1 - p.team)
				if g > best_gap:
					best_gap = g
					best_escape = cand
			var escape_dir := best_escape
			if near != null and best_gap < 2.2:
				var away: Vector2 = (p.pos - near.pos).normalized()
				escape_dir = p.face.rotated(clampf(p.face.angle_to(away), -1.6, 1.6))
			carry_point = _inside(sim, p.pos + escape_dir * 2.0)
			carry_sprint = false
			carry_dir = escape_dir
			think_t = 0.38 + sim.rng.randf() * 0.25

func _choose_foot(sim, p, to: Vector2) -> float:
	var dominant_left := String(p.individual.get("dominant_foot", "right")) == "left"
	var pref: float = -1.0 if dominant_left else 1.0
	var rel: Vector2 = sim.ball.ground() - p.pos
	var left_dir := Vector2(-p.face.y, p.face.x)
	var lat := rel.dot(left_dir)
	var aim_dir: Vector2 = (to - p.pos).normalized()
	var aim_lat: float = aim_dir.dot(left_dir)
	# Pick the natural foot when the ball or tight target forces the outside/other leg.
	var weak_foot := float(p.technical.get("weak_foot", 0.55))
	if lat > 0.22 and pref > 0.0 and weak_foot > 0.45:
		return -1.0
	if lat < -0.22 and pref < 0.0 and weak_foot > 0.45:
		return 1.0
	if absf(aim_lat) > 0.55:
		var side_foot := -1.0 if aim_lat < 0.0 else 1.0
		if sim.rng.randf() < lerpf(0.25, 0.72, weak_foot):
			return side_foot
	if sim.rng.randf() > 0.88:
		return -pref
	return pref

func _kick_variant(type: String, data: Dictionary, vel_len: float) -> String:
	if type == "shot":
		return String(data.get("shot_type", "low"))
	if type == "cross":
		if bool(data.get("cutback", false)):
			return "cutback"
		if bool(data.get("ground_cross", false)):
			return "ground_cross"
		return "whipped" if (bool(data.get("driven", false)) or vel_len > 4.2) else "floated"
	if bool(data.get("one_two", false)):
		return "one_two"
	if data.has("through"):
		return "through"
	if bool(data.get("cutback", false)):
		return "cutback"
	if bool(data.get("driven", false)):
		return "driven"
	if type in ["long", "clear"] or bool(data.get("lofted", false)):
		return "lofted"
	return "short"

# `clip` is the animation, `type` what the ball does when the boot meets it.
func _kick(sim, p, clip: String, rate: float, type: String, data: Dictionary) -> void:
	var d := data.duplicate()
	d["type"] = type
	var to: Vector2 = sim.goal_of(p.team) if type == "shot" else d.point
	d["face"] = _stance(p, (to - p.pos).normalized(), clip)
	if not d.has("foot"):
		d["foot"] = _choose_foot(sim, p, to)
	if not d.has("variant"):
		d["variant"] = _kick_variant(type, d, p.vel.length())
	if not d.has("set") and not sim.ball.held:
		# Reach the ball and open the body before swinging.
		if p.pos.distance_to(sim.ball.ground()) > 0.8 or absf(p.face.angle_to(d.face)) > 1.5:
			p.pending = {"clip": clip, "rate": rate, "data": d, "t": 0.0}
			_run_pending(sim, p, 0.0)
			return
	sim.start_action(p, clip, rate, d)

# A ball can be struck somewhat across the body: no need to square up to it.
func _stance(p, aim: Vector2, clip: String) -> Vector2:
	var give := 0.55 if clip == "pass" else (0.3 if clip in ["shot", "cross"] else 0.0)
	return aim.rotated(clampf(aim.angle_to(p.face), -give, give))

func _run_pending(sim, p, dt: float) -> void:
	var w: Dictionary = p.pending
	w.t += dt
	var aim: Vector2 = w.data.face
	var d: float = p.pos.distance_to(sim.ball.ground())
	var ready: bool = d < 0.8 and absf(p.face.angle_to(aim)) < 1.3
	if not ready and w.t > 0.8:
		if d > 1.5:
			p.pending = {}
			think_t = 0.1
			return
		ready = true
	if ready:
		p.pending = {}
		var to: Vector2 = sim.goal_of(p.team) if w.data.type == "shot" else w.data.point
		w.data.face = _stance(p, (to - p.pos).normalized(), w.clip)
		sim.start_action(p, w.clip, w.rate, w.data)
		return
	p.target = p.pos + aim * 1.2
	p.sprint = false
	p.pace = 1.0
	p.hurry = 1.6

func _inside(sim, at: Vector2, margin: float = 1.8) -> Vector2:
	return Vector2(clampf(at.x, margin - sim.HL, sim.HL - margin), clampf(at.y, margin - sim.HW, sim.HW - margin))

# ------------------------------------------------------------------ keeping it in play
# Metres from `from` to the touchline or byline going along `dir`.
func _room(sim, from: Vector2, dir: Vector2) -> float:
	var room := 200.0
	if dir.x > 0.001:
		room = minf(room, (sim.HL - from.x) / dir.x)
	elif dir.x < -0.001:
		room = minf(room, (-sim.HL - from.x) / dir.x)
	if dir.y > 0.001:
		room = minf(room, (sim.HW - from.y) / dir.y)
	elif dir.y < -0.001:
		room = minf(room, (-sim.HW - from.y) / dir.y)
	return maxf(0.0, room)

# Bends a touch or run that would take the ball over a line back along it and infield.
# `need` is how much grass it wants ahead of it.
func _keep_dir(sim, from: Vector2, dir: Vector2, need: float = 4.0) -> Vector2:
	var out := dir
	if from.y * out.y > 0.0 and sim.HW - absf(from.y) < need * absf(out.y) + 1.0:
		out.y = -out.y * 0.25 if sim.HW - absf(from.y) < 1.5 else 0.0
	if from.x * out.x > 0.0 and sim.HL - absf(from.x) < need * absf(out.x) + 1.0:
		out.x = -out.x * 0.25 if sim.HL - absf(from.x) < 1.5 else 0.0
	if out.length_squared() < 0.04:
		out = -from
	return out.normalized()

# ------------------------------------------------------------------ skills
func _try_skill(sim, p, dt: float) -> bool:
	var ball = sim.ball
	var skill: float = p.r.dribbling
	if p.is_gk or p.skill_cd > 0.0 or p.protect > 0.25 or skill < 0.5 or ball.pos.y > 0.3:
		return false
	var l: Vector2 = sim.local(p.pos, p.team)
	if l.x < -17.0 or p.pos.distance_to(ball.ground()) > 0.95:
		return false
	var rival = null
	for o in sim.team_players(1 - p.team):
		var to: Vector2 = o.pos - p.pos
		var d := to.length()
		if not o.is_gk and not o.busy() and d > 1.1 and d < 3.2 and absf(p.face.angle_to(to)) < 0.9:
			if rival == null or d < p.pos.distance_to(rival.pos):
				rival = o
	if rival == null or sim.rng.randf() > float(sim.tune.skill_rate) * skill * float(p.r.dribble_w) * dt:
		return false
	var fake := 1.0 if sim.rng.randf() < 0.5 else -1.0      # side shown to the defender
	var speed: float = p.vel.length()
	var move := ""
	if l.x > 27.0 and absf(l.y) < 20.0 and sim.rng.randf() < 0.45:
		move = "fake_shot"
		fake = -1.0
	elif speed > 3.2:
		move = "stepover"
	elif speed < 2.2 and sim.rng.randf() < 0.4:
		move = "dragback"
		fake = signf(p.face.angle_to(rival.pos - p.pos) + 0.001)
	else:
		move = "feint"
	var turn := 2.2 if move == "dragback" else (1.0 if move == "fake_shot" else 0.8)
	var exit: Vector2 = p.face.rotated(-fake * turn)
	var landing: Vector2 = p.pos + exit * 4.0
	if absf(landing.x) > sim.HL - 1.0 or absf(landing.y) > sim.HW - 1.0:
		fake = -fake
		exit = p.face.rotated(-fake * turn)
	if move == "stepover" or move == "feint":
		move += "_l" if fake > 0.0 else "_r"
	var rate := 1.1 + 0.2 * skill
	sim.start_action(p, move, rate, {"skill": true, "def": rival.id, "exit": exit, "from": p.face, "fake": fake})
	p.skill_cd = 4.0
	p.protect = p.act_contact + 0.05
	p.touch_prep = 0.0
	sim.stats[p.team].takeons += 1
	sim.role_stats[p.role].takeons += 1
	since_think = 0.0
	return true

func _skill_contact(sim, p) -> void:
	if sim.ball.owner != p.id:
		return
	var o = sim.players[p.act.def]
	var exit: Vector2 = p.act.exit
	var win := clampf(0.52 + (float(p.r.dribbling) - float(o.r.tackling)) * 0.8, 0.2, 0.85)
	if sim.rng.randf() < win:
		sim.stats[p.team].takeons_won += 1
		sim.role_stats[p.role].takeons_won += 1
		if (o.action == "" or (o.action == "tackle" and not o.act_fired)) and o.pos.distance_to(p.pos) < 4.0:
			# The defender buys it and steps the wrong way.
			var side: float = p.act.fake
			var bite := Vector2(-p.act.from.y, p.act.from.x) * side
			var look: Vector2 = (p.pos - o.pos).normalized()
			sim.start_action(o, "stumble_r" if side > 0.0 else "stumble_l", 1.15, {"face": look})
			o.vel = bite * 2.2
			o.tackle_cd = 2.0
		p.protect = 0.9
	else:
		p.protect = 0.0
		o.tackle_cd = 0.0
	carry_point = _inside(sim, p.pos + exit * 7.0)
	carry_sprint = sim.nearest_distance(p.pos + exit * 5.0, 1 - p.team) > 2.5
	carry_dir = exit
	think_t = 0.9
	since_think = 0.0
	if p.action != "dragback":
		p.act["face"] = exit
		p.vel = exit * maxf(p.vel.length(), 3.0)
		_roll_ball_to(sim, p, p.pos + exit * 0.9, p.vel)    # the outside of the boot takes it away

# A ball pushed too far can be taken by whoever gets to it first.
func _heavy_touch(sim, p) -> void:
	var at: Vector2 = sim.ball.ground()
	var mine: float = p.pos.distance_to(at)
	if mine < 1.0 or p.protect > 0.0 or sim.ball.pos.y > 0.5:
		return
	for o in sim.team_players(1 - p.team):
		var d: float = o.pos.distance_to(at)
		if o.busy() or o.touch_cd > 0.0 or d > 0.65 or d > mine - 0.15:
			continue
		p.touch_cd = 0.6
		if sim.rng.randf() < 0.65:
			sim.give_ball(o)
		else:
			var way: Vector2 = o.face.rotated(sim.gauss(0.6))
			sim.deflect(o, Vector3(way.x * 5.0, 0.2, way.y * 5.0))
		return

func _distribute(sim, p) -> void:
	var build_up_style := String(_tactical(sim, p.team, "build_up", "mixed"))
	var directness := clampf(float(_tactical(sim, p.team, "passing_directness", 0.5)), 0.0, 1.0)
	var short_distribution_chance := 0.9 if build_up_style == "short" else (0.35 if build_up_style == "direct" else lerpf(0.82, 0.42, directness))
	var best = null
	var best_score := -1e9
	var long_target = null
	var long_score := -1e9
	for q in sim.team_players(p.team):
		if q == p:
			continue
		var d: float = p.pos.distance_to(q.pos)
		var space: float = sim.nearest_distance(q.pos, 1 - p.team)
		if q.role in ["CB", "FB", "DM"] and d < 32.0:
			var score = space + sim.rng.randf() * 4.0
			if space > 5.5 and lane(sim, p, q.pos, d > 20.0, 5.0) > 0.7 and score > best_score:
				best_score = score
				best = q
		if q.role in ["ST", "W", "AM"]:
			var score2: float = space + sim.local(q.pos, p.team).x * 0.15 + sim.rng.randf() * 8.0
			if score2 > long_score:
				long_score = score2
				long_target = q
	if best != null and sim.rng.randf() < short_distribution_chance:
		var d: float = p.pos.distance_to(best.pos)
		_kick(sim, p, "gk_throw", 1.0, "throw", {"receiver": best.id, "point": best.pos + best.vel * 0.6, "lofted": d > 16.0, "arrive": 4.0})
	else:
		_kick(sim, p, "punt", 1.0, "long", {"receiver": long_target.id, "point": long_target.pos + long_target.vel})

# ------------------------------------------------------------------ restarts
func take_restart(sim, p, type: String) -> void:
	var ball = sim.ball
	var spot: Vector2 = sim.restart.spot
	if bool(sim.restart.get("indirect", false)):
		var mate = sim.team_player(p.team, 6)
		for q in sim.team_players(p.team):
			if q != p and not q.is_gk and q.pos.distance_to(p.pos) < mate.pos.distance_to(p.pos):
				mate = q
		_kick(sim, p, "pass", 1.0, "pass", {"receiver": mate.id, "point": mate.pos, "lofted": false, "arrive": 3.5, "set": true})
		return
	match type:
		"kickoff":
			# Play it back to any of the midfielders, or now and then send it long to a runner.
			var mids: Array = []
			var wide: Array = []
			for q in sim.team_players(p.team):
				if q == p or q.is_gk or q.down():
					continue
				if q.role in ["CM", "DM", "AM"]:
					mids.append(q)
				elif q.role in ["W", "FB"]:
					wide.append(q)
			if not wide.is_empty() and sim.rng.randf() < 0.18:
				var far = wide[sim.rng.randi() % wide.size()]
				_kick(sim, p, "cross", 1.0, "long", {"receiver": far.id, "point": far.pos, "set": true})
			else:
				if mids.is_empty():
					mids = wide
				var mate = mids[sim.rng.randi() % mids.size()]
				_kick(sim, p, "pass", 1.0, "pass", {"receiver": mate.id, "point": mate.pos, "lofted": false, "arrive": 5.0, "set": true})
		"throwin":
			var best = null
			var best_score := -1e9
			for q in sim.team_players(p.team):
				var d: float = p.pos.distance_to(q.pos)
				if q == p or q.is_gk or d < 3.0:
					continue
				var score: float = minf(sim.nearest_distance(q.pos, 1 - p.team), 8.0) - maxf(0.0, d - 16.0) * 0.8 - d * 0.12 + (sim.local(q.pos, p.team).x - sim.local(spot, p.team).x) * 0.08 + sim.rng.randf() * 3.0
				if score > best_score:
					best_score = score
					best = q
			var to: Vector2 = best.pos + best.vel * 0.5
			if to.distance_to(spot) > 24.0:
				to = spot + (to - spot).normalized() * 24.0
			to.x = clampf(to.x, -sim.HL + 1.5, sim.HL - 1.5)
			to.y = clampf(to.y, -sim.HW + 1.5, sim.HW - 1.5)
			_kick(sim, p, "throw_in", 1.0, "throw", {"receiver": best.id, "point": to, "lofted": true, "arrive": 4.0, "set": true})
		"corner":
			var targets: Array = []
			for q in sim.team_players(p.team):
				if q != p and sim.local(q.pos, p.team).x > 35.0:
					targets.append(q)
			var q = targets[sim.rng.randi() % targets.size()] if not targets.is_empty() else sim.team_player(p.team, 9)
			var l: Vector2 = sim.local(q.pos, p.team)
			var to: Vector2 = sim.world(clampf(l.x, 41.0, 48.0), clampf(l.y, -8.0, 8.0), p.team)
			_kick(sim, p, "cross", 1.0, "cross", {"receiver": q.id, "point": to, "set": true})
		"goalkick":
			var options := _pass_options(sim, p)
			var short: Array = []
			for o in options:
				var q = sim.players[o[2].receiver]
				if q.role in ["CB", "FB", "DM"] and sim.nearest_distance(q.pos, 1 - p.team) > 7.0 and not o[2].has("through"):
					short.append(o)
			if not short.is_empty() and sim.rng.randf() < 0.65:
				var o: Array = short[sim.rng.randi() % short.size()]
				o[2]["set"] = true
				_kick(sim, p, "pass", 1.0, "pass", o[2])
			else:
				var q = sim.team_player(p.team, [9, 8, 10, 7][sim.rng.randi() % 4])
				_kick(sim, p, "cross", 1.0, "long", {"receiver": q.id, "point": q.pos, "set": true})
		"penalty":
			_kick(sim, p, "shot", 1.0, "shot", {"xg": 0.76, "penalty": true, "set": true})
		_:
			var l: Vector2 = sim.local(spot, p.team)
			var distance := spot.distance_to(sim.goal_of(p.team))
			if distance < 28.0 and absf(l.y) < 17.0 and sim.rng.randf() < 0.75:
				_kick(sim, p, "shot", 1.0, "shot", {"xg": 0.06, "freekick": true, "set": true})
			elif l.x > 12.0 and absf(l.y) > 12.0:
				var q = sim.team_player(p.team, 9)
				_kick(sim, p, "cross", 1.0, "cross", {"receiver": q.id, "point": sim.world(44.0, -signf(l.y) * 2.0, p.team), "set": true})
			else:
				var options := _pass_options(sim, p)
				options.sort_custom(func(a, b): return a[0] > b[0])
				if options.is_empty():
					var q = sim.team_player(p.team, 6)
					options = [[0.0, "pass", {"receiver": q.id, "point": q.pos, "lofted": true, "arrive": 5.0}]]
				options[0][2]["set"] = true
				_kick(sim, p, "pass", 1.0, "pass", options[0][2])

# ------------------------------------------------------------------ contact points
func contact(sim, p) -> void:
	if p.act.has("skill"):
		_skill_contact(sim, p)
	elif p.action in KICKS:
		if sim.ball.owner == p.id and _boot_reaches(sim, p):
			_strike(sim, p)
	elif p.action == "control" or p.action == "chest":
		if p.act.has("recv") and sim.ball.owner != p.id:
			_receive_attempt(sim, p)
		elif p.action == "control":
			_control_touch(sim, p)
		else:
			_chest_touch(sim, p)
	elif p.action == "tackle" or p.action == "slide":
		_tackle_contact(sim, p)
	elif p.action == "header":
		_header_contact(sim, p)

# The foot meets an incoming ball: the sole or inside cushions it towards the
# feet, and the ball still carries on a little.
# The boot can only strike the ball where it is. A ball a little out of reach is
# stretched for (and played worse); one that is too far is missed.
func _boot_reaches(sim, p) -> bool:
	var ball = sim.ball
	if ball.held or p.action in ["gk_throw", "throw_in", "punt"] or not sim.meta[p.action].has("foot"):
		return true
	var boot: Array = sim.meta[p.action].foot
	var f: Vector2 = p.act.get("face", p.face)
	var l := Vector2(-f.y, f.x)
	var at: Vector2 = p.pos + f * (float(boot[2]) + 0.1) + l * float(boot[0]) * 0.92
	var gap: float = ball.ground().distance_to(at)
	if gap > 2.2:
		think_t = 0.2
		return false
	p.act["stretch"] = clampf((gap - 0.7) / 1.5, 0.0, 1.0)
	return true

# The chest takes the pace off a high ball and drops it just in front of the feet.
func _chest_touch(sim, p) -> void:
	var ball = sim.ball
	if ball.owner != p.id or p.pos.distance_to(ball.ground()) > 1.45 or ball.pos.y < 0.5 or ball.pos.y > 2.25:
		return
	var control: float = float(p.r.control)
	var space: float = sim.nearest_distance(p.pos, 1 - p.team)
	var dir: Vector2 = Vector2(p.act.get("exit_dir", _receive_dir(sim, p, space))).normalized()
	var variant: String = String(p.act.get("variant", "chest"))
	dir = _keep_dir(sim, p.pos, dir)
	_place_front_touch(ball, p, dir, 0.36)
	var push_s: float = lerpf(1.5, 2.6, clampf(space / 4.0, 0.0, 1.0)) if variant == "chest_turn" else lerpf(1.0, 1.9, clampf(space / 4.0, 0.0, 1.0))
	if variant == "chest_cushion":
		push_s = lerpf(0.35, 0.75, control)      # the chest gives with the ball: it drops almost dead
	var v: Vector2 = p.vel * 0.92 + dir * push_s
	v = v.rotated(sim.gauss((1.0 - control) * 0.16))
	var drop_lift := 0.35 if ball.pos.y > 1.85 else (1.0 if ball.pos.y > 1.35 else 1.7)
	ball.vel = Vector3(v.x, drop_lift + sim.gauss((1.0 - control) * 0.35), v.y)
	ball.spin = Vector3.ZERO
	ball.struck(1.5)
	p.touch_since = 0.0
	if variant == "chest_turn":
		p.act["face"] = dir
		carry_point = _inside(sim, p.pos + dir * 4.2)
		p.target = carry_point

func _control_touch(sim, p) -> void:
	var ball = sim.ball
	var d: float = p.pos.distance_to(ball.ground())
	if ball.owner != p.id or d > 1.3 or ball.pos.y > 0.6:
		return
	var control: float = float(p.r.control)
	var space: float = sim.nearest_distance(p.pos, 1 - p.team)
	var variant: String = String(p.act.get("variant", "cushion"))
	var desired: Vector2 = Vector2(p.act.get("exit_dir", _receive_dir(sim, p, space))).normalized()
	if p.contact_id >= 0 and space < 2.2:
		var marker_away: Vector2 = (p.pos - sim.players[p.contact_id].pos).normalized()
		desired = (desired * 0.45 + marker_away * 0.55).normalized()
	desired = _keep_dir(sim, p.pos, desired)
	_place_front_touch(ball, p, desired, 0.50)
	var lead := clampf((0.55 + 0.35 * control) * clampf(space / 3.5, 0.65, 1.3) + 0.05 * p.vel.length(), 0.45, 1.15)
	match variant:
		"burst_touch":
			lead = lerpf(1.35, 2.25, control) * clampf(space / 4.0, 0.75, 1.3)
			carry_point = _inside(sim, p.pos + desired * 5.2)
			carry_sprint = space > 4.0
			p.vel = p.vel.lerp(desired * float(p.r.get("top_speed", 6.5)) * 0.85, 0.52)
		"open_turn":
			lead = lerpf(1.05, 1.65, control)
			p.act["face"] = desired
			carry_point = _inside(sim, p.pos + desired * 4.2)
			p.vel = desired * lerpf(2.2, 3.8, control)
		"sole_roll":
			lead = lerpf(0.78, 1.15, control)
			p.act["face"] = p.face.slerp(desired, 0.65).normalized()
			carry_point = _inside(sim, p.pos + desired * 3.0)
		"shield_trap":
			lead = clampf(0.45 + 0.2 * control, 0.42, 0.68)
			p.protect = 0.9
			p.shield = true
			carry_point = _inside(sim, p.pos + desired * 1.8)
		"thigh":
			lead = lerpf(0.55, 0.95, control)
		"outside_foot":
			# Outside of the boot, knocked away from the marker and on into the stride.
			lead = lerpf(0.95, 1.5, control)
			p.act["face"] = p.face.slerp(desired, 0.5).normalized()
			carry_point = _inside(sim, p.pos + desired * 3.6)
			p.vel = p.vel.lerp(desired * lerpf(2.4, 4.0, control), 0.5)
		"sole_stop":
			# The sole pins it: no momentum carried, ball stays right under him.
			lead = lerpf(0.42, 0.58, control)
			p.vel *= 0.35
			carry_point = _inside(sim, p.pos + desired * 1.2)
		"instep_drop":
			# The laces cushion a dropping ball: it falls dead near the standing foot.
			lead = lerpf(0.45, 0.8, control)
			p.vel *= 0.8
			carry_point = _inside(sim, p.pos + desired * 1.6)
		"stretch_toe":
			# Fully stretched: he gets a foot on it but the touch is looser.
			lead = lerpf(0.8, 1.35, control)
			carry_point = _inside(sim, p.pos + desired * 2.4)
	p.target = carry_point
	var slowing: float = maxf(0.8, ball.roll_resistance * ball.surface_roll)
	var touch_speed := sqrt(2.0 * slowing * lead)
	var incoming: Vector2 = Vector2(ball.vel.x, ball.vel.z) - p.vel
	var v: Vector2 = p.vel * 0.94 + incoming * (0.04 * (1.0 - control)) + desired * touch_speed
	v = v.rotated(sim.gauss((1.0 - control) * 0.14 + (0.07 if space < 1.5 else 0.0)))
	v *= 1.0 + sim.gauss((1.0 - control) * 0.08)
	ball.vel = Vector3(v.x, 1.05 if variant == "thigh" else 0.0, v.y)
	ball.spin = Vector3.ZERO if variant == "thigh" else ball.rolling_spin(ball.vel)
	p.touch_since = 0.0

# A ball arriving where it should not be taken down: hit it at goal from a shooting
# position, or get it out of the box when a forward is on top of him.
func _first_time_strike(sim, p, point: Vector2, space_at: float, ball_y: float) -> Dictionary:
	if p.is_gk or sim.phase != "play" or ball_y > 0.55 or sim.offside_ids.has(p.id):
		return {}
	var at: Vector2 = sim.local(point, p.team)
	if at.x > 30.0 and absf(at.y) < 17.0:
		var chance := xg(sim, p, point)
		var want: float = clampf((chance - 0.05) * 7.0, 0.0, 0.85) * lerpf(0.7, 1.1, float(p.r.shooting))
		if sim.rng.randf() < want:
			return {"strike": "shot", "point": sim.goal_of(p.team), "xg": chance,
				"shot_type": "first_time" if ball_y > 0.28 else "one_timer", "volley": ball_y > 0.22}
	if at.x < -36.0 and absf(at.y) < 18.0 and space_at < 2.6 and sim.ball.last_team != p.team:
		var side := signf(at.y + 0.01)
		return {"strike": "clear", "volley": ball_y > 0.22,
			"point": _inside(sim, sim.world(at.x + 30.0, side * (14.0 + sim.rng.randf() * 10.0), p.team), 4.0)}
	return {}

# Decides, as a pass is about to arrive, whether its receiver plays it first time
# and where. Pressure, a give-and-go in progress, an open man ahead, the team's
# tempo and the player's skill all push towards one touch; a hard ball, a deep
# position or a long sprint push against it. Returns the pass to make, or {}.
func _one_touch_plan(sim, p, point: Vector2, space_at: float, ball_speed: float, ball_y: float) -> Dictionary:
	var ball = sim.ball
	if p.is_gk or sim.phase != "play" or ball.kind != "pass" or ball.target_id != p.id or ball.from_id < 0 or ball_y > 0.55:
		return {}
	var passer = sim.players[ball.from_id]
	var one_two: bool = passer.team == p.team and passer.run_kind == "third_man" and passer.run_t > 0.2
	var at: Vector2 = sim.local(point, p.team)
	var tempo := clampf(float(_tactical(sim, p.team, "tempo", 0.5)), 0.0, 1.0)
	var skill: float = (float(p.r.control) + float(p.r.passing)) * 0.5
	var want: float = clampf((3.8 - space_at) / 3.8, 0.0, 1.0) * 0.5       # a marker closing down
	if one_two:
		want += 0.6
	want += (tempo - 0.5) * 0.3 + (skill - 0.6) * 0.6 + (TacticalAwareness.mental(p, "vision") - 0.5) * 0.2
	if ball_speed > 12.0:
		want -= 0.2
	if ball_y > 0.25:
		want -= 0.1
	if p.vel.length() > 5.0:
		want -= 0.1
	if at.x < -28.0:
		want -= 0.3                         # deep in his own half: take no chances
	want *= float(sim.tune.get("one_touch_rate", 0.7))
	if want < float(sim.tune.get("one_touch_min_want", 0.18)):
		return {}
	var best: Dictionary = {}
	var best_u := -1e9
	for o in _pass_options(sim, p):
		var data: Dictionary = o[2]
		if bool(data.get("one_two", false)) or data.receiver == p.id:
			continue
		var u: float = o[0]
		if data.receiver == ball.from_id and not one_two:
			u -= 0.03                       # not just a ping-pong back to the passer
		if one_two and data.receiver == ball.from_id:
			u += 0.05
		if u > best_u:
			best_u = u
			best = data
	# A first-time cross from the wing: the ball is whipped in without a touch to settle it.
	var cross_opt: Array = _first_cross_option(sim, p, point)
	if not cross_opt.is_empty() and float(cross_opt[0]) + 0.01 > best_u:
		best_u = float(cross_opt[0]) + 0.01
		best = cross_opt[2]
		want += 0.2
	if best.is_empty() or best_u < 0.004:
		return {}
	var target: Vector2 = best.point
	if lane(sim, p, target, bool(best.get("lofted", false)), float(best.get("arrive", 6.0))) < 0.55:
		return {}
	if ball_y > 0.22:
		best = best.duplicate()
		best["volley"] = true               # met in the air: a controlled volley, cushioned rather than hit
	if sim.local(target, p.team).x - at.x > 8.0:
		want += 0.2                         # a forward ball is on
	if sim.rng.randf() > clampf(want, 0.0, 0.8):
		return {}
	return best.duplicate()

# A cross the receiver could play first time from where the ball reaches him.
# Same scoring as the crosses chosen in _choose, from the receiving point instead.
func _first_cross_option(sim, p, from: Vector2) -> Array:
	var bl: Vector2 = sim.local(from, p.team)
	if bl.x < 24.0 or absf(bl.y) < 14.0 or float(p.r.cross_w) < 0.2:
		return []
	var side := signf(bl.y)
	var best_u := -1.0
	var best := {}
	for spot in [Vector2(46.5, -side * 3.5), Vector2(47.0, side * 3.0), Vector2(41.5, 0.0), Vector2(44.0, -side * 7.0)]:
		var point: Vector2 = sim.world(spot.x, spot.y, p.team)
		var mates := 0.0
		var receiver := -1
		var near := 1e9
		for q in sim.team_players(p.team):
			var d: float = (q.pos + q.vel * 0.8).distance_to(point)
			if q != p and not q.is_gk and d < 7.0:
				mates += 1.0 - d / 10.0
				if d < near:
					near = d
					receiver = q.id
		var markers := 0.0
		for o in sim.team_players(1 - p.team):
			markers += maxf(0.0, 1.0 - o.pos.distance_to(point) / 6.0)
		var u: float = float(p.r.cross_w) * 0.82 * (0.015 + 0.075 * mates - 0.016 * markers) * (1.0 if bl.x > 33.0 else 0.55)
		if receiver >= 0 and u > best_u:
			best_u = u
			best = {"receiver": receiver, "point": point, "lofted": true, "arrive": 6.0, "is_cross": true}
	if best.is_empty():
		return []
	return [best_u, "cross", best]

# Lets a pass run across him to a team-mate who is better placed beyond him: the
# dummy. Needs a free man more or less on the line of the ball, a marker on his own
# back, and the vision and nerve to leave it. Returns {"mate": id} or {}.
func _dummy_plan(sim, p, point: Vector2, space_at: float, ball_speed: float, ball_y: float) -> Dictionary:
	var ball = sim.ball
	if p.is_gk or sim.phase != "play" or ball.kind != "pass" or ball.target_id != p.id or ball.from_id < 0 or ball_y > 0.4 or ball_speed < 4.0:
		return {}
	var at: Vector2 = sim.local(point, p.team)
	if at.x < -20.0:
		return {}
	var skill: float = (float(p.r.control) + float(p.r.passing)) * 0.5
	var want: float = clampf((3.2 - space_at) / 3.2, 0.0, 1.0) * 0.35 + (TacticalAwareness.mental(p, "vision") - 0.5) * 0.4 + (TacticalAwareness.mental(p, "flair", 0.5) - 0.5) * 0.3 + (skill - 0.6) * 0.5 - 0.1
	if want < 0.05:
		return {}
	var dir: Vector2 = Vector2(ball.vel.x, ball.vel.z).normalized()
	var across := Vector2(-dir.y, dir.x)
	var line: float = sim.offside_line(p.team)
	var best = null
	var best_score := -1e9
	for q in sim.team_players(p.team):
		if q == p or q.is_gk or q.down() or q.id == ball.from_id:
			continue
		var rel: Vector2 = q.pos + q.vel * 0.6 - point
		var along: float = rel.dot(dir)
		var off: float = absf(rel.dot(across))
		if along < 3.0 or along > 16.0 or off > along * 0.45 + 1.0:
			continue                      # not on the line of the ball
		if sim.local(q.pos, p.team).x > line + 0.3:
			continue
		var gap: float = sim.nearest_distance(q.pos, 1 - p.team)
		if gap < space_at + 1.0:
			continue                      # he has to be freer than the man leaving it
		var score: float = gap - off * 0.4
		if score > best_score:
			best_score = score
			best = q
	if best == null or sim.rng.randf() > clampf(want * 1.1, 0.0, 0.45):
		return {}
	return {"mate": best.id}

# The foot meets the ball and sends it straight on: control and pass in one touch.
func _one_touch_release(sim, p) -> void:
	var ball = sim.ball
	var plan: Dictionary = p.act.get("one_touch", {})
	if plan.is_empty():
		_control_touch(sim, p)
		return
	if plan.has("strike"):
		for k in plan.keys():
			p.act[k] = plan[k]
		p.act["type"] = plan.strike
		if plan.strike == "shot":
			p.arrived_pace = maxf(p.arrived_pace, 8.0)
		_strike(sim, p)
		if ball.owner != p.id:
			recv_stats["one_touch"] = int(recv_stats.get("one_touch", 0)) + 1
		return
	# The lane may have closed since it was chosen: then he simply controls it.
	if lane(sim, p, plan.point, bool(plan.get("lofted", false)), float(plan.get("arrive", 6.0))) < 0.3:
		_control_touch(sim, p)
		return
	for k in plan.keys():
		p.act[k] = plan[k]
	p.act["type"] = "cross" if bool(plan.get("is_cross", false)) else "pass"
	_strike(sim, p)
	if ball.owner == p.id:
		_control_touch(sim, p)              # the pass was held back: settle it instead
	else:
		recv_stats["one_touch"] = int(recv_stats.get("one_touch", 0)) + 1
		for key in ["backheel", "flick", "volley", "is_cross"]:
			if bool(plan.get(key, false)):
				var stat: String = {"backheel": "backheel", "flick": "flick_on", "volley": "volley_ctl", "is_cross": "first_cross"}[key]
				recv_stats[stat] = int(recv_stats.get(stat, 0)) + 1

func _strike(sim, p) -> void:
	var ball = sim.ball
	var data: Dictionary = p.act
	var type: String = data.type
	if type == "shot":
		_shoot(sim, p, data)
		return
	var pressure := 0.0 if data.has("set") else pressure_on(sim, p)
	var to: Vector2 = data.point
	var receiver: int = data.get("receiver", -1)
	if receiver >= 0 and not data.has("through") and type != "cross":
		# Lead him by the time the ball will really take to reach where he is going.
		var q = sim.players[receiver]
		var arrive: float = float(data.get("arrive", 6.0))
		var lead_t := 0.4
		to = q.pos
		for i in 3:
			var far: float = ball.ground().distance_to(to)
			lead_t = clampf(far / maxf(5.0, (ball.pass_speed(far, arrive) + arrive) * 0.5), 0.15, 1.6)
			to = q.pos + q.vel * lead_t * 0.9
	if receiver >= 0 and not data.has("set") and sim.local(sim.players[receiver].pos, p.team).x > sim.offside_line(p.team) + 1.2 and sim.rng.randf() < 0.15:
		think_t = 0.2                          # the runner has gone too early: hold it
		return
	var restart_now: bool = sim.phase == "restart"
	if type != "clear" and not restart_now:
		to = _inside(sim, to, 2.5)                 # aimed to stay on the pitch
	var d: float = ball.ground().distance_to(to)
	# A pass that carries on past its man must die before the line.
	var pace_in: float = float(data.get("arrive", 6.0))
	if not restart_now and type == "pass" and d > 1.0:
		var beyond: float = _room(sim, to, (to - ball.ground()).normalized())
		pace_in = minf(pace_in, maxf(1.5, sqrt(2.0 * ball.roll_resistance * ball.surface_roll * beyond)))
	var velocity: Vector3
	# Individual dominant foot influences strike side and weak-foot execution quality.
	var dominant_left := String(p.individual.get("dominant_foot", "right")) == "left"
	var pref_foot: float = -1.0 if dominant_left else 1.0
	var foot: float = float(data.get("foot", pref_foot))
	var weak_foot_factor := 1.0 - (1.0 - float(p.technical.get("weak_foot", 0.55))) * (0.65 if foot != pref_foot else 0.0)
	var turn := Vector3.INF
	var sigma: float = (1.02 - float(p.r.passing)) * 0.2 * float(sim.tune.pass_error) * (1.0 + pressure) / maxf(0.55, weak_foot_factor)
	sigma *= 1.0 + float(data.get("stretch", 0.0)) * 1.5
	if data.has("one_touch"):
		sigma *= lerpf(1.55, 1.1, float(p.r.control))       # no time to set himself
		if bool(data.get("backheel", false)):
			sigma *= 1.45                                   # played blind, off the heel
		elif bool(data.get("flick", false)):
			sigma *= 1.15
		if bool(data.get("volley", false)):
			sigma *= 1.2
	match type:
		"cross":
			if bool(data.get("ground_cross", false)):
				# A hard, low delivery across the box; it must beat the first
				# defender and arrive at a playable pace for the runner.
				velocity = ball.solve_ground(to, float(data.get("arrive", 5.8)))
				velocity.y = 0.28
				turn = ball.spin_for(to, 7.0, -foot * 5.0)
				sigma *= 0.92
			else:
				turn = ball.spin_for(to, 14.0, -foot * sim.rng.randf_range(28.0, 52.0))
				velocity = ball.solve_air(to, 1.85, 0.75 + 0.026 * d, turn)
				sigma *= 0.85
		"long", "clear":
			turn = ball.spin_for(to, 30.0, sim.gauss(10.0))
			velocity = ball.solve_air(to, 0.8, 1.2 + 0.022 * d, turn)
			sigma *= 1.4
		"throw":
			if bool(data.get("lofted", false)):
				turn = ball.spin_for(to, 3.0, 0.0)
				velocity = ball.solve_air(to, 0.5, 0.45 + 0.032 * d, turn)
			else:
				velocity = ball.solve_ground(to, 4.0)
			sigma *= 0.4
		_:
			if bool(data.get("driven", false)):
				# A driven pass stays low, travels faster and has a little backspin
				# to keep it from skipping excessively on the turf.
				turn = ball.spin_for(to, 12.0, -foot * float(data.get("curve", 0.0)))
				velocity = ball.solve_air(to, 0.16, 0.42 + 0.018 * d, turn)
				sigma *= 0.72
			elif bool(data.get("lofted", false)):
				turn = ball.spin_for(to, 26.0, -foot * 8.0)
				velocity = ball.solve_air(to, 0.3, 0.7 + 0.026 * d, turn)
				sigma *= 0.8
			else:
				velocity = ball.solve_ground(to, pace_in)
				# A firm grass pass is not a mathematically perfect 2D roll:
				# the instep/inside-foot strike gives it a small, distance-scaled hop.
				# Keep it low; long balls and driven/lofted passes use their own solvers.
				velocity.y = 0.90 + clampf(d / 20.0, 0.0, 1.0) * 0.45
				turn = ball.spin_for(to, 5.0, 0.0)
				ball.pos.y = ball.R
				sigma *= 0.55
	if not turn.is_finite() and absf(float(data.get("curve", 0.0))) > 0.01:
		turn = ball.spin_for(to, 0.0, -foot * float(data.curve))
	var angle: float = sim.gauss(sigma)
	var power: float = 1.0 + sim.gauss(sigma * 0.55)
	var flat := Vector2(velocity.x, velocity.z).rotated(angle) * power
	velocity = Vector3(flat.x, velocity.y * (1.0 + sim.gauss(sigma * 0.4)), flat.y)
	if turn.is_finite():
		turn = turn.rotated(Vector3.UP, -angle)
	var kind := "pass" if type == "long" else type
	if type != "clear":
		sim.stats[p.team].passes += 1
		sim.role_stats[p.role].passes += 1
	if type == "cross":
		sim.stats[p.team].crosses += 1
		sim.role_stats[p.role].crosses += 1
	var restart_type: String = sim.restart.get("type", "") if sim.phase == "restart" else ""
	sim.release(p, velocity, kind, receiver, not restart_type in ["throwin", "corner", "goalkick", "kickoff"], turn)
	if data.has("through") and receiver >= 0:
		sim.players[receiver].run_t = 2.5
		sim.players[receiver].run_kind = "behind"
		sim.players[receiver].pace = 0.5
	if data.get("one_two", false):
		# The passer immediately attacks the space beyond the receiver.
		p.run_t = 2.0 + sim.rng.randf() * 0.5
		p.run_kind = "third_man"
		p.pace = 0.5
		p.sprint = true

func _select_shot_type(sim, p, chance: float, pressure: float) -> String:
	var ball = sim.ball
	var goal: Vector2 = sim.goal_of(p.team)
	var distance: float = ball.ground().distance_to(goal)
	var height: float = ball.pos.y
	var speed: float = p.vel.length()
	var composure: float = TacticalAwareness.mental(p, "composure")
	# First-time finishes are favoured when a pass arrives and the player
	# cannot reasonably settle before a defender closes.
	# Only a ball that has just ARRIVED (pass, cross, rebound) can be hit first time;
	# the ordinary touches of a dribble do not count.
	# Professionals place a clear chance inside the area with the side of the foot
	# (accuracy over power); the better the finisher, the more often he does.
	var side_foot: bool = distance < 19.0 and height < 0.55 and pressure < 0.65 and chance > 0.09 and sim.rng.randf() < lerpf(0.6, 0.97, float(p.r.shooting))
	if p.arrived_t < 0.45 and (height > 0.28 or speed > 3.0):
		# A ground pass met on the run and hit without a touch to settle it is a
		# one-timer, struck with the pace of the pass; crosses, rebounds and
		# bouncing balls keep the looser first-time strike.
		if p.arrived_kind == "pass" and height < 0.28:
			return "one_timer"
		return "placed" if side_foot else "first_time"
	if height > 0.72 and height < 2.35:
		return "volley" if height > 1.0 else "half_volley"
	if distance < 13.0 and pressure < 0.42 and chance > 0.12:
		if sim.team_player(1 - p.team, 0).pos.distance_to(ball.ground()) < 2.4 and composure > 0.62:
			return "chip"
		return "placed" if side_foot else "driven"
	if side_foot:
		return "placed"
	if distance > 23.0:
		return "driven"
	if chance > 0.18 and composure > 0.58 and pressure < 0.5:
		return "finesse"
	return "low"

func _shoot(sim, p, data: Dictionary) -> void:
	var ball = sim.ball
	var goal: Vector2 = sim.goal_of(p.team)
	var keeper = sim.team_player(1 - p.team, 0)
	var d: float = ball.ground().distance_to(goal)
	var pressure := 0.0 if data.has("set") else pressure_on(sim, p)
	# Aim away from the keeper.
	var along: float = clampf((keeper.pos.x - ball.pos.x) / (goal.x - ball.pos.x + 0.001), 0.0, 1.0)
	var keeper_z: float = ball.pos.z + (keeper.pos.y - ball.pos.z) / maxf(0.2, along)
	var side: float = -signf(keeper_z) if absf(keeper_z) > 0.35 else (1.0 if sim.rng.randf() < 0.5 else -1.0)
	if sim.rng.randf() < 0.18:
		side = -side
	var shot_type := String(data.get("shot_type", "low"))
	var aim_z: float = side * (1.6 + sim.rng.randf() * 1.3)
	var aim_y: float = 0.15 + pow(sim.rng.randf(), 1.6) * 1.9
	var speed: float = lerpf(17.0, 30.0, float(p.r.shooting)) + sim.gauss(1.5) - (4.0 if d < 10.0 else 0.0)
	match shot_type:
		"low":
			aim_y = 0.12 + sim.rng.randf() * 0.32
			speed += 1.2
		"driven":
			aim_y = 0.18 + sim.rng.randf() * 0.55
			speed += 3.0
		"finesse":
			aim_y = 0.55 + sim.rng.randf() * 1.15
			speed -= 2.2
		"chip":
			aim_y = 1.8 + sim.rng.randf() * 0.55
			speed *= 0.82
		"volley":
			aim_y = 0.7 + sim.rng.randf() * 1.0
			speed *= 0.94
		"half_volley":
			aim_y = 0.22 + sim.rng.randf() * 0.55
			speed *= 0.98
		"first_time":
			aim_y = 0.25 + sim.rng.randf() * 1.0
			speed *= 1.04
		"one_timer":
			# Low and across the keeper, powered by the arriving pass.
			aim_y = 0.12 + sim.rng.randf() * 0.6
			speed = lerpf(16.0, 27.0, float(p.r.shooting)) + clampf(p.arrived_pace * 0.18, 0.0, 3.0) + sim.gauss(1.2)
			aim_z = side * (1.8 + sim.rng.randf() * 1.0)
		"placed":
			# Side-foot: less pace, aimed low into the corner away from the keeper.
			aim_z = side * (2.1 + sim.rng.randf() * 0.8)
			aim_y = 0.12 + sim.rng.randf() * 0.5
			speed = lerpf(15.0, 22.0, float(p.r.shooting)) + sim.gauss(1.0)
	if data.has("user_aim"):
		aim_z = clampf(float(data.user_aim) * 3.4, -3.4, 3.4)      # aimed with the stick
	if data.has("power"):
		speed *= lerpf(0.8, 1.1, float(data.power))                 # charged shot
	if data.has("freekick"):
		aim_y = 1.5 + sim.rng.randf() * 0.7
		speed = 22.0 + sim.gauss(1.0)
	if data.has("penalty"):
		speed = 23.0 + sim.gauss(1.5)
	var sigma: float = (1.25 - float(p.r.shooting)) * 0.17 * float(sim.tune.shot_error) * (1.0 + pressure * 0.7)
	if shot_type in ["volley", "half_volley", "first_time"]:
		sigma *= 1.25
	elif shot_type == "one_timer":
		sigma *= 1.12 + clampf(p.arrived_pace - 8.0, 0.0, 10.0) * 0.02       # a hard pass is harder to time
	elif shot_type == "placed":
		sigma *= 0.62
	elif shot_type == "finesse":
		sigma *= 1.12
	elif shot_type == "driven":
		sigma *= 0.92
	if data.has("penalty"):
		sigma *= 0.6
	if data.has("power"):
		sigma *= 1.0 + maxf(0.0, float(data.power) - 0.85) * 1.5   # blasting it costs accuracy
	# Distinct contact profiles: laces for power, inside boot for finesse,
	# and extra backspin for chips and lofted first-time finishes.
	var dominant_left := String(p.individual.get("dominant_foot", "right")) == "left"
	var pref_foot: float = -1.0 if dominant_left else 1.0
	var foot: float = float(data.get("foot", pref_foot))
	var weak_foot_factor := 1.0 - (1.0 - float(p.technical.get("weak_foot", 0.55))) * (0.65 if foot != pref_foot else 0.0)
	sigma /= maxf(0.55, weak_foot_factor)
	var curl: float = sim.rng.randf_range(8.0, 50.0)
	var back: float = sim.rng.randf_range(-24.0, 12.0)
	if shot_type == "finesse":
		curl = sim.rng.randf_range(42.0, 68.0)
		back = sim.rng.randf_range(-8.0, 8.0)
	elif shot_type == "driven":
		curl = sim.rng.randf_range(0.0, 12.0)
		back = sim.rng.randf_range(-5.0, 4.0)
	elif shot_type == "chip":
		curl = sim.rng.randf_range(4.0, 18.0)
		back = sim.rng.randf_range(12.0, 26.0)
	elif shot_type in ["volley", "half_volley", "first_time"]:
		curl = sim.rng.randf_range(2.0, 28.0)
		back = sim.rng.randf_range(-10.0, 18.0)
	elif shot_type == "one_timer":
		curl = sim.rng.randf_range(2.0, 20.0)
		back = sim.rng.randf_range(-6.0, 4.0)
	elif shot_type == "placed":
		curl = sim.rng.randf_range(4.0, 16.0)
		back = sim.rng.randf_range(-4.0, 3.0)
	if data.has("freekick"):
		curl = 62.0
		back = -14.0
	elif data.has("penalty"):
		curl = 8.0
		back = 0.0
	elif sim.rng.randf() < 0.12:
		curl = 1.0
		back = 0.0
	var aim := Vector2(goal.x, aim_z)
	var turn: Vector3 = ball.spin_for(aim, back, -foot * curl)
	var velocity: Vector3 = ball.solve_air(aim, aim_y, d / speed, turn)
	var off: float = sim.gauss(sigma)
	var flat := Vector2(velocity.x, velocity.z).rotated(off)
	velocity = Vector3(flat.x, velocity.y + sim.gauss(sigma * speed * 0.32) + 0.1, flat.y)
	_register_shot(sim, p, data.xg)
	sim.release(p, velocity, "shot", -1, false, turn.rotated(Vector3.UP, -off))

func _register_shot(sim, p, chance: float) -> void:
	sim.stats[p.team].shots += 1
	sim.stats[p.team].xg += chance
	sim.role_stats[p.role].shots += 1
	sim.last_shot = {"team": p.team, "shooter": p.id, "counted": false}

# ------------------------------------------------------------------ challenges
func _challenges(sim, carrier, dt: float) -> void:
	if carrier.protect > 0.0 or carrier.is_gk and sim.since_turnover < 1.0:
		return
	var at: Vector2 = sim.ball.ground()
	var carrier_skilling: bool = carrier.act.has("skill")
	for o in sim.team_players(1 - carrier.team):
		if sim.user_controls(o):
			_close_t[o.id] = 0.0
			continue                        # his tackles are the person's to make
		var d: float = o.pos.distance_to(at)
		# How long he has been in range: nobody tackles the instant he arrives.
		var in_range: float = (float(_close_t.get(o.id, 0.0)) + dt) if d < 2.6 else 0.0
		_close_t[o.id] = in_range
		if o.is_gk or o.busy() or o.tackle_cd > 0.0:
			continue
		# A ball away from the dribbler's feet invites the tackle.
		var loose_ball: float = 1.0 + 1.3 * clampf(carrier.pos.distance_to(at) - 1.0, 0.0, 1.0)
		var near_goal: Vector2 = sim.local(carrier.pos, carrier.team)
		if near_goal.x > 34.0 and absf(near_goal.y) < 20.0:
			loose_ball *= float(sim.tune.box_tackle)     # last-ditch defending
		var anticipation: float = TacticalAwareness.mental(o, "anticipation")
		var aggression: float = TacticalAwareness.mental(o, "aggression")
		var challenge_readiness: float = lerpf(0.78, 1.22, aggression) * lerpf(0.86, 1.14, anticipation)
		# Timing: he reads the carrier first, goes in as the ball runs away from the
		# foot, and does not bite at a stepover or a feint.
		var decisions: float = TacticalAwareness.mental(o, "decisions")
		var timing := 1.0
		if in_range < lerpf(0.55, 0.2, anticipation):
			timing = 0.0
		else:
			timing *= lerpf(0.6, 1.5, clampf((carrier.touch_since - 0.15) / 0.35, 0.0, 1.0))
			if carrier_skilling:
				timing *= lerpf(0.3, 0.8, decisions)
			if o.jockey and loose_ball < 1.5:
				timing *= 0.45             # patient: he waits for the touch to get away
		if d < 1.7:
			if sim.rng.randf() < float(sim.tune.tackle_rate) * (0.35 + float(o.r.press)) * loose_ball * challenge_readiness * timing * dt:
				if timing > 1.3:
					recv_stats["tackle_timed"] = int(recv_stats.get("tackle_timed", 0)) + 1
				var way: Vector2 = (at + Vector2(sim.ball.vel.x, sim.ball.vel.z) * 0.18 - o.pos).normalized()
				var o_left := Vector2(-way.y, way.x)
				var t_foot := -1.0 if (at - o.pos).dot(o_left) > 0.0 else 1.0
				var behind_carrier: bool = carrier != null and carrier.face.dot((o.pos - carrier.pos).normalized()) < -0.2
				var t_variant := "poke" if behind_carrier else ("block" if d < 1.0 else "lunge")
				o.tackle_cd = 1.7
				o.vel = way * clampf(o.vel.length() + 0.8, 2.0, 4.6)
				sim.start_action(o, "tackle", 1.25, {"face": way, "foot": t_foot, "variant": t_variant})
				return
		elif d < 3.6 and carrier.vel.length() > 4.0:
			var slide_readiness: float = challenge_readiness * lerpf(0.75, 1.2, float(o.r.tackling))
			if sim.rng.randf() < float(sim.tune.slide_rate) * slide_readiness * minf(timing, 1.2) * dt:
				var way: Vector2 = (at + carrier.vel * 0.3 - o.pos).normalized()
				var o_left := Vector2(-way.y, way.x)
				var s_foot := -1.0 if (at - o.pos).dot(o_left) > 0.0 else 1.0
				var s_variant := "hook" if absf(way.angle_to(carrier.vel)) > 0.65 else "straight"
				o.tackle_cd = 5.0
				o.vel = way * 6.5
				o.face = way
				sim.start_action(o, "slide", 1.15, {"face": way, "foot": s_foot, "variant": s_variant})
				return

func _tackle_contact(sim, p) -> void:
	var ball = sim.ball
	var sliding: bool = p.action == "slide"
	if ball.owner < 0:
		if ball.pos.y < 0.8 and p.pos.distance_to(ball.ground()) < (1.9 if sliding else 1.2):
			sim.deflect(p, Vector3(p.face.x * 7.0, 0.4, p.face.y * 7.0))
		return
	var c = sim.players[ball.owner]
	if c.team == p.team or ball.held or p.pos.distance_to(ball.ground()) > (2.1 if sliding else 1.7):
		return
	var behind: bool = c.face.dot((p.pos - c.pos).normalized()) < -0.45
	# Reaching round a body that stands between boot and ball is much harder.
	var screened: bool = p.pos.distance_to(ball.ground()) > p.pos.distance_to(c.pos) + 0.2
	var anticipation: float = TacticalAwareness.mental(p, "anticipation")
	var decisions: float = TacticalAwareness.mental(p, "decisions")
	var win := clampf(float(sim.tune.tackle_win) + (float(p.r.tackling) - float(c.r.dribbling)) * 0.7 + (anticipation - 0.5) * 0.10 + (decisions - 0.5) * 0.06 - (0.18 if behind else 0.0), 0.1, 0.92)
	if screened:
		win *= clampf(0.7 + (float(p.r.strength) - float(c.r.strength)) * 0.8, 0.35, 0.95)
	if sim.rng.randf() < win:
		sim.stats[p.team].tackles += 1
		sim.role_stats[p.role].tackles += 1
		c.touch_cd = 0.9
		c.tackle_cd = 1.2
		# The boot often takes the man's legs along with the ball.
		var lunge: Vector2 = p.face * 1.6
		var clipped: float = sim.rng.randf()
		if sliding and clipped < 0.35:
			sim.knock_down(c, lunge)
		elif clipped < (0.6 if sliding else 0.1):
			sim.stagger(c, lunge)
		if not sliding and sim.rng.randf() < 0.55:
			sim.give_ball(p)
		else:
			var way: Vector2 = p.face.rotated(sim.gauss(0.6))
			var speed: float = 4.0 + sim.rng.randf() * 5.0
			sim.deflect(p, Vector3(way.x * speed, 0.3, way.y * speed))
			p.touch_cd = 0.25
		return
	var foul: float = float(sim.tune.foul_chance) * (1.6 if sliding else 1.0) * (1.8 if behind else 1.0) * (1.4 if screened else 1.0)
	var l: Vector2 = sim.local(c.pos, c.team)
	if l.x > 36.0 and absf(l.y) < 20.0:
		foul *= 0.15
	c.protect = 0.7
	if sim.rng.randf() < foul:
		sim.foul(p, c)
	elif sim.rng.randf() < (0.3 if sliding else 0.05):
		sim.stagger(c, p.face * 1.4)     # contact, nothing given

# ------------------------------------------------------------------ aerial duels
func _aerials(sim) -> void:
	var ball = sim.ball
	if ball.pos.y < 1.2 and ball.vel.y < 3.0:
		return
	var lead: float = float(sim.meta.header.contact)
	var s: Array = ball.state()
	for i in 9:
		s = ball.advance(s[0], s[1], s[2], lead / 9.0)
	var at: Vector3 = s[0]
	if at.y < 1.55 or at.y > 2.55 or absf(at.x) > sim.HL or absf(at.z) > sim.HW:
		return
	var point := Vector2(at.x, at.z)
	for p in sim.players:
		if p.is_gk or p.busy() or p.touch_cd > 0.0 or sim.offside_ids.has(p.id) or (p.pos + p.vel * lead * 0.7).distance_to(point) > 0.85:
			continue
		var l: Vector2 = sim.local(p.pos, p.team)
		# With time and space the ball is brought down instead.
		var time_and_space: bool = sim.nearest_distance(p.pos, 1 - p.team) > 3.5 and absf(l.x) < 36.0 and (s[1] as Vector3).y < 0.0
		var heads_down := false
		if time_and_space:
			# A good header of the ball cushions it down to his feet; otherwise it is left to drop.
			var down_skill: float = float(p.r.heading) * 0.5 + float(p.r.control) * 0.5
			if p.team != ball.last_team or sim.rng.randf() > 0.25 + 0.55 * down_skill:
				continue
			heads_down = true
		var look: Vector2 = (ball.ground() - p.pos).normalized()
		p.vel = (point - p.pos) / lead * 0.8
		var jump_h: float = clampf((at.y - 1.62) * 0.9, 0.05, 0.62)
		var goal_dir: Vector2 = (sim.goal_of(p.team) - p.pos).normalized()
		var h_variant := "diving" if (at.y < 1.68 and p.vel.length() > 3.6) else ("glance" if absf(look.angle_to(goal_dir)) > 0.75 else ("leap" if jump_h > 0.25 else "power"))
		if heads_down:
			h_variant = "down"
		sim.start_action(p, "header", 1.0, {"face": look, "variant": h_variant, "jump": jump_h})
		p.touch_cd = 0.1

func _header_contact(sim, p) -> void:
	var ball = sim.ball
	if ball.owner >= 0 or ball.pos.y < 1.3 or ball.pos.y > 2.8 or p.pos.distance_to(ball.ground()) > 1.25:
		return
	var mine: float = float(p.r.heading) * float(p.r.height) * float(p.r.get("aerial", 1.0)) + sim.rng.randf() * 0.6
	for o in sim.team_players(1 - p.team):
		if o.action == "header" and not o.act_fired and o.pos.distance_to(p.pos) < 1.5:
			if float(o.r.heading) * float(o.r.height) * float(o.r.get("aerial", 1.0)) + sim.rng.randf() * 0.6 > mine:
				return
			o.act_fired = true
	if sim.offside_ids.has(p.id) and ball.kind in ["pass", "cross", "header", "clear"]:
		sim.call_offside(p)
		return
	sim.role_stats[p.role].headers += 1
	if String(p.act.get("variant", "")) == "down":
		_header_down(sim, p)
		return
	if ball.kind in ["pass", "cross"] and ball.last_team == p.team and ball.from_id >= 0 and ball.from_id != p.id:
		sim.stats[p.team].passes_ok += 1
	var l: Vector2 = sim.local(p.pos, p.team)
	var goal: Vector2 = sim.goal_of(p.team)
	ball.from_id = p.id
	if l.x > 34.0 and absf(l.y) < 16.0 and (ball.last_team == p.team or l.x > 41.0):
		var d: float = p.pos.distance_to(goal)
		var chance := clampf(0.32 - d * 0.018, 0.02, 0.25)
		# Head it to the side the keeper has left.
		var keeper = sim.team_player(1 - p.team, 0)
		var far_side: float = -signf(keeper.pos.y) if absf(keeper.pos.y) > 0.3 else (1.0 if sim.rng.randf() < 0.5 else -1.0)
		var aim := Vector2(goal.x, far_side * sim.rng.randf_range(1.2, 2.9))
		var h_var := String(p.act.get("variant", "power"))
		var speed: float = 12.0 + 5.0 * float(p.r.heading) + (2.4 if h_var == "diving" else 0.0)
		# A close-range attacking header is a downward, directed finish; a
		# defensive/longer header remains a clearance or lay-off below.
		var header_height: float = sim.rng.randf_range(0.15, 0.85) if h_var in ["diving", "power"] else sim.rng.randf_range(0.35, 1.35)
		var side_spin: float = sim.gauss(22.0) if h_var == "glance" else sim.gauss(8.0)
		var turn: Vector3 = ball.spin_for(aim, sim.gauss(8.0), side_spin)
		var v: Vector3 = ball.solve_air(aim, header_height, d / speed, turn)
		var sigma: float = (1.25 - float(p.r.heading)) * 0.22 * float(sim.tune.shot_error)
		var flat := Vector2(v.x, v.z).rotated(sim.gauss(sigma))
		v = Vector3(flat.x, v.y + sim.gauss(sigma * 4.0), flat.y)
		_register_shot(sim, p, chance)
		sim.release(p, v, "shot", -1, false, turn)
	elif _flick_on_header(sim, p, l):
		return
	elif l.x < -26.0:
		# Defending: head it high, far and wide of the middle, but not out of play.
		var to: Vector2 = _inside(sim, sim.world(l.x + 18.0 + sim.rng.randf() * 10.0, l.y + signf(l.y + 0.01) * (8.0 + sim.rng.randf() * 6.0), p.team), 5.0)
		sim.release(p, ball.solve_air(to, 0.2, 1.4), "header", -1, false)
	else:
		var best = null
		var best_score := -1e9
		for q in sim.team_players(p.team):
			var d: float = p.pos.distance_to(q.pos)
			if q != p and not q.is_gk and d < 18.0:
				var score: float = sim.nearest_distance(q.pos, 1 - p.team) - d * 0.2 + sim.rng.randf() * 2.0 + (sim.local(q.pos, p.team).x - l.x) * 0.12
				if score > best_score:
					best_score = score
					best = q
		var to: Vector2 = best.pos if best != null else p.pos + p.face * 12.0
		to = _inside(sim, to + Vector2(sim.gauss(1.2), sim.gauss(1.2)), 3.0)
		sim.release(p, ball.solve_air(to, 0.2, 0.5 + p.pos.distance_to(to) * 0.04), "header", best.id if best != null else -1, true)

# The forehead takes the pace off a dropping ball and nods it down just ahead of him,
# so he can play on from it. A poor touch gets it away from him.
func _header_down(sim, p) -> void:
	var ball = sim.ball
	var skill: float = float(p.r.heading) * 0.5 + float(p.r.control) * 0.5
	var way: Vector2 = p.face.rotated(sim.gauss((1.0 - skill) * 0.5))
	var carry: float = 1.2 + (1.0 - skill) * 2.2
	var flat: Vector2 = p.vel * 0.5 + way * carry
	sim.deflect(p, Vector3(flat.x, 0.5, flat.y))
	p.touch_cd = 0.3
	recv_stats["header_down"] = int(recv_stats.get("header_down", 0)) + 1

# A fast ball into a striker's head is glanced on to a runner beyond him.
func _flick_on_header(sim, p, l: Vector2) -> bool:
	var ball = sim.ball
	if not (p.role in ["ST", "W", "AM"]) or ball.last_team != p.team or l.x < -8.0:
		return false
	var incoming := Vector2(ball.vel.x, ball.vel.z)
	if incoming.length() < 9.0 or incoming.dot(Vector2(sim.dir(p.team), 0.0)) < 2.0:
		return false
	var line: float = sim.offside_line(p.team)
	var best = null
	var best_score := -1e9
	for q in sim.team_players(p.team):
		if q == p or q.is_gk or q.down():
			continue
		var ql: Vector2 = sim.local(q.pos + q.vel * 0.8, p.team)
		var d: float = p.pos.distance_to(q.pos)
		if ql.x < l.x + 5.0 or ql.x > line or d < 6.0 or d > 28.0:
			continue
		var score: float = sim.nearest_distance(q.pos, 1 - p.team) - d * 0.12 + (2.0 if q.run_t > 0.0 else 0.0)
		if score > best_score:
			best_score = score
			best = q
	if best == null or sim.rng.randf() > 0.35 + 0.5 * TacticalAwareness.mental(p, "vision"):
		return false
	var to: Vector2 = best.pos + best.vel * clampf(p.pos.distance_to(best.pos) / 14.0, 0.3, 1.4)
	to += Vector2(sim.gauss(1.2), sim.gauss(1.2))
	ball.from_id = p.id
	sim.release(p, ball.solve_air(to, 0.2, 0.55 + p.pos.distance_to(to) * 0.035), "header", best.id, true)
	best.run_t = 2.0
	best.run_kind = "behind"
	recv_stats["flick_on"] = int(recv_stats.get("flick_on", 0)) + 1
	return true

# ------------------------------------------------------------------ ball
func carry_ball(sim, p, dt: float) -> void:
	var ball = sim.ball
	var old: Vector3 = ball.pos
	var left := Vector2(-p.face.y, p.face.x)
	p.touch_since += dt
	p.arrived_t += dt
	if ball.held:
		var forward := 0.36
		var height := 1.15 * float(p.r.height)
		if p.action == "punt":
			var a := clampf(p.act_t / maxf(0.01, p.act_contact), 0.0, 1.0)
			forward = lerpf(0.4, 0.45, a)
			height = lerpf(1.15, 0.3, a * a)
		elif p.action == "throw_in":
			forward = 0.26
			height = 2.0
		elif p.action == "gk_throw":
			height = 1.35
		var q: Vector2 = p.pos + p.face * forward
		ball.pos = Vector3(q.x, height, q.y)
	elif p.action != "":
		p.touch_prep = 0.0
		_ball_in_action(sim, p, dt)
	else:
		_dribble(sim, p, dt)
		return
	ball.vel = (ball.pos - old) / dt
	ball.spin = Vector3.ZERO if ball.held else ball.rolling_spin(ball.vel)

# The ball while the carrier is kicking, controlling or showing a skill. Nothing
# holds or drags it: it rolls by physics and only changes pace when a boot, sole
# or chest actually touches it (the contact points below).
func _ball_in_action(sim, p, dt: float) -> void:
	var ball = sim.ball
	ball.integrate(dt)
	if p.action == "dragback":
		var t: float = p.act_t * p.act_rate
		var from: Vector2 = p.act.from
		var exit: Vector2 = p.act.exit
		if t >= 0.1 and not p.act.has("dragged"):
			p.act["dragged"] = true        # the sole stops it and rolls it back under the body
			_roll_ball_to(sim, p, p.pos + from * 0.1, p.vel * 0.5)
		if t >= 0.42:
			p.act["face"] = exit
			p.vel = p.vel.move_toward(exit * 3.2, 14.0 * dt)
			if not p.act.has("pushed"):
				p.act["pushed"] = true     # and the other foot pushes it out the new way
				_roll_ball_to(sim, p, p.pos + exit * 0.9, p.vel)

# Running with the ball is a series of touches. Between them it is a free ball:
# it rolls, slows, skids and bounces by the physics, and the dribbler has to run
# onto it. A touch only happens when the ball is at his feet, so it can be late,
# heavy or away from him, and an opponent can take it.
func _dribble(sim, p, dt: float) -> void:
	var ball = sim.ball
	var left := Vector2(-p.face.y, p.face.x)
	var rel: Vector2 = ball.ground() - p.pos
	var d := rel.length()
	var ahead := rel.dot(p.face)
	var speed: float = p.vel.length()
	if d > 3.2:
		sim.loose(p, ball.vel)
		return
	ball.integrate(dt)
	if d < 0.34 and ball.pos.y < 0.45:
		# Keep the ball from clipping inside the player's body capsule.
		var push_dir: Vector2 = (p.vel.normalized() if p.vel.length() > 0.5 else p.face)
		_place_front_touch(ball, p, push_dir, 0.40)
		rel = ball.ground() - p.pos
		d = rel.length()
		ahead = rel.dot(p.face)
	if p.touch_prep > 0.0:
		p.touch_prep -= dt
		if p.touch_prep <= 0.0:
			p.touch_prep = 0.0
			if p.pos.distance_to(ball.ground()) < 1.25 and ball.pos.y < 0.45:
				_touch(sim, p)
		return
	if ball.pos.y > 0.4 or p.touch_since < 0.14 or not p.pending.is_empty():
		return
	# A ball that is still pulling away from him is not yet to be played.
	var drifting: float = (Vector2(ball.vel.x, ball.vel.z) - p.vel).dot(p.face)
	var behind: bool = ahead < 0.24 and d < 1.15
	var at_feet: bool = d < 0.90 and ahead < 0.65 and (drifting < 0.45 or d < 0.52)
	# Standing over a ball only counts as settled when it actually sits cleanly in front of the boots.
	var settled: bool = speed < 0.8 and d < 0.95 and ahead > 0.40 and d > 0.42 and (carry_point - ball.ground()).length() < 0.9
	if (at_feet or behind) and not settled:
		p.touch_prep = 0.09
		p.touch_foot = sim.feet.strong_side(sim, p)
		var plan := _touch_plan(sim, p)
		sim.feet.begin_touch(sim, p, 0.09, int(plan.surface), plan.dir)

# Which part of the boot plays the next dribbling touch, and the direction it pushes. Close control is
# played with the side of the foot, not poked with the toe: a push towards the foot's own side is an
# outside-of-the-foot touch, a push across the body is an inside-of-the-foot touch, and a straight
# carry at running pace uses the outside. It draws no random number (the real touch in _touch() does
# that), so it changes the picture and the boot geometry, not the match.
func _touch_plan(sim, p) -> Dictionary:
	var ball = sim.ball
	var rel: Vector2 = ball.ground() - p.pos
	if rel.dot(p.face) < 0.18:
		return {"surface": 2, "dir": p.face}          # ball behind or underneath: outside-foot hook
	var want: Vector2 = carry_point - ball.ground()
	var turn: float = p.face.angle_to(want) if want.length() > 0.4 else 0.0
	turn = clampf(turn, -0.9, 0.9)
	var surface := 1
	if absf(turn) > 0.12:
		surface = 2 if (turn > 0.0) == (p.touch_foot > 0.0) else 1
	elif absf(turn) <= 0.12:
		# A straight carry is pushed with the outside-front corner of the boot,
		# at walking or running pace; turns still use the appropriate side edge.
		surface = 3
	return {"surface": surface, "dir": p.face.rotated(turn)}

func _touch(sim, p) -> void:
	var ball = sim.ball
	var speed: float = p.vel.length()
	var rel: Vector2 = ball.ground() - p.pos
	var space: float = sim.nearest_distance(p.pos, 1 - p.team)
	var control: float = p.r.control
	var skill: float = p.r.dribbling
	if rel.dot(p.face) < 0.18:
		# The ball is behind or trapped underneath: hook and sweep it cleanly out in front.
		if rel.length() > 1.25:
			return
		var spot: Vector2 = p.pos + p.vel * 0.35 + p.face * 0.66
		var gap_vec: Vector2 = spot - ball.ground()
		var pull: Vector2 = p.vel * 0.95 + gap_vec.normalized() * clampf(gap_vec.length() / 0.30, 1.4, 4.2)
		pull = pull.rotated(sim.gauss((1.0 - skill) * 0.10))
		var hook_lift := clampf(0.62 + speed * 0.045 + (1.0 - control) * 0.18, 0.62, 1.0)
		ball.vel = sim.feet.strike(sim, p, Vector3(pull.x, hook_lift, pull.y), true)
		ball.spin = ball.rolling_spin(ball.vel) + Vector3(0.0, 0.7, 0.0)
		p.touch_since = 0.0
		return
	var want: Vector2 = carry_point - ball.ground()
	var turn: float = p.face.angle_to(want) if want.length() > 0.4 else 0.0
	var way: Vector2 = p.face.rotated(clampf(turn, -0.9, 0.9) + sim.gauss((1.0 - skill) * 0.09))
	if p.shield and p.contact_id >= 0:
		# Kept on the far side of the body from the marker.
		var away: Vector2 = (p.pos - sim.players[p.contact_id].pos).normalized()
		way = (way * 0.6 + away * 0.4).normalized()
	# Long touches into space, short ones in traffic or while turning.
	var lead := clampf(0.15 + 0.12 * (speed - 1.5), 0.13, 1.1)
	# Close control shortens the touch in traffic; a sprinting player deliberately
	# pushes the ball farther into open grass and must then run onto it.
	var sprinting := speed > 5.0 and space > 3.5
	lead *= clampf(space / 4.5, 0.45, 1.5) * (1.25 - 0.45 * control)
	lead *= clampf(1.0 - absf(turn) * 0.5, 0.3, 1.0)
	if sprinting:
		lead = minf(1.45, lead * 1.35)
	elif space < 1.8:
		lead *= 0.68
	var slowing: float = ball.roll_resistance + 0.02 * speed * speed
	var push: float = speed + sqrt(2.0 * slowing * lead)
	var reach_ahead: float = maxf(3.0, push * 0.9)
	if _room(sim, ball.ground(), way) < reach_ahead + 1.0:
		# Running out of pitch: turn the touch infield, take it short and re-aim the run.
		way = _keep_dir(sim, ball.ground(), way, reach_ahead)
		push = minf(push, maxf(1.6, speed * 0.75))
		carry_point = _inside(sim, p.pos + way * 6.0, 2.5)
	push *= 1.0 + sim.gauss((1.0 - skill) * 0.08)
	# A boot touch can lift the ball a few centimetres; pace and poor control
	# increase the hop slightly, while the ball still settles through real gravity.
	var touch_lift := clampf(0.72 + speed * 0.045 + (1.0 - control) * 0.22, 0.72, 1.15)
	ball.vel = sim.feet.strike(sim, p, Vector3(way.x * push, touch_lift, way.y * push), true)
	ball.spin = ball.rolling_spin(ball.vel) + Vector3(0.0, 0.9, 0.0)
	p.touch_since = 0.0

# First player along the ball's path this step gets a chance to play it.
func contest_ball(sim, before: Vector3) -> void:
	var ball = sim.ball
	var a := Vector2(before.x, before.z)
	var seg: Vector2 = ball.ground() - a
	var l2 := maxf(0.0001, seg.length_squared())
	var found: Array = []
	for p in sim.players:
		if p.touch_cd > 0.0 or (p.busy() and not p.action in ["tackle", "cheer"]):
			continue
		if sim.offside_ids.has(p.id):
			# Players know when they are offside and mostly leave the ball.
			p.touch_cd = 0.3
			if p.id != ball.target_id or sim.rng.randf() < 0.1:
				continue
		var reach: float = 0.72 if p.team == ball.last_team else float(sim.tune.cut_reach)
		if p.id == ball.target_id:
			reach = 1.0
		if ball.kind == "shot" and p.team != ball.last_team:
			reach = float(sim.tune.block_reach)      # throwing a leg at it
		if p.is_gk:
			reach = 1.1
		var s := clampf((p.pos - a).dot(seg) / l2, 0.0, 1.0)
		var d: float = p.pos.distance_to(a + seg * s)
		var y := lerpf(before.y, ball.pos.y, s)
		var top := (2.3 if p.is_gk else 1.65) * float(p.r.height)
		if d < reach and y < top:
			found.append([s * seg.length() + d * 0.5, p, d, y])
	found.sort_custom(func(x, z): return x[0] < z[0])
	for f in found:
		var q = f[1]
		var d: float = f[2]
		var y: float = f[3]
		var speed: float = (ball.vel - Vector3(q.vel.x, 0.0, q.vel.y)).length()
		var mine: bool = q.team == ball.last_team
		if q.is_gk:
			var l: Vector2 = sim.local(q.pos, q.team)
			var box: bool = l.x < -36.0 and absf(l.y) < 20.0
			var back_pass: bool = mine and ball.kind in ["pass", "throw"]
			if ball.kind == "shot" and speed > 9.0:
				continue
			if box and not back_pass:
				var look: Vector2 = (ball.ground() - q.pos).normalized()
				sim.give_ball(q, true)
				if sim.phase == "play":
					sim.start_action(q, "gk_scoop" if y < 0.7 else "gk_catch", 1.5, {"face": look, "mode": "done"})
				return
		if ball.kind == "shot":
			if mine:
				continue
			q.touch_cd = 0.5
			# A block depends on how squarely the body is on the line, not on a flat dice roll.
			var squareness: float = clampf(1.0 - d / maxf(0.1, float(sim.tune.block_reach)), 0.0, 1.0)
			if d < float(sim.tune.block_reach) and sim.rng.randf() < 0.2 + 0.5 * squareness:
				# Phase 4: a solid body, not a random re-aim; see MatchSim.body_rebound.
				sim.body_rebound(q, sim.rng.randf_range(0.2, 0.45), 3.5)
				return
			continue
		var receiver: bool = q.id == ball.target_id
		if mine and not receiver and ball.target_id >= 0 and d > 0.45:
			continue
		# Slow or loose balls within easy reach should be collected reliably instead of
		# whiffing and locking out the player to orbit around the ball.
		var slow_loose: bool = y < 0.65 and (ball.kind == "loose" or ball.vel.length() < 5.0)
		var chance := 0.96 if (receiver or slow_loose) else (0.58 if mine else 0.34)
		chance -= maxf(0.0, speed - 11.0) * 0.045 * (1.3 - float(q.r.control))
		if y > 0.9:
			chance -= 0.14
		if sim.rng.randf() < clampf(chance, 0.15, 0.99):
			sim.give_ball(q)
			return
		q.touch_cd = 0.22 if slow_loose else 0.45
		# Most of the time a mistimed or unseen ball simply runs past (through the legs,
		# behind the man, a leave); only now and then does a boot get a stray touch on it.
		var stray: float = 0.0 if receiver else (0.22 if mine else 0.15)
		if sim.rng.randf() < stray:
			var v: Vector3 = ball.vel
			var flat = Vector2(v.x, v.z).rotated(sim.gauss(0.7)) * sim.rng.randf_range(0.45, 0.8)
			sim.deflect(q, Vector3(flat.x, sim.rng.randf() * 1.2, flat.y))
			return

# ------------------------------------------------------------------ receiving a free ball
# A player does not wait for the ball to land on him. When a free ball is about to
# reach him he steps into its line, turns to face it and plays a receiving action
# (control with the foot, or the chest), timed so the contact frame meets the ball.
# What happens to the ball is decided at that frame by _receive_attempt: a clean
# cushion, a heavy touch, a scuff, or a miss where the ball simply runs on.
# Arrival estimate for an off-ball run. It respects the player's current momentum,
# acceleration, top speed, fatigue and the time needed to turn towards the target.
func _arrival_time(p, point: Vector2) -> float:
	var offset: Vector2 = point - p.pos
	var distance: float = maxf(0.0, offset.length() - 0.6)
	if distance <= 0.05:
		return 0.0
	var direction: Vector2 = offset.normalized()
	var top: float = maxf(1.0, float(p.r.get("top_speed", 6.0)) * (1.0 - p.fatigue))
	var acceleration: float = clampf(float(p.r.get("accel", 4.5)), 2.0, 8.0)
	var facing_error: float = absf(p.face.angle_to(direction))
	var turn_time: float = facing_error / lerpf(7.0, 4.5, clampf(p.vel.length() / top, 0.0, 1.0))
	var initial_speed: float = clampf(p.vel.dot(direction), 0.0, top)
	var accelerate_distance: float = maxf(0.0, (top * top - initial_speed * initial_speed) / (2.0 * acceleration))
	var travel_time := 0.0
	if distance <= accelerate_distance:
		travel_time = (sqrt(initial_speed * initial_speed + 2.0 * acceleration * distance) - initial_speed) / acceleration
	else:
		travel_time = (top - initial_speed) / acceleration + (distance - accelerate_distance) / top
	return turn_time + travel_time

# While the receiving action runs up to its contact he keeps shuffling to the ball.
func _adjust_receivers(sim) -> void:
	var ball = sim.ball
	for p in sim.players:
		if p.act_fired or not p.act.has("recv") or not p.action in ["control", "chest"]:
			continue
		var left: float = maxf(0.08, p.act_contact - p.act_t)
		var s: Array = ball.state()
		for i in 4:
			s = ball.advance(s[0], s[1], s[2], left / 4.0)
		var meet := Vector2((s[0] as Vector3).x, (s[0] as Vector3).z)
		var want: Vector2 = (meet - p.face * 0.45 - p.pos) / left
		p.vel = p.vel.move_toward(want.limit_length(5.0), 1.6)

func _anticipate(sim) -> void:
	_adjust_receivers(sim)
	var ball = sim.ball
	if sim.phase != "play" or ball.held or ball.kind == "shot":
		return
	var flat_speed := Vector2(ball.vel.x, ball.vel.z).length()
	# High deliveries remain playable: the receiver can adjust under the ball
	# and cushion with the upper body, or contest it with the existing header duel.
	if flat_speed < 1.8 or ball.pos.y > 2.55:
		return
	var at: Vector2 = ball.ground()
	var path := PackedVector3Array()
	var claimed: Array = []
	for q in sim.players:
		if q.action in ["control", "chest"] and q.act.has("recv"):
			claimed.append([q.team, q.act.recv])
	for p in sim.players:
		if p.is_gk or p.busy() or p.touch_cd > 0.0 or p.down() or p.pos.distance_to(at) > 14.0:
			continue
		if sim.offside_ids.has(p.id) or p.recv_flight == ball.flight:
			continue
		var receiver: bool = p.id == ball.target_id
		var mine: bool = p.team == ball.last_team
		if mine and not receiver and ball.target_id >= 0:
			continue                      # a team-mate is on it
		if path.is_empty():
			path = ball.predict(1.2)
		var anticipation: float = TacticalAwareness.mental(p, "anticipation")
		var reactions: float = TacticalAwareness.mental(p, "reactions", anticipation)
		var delay: float = lerpf(0.3, 0.1, anticipation * 0.6 + reactions * 0.4)
		# His reaction time is spent once, from when he first reads this ball.
		var seen: Array = _seen.get(p.id, [-1, 0.0])
		if seen[0] != ball.flight:
			seen = [ball.flight, ball.age]
			_seen[p.id] = seen
		if mine:
			delay = maxf(0.0, delay - (ball.age - float(seen[1])))
		var hit := -1
		for i in path.size():
			var q: Vector3 = path[i]
			if q.y > 2.35:
				continue
			var t: float = i * 0.1
			var arrival: float = _arrival_time(p, Vector2(q.x, q.z)) + delay
			if arrival <= t + 0.025:
				hit = i
				break
		if hit < 0:
			continue
		var point3: Vector3 = path[hit]
		var point := Vector2(point3.x, point3.z)
		var chest: bool = point3.y > 0.5
		var info: Dictionary = sim.meta["chest" if chest else "control"]
		var rate: float = 1.0 if chest else 1.1
		var lead: float = float(info.contact) / rate
		# Time until the ball is there: exact from its pace for a ball on the grass,
		# else the 0.1 s step of the prediction.
		# Use the simulated ball trajectory's arrival time; flat speed divided by
		# distance is wrong once drag, spin and rolling resistance start working.
		var eta: float = hit * 0.1
		if eta > lead + 0.03:
			continue                      # not yet: keep running to the line first
		# One man per ball on a team, and a rival only commits some of the time.
		var taken := false
		for c in claimed:
			if c[0] == p.team and (c[1] as Vector2).distance_to(point) < 3.0:
				taken = true
		if taken:
			continue
		# Do not send a player into a losing aerial/ground race unless he is the
		# designated receiver. The opponent still gets a reaction/anticipation
		# allowance, so attributes influence contested loose balls without magic.
		if not receiver:
			var rival_eta := 99.0
			var rival_anticipation := 0.5
			for rival in sim.team_players(1 - p.team):
				if rival.is_gk or rival.busy() or rival.down() or rival.touch_cd > 0.0:
					continue
				var rival_time: float = _arrival_time(rival, point)
				if rival_time < rival_eta:
					rival_eta = rival_time
					rival_anticipation = TacticalAwareness.mental(rival, "anticipation")
			if rival_eta + 0.12 < eta and sim.rng.randf() > 0.2 + 0.45 * rival_anticipation:
				continue
		p.recv_flight = ball.flight
		if not receiver and not mine and sim.rng.randf() > 0.35 + 0.6 * anticipation:
			continue                      # reads it late, or leaves it
		var look: Vector2 = point - p.pos
		if look.length() < 0.25:
			look = at - p.pos
		if look.length() < 0.05:
			look = p.face
		look = look.normalized()
		if absf(p.face.angle_to(look)) > 2.0:
			continue                      # ball is behind him: no pretending
		# Step into the line of the ball, no faster than he can run.
		var run: Vector2 = point - p.pos
		var need: float = run.length() / maxf(0.15, eta)
		var top: float = maxf(1.0, float(p.r.get("top_speed", 6.0)) * (1.0 - p.fatigue))
		if run.length() > 0.3:
			p.vel = p.vel.lerp(run.normalized() * minf(need, top), 0.6)
		var r_left := Vector2(-look.y, look.x)
		var r_foot := -1.0 if (at - point).dot(r_left) > 0.0 else 1.0
		var space_at: float = sim.nearest_distance(point, 1 - p.team)
		var reaching: bool = run.length() > 0.9 and need > top * 0.92
		var plan: Dictionary = _best_receive_exit(sim, p, point, look, space_at, chest, point3.y, flat_speed, reaching)
		var r_variant := String(plan.variant)
		var exit_yaw := float(plan.exit_yaw)
		var exit_dir: Vector2 = plan.exit_dir
		var stance_face := look.rotated(clampf(exit_yaw * 0.42, -0.85, 0.85)) if r_variant in ["open_turn", "burst_touch", "chest_turn", "outside_foot"] else look
		# Play it first time instead of controlling it, when the situation asks for it.
		var one_touch: Dictionary = {}
		var dummy: Dictionary = {}
		if not chest and not reaching and not sim.user_controls(p):
			one_touch = _first_time_strike(sim, p, point, space_at, point3.y)
			if one_touch.is_empty() and receiver and mine:
				dummy = _dummy_plan(sim, p, point, space_at, flat_speed, point3.y)
				if dummy.is_empty():
					one_touch = _one_touch_plan(sim, p, point, space_at, flat_speed, point3.y)
		if not one_touch.is_empty():
			var pass_dir: Vector2 = (Vector2(one_touch.point) - point).normalized()
			var turn_back: float = absf(look.angle_to(pass_dir))
			r_variant = "volley_pass" if bool(one_touch.get("volley", false)) else "one_touch"
			if one_touch.has("strike"):
				if turn_back > 1.9:
					one_touch = {}
			elif turn_back > 2.1:
				# The target is behind him: only a back-heel can play it first time.
				if TacticalAwareness.mental(p, "flair", 0.5) > 0.55 and float(p.r.control) > 0.6 and Vector2(one_touch.point).distance_to(point) < 16.0 and not bool(one_touch.get("is_cross", false)):
					one_touch["backheel"] = true
					r_variant = "backheel"
				else:
					one_touch = {}
			elif not one_touch.has("strike") and not bool(one_touch.get("volley", false)) and not bool(one_touch.get("is_cross", false)) and flat_speed > 9.0 and turn_back < 0.7 and sim.local(Vector2(one_touch.point), p.team).x - sim.local(point, p.team).x > 8.0 and (p.role in ["ST", "AM", "W"] or TacticalAwareness.mental(p, "flair", 0.5) > 0.55):
				one_touch["flick"] = true
				r_variant = "flick_on"
		if not one_touch.is_empty():
			var pass_dir2: Vector2 = (Vector2(one_touch.point) - point).normalized()
			exit_dir = pass_dir2
			exit_yaw = clampf(look.angle_to(pass_dir2), -1.6, 1.6)
			stance_face = look.rotated(clampf(exit_yaw * 0.6, -1.0, 1.0))
		elif not dummy.is_empty():
			r_variant = "dummy"
			exit_dir = Vector2(ball.vel.x, ball.vel.z).normalized()
			exit_yaw = 0.0
			stance_face = look
			ball.target_id = int(dummy.mate)
		var act_data := {
			"face": stance_face, "recv": point, "foot": r_foot,
			"variant": r_variant, "exit_dir": exit_dir, "exit_yaw": exit_yaw
		}
		if not one_touch.is_empty():
			act_data["one_touch"] = one_touch
		if not dummy.is_empty():
			act_data["dummy"] = dummy
		sim.start_action(p, "chest" if chest else "control", rate, act_data)
		recv_stats.attempts += 1
		claimed.append([p.team, point])

# Outcome bands of a receiving touch (score = skill - difficulty). Tuned so a routine
# pass to a good player is controlled about 85% of the time, with the rest heavy
# touches, scuffs and the odd ball that simply runs on; rivals stretching for it
# and weak receivers fail more.
const CLEAN_AT := 0.34
const HEAVY_AT := 0.14

# The contact frame of a receiving action meets a ball nobody holds yet.
func _receive_attempt(sim, p) -> void:
	var ball = sim.ball
	if ball.owner >= 0 or ball.held:
		return                            # someone else got there; the action just plays out
	if String(p.act.get("variant", "")) == "dummy":
		# He steps over it and lets it run on to the man behind him.
		p.touch_cd = 0.7
		recv_stats["dummy"] = int(recv_stats.get("dummy", 0)) + 1
		return
	var chest: bool = p.action == "chest"
	var rel: Vector2 = ball.ground() - p.pos
	var gap: float = rel.length()
	var rel_v : Vector2 = Vector2(ball.vel.x, ball.vel.z) - p.vel
	var closing: float = -rel.normalized().dot(rel_v) if gap > 0.01 else 1.0
	var height_ok: bool = (ball.pos.y > 0.4 and ball.pos.y < 2.25) if chest else ball.pos.y < 0.65
	var reach: float = 1.30
	if gap > reach or not height_ok:
		# Early or late by a few hundredths: hold the pose and look again, else it is a miss.
		var waits: int = int(p.act.get("waits", 0))
		if closing > 0.5 and gap < 3.0 and waits < 4 and p.act_t + 0.07 < p.act_len - 0.12:
			p.act["waits"] = waits + 1
			p.act_fired = false
			p.act_contact = p.act_t + 0.06
		else:
			p.touch_cd = 0.3              # beaten by it: the ball runs on
			recv_stats.miss += 1
		return
	var control: float = float(p.r.control)
	var composure: float = TacticalAwareness.mental(p, "composure")
	var space: float = sim.nearest_distance(p.pos, 1 - p.team)
	var rival: bool = p.team != ball.last_team
	var pace: float = rel_v.length()
	var difficulty := 0.0
	difficulty += maxf(0.0, pace - 8.0) * 0.045             # hard-hit ball
	difficulty += clampf((gap - 0.5) / 0.65, 0.0, 1.0) * 0.30  # stretching for it
	difficulty += 0.12 if ball.pos.y > 0.3 else 0.0           # bouncing or dropping
	difficulty += clampf((ball.pos.y - 1.2) / 1.0, 0.0, 0.18) # higher upper-body control is harder
	difficulty += 0.12 if rival else 0.0                      # not set to receive it
	difficulty += clampf((2.0 - space) / 2.0, 0.0, 1.0) * 0.10 # marker on his back
	difficulty += 0.08 if p.vel.length() > 5.0 else 0.0       # receiving at full stride
	if p.act.has("one_touch"):
		difficulty += 0.05 + clampf(pace - 6.0, 0.0, 8.0) * 0.012   # no time to settle it first
		if bool(p.act.one_touch.get("volley", false)):
			difficulty += 0.06                                      # met in the air
	var skill: float = 0.8 * control + 0.2 * composure
	var score: float = skill - difficulty + sim.gauss(0.14)
	var incoming := Vector2(ball.vel.x, ball.vel.z)
	if score >= CLEAN_AT:
		recv_stats.clean += 1
		sim.give_ball(p)
		if ball.owner == p.id:
			if p.act.has("one_touch"):
				_one_touch_release(sim, p)
			elif chest:
				_chest_touch(sim, p)
			else:
				_control_touch(sim, p)
		return
	p.touch_cd = 0.35
	if score >= HEAVY_AT:
		recv_stats.heavy += 1
		# Heavy touch: it gets a foot or chest but runs away from him a few metres.
		var way: Vector2 = _keep_dir(sim, p.pos, incoming.normalized().rotated(sim.gauss(0.35)), 6.0)
		var keep: float = clampf(0.22 + 0.8 * (CLEAN_AT - score), 0.22, 0.5)
		var flat: Vector2 = way * minf(incoming.length() * keep, 7.0) + p.vel * 0.5
		sim.deflect(p, Vector3(flat.x, (1.6 + sim.rng.randf() * 1.2) if chest else 0.0, flat.y))
	elif sim.rng.randf() < (0.3 if rival else 0.45):
		recv_stats.scuff += 1
		# Scuffed: it hits the wrong part of the boot and squirts off at an angle.
		var way: Vector2 = _keep_dir(sim, p.pos, incoming.normalized().rotated(sim.gauss(0.5) + signf(sim.gauss(1.0)) * 0.5), 5.0)
		var flat: Vector2 = way * incoming.length() * sim.rng.randf_range(0.3, 0.55)
		sim.deflect(p, Vector3(flat.x, sim.rng.randf() * 1.5, flat.y))
	else:
		recv_stats.miss += 1          # it goes under his foot / past him untouched
