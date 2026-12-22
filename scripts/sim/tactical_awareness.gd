# Advanced contextual football intelligence.
# All calculations are simulation-space only; no rendering dependencies.
extends RefCounted

const FIELD_HALF_LENGTH := 52.5
const FIELD_HALF_WIDTH := 34.0

static func mental(p, key: String, fallback: float = 0.65) -> float:
	return clampf(float(p.mental.get(key, fallback)), 0.0, 1.0)

# ---- reaction delays and vision (PLAYER_REALISM_PLAN Phase 5) --------------------------
# Every event class has a human reaction band [slow, fast] seconds (data/match.json
# tuning.react_*). Skill (reactions 70% + anticipation 30%) places a player inside his
# band; fatigue slows everyone by up to +35% at the tuning fatigue cap; a small gaussian
# jitter keeps a squad from reacting as one metronome.
static func reaction_delay(sim, p, band, jitter := true) -> float:
	var skill: float = clampf(mental(p, "reactions", 0.65) * 0.7 + mental(p, "anticipation", 0.65) * 0.3, 0.0, 1.0)
	var d: float = lerpf(float(band[0]), float(band[1]), skill)
	var fatigue: float = clampf(float(p.fatigue) / maxf(0.001, float(sim.tune.get("fatigue_max", 0.16))), 0.0, 1.0)
	d *= 1.0 + 0.35 * fatigue
	if jitter:
		d += sim.gauss(0.012)
	return maxf(0.04, d)

# Foveal view: a player only reacts instantly to what he could have seen. The ball
# inside roughly a ±100-degree arc of his facing is seen; anything else arrives as a
# shout or a ball entering his view and is handled with the slower surprise band.
static func ball_seen(sim, p) -> bool:
	var to_ball: Vector2 = sim.ball.ground() - p.pos
	if to_ball.length() <= 4.0:      # heard, felt, peripheral
		return true
	return absf(to_ball.normalized().angle_to(p.face)) < 1.75

static func nearest_opponent(sim, team: int, point: Vector2) -> float:
	var best := 1000.0
	for opponent in sim.team_players(1 - team):
		if opponent.down():
			continue
		best = minf(best, opponent.pos.distance_to(point))
	return best

static func pressure_report(sim, p) -> Dictionary:
	var nearest := 1000.0
	var count_3 := 0
	var count_6 := 0
	var closing_speed := 0.0
	var closest_id := -1
	for opponent in sim.team_players(1 - p.team):
		if opponent.down():
			continue
		var offset: Vector2 = p.pos - opponent.pos
		var distance := offset.length()
		if distance < nearest:
			nearest = distance
			closest_id = opponent.id
			closing_speed = maxf(0.0, (opponent.vel - p.vel).dot(offset.normalized()))
		if distance < 3.0:
			count_3 += 1
		if distance < 6.0:
			count_6 += 1
	var time_to_pressure := 9.0
	if nearest < 12.0 and closing_speed > 0.15:
		time_to_pressure = maxf(0.0, (nearest - 1.0) / closing_speed)
	var pressure := clampf(1.0 - (nearest - 0.8) / 5.0, 0.0, 1.0)
	var can_turn := pressure < 0.55 and time_to_pressure > 0.65 and count_3 == 0
	return {
		"nearest_distance": nearest,
		"nearest_opponent_id": closest_id,
		"opponents_within_3m": count_3,
		"opponents_within_6m": count_6,
		"closing_speed": closing_speed,
		"time_to_pressure": time_to_pressure,
		"pressure": pressure,
		"can_turn_safely": can_turn,
		"should_protect": pressure > 0.62 and not can_turn,
		"prefer_pass": pressure > 0.72 or time_to_pressure < 0.45
	}

# Estimate usable space while accounting for opponents moving into the point.
static func open_space_score(sim, team: int, point: Vector2, horizon: float = 0.65) -> float:
	var nearest := 1000.0
	var second := 1000.0
	for opponent in sim.team_players(1 - team):
		if opponent.down():
			continue
		var predicted: Vector2 = opponent.pos + opponent.vel * horizon
		var d := predicted.distance_to(point)
		if d < nearest:
			second = nearest
			nearest = d
		elif d < second:
			second = d
	var nearest_score := clampf((nearest - 1.2) / 7.0, 0.0, 1.0)
	var support_score := clampf((second - 2.0) / 8.0, 0.0, 1.0)
	return nearest_score * 0.78 + support_score * 0.22

static func congestion(sim, team: int, point: Vector2, radius: float = 8.0) -> float:
	var count := 0.0
	for opponent in sim.team_players(1 - team):
		if not opponent.down():
			var d: float = (opponent.pos + opponent.vel * 0.35).distance_to(point)
			if d < radius:
				count += 1.0 - d / radius
	return clampf(count / 3.0, 0.0, 1.0)

# Measures whether the receiver can receive facing forward and with time.
static func receiving_space(sim, team: int, receiver, point: Vector2) -> float:
	var nearest := nearest_opponent(sim, team, point)
	var pressure_space := clampf((nearest - 0.8) / 5.5, 0.0, 1.0)
	var approach: Vector2 = (point - receiver.pos).normalized()
	var facing := 0.5
	if approach.length_squared() > 0.01:
		facing = 0.5 + 0.5 * cos(receiver.face.angle_to(approach))
	var forward_body := clampf(facing, 0.15, 1.0)
	var space_ahead := open_space_score(sim, team, point + approach * 2.0, 0.4)
	return pressure_space * 0.55 + forward_body * 0.25 + space_ahead * 0.2

# Finds the closest opponent to the passing corridor, excluding endpoints.
static func corridor_clearance(sim, team: int, from: Vector2, to: Vector2) -> float:
	var segment := to - from
	var length_sq := maxf(0.001, segment.length_squared())
	var clearance := 8.0
	for opponent in sim.team_players(1 - team):
		if opponent.down():
			continue
		var t := clampf((opponent.pos - from).dot(segment) / length_sq, 0.08, 0.92)
		var projected := from + segment * t
		var predicted: Vector2 = opponent.pos + opponent.vel * 0.3
		clearance = minf(clearance, predicted.distance_to(projected))
	return clampf(clearance / 4.0, 0.0, 1.0)

# Anticipate a moving ball and compare the receiver's arrival with opponents.
static func ball_interception_report(sim, p, target: Vector2, horizon: float = 2.0) -> Dictionary:
	var ball_pos: Vector2 = sim.ball.ground()
	var ball_vel := Vector2(sim.ball.vel.x, sim.ball.vel.z)
	var predicted := ball_pos + ball_vel * minf(horizon, 0.8)
	var player_time := maxf(0.0, p.pos.distance_to(target) - 0.7) / maxf(1.0, float(p.r.top_speed))
	var opponent_time := 99.0
	for opponent in sim.team_players(1 - p.team):
		if opponent.down():
			continue
		var predicted_opponent: Vector2 = opponent.pos + opponent.vel * 0.35
		var t := maxf(0.0, predicted_opponent.distance_to(target) - 0.7) / maxf(1.0, float(opponent.r.top_speed))
		opponent_time = minf(opponent_time, t)
	return {
		"predicted_ball_point": predicted,
		"player_arrival_time": player_time,
		"opponent_arrival_time": opponent_time,
		"arrival_advantage": opponent_time - player_time,
		"likely_to_reach_first": player_time + 0.12 < opponent_time
	}

# A compact perception snapshot, useful for debugging and AI decision scoring.
static func player_awareness(sim, p) -> Dictionary:
	var pressure := pressure_report(sim, p)
	var ball_pos: Vector2 = sim.ball.ground()
	var teammate_count := 0
	var nearby_teammates := 0
	var nearest_mate := 1000.0
	for mate in sim.team_players(p.team):
		if mate.id == p.id or mate.down():
			continue
		var d: float = mate.pos.distance_to(p.pos)
		nearest_mate = minf(nearest_mate, d)
		if d < 18.0:
			teammate_count += 1
		if d < 8.0:
			nearby_teammates += 1
	var local_ball: Vector2 = sim.local(ball_pos, p.team)
	return {
		"ball_position": ball_pos,
		"ball_velocity": sim.ball.vel,
		"ball_distance": p.pos.distance_to(ball_pos),
		"goal_distance": p.pos.distance_to(sim.goal_of(p.team)),
		"nearest_teammate_distance": nearest_mate,
		"teammates_within_18m": teammate_count,
		"teammates_within_8m": nearby_teammates,
		"local_ball_position": local_ball,
		"open_space": open_space_score(sim, p.team, p.pos),
		"congestion": congestion(sim, p.team, p.pos),
		"pressure": pressure
	}

# Contextual adjustment for a candidate action. Bounded values preserve the
# existing utility scale while making attributes affect actual choices.
static func action_adjustment(sim, p, kind: String, data: Dictionary) -> float:
	var vision := mental(p, "vision")
	var decisions := mental(p, "decisions")
	var anticipation := mental(p, "anticipation")
	var composure := mental(p, "composure")
	var creativity := mental(p, "creativity", mental(p, "flair"))
	var awareness := mental(p, "awareness", 0.65)
	var pressure_info := pressure_report(sim, p)
	var pressure: float = pressure_info.pressure
	var adjustment := (decisions - 0.65) * 0.018
	adjustment += (awareness - 0.5) * 0.006
	adjustment -= pressure * (1.0 - composure) * 0.012
	if pressure_info.prefer_pass and kind == "hold":
		adjustment -= 0.012 * decisions
	if pressure_info.should_protect and kind == "carry":
		adjustment -= 0.009 * (1.0 - composure)

	if kind == "pass" and data.has("point"):
		var point: Vector2 = data.point
		var receiver_id := int(data.get("receiver", -1))
		var receiver = sim.players[receiver_id] if receiver_id >= 0 and receiver_id < sim.players.size() else null
		var space := corridor_clearance(sim, p.team, sim.ball.ground(), point)
		var receiver_space := receiving_space(sim, p.team, receiver, point) if receiver != null else open_space_score(sim, p.team, point)
		var forward_gain: float = sim.local(point, p.team).x - sim.local(p.pos, p.team).x
		adjustment += (vision - 0.5) * 0.014 * space
		adjustment += (anticipation - 0.5) * 0.012 * receiver_space
		if forward_gain > 5.0:
			adjustment += (vision - 0.5) * 0.006
		if bool(data.get("through", false)):
			adjustment += (anticipation - 0.5) * 0.012
			adjustment += (creativity - 0.5) * 0.006
		if space < 0.25:
			adjustment -= (1.0 - decisions) * 0.012
	elif kind == "shot":
		adjustment += (composure - 0.5) * 0.018
		adjustment += (decisions - 0.5) * 0.008
	elif kind == "carry":
		adjustment += (mental(p, "flair", 0.5) - 0.5) * 0.012
		adjustment += (creativity - 0.5) * 0.006
		adjustment += (decisions - 0.5) * 0.006
	elif kind == "cross":
		adjustment += (vision - 0.5) * 0.008
	elif kind == "hold":
		adjustment += (composure - 0.5) * 0.008
		adjustment += (mental(p, "tactical_discipline", 0.65) - 0.5) * 0.004
	elif kind == "clear":
		adjustment += (pressure - 0.5) * mental(p, "concentration", 0.65) * 0.008
	return clampf(adjustment, -0.045, 0.045)

# Scores candidate off-ball positions: space, passing lane, support distance,
# pitch-zone progression angle, team spacing, and role anchor all contribute.
static func support_position_score(sim, carrier, player, team: int, candidate: Vector2, base: Vector2) -> float:
	var space := open_space_score(sim, team, candidate)
	var lane := corridor_clearance(sim, team, carrier.pos, candidate)
	var support_distance: float = carrier.pos.distance_to(candidate)
	var carrier_x: float = sim.local(carrier.pos, team).x
	var cand_local: Vector2 = sim.local(candidate, team)
	var ideal_dist := 13.0 if carrier_x < -16.0 else (11.5 if carrier_x <= 18.0 else 9.5)
	var distance_score := 1.0 - clampf(absf(support_distance - ideal_dist) / 20.0, 0.0, 1.0)
	var role_anchor := 1.0 - minf(candidate.distance_to(base) / 13.0, 1.0)
	var positioning := mental(player, "positioning")
	var teamwork := mental(player, "teamwork")
	var leadership := mental(player, "leadership", 0.5)
	var nearest_mate := 1000.0
	for mate in sim.team_players(team):
		if mate.id == player.id:
			continue
		nearest_mate = minf(nearest_mate, mate.pos.distance_to(candidate))
	var teammate_spacing := clampf((nearest_mate - 2.5) / 6.5, 0.0, 1.0)
	var crowd_penalty := congestion(sim, team, candidate) * 0.14
	# Zone-aware progression & passing angle:
	# - In defense: favour safe width & clear angles; avoid standing flat behind carrier.
	# - In midfield/attack: reward forward pockets and diagonal support ahead of the ball.
	var advance := cand_local.x - carrier_x
	var zone_bonus := 0.0
	if carrier_x < -16.0:
		var width_gain := clampf(absf(cand_local.y) / 26.0, 0.0, 1.0)
		zone_bonus = width_gain * 0.08 + clampf(advance / 18.0, -0.04, 0.08)
	elif carrier_x <= 18.0:
		var angle_diff := absf(cand_local.y - sim.local(carrier.pos, team).y)
		zone_bonus = clampf(advance / 14.0, -0.06, 0.14) + clampf(angle_diff / 18.0, 0.0, 0.08)
	else:
		# Attacking third: reward getting ahead of the ball into box/half-space channels.
		zone_bonus = clampf(advance / 12.0, -0.08, 0.18) * (0.6 + teamwork * 0.4)
	return space * 0.34 + lane * (0.72 + mental(player, "vision") * 0.18) + distance_score * (0.22 + teamwork * 0.2) + role_anchor * (0.10 + positioning * 0.18) + teammate_spacing * (0.10 + teamwork * 0.10) + leadership * 0.025 + zone_bonus - crowd_penalty
