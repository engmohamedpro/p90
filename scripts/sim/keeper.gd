# Goalkeeper: positioning, shot stopping with timed dives, claiming crosses,
# smothering at an attacker's feet. Clip timings and hand positions come from
# data/anim_meta.json so the animated hands arrive where the ball is.
extends RefCounted

const TacticalAwareness := preload("res://scripts/sim/tactical_awareness.gd")

var pending := [null, null]

func cancel_shot(_sim) -> void:
	pending = [null, null]

func on_shot(sim, shooter) -> void:
	var team: int = 1 - shooter.team
	var k = sim.team_player(team, 0)
	# Phase 5: a keeper's shot reaction is a human band (tuning.react_keeper,
	# [slow, fast] = [0.35, 0.20] s by default) placed by skill and slowed by fatigue;
	# the old single 0.11 s constant was superhuman.
	var reaction_time: float = TacticalAwareness.reaction_delay(sim, k, sim.tune.get("react_keeper", [0.35, 0.20]))
	pending[team] = {"t": 0.0, "react": maxf(0.05, reaction_time)}
	k.target = k.pos

func may_come_for(sim, p, point: Vector2) -> bool:
	var l: Vector2 = sim.local(point, p.team)
	if l.x < -37.0 and absf(l.y) < 19.0:
		return true
	var gap: float = sim.nearest_distance(point, 1 - p.team) - p.pos.distance_to(point)
	if l.x < -28.0 and absf(l.y) < 22.0 and gap > 2.5:
		return true
	# Sweeping: a ball played in behind a high line is his to clear if he is clearly first to it.
	return l.x < -20.0 and absf(l.y) < 24.0 and gap > 3.5 and sim.ball.kind in ["pass", "cross", "header", "clear"] and _line_height(sim, p.team) > -33.0

# Average depth of the centre-backs in front of him, team-local.
func _line_height(sim, team: int) -> float:
	var total := 0.0
	var n := 0
	for q in sim.team_players(team):
		if q.role == "CB":
			total += sim.local(q.pos, team).x
			n += 1
	return total / float(n) if n > 0 else -40.0

func update(sim, dt: float) -> void:
	for team in 2:
		var k = sim.team_player(team, 0)
		if k.busy():
			_drive(sim, k, dt)
			continue
		k.ik_weight = 0.0
		if sim.ball.owner == k.id:
			continue
		if pending[team] != null:
			_respond(sim, k, team, dt)
			continue
		if _claim(sim, k) or _smother(sim, k):
			continue
		if sim.shape.chaser[team] == k.id and sim.ball.owner < 0:
			continue
		_position(sim, k)

func update_motion_only(sim, dt: float) -> void:
	for team in 2:
		var k = sim.team_player(team, 0)
		if k.busy():
			_drive(sim, k, dt)

func _position(sim, k) -> void:
	var b: Vector2 = sim.ball.ground()
	var goal: Vector2 = sim.world(-52.5, 0.0, k.team)
	var bl: Vector2 = sim.local(b, k.team)
	var distance := goal.distance_to(b)
	var positioning: float = TacticalAwareness.mental(k, "positioning", 0.72)
	var anticipation: float = TacticalAwareness.mental(k, "anticipation", 0.72)
	var out := clampf(6.0 + bl.x * 0.22, 5.5, 16.0) if bl.x > -8.0 else clampf(distance * 0.08, 0.7, 3.0)
	# Better-positioned keepers hold a more useful starting depth and shade
	# toward the ball sooner; conservative keepers stay closer to their line.
	out *= lerpf(0.78, 1.12, positioning)
	var charging := false
	var carrier = sim.players[sim.ball.owner] if sim.ball.owner >= 0 else null
	if carrier != null and carrier.team != k.team and bl.x < -22.0 and absf(bl.y) < 24.0 and carrier.vel.length() > 2.5 and not carrier.down():
		# One on one: with nobody goal-side of him he comes out to cut the angle.
		var cover := 0
		for q in sim.team_players(k.team):
			if q != k and not q.is_gk and sim.local(q.pos, k.team).x < bl.x - 0.5 and q.pos.distance_to(carrier.pos) < 9.0:
				cover += 1
		if cover == 0:
			var nerve: float = TacticalAwareness.mental(k, "bravery", 0.7)
			out = maxf(out, minf(distance * lerpf(0.22, 0.34, nerve), 10.5))
			charging = true
	var target := goal + (b - goal).normalized() * minf(out, distance * 0.5)
	var lateral_read: float = clampf(sim.ball.vel.z * (0.10 + anticipation * 0.12), -2.2, 2.2)
	target.y += lateral_read
	var l: Vector2 = sim.local(target, k.team)
	l.x = clampf(l.x, -51.9, -36.0)
	k.target = sim.world(l.x, l.y, k.team)
	k.sprint = k.pos.distance_to(k.target) > (3.0 if charging else 8.0)
	k.pace = 1.45 if charging else 1.25

# Where and when the ball crosses the vertical plane through `origin` whose
# normal is `normal` (the ball travels against the normal).
func _forecast(sim, origin: Vector2, normal: Vector2) -> Dictionary:
	var ball = sim.ball
	var s: Array = ball.state()
	var t := 0.0
	while t < 2.5:
		var n: Array = ball.advance(s[0], s[1], s[2], 1.0 / 60.0)
		var a: Vector3 = s[0]
		var b: Vector3 = n[0]
		var da := (Vector2(a.x, a.z) - origin).dot(normal)
		var db := (Vector2(b.x, b.z) - origin).dot(normal)
		if da >= 0.0 and db < 0.0:
			var f := da / (da - db)
			return {"t": t + f / 60.0, "point": a.lerp(b, f)}
		s = n
		t += 1.0 / 60.0
	return {}

func _respond(sim, k, team: int, dt: float) -> void:
	var info: Dictionary = pending[team]
	info.t += dt
	if info.t < info.react:
		return
	var ball = sim.ball
	var end: float = -sim.dir(team)                      # x sign of the keeper's goal
	if ball.owner >= 0 or ball.vel.x * end < 1.0:
		pending[team] = null
		return
	var face := -Vector2(ball.vel.x, ball.vel.z).normalized()
	var plane: Vector2 = k.pos + face * 0.25             # where the hands will be
	if (ball.ground() - plane).dot(face) < 0.0:
		pending[team] = null
		return
	var f := _forecast(sim, plane, face)
	if f.is_empty():
		return
	var line := _forecast(sim, Vector2(end * sim.HL, 0.0), Vector2(-end, 0.0))
	if not line.is_empty() and (absf(line.point.z) > 4.4 or line.point.y > 3.0):
		return                                           # going wide or over: watch it
	var point: Vector3 = f.point
	var left := Vector2(-face.y, face.x)
	var lat = (Vector2(point.x, point.z) - k.pos).dot(left)
	var height := point.y
	var clip: String
	if absf(lat) < 0.85:
		clip = "gk_scoop" if height < 0.65 else ("gk_catch" if height < 1.75 else "gk_jump")
	else:
		clip = "gk_dive_%s_%s" % ["low" if height < 1.15 else "high", "l" if lat > 0.0 else "r"]
	var info_clip: Dictionary = sim.meta[clip]
	var contact: float = info_clip.contact
	if f.t > contact * 1.12:
		# Time to shuffle across before committing.
		k.target = k.pos + left * clampf(lat, -1.6, 1.6)
		k.pace = 1.6
		return
	var rate := clampf(contact / maxf(f.t, 0.05), 0.9, 2.3)
	var hands: Array = info_clip.hands
	var wanted: float = lat - float(hands[0]) * float(k.r.height)
	var travel: float = float(sim.tune.gk_dive_speed) * maxf(0.0, f.t - 0.02)
	var move := clampf(wanted, -travel, travel)
	var short := absf(wanted - move)
	var hand_height: float = float(hands[1]) * float(k.r.height)
	var reachable: bool = short < 0.45 and height < hand_height + 0.6 and height > hand_height - 0.9 and contact / rate <= f.t + 0.08
	var stretch := clampf((absf(lat) - 0.5) / 2.6 + maxf(0.0, 0.3 - f.t), 0.0, 1.0)
	pending[team] = null
	sim.start_action(k, clip, rate, {"mode": "save", "face": face, "move_from": k.pos, "move_to": k.pos + left * move,
		"move_t": contact / rate, "point": point, "plane": plane, "normal": face, "reachable": reachable, "stretch": stretch, "flight": ball.flight})

func _drive(sim, k, dt: float) -> void:
	var act: Dictionary = k.act
	if not act.has("move_to"):
		k.ik_weight = 0.0
		return
	var a := clampf((k.act_t + dt) / maxf(0.05, act.move_t), 0.0, 1.0)
	var from: Vector2 = act.move_from
	var to: Vector2 = act.move_to
	k.pos = from.lerp(to, a * a * (3.0 - 2.0 * a))
	k.vel = Vector2.ZERO
	sim._turn(k, act.face, 22.0 * dt)
	k.ik_weight = 0.0
	if act.reachable and sim.ball.owner != k.id:
		k.ik_point = act.point
		k.ik_weight = clampf(1.0 - absf(k.act_t - k.act_contact) / maxf(0.12, k.act_contact * 0.6), 0.0, 1.0)
	if act.mode != "save" or act.has("done") or sim.phase != "play" or sim.ball.owner >= 0 or sim.ball.flight != act.flight:
		return
	var ball = sim.ball
	var next: Vector2 = ball.ground() + Vector2(ball.vel.x, ball.vel.z) * dt
	if (next - act.plane).dot(act.normal) <= 0.0:
		act["done"] = true
		_save(sim, k, act)

func _save(sim, k, act: Dictionary) -> void:
	if not act.reachable or k.act_t < k.act_contact * 0.6:
		return
	var ball = sim.ball
	var speed: float = ball.vel.length()
	var reflexes: float = TacticalAwareness.mental(k, "reactions", 0.72)
	var positioning: float = TacticalAwareness.mental(k, "positioning", 0.72)
	var chance := clampf(float(sim.tune.gk_save) * (0.88 + reflexes * 0.22 + positioning * 0.12 - 0.42 * float(act.stretch) - 0.007 * maxf(0.0, speed - 17.0)), 0.04, 0.97)
	if sim.rng.randf() > chance:
		return
	var point: Vector3 = act.point
	var end: float = -sim.dir(k.team)
	var on_target: bool = absf(point.z) < 3.9 and point.y < 2.6
	if on_target and not sim.last_shot.is_empty() and not sim.last_shot.counted:
		sim.last_shot.counted = true
		sim.stats[sim.last_shot.team].on_target += 1
		sim.stats[k.team].saves += 1
		sim.players[sim.last_shot.shooter].despair = 2.0
	ball.pos = point
	sim.events.append(["save", "SAVE!"])
	if speed < 23.0 and act.stretch < 0.55 and sim.rng.randf() < 0.75:
		sim.give_ball(k, true)
		return
	var side := signf(point.z + 0.001)
	var v: Vector3
	if (absf(point.z) > 1.6 or point.y > 1.8) and sim.rng.randf() < 0.68:
		v = Vector3(end * sim.rng.randf_range(2.0, 4.5), sim.rng.randf_range(3.0, 6.0), side * sim.rng.randf_range(5.0, 9.0))
	else:
		v = Vector3(-end * sim.rng.randf_range(3.0, 8.0), sim.rng.randf_range(1.0, 3.5), side * sim.rng.randf_range(3.0, 8.0))
	sim.deflect(k, v)
	k.touch_cd = 0.9

# Come off the line for a high ball.
func _claim(sim, k) -> bool:
	var ball = sim.ball
	if ball.owner >= 0 or ball.pos.y < 1.2 or ball.last_team == k.team or ball.kind == "shot" or k.tried_flight == ball.flight:
		return false
	var s: Array = ball.state()
	var t := 0.0
	while t < 1.4:
		s = ball.advance(s[0], s[1], s[2], 0.05)
		t += 0.05
		var q: Vector3 = s[0]
		var l: Vector2 = sim.local(Vector2(q.x, q.z), k.team)
		if l.x > -44.5 or l.x < -52.3 or absf(l.y) > 9.0 or q.y < 1.75 or q.y > 2.95:
			continue
		var point := Vector2(q.x, q.z)
		if k.pos.distance_to(point) > 0.8 + 4.2 * maxf(0.0, t - 0.2):
			continue
		var crowd: bool = sim.nearest_distance(point, 1 - k.team) < 2.2
		var clip := "gk_punch" if crowd and sim.rng.randf() < 0.65 else "gk_jump"
		var contact: float = sim.meta[clip].contact
		if t > contact * 1.15:
			k.target = point
			k.sprint = true
			return true
		k.tried_flight = ball.flight
		if sim.rng.randf() > 0.75:
			return false
		var face := -Vector2(ball.vel.x, ball.vel.z).normalized()
		var forward: float = sim.meta[clip].hands[2]
		sim.start_action(k, clip, clampf(contact / maxf(t, 0.1), 0.85, 1.8), {"mode": "claim", "face": face,
			"move_from": k.pos, "move_to": point - face * forward, "move_t": minf(t, contact * 1.15), "point": q, "reachable": true, "flight": ball.flight})
		return true
	return false

# Dive at the feet of an attacker who has broken through.
func _smother(sim, k) -> bool:
	var ball = sim.ball
	if ball.owner < 0 or ball.held or k.tackle_cd > 0.0:
		return false
	var c = sim.players[ball.owner]
	if c.team == k.team:
		return false
	var at: Vector2 = ball.ground()
	var l: Vector2 = sim.local(at, k.team)
	var d: float = k.pos.distance_to(at)
	if l.x > -36.0 or absf(l.y) > 18.0:
		return false
	if d > 3.0:
		if d < 9.0 and sim.nearest_distance(c.pos, k.team) > 3.5 and c.pos.distance_to(sim.world(-52.5, 0.0, k.team)) < 15.0:
			k.target = at
			k.sprint = d < 6.0
			return true
		return false
	var face: Vector2 = (at - k.pos).normalized()
	var clip := "gk_dive_low_l" if sim.rng.randf() < 0.5 else "gk_dive_low_r"
	if d < 1.4:
		clip = "gk_scoop"
	else:
		var side := Vector2(-face.y, face.x) * (1.0 if clip.ends_with("_l") else -1.0)
		face = face.rotated(face.angle_to(side) * -1.0)   # turn so the dive goes at the ball
	var left := Vector2(-face.y, face.x)
	var hands: Array = sim.meta[clip].hands
	var offset: Vector2 = left * float(hands[0]) + face * float(hands[2])
	var move: Vector2 = k.pos + (at - k.pos - offset).limit_length(1.4)
	k.tackle_cd = 3.5
	sim.start_action(k, clip, 1.5, {"mode": "feet", "face": face, "move_from": k.pos, "move_to": move,
		"move_t": float(sim.meta[clip].contact) / 1.5, "point": Vector3(at.x, 0.3, at.y), "reachable": true, "flight": ball.flight})
	return true

func contact(sim, k) -> void:
	var act: Dictionary = k.act
	var ball = sim.ball
	if act.get("mode", "") == "claim":
		if ball.owner >= 0 or ball.pos.distance_to(act.point) > 1.5:
			return
		if sim.rng.randf() > 0.9:
			return
		if k.action == "gk_jump":
			sim.events.append(["claim", "KEEPER CLAIMS"])
			sim.give_ball(k, true)
		else:
			var f: Vector2 = k.face.rotated(sim.gauss(0.5))
			var speed: float = sim.rng.randf_range(9.0, 14.0)
			sim.deflect(k, Vector3(f.x * speed, sim.rng.randf_range(4.0, 7.0), f.y * speed))
	elif act.get("mode", "") == "feet":
		if ball.owner < 0 or ball.held:
			return
		var c = sim.players[ball.owner]
		if c.team == k.team or k.pos.distance_to(ball.ground()) > 2.4:
			return
		# A ball pushed away from the attacker's feet is there to be taken.
		var loose_ball: float = clampf(c.pos.distance_to(ball.ground()) - 0.6, 0.0, 1.0)
		if sim.rng.randf() < 0.55 + 0.35 * loose_ball:
			sim.stats[k.team].tackles += 1
			sim.give_ball(k, true)
		elif sim.rng.randf() < 0.12:
			sim.foul(k, c)
