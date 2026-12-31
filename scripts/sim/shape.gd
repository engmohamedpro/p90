# Off-the-ball behaviour: team shape in and out of possession, role movements,
# pressing, marking, chasing loose balls and set-piece positions.
extends RefCounted

const TacticalAwareness := preload("res://scripts/sim/tactical_awareness.gd")

var dirty := true
var path := PackedVector3Array()
var _path_flight := -1
var chaser := [-1, -1]
var chase_point := [Vector2.ZERO, Vector2.ZERO]
var chase_time := [9.0, 9.0]
var pressers := [-1, -1]
var _crosser_side := 1.0
var _last_owner_team := -2
var transition_team := -1
var transition_timer := 0.0

# Tactical instructions are data-driven per team. Defaults preserve the Phase 2
# behaviour for older save/config files that do not contain this section.
func _tactic(sim, team: int, key: String, fallback):
	var tactics: Dictionary = sim.cfg.teams[team].get("tactics", {})
	return tactics.get(key, fallback)

func _clamped_tactic(sim, team: int, key: String, fallback: float) -> float:
	return clampf(float(_tactic(sim, team, key, fallback)), 0.0, 1.0)

func setup(_sim) -> void:
	dirty = true

func invalidate() -> void:
	dirty = true

# Earliest point on the predicted path this player can reach: [time, point].
func intercept(sim, p) -> Array:
	var top: float = p.r.top_speed
	var reach_high := 2.6 if p.is_gk else 1.55
	var anticipation: float = TacticalAwareness.mental(p, "anticipation")
	var reactions: float = TacticalAwareness.mental(p, "reactions", anticipation)
	var reaction_delay := lerpf(0.46, 0.16, anticipation * 0.65 + reactions * 0.35)
	var from: Vector2 = p.pos + p.vel * 0.25
	for i in path.size():
		var q := path[i]
		var t := i * 0.1
		if q.y > reach_high:
			continue
		var need := from.distance_to(Vector2(q.x, q.z)) - 0.7
		if need <= top * 0.92 * maxf(0.0, t - reaction_delay):
			return [t, Vector2(q.x, q.z)]
	var last := path[path.size() - 1]
	var d = p.pos.distance_to(Vector2(last.x, last.z))
	return [path.size() * 0.1 + d / top, Vector2(last.x, last.z)]

func update(sim, dt: float) -> void:
	dirty = false
	if transition_timer > 0.0:
		transition_timer = maxf(0.0, transition_timer - dt)
	var owner_team: int = sim.players[sim.ball.owner].team if sim.ball.owner >= 0 else -1
	if owner_team >= 0 and owner_team != _last_owner_team:
		transition_team = owner_team
		transition_timer = 3.2
	_last_owner_team = owner_team
	if sim.phase == "restart":
		_restart_targets(sim)
		_referee(sim)
		return
	if sim.phase == "goal":
		_celebration(sim)
		_referee(sim)
		return
	if sim.phase != "play":
		return
	var ball = sim.ball
	if ball.owner < 0:
		path = ball.predict(4.0)
		_pick_chasers(sim)
	else:
		chaser = [-1, -1]
	for team in 2:
		var attacking: bool = sim.attack_team == team
		if attacking:
			_attack(sim, team, dt)
		else:
			_defend(sim, team)
	_separate(sim)
	_free_ball_targets(sim)
	_cut_lane(sim)
	_referee(sim)

# ------------------------------------------------------------------ in possession
func _attack(sim, team: int, dt: float) -> void:
	var ball = sim.ball
	var bl: Vector2 = sim.local(ball.ground(), team)
	var attacking_style := String(_tactic(sim, team, "attacking_style", "balanced"))
	var mentality := String(_tactic(sim, team, "mentality", "balanced"))
	var width_instruction := _clamped_tactic(sim, team, "width", 0.65)
	var run_instruction := _clamped_tactic(sim, team, "attacking_runs", 0.55)
	var support_distance := _clamped_tactic(sim, team, "support_distance", 0.5)
	var line: float = sim.offside_line(team)
	var carrier = sim.players[ball.owner] if ball.owner >= 0 else null
	var wide_final: bool = bl.x > 24.0 and absf(bl.y) > 15.0
	if wide_final:
		_crosser_side = signf(bl.y)
	var settled: bool = carrier != null and carrier.team == team
	var in_defense: bool = bl.x < -16.0
	var in_midfield: bool = not in_defense and bl.x <= 18.0
	var in_attack: bool = bl.x > 18.0
	for p in sim.team_players(team):
		p.sprint = false
		p.hurry = 0.0
		p.pace = 1.0
		if p.is_gk:
			continue
		if carrier == p:
			continue
		var s: Array = p.shape.ip
		var u := clampf(float(s[0]) + float(s[2]) * (bl.x + 4.0), s[4], s[5])
		var lat: float = float(s[1]) + float(s[3]) * bl.y
		var side := signf(float(s[1]))
		var flank_burst := false

		match p.role:
			"W":
				# Hold wide touchline space to stretch; if the flank ahead is open, push & sprint into it.
				var wing_y := side * lerpf(23.5, 32.0, width_instruction)
				if side * bl.y < -6.0:
					lat = wing_y
					if in_midfield or in_attack:
						u = minf(line - 0.8, maxf(u, bl.x + 13.0))
						flank_burst = _wing_corridor_open(sim, team, p, wing_y, u)
				else:
					lat = wing_y
					if bl.x > 12.0 and carrier != null and carrier.role == "FB":
						lat = side * 18.5
						u = minf(bl.x + 10.0, 44.0)
					elif in_midfield:
						u = minf(line - 0.8, maxf(u, bl.x + 11.0))
						flank_burst = _wing_corridor_open(sim, team, p, lat, u)
			"FB":
				# Cautious wide outlet in defense; overlap/underlap in midfield & attack when flank opens.
				var fb_instruction := String(_tactic(sim, team, "fullback_instruction", "overlap"))
				var attack_bias: float = TacticalAwareness.mental(p, "attack_bias", 0.5)
				if attack_bias > 0.72 and fb_instruction == "balanced":
					fb_instruction = "overlap"
				elif attack_bias < 0.3:
					fb_instruction = "balanced"
				if in_defense:
					lat = side * lerpf(24.0, 29.0, width_instruction)
					u = clampf(bl.x + 9.0, -34.0, -10.0)
				else:
					p.overlap = settled and fb_instruction == "overlap" and carrier.role in ["W", "CM", "AM"] and side * bl.y > 7.0 and bl.x > -4.0
					if fb_instruction == "underlap" and settled and carrier.role == "W" and side * bl.y > 7.0 and bl.x > 0.0:
						u = minf(bl.x + 9.0, 40.0)
						lat = side * 13.0
					elif p.overlap:
						u = minf(bl.x + 11.0, 43.0)
						lat = side * 31.0 if absf(bl.y) < 27.0 else side * 21.0
						flank_burst = _wing_corridor_open(sim, team, p, lat, u)
					elif side * bl.y < -6.0:
						lat = side * 15.0
						u = minf(u, bl.x - 8.0)
			"CB":
				if in_defense:
					u = clampf(bl.x - 5.5, -45.0, -24.0)
					lat = side * 19.0       # wide split for calm build-up around the keeper
				else:
					u = minf(u, bl.x - 9.0)
			"DM":
				if in_defense:
					# Drop cleanly into the central pivot pocket ahead of the CBs.
					u = clampf(bl.x + 10.5, -32.0, -7.0)
					lat = clampf(bl.y * 0.35, -9.0, 9.0)
				else:
					u = minf(u, bl.x - 4.0)
					lat = float(s[1]) + 0.42 * bl.y
			"CM":
				if in_defense:
					# One CM drops slightly to link build-up; the other opens a half-turn diagonal lane.
					if signf(float(s[1])) == signf(bl.y + 0.01):
						u = clampf(bl.x + 15.0, -22.0, 4.0)
						lat = side * 14.0
					else:
						u = clampf(bl.x + 21.0, -14.0, 10.0)
						lat = side * 11.0
				elif absf(bl.y) > 12.0 and signf(bl.y) == side:
					lat = side * 17.5        # ball-side half-space triangle
					u = clampf(bl.x + 7.5, -8.0, 38.0)
				elif in_attack:
					u = clampf(bl.x + 5.0, 14.0, 37.0)
					lat = side * 10.5
			"AM":
				if in_defense:
					u = clampf(bl.x + 28.0, -10.0, 14.0)
					lat = clampf(-bl.y * 0.25, -10.0, 10.0)
				elif in_midfield:
					# Shift into the diagonal pocket away from the ball carrier's vertical lane.
					u = clampf(minf(bl.x + 14.0, line - 5.0), -6.0, 38.0)
					lat = clampf(-bl.y * 0.32 + (4.5 if bl.y < 0.0 else -4.5), -14.0, 14.0)
				else:
					# Attacking third: attack the penalty arc / half-space for 1-2s and cutbacks.
					u = clampf(minf(bl.x + 9.0, line - 2.0), 24.0, 42.0)
					lat = clampf(-bl.y * 0.30, -11.0, 11.0)
			"ST":
				if in_defense:
					u = clampf(line - 2.5, -4.0, 20.0)
					lat = clampf(bl.y * 0.25, -9.0, 9.0)
				else:
					u = clampf(line - 0.6, 2.0, 46.5)
					# Peel off the ball side into the gap between CBs for through-balls & box combinations.
					lat = clampf(-signf(bl.y + 0.01) * 4.5 + bl.y * 0.2, -12.0, 12.0)

		# Box occupation when the ball enters the attacking third (central or wide).
		if wide_final:
			match p.role:
				"ST":
					u = minf(46.5, maxf(line - 0.5, 42.5))
					lat = _crosser_side * 2.5
				"W":
					if side != _crosser_side:
						u = minf(45.5, maxf(line - 0.8, 41.5))
						lat = -_crosser_side * 6.5
				"AM":
					u = 36.5
					lat = _crosser_side * 3.0
				"CM":
					if side != _crosser_side:
						u = 35.5
						lat = -_crosser_side * 5.0
		elif in_attack and settled:
			match p.role:
				"W":
					if side != signf(bl.y + 0.01):
						u = minf(45.5, maxf(line - 0.8, 39.0))
						lat = side * (12.0 if absf(bl.y) < 12.0 else 7.5)
						flank_burst = true
				"AM":
					u = clampf(maxf(bl.x + 6.0, 34.0), 30.0, minf(44.0, line - 1.0))

		# Pass-and-move: after releasing a pass in midfield or attack, burst forward into a return lane.
		if ball.owner < 0 and ball.from_id == p.id and ball.age < 0.3 and not in_defense and p.role in ["FB", "CM", "AM", "W", "ST"] and p.run_t <= 0.0:
			p.run_t = 1.45
			p.run_kind = "third_man"

		# Timed attacking runs have distinct lanes rather than all attacking
		# the same point on the offside line.
		if p.run_t > 0.0:
			p.run_t -= dt
			var free: bool = ball.owner < 0
			match p.run_kind:
				"near_post":
					u = minf(48.0, maxf(39.0, line - 1.0))
					lat = _crosser_side * 3.0
				"far_post":
					u = minf(47.0, maxf(38.0, line - 1.0))
					lat = -_crosser_side * 7.0
				"diagonal":
					u = minf(48.0, line + (7.0 if free else 0.0))
					lat = clampf(lat * 0.45 + bl.y * 0.35, -18.0, 18.0)
				"late_midfield":
					u = minf(39.0, maxf(bl.x + 9.0, line - 10.0))
					lat = clampf(bl.y * 0.3, -10.0, 10.0)
				"third_man":
					u = minf(48.0, maxf(bl.x + 12.0, line - 0.8 if not free else line + 6.0))
					lat = clampf(lat * 0.65, -18.0, 18.0)
				_:
					u = minf(48.0, line + (9.0 if free else 0.1))
					if p.role == "ST":
						lat = lat * 0.5 + signf(p.pace - 0.5) * 4.0
					elif p.role == "W":
						lat = side * 17.0
			p.sprint = true
		elif settled and float(p.r.run_rate) > 0.0 and bl.x > -18.0 and p.id != ball.owner:
			var ahead: bool = sim.local(p.pos, team).x > bl.x - 5.0 or p.role == "FB"
			var time: bool = sim.nearest_distance(carrier.pos, 1 - team) > 2.4
			var transition_boost := 1.9 if sim.since_turnover < 5.0 or (transition_team == team and transition_timer > 0.0) else 1.0
			var attack_boost := 2.2 if in_attack else (1.25 if in_midfield else 0.35)
			# Stagger runs: don't send three players into the same channel at once.
			var committed_runs := 0
			for mate in sim.team_players(team):
				if mate.id != p.id and mate.run_t > 0.0 and mate.role != "CB" and mate.role != "DM":
					committed_runs += 1
			var run_lane_u := minf(line - 1.2, sim.local(p.pos, team).x + float(sim.tune.get("run_lane_ahead", 8.0)))
			var run_lane: Vector2 = sim.world(run_lane_u, clampf(lat * float(sim.tune.get("run_lane_lateral", 0.72)), -25.0, 25.0), team)
			var lane_space := TacticalAwareness.nearest_opponent(sim, team, run_lane)
			var lane_bonus := lerpf(float(sim.tune.get("run_lane_bonus_min", 0.62)), float(sim.tune.get("run_lane_bonus_max", 1.28)), clampf((lane_space - float(sim.tune.get("run_lane_space_min", 2.0))) / maxf(0.1, float(sim.tune.get("run_lane_space_range", 8.0))), 0.0, 1.0))
			var crowd_factor := 1.0 / (1.0 + float(committed_runs) * float(sim.tune.get("run_crowd_penalty", 0.72)))
			var rate: float = float(p.r.run_rate) * transition_boost * attack_boost * sim.style(team, "runs") * lerpf(0.6, 1.45, run_instruction) * lane_bonus * crowd_factor
			if ahead and time and p.run_t >= 0.0 and sim.rng.randf() < rate * dt:
				p.run_t = 1.4 + sim.rng.randf() * 1.2
				if wide_final and p.role in ["ST", "W", "AM", "CM"]:
					if p.role == "ST":
						p.run_kind = "near_post" if side * _crosser_side > 0.0 else "far_post"
					elif p.role == "W":
						p.run_kind = "far_post" if side * _crosser_side > 0.0 else "near_post"
					else:
						p.run_kind = "late_midfield"
				elif p.role in ["W", "ST"] and absf(bl.y) > 9.0 and sim.rng.randf() < 0.48:
					p.run_kind = "diagonal"
				elif p.role == "CM" and bl.x > 4.0:
					p.run_kind = "late_midfield"
				else:
					p.run_kind = "behind"
				sim.role_stats[p.role].runs += 1

		# Stay onside unless the ball is already travelling.
		if ball.owner >= 0:
			if p.role in ["ST", "W", "AM"]:
				if sim.rng.randf() < dt * 0.5:
					p.lean = sim.rng.randf_range(-0.9, 2.2)
				u = minf(u, line + p.lean)
			else:
				u = minf(u, line - 0.5)
		# Direct/positive teams stretch earlier; possession teams retain a compact
		# rest-defence structure behind the ball.
		if attacking_style == "direct" or mentality == "attacking":
			if p.role in ["W", "ST", "AM"] and bl.x < 25.0:
				u = minf(u + 3.0, line - 1.0)
		elif attacking_style == "possession":
			if p.role in ["CB", "DM"] and bl.x > -8.0:
				u = minf(u, bl.x - (7.0 if p.role == "CB" else 3.0))
		if p.role == "CM" and settled and carrier != null and absf(bl.y) > 8.0 and not in_defense:
			# One central midfielder offers a third-player lane while the other
			# protects the centre, creating a rotating triangle.
			if signf(float(s[1])) == signf(bl.y):
				u = minf(u + 3.5, 36.0)
			else:
				u = minf(u, bl.x - 2.0)
		var goal: Vector2 = sim.world(clampf(u, -50.0, 49.0), clampf(lat, -32.0, 32.0), team)
		# Show for the ball: slide to the clearest nearby passing angle.
		if settled and p.run_t <= 0.0 and float(p.r.support) > 0.0 and goal.distance_to(carrier.pos) < 28.0:
			goal = _open_spot(sim, carrier, p, goal, team, lerpf(3.8, 8.0, support_distance) * float(p.r.support) * sim.style(team, "tri"), u >= line - 1.0)
		p.target = goal
		var far: bool = goal.distance_to(ball.ground()) > 34.0
		p.pace = 0.72 if far else (1.0 if (in_attack or flank_burst) else 0.94)
		if flank_burst and p.pos.distance_to(goal) > 4.0:
			p.sprint = true
		if (sim.since_turnover < 3.0 or (transition_team == team and transition_timer > 0.0)) and p.role in ["W", "ST", "AM"] and sim.local(goal, team).x > sim.local(p.pos, team).x + 8.0:
			p.sprint = true          # attacking transition

func _wing_corridor_open(sim, team: int, p, lat: float, target_u: float) -> bool:
	var pl: Vector2 = sim.local(p.pos, team)
	if absf(lat) < 18.0 or target_u <= pl.x + 4.0:
		return false
	var ahead_pt: Vector2 = sim.world(minf(47.0, pl.x + 11.0), lat, team)
	return TacticalAwareness.nearest_opponent(sim, team, ahead_pt) > 7.5

func _open_spot(sim, carrier, p, base: Vector2, team: int, radius: float, hold_line: bool) -> Vector2:
	var best := base
	var best_score := -1e9
	# Search a compact ring around the role's nominal position. This gives the
	# receiver alternatives without allowing the whole team to abandon its shape.
	var offsets := [Vector2.ZERO, Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1),
		Vector2(0, -1), Vector2(0.7, 0.7), Vector2(0.7, -0.7),
		Vector2(-0.7, 0.7), Vector2(-0.7, -0.7),
		Vector2(1.35, 0.35), Vector2(1.35, -0.35), Vector2(-1.25, 0.35),
		Vector2(-1.25, -0.35), Vector2(0.35, 1.3), Vector2(-0.35, 1.3),
		Vector2(0.35, -1.3), Vector2(-0.35, -1.3)]
	# Each player has a stable preferred support lane; context can still override it.
	var lane_preference := float(posmod(p.id * 37, 9) - 4) / 4.0
	var creativity := TacticalAwareness.mental(p, "creativity", TacticalAwareness.mental(p, "flair", 0.5))
	for offset in offsets:
		var q: Vector2 = base + offset * radius
		if hold_line and sim.local(q, team).x > sim.local(base, team).x:
			continue
		var score := TacticalAwareness.support_position_score(sim, carrier, p, team, q, base)
		var candidate_local: Vector2 = sim.local(q, team)
		var base_local: Vector2 = sim.local(base, team)
		var lane_delta := absf(candidate_local.y - (base_local.y + lane_preference * radius * float(sim.tune.get("support_lane_preference", 0.42))))
		score += (1.0 - clampf(lane_delta / maxf(1.0, radius), 0.0, 1.0)) * creativity * float(sim.tune.get("support_lane_bias", 0.045))
		if score > best_score:
			best_score = score
			best = q
	best.x = clampf(best.x, -51.0, 51.0)
	best.y = clampf(best.y, -33.0, 33.0)
	return best

# ------------------------------------------------------------------ out of possession
func _defend(sim, team: int) -> void:
	var t: Dictionary = sim.tune
	var ball = sim.ball
	var bl: Vector2 = sim.local(ball.ground(), team)
	var block := String(_tactic(sim, team, "defensive_block", "mid"))
	var line_height := _clamped_tactic(sim, team, "line_height", 0.55)
	var pressing_intensity := _clamped_tactic(sim, team, "pressing_intensity", 0.55)
	var defensive_aggression := _clamped_tactic(sim, team, "defensive_aggression", 0.55)
	var line_base := lerpf(-34.0, -2.0, line_height)
	if block == "low":
		line_base = minf(line_base, -24.0)
	elif block == "high":
		line_base = maxf(line_base, -8.0)
	var line := clampf(lerpf(float(t.line_follow) * bl.x + float(t.line_offset) + float(sim.cfg.teams[team].get("style", {}).get("line", 0.0)), line_base, 0.58), t.line_min, t.line_max)
	if bl.x < line + 5.0:
		line = maxf(-47.0, bl.x - 5.0)
	var opponents: Array = sim.team_players(1 - team)
	# Reserve marked runners so the back line does not collapse onto one target.
	# This lightweight assignment is recalculated with the defensive shape.
	var assigned_marks: Dictionary = {}
	for p in sim.team_players(team):
		p.sprint = false
		p.hurry = 0.0
		p.pace = 1.0
		p.run_t = 0.0
		p.overlap = false
		if p.is_gk:
			continue
		var s: Array = p.shape.oop
		# The block squeezes together as the ball nears its own goal.
		var compactness := 1.0 - pressing_intensity * 0.12
		var squeeze := clampf((bl.x + 50.0) / 45.0, 0.22, 1.0) * compactness
		if p.role == "ST":
			squeeze = maxf(squeeze, 0.6)
		var u: float = line + float(s[0]) * squeeze
		u = minf(u, bl.x + 14.0)
		var defensive_width := lerpf(0.68, 1.12, _clamped_tactic(sim, team, "width", 0.55))
		var lat: float = float(s[1]) * float(t.oop_width) * defensive_width + bl.y * float(t.oop_shift)
		if p.role == "DM":
			u = minf(u, bl.x - 3.0)
		var goal: Vector2 = sim.world(clampf(maxf(u, -49.0), -49.0, 30.0), clampf(lat, -31.0, 31.0), team)
		# Goal-side marking of the nearest opponent in the zone.
		var marking_mode := String(_tactic(sim, team, "marking", "zonal"))
		var mark: float = float(p.r.mark)
		if marking_mode == "man":
			mark = maxf(mark, 0.78)
		elif marking_mode == "zonal":
			mark *= 0.82
		if mark > 0.0 and sim.local(goal, team).x < 6.0:
			var best = null
			var best_score := 1000.0
			for o in opponents:
				if o.is_gk:
					continue
				var predicted: Vector2 = o.pos + o.vel * 0.35
				var d: float = predicted.distance_to(goal)
				var ol: Vector2 = sim.local(predicted, team)
				# Prefer dangerous forward runners, while spreading assignments.
				var threat_bonus: float = clampf((ol.x + 8.0) / 48.0, 0.0, 1.0) * 2.2
				var duplicate_penalty: float = 30.0 if assigned_marks.has(o.id) else 0.0
				var score: float = d - threat_bonus + duplicate_penalty
				if score < best_score and d < 13.0:
					best_score = score
					best = o
			if best != null:
				assigned_marks[best.id] = p.id
				var predicted_runner: Vector2 = best.pos + best.vel * (0.28 + TacticalAwareness.mental(p, "anticipation") * 0.32)
				var goal_side: Vector2 = predicted_runner + (sim.world(-52.5, 0.0, team) - predicted_runner).normalized() * 1.4
				if p.role in ["CB", "FB"]:
					# Centre-backs follow across but keep the line depth unless the runner goes beyond.
					var ml: Vector2 = sim.local(goal_side, team)
					var gl: Vector2 = sim.local(goal, team)
					ml.x = minf(ml.x, gl.x + 3.0)
					goal_side = sim.world(ml.x, ml.y, team)
				goal = goal.lerp(goal_side, mark * (1.0 if bl.x < -18.0 else 0.7))
				if bl.x < -24.0:
					p.hurry = 3.4
				if goal.distance_to(p.pos) > 8.0 and bl.x < -24.0:
					p.sprint = true
		p.target = goal
		# Defending is urgent once the ball is in this half.
		if bl.x < 8.0 and p.role != "ST":
			p.hurry = maxf(p.hurry, (3.2 + defensive_aggression * 1.0) if bl.x < -18.0 else (2.3 + defensive_aggression * 0.9))
		# Recovery runs when the ball is behind this player.
		if sim.local(p.pos, team).x > bl.x + 4.0 and p.role in ["CB", "FB", "DM", "CM"]:
			p.sprint = sim.since_turnover < 3.5
		p.pace = 0.65 if goal.distance_to(ball.ground()) > 30.0 else 0.95
	_press(sim, team, bl, pressing_intensity, defensive_aggression)
	_contain_runner(sim, team, bl)

# A carrier running at goal gets chased by everyone who can still reach him.
# Beaten players sprint back at him, the nearest goal-side players step up onto
# his line and back-pedal with him, and the rest of the back line drops at his
# pace instead of standing in shape and watching him come.
func _contain_runner(sim, team: int, bl: Vector2) -> void:
	var ball = sim.ball
	if ball.owner < 0 or ball.held or bl.x > 14.0:
		return
	var carrier = sim.players[ball.owner]
	if carrier.team == team or carrier.down():
		return
	var cspeed: float = carrier.vel.length()
	if cspeed < 2.4:
		return
	var own_goal: Vector2 = sim.world(-52.5, 0.0, team)
	var to_goal: Vector2 = (own_goal - carrier.pos).normalized()
	var run_dir: Vector2 = carrier.vel / cspeed
	if run_dir.dot(to_goal) < 0.3:
		return
	var lateral := Vector2(-run_dir.y, run_dir.x)
	var presser: int = int(pressers[team])
	if presser >= 0 and sim.players[presser].pos.distance_to(carrier.pos) > 2.8:
		sim.players[presser].sprint = true     # the first man closes him down flat out
	var beaten: Array = []
	var goal_side: Array = []
	var others: Array = []
	for p in sim.team_players(team):
		if p.is_gk or p.busy() or p.down() or p.id == presser:
			continue
		var d: float = p.pos.distance_to(carrier.pos)
		if d > float(sim.tune.get("chase_range", 28.0)):
			continue
		if sim.local(p.pos, team).x > bl.x + 1.0:
			beaten.append([d, p])
		else:
			goal_side.append([d, p])
	beaten.sort_custom(func(a, b): return a[0] < b[0])
	goal_side.sort_custom(func(a, b): return a[0] < b[0])
	# Beaten players: sprint back and run him down from behind or the side.
	var max_chasers: int = int(sim.tune.get("chase_sprinters", 2))
	var tired_at: float = float(sim.tune.get("fatigue_max", 0.16)) * float(sim.tune.get("chase_fatigue_cutoff", 0.65))
	for i in beaten.size():
		var q = beaten[i][1]
		if i < max_chasers:
			q.target = carrier.pos + carrier.vel * 0.5 + to_goal * 1.0
			# Flat out only while it can still work: a long chase or a tired man is a hard run, not a sprint.
			q.sprint = beaten[i][0] < float(sim.tune.get("chase_sprint_range", 22.0)) and q.fatigue < tired_at
			q.hurry = maxf(q.hurry, minf(cspeed + 1.0, 6.4))
			q.pace = 1.0
		else:
			others.append(q)
	# Goal-side players: the nearest two step onto his line, the next ones drop with him.
	for i in goal_side.size():
		var q = goal_side[i][1]
		if i < 2:
			var off: float = 0.0
			if i == 1:
				off = 3.2 * (1.0 if (q.pos - carrier.pos).dot(lateral) >= 0.0 else -1.0)
			q.target = carrier.pos + run_dir * clampf(cspeed * 0.95, 3.5, 7.0) + lateral * off
			q.hurry = maxf(q.hurry, minf(cspeed + 1.4, 6.6))
			q.sprint = goal_side[i][0] > 9.0
			q.pace = 1.0
		else:
			others.append(q)
	for q in others:
		q.hurry = maxf(q.hurry, minf(cspeed + 0.9, 6.0))
		q.pace = maxf(q.pace, 0.95)
		if q.pos.distance_to(q.target) > 7.0 and q.fatigue < tired_at:
			q.sprint = true

func _press(sim, team: int, bl: Vector2, pressing_intensity: float = 0.55, defensive_aggression: float = 0.55) -> void:
	pressers[team] = -1
	for tp in sim.team_players(team):
		tp.jockey = false
	var ball = sim.ball
	if ball.owner < 0 or ball.held:
		return
	var carrier = sim.players[ball.owner]
	var goal_dir: Vector2 = (sim.world(-52.5, 0.0, team) - carrier.pos).normalized()
	var ranked: Array = []
	for p in sim.team_players(team):
		if p.is_gk or p.busy():
			continue
		var d: float = p.pos.distance_to(carrier.pos)
		var mental_press: float = (TacticalAwareness.mental(p, "aggression") - 0.5) * 1.2 + (TacticalAwareness.mental(p, "work_rate") - 0.5) * 0.8
		var cost: float = d - 5.0 * float(p.r.press) - mental_press
		if p.role == "CB" and bl.x > -24.0:
			cost += 9.0
		if sim.local(p.pos, team).x > bl.x + 8.0:
			cost += 5.0                # already beaten
		ranked.append([cost, p.id])
	ranked.sort_custom(func(a, b): return a[0] < b[0])
	if ranked.is_empty():
		return
	var first = sim.players[ranked[0][1]]
	pressers[team] = first.id
	var distance: float = first.pos.distance_to(carrier.pos)
	var mental_trigger: float = 0.9 + TacticalAwareness.mental(first, "aggression") * 0.12 + TacticalAwareness.mental(first, "work_rate") * 0.08
	var trigger: float = (26.0 if bl.x < 5.0 else 16.0 * float(first.r.press) + 6.0) * sim.style(team, "press") * mental_trigger
	var counterpress_enabled := bool(_tactic(sim, team, "counterpress", true))
	var counter: bool = counterpress_enabled and transition_team == 1 - team and transition_timer > 0.0
	trigger *= lerpf(0.58, 1.35, pressing_intensity)
	if distance < trigger or counter or (bl.x < -20.0 and pressing_intensity > 0.25):
		# Close down from the goal side, then stay a stride off and wait to tackle.
		var stand := 0.8 if distance < 5.0 else 1.8
		# Defenders read the ball, not the man.
		first.target = carrier.pos.lerp(ball.ground(), 0.7) + carrier.vel * 0.35 + goal_dir * stand
		var rel: Vector2 = first.pos - carrier.pos
		if distance < 2.6 and carrier.vel.length() > 3.0 and rel.dot(carrier.face) > -1.2:
			# Level with a runner: get shoulder to shoulder with him.
			var side := Vector2(-carrier.face.y, carrier.face.x)
			side *= 1.0 if rel.dot(side) >= 0.0 else -1.0
			first.target = carrier.pos + side * 0.42 + carrier.vel * 0.55 + goal_dir * 0.25
		first.sprint = distance > float(sim.tune.press_sprint) and distance < 16.0
		first.pace = lerpf(0.9, 1.28, pressing_intensity)
		first.hurry = float(sim.tune.press_speed) * lerpf(0.72, 1.18, pressing_intensity)
		_jockey(sim, team, first, carrier, goal_dir, distance)
	if ranked.size() > 1:
		var second = sim.players[ranked[1][1]]
		if second.pos.distance_to(carrier.pos) < (20.0 if counter or bl.x < -15.0 else lerpf(8.0, 14.0, pressing_intensity)):
			# The second defender screens the most dangerous nearby outlet instead
			# of blindly following the ball carrier into the same space.
			var outlet = null
			var outlet_score := 1000.0
			for attacker in sim.team_players(1 - team):
				if attacker.id == carrier.id or attacker.is_gk:
					continue
				var al: Vector2 = sim.local(attacker.pos, team)
				var score: float = attacker.pos.distance_to(carrier.pos) - maxf(0.0, al.x - bl.x) * 0.12
				if score < outlet_score:
					outlet_score = score
					outlet = attacker
			if outlet != null and outlet.pos.distance_to(carrier.pos) < 18.0:
				second.target = carrier.pos.lerp(outlet.pos, 0.58) + goal_dir * 0.8
			else:
				second.target = carrier.pos + goal_dir * float(sim.tune.cover_depth)
			second.sprint = counter
			second.hurry = 3.0 + pressing_intensity * 1.8
			# Third man protects the inside passing lane instead of joining the chase.
			# This creates a compact press triangle: pressure, screen, cover.
			if ranked.size() > 2 and (counter or pressing_intensity >= 0.52):
				var third = sim.players[ranked[2][1]]
				var third_distance: float = third.pos.distance_to(carrier.pos)
				var cover_radius: float = float(sim.tune.get("press_counter_cover_radius", 18.0)) if counter else lerpf(float(sim.tune.get("press_cover_radius_min", 10.0)), float(sim.tune.get("press_cover_radius_max", 16.0)), pressing_intensity)
				if third_distance < cover_radius and not ["CB", "GK"].has(third.role) and not third.busy():
					var lateral := Vector2(-goal_dir.y, goal_dir.x)
					var cover_side := 1.0 if (third.pos - carrier.pos).dot(lateral) >= 0.0 else -1.0
					third.target = carrier.pos.lerp(second.target, float(sim.tune.get("press_cover_lerp", 0.52))) + lateral * cover_side * float(sim.tune.get("press_cover_width", 2.8)) + goal_dir * float(sim.tune.get("press_cover_depth", 1.1))
					third.sprint = false
					third.pace = 1.08
					third.hurry = 3.2 + pressing_intensity * 1.2

# Jockeying: a defender facing the carrier inside a few metres does not dive in. He
# stays goal-side a stride and a half off, gives ground at the carrier's pace, shows
# him towards the touchline when he is wide, and waits for the touch to get away.
func _jockey(sim, team: int, d, carrier, goal_dir: Vector2, distance: float) -> void:
	if distance > 4.8 or carrier.down() or carrier.vel.length() > 5.6:
		return
	var rel: Vector2 = d.pos - carrier.pos
	if rel.dot(goal_dir) < 0.2 or carrier.face.dot(rel.normalized()) < 0.25:
		return                               # beaten, or the carrier is not coming at him
	var stand := clampf(distance, 1.5, 2.2)
	var shown := Vector2.ZERO
	if absf(carrier.pos.y) > 12.0:
		shown = Vector2(0.0, -signf(carrier.pos.y)) * 0.8     # stand inside: the only way is the line
	d.target = carrier.pos + carrier.vel * 0.3 + goal_dir * stand + shown
	d.sprint = false
	d.pace = 1.0
	d.hurry = minf(carrier.vel.length() + 0.6, 5.0)
	if not d.jockey:
		sim.decisions.recv_stats["jockey"] = int(sim.decisions.recv_stats.get("jockey", 0)) + 1
	d.jockey = true

# A pass in flight is read by the defender nearest its line, who steps into it rather
# than wait to see where it ends up.
func _cut_lane(sim) -> void:
	var ball = sim.ball
	if ball.owner >= 0 or ball.kind != "pass" or ball.target_id < 0 or ball.last_team < 0:
		return
	var team: int = 1 - ball.last_team
	var receiver = sim.players[ball.target_id]
	var from: Vector2 = ball.ground()
	var to: Vector2 = receiver.pos
	var seg: Vector2 = to - from
	if seg.length() < 4.0:
		return
	var best = null
	var best_d := 9.0
	for p in sim.team_players(team):
		if p.is_gk or p.busy() or p.down() or p.id == chaser[team]:
			continue
		var t: float = clampf((p.pos - from).dot(seg) / seg.length_squared(), 0.1, 0.9)
		var d: float = p.pos.distance_to(from + seg * t)
		if d < best_d and d > 0.8:
			best_d = d
			best = p
	if best == null:
		return
	var anticipation: float = TacticalAwareness.mental(best, "anticipation")
	var t2: float = clampf((best.pos - from).dot(seg) / seg.length_squared(), 0.1, 0.9)
	best.target = from + seg * clampf(t2 + 0.1, 0.1, 0.95)
	best.pace = 1.2
	best.hurry = 4.0 + 1.5 * anticipation
	best.sprint = best_d > 4.0

# ------------------------------------------------------------------ loose ball
func _pick_chasers(sim) -> void:
	for team in 2:
		chaser[team] = -1
		chase_time[team] = 99.0
		for p in sim.team_players(team):
			if p.action != "" or p.touch_cd > 0.0 or sim.offside_ids.has(p.id):
				continue
			# Phase 5: a man who never saw the loose event cannot chase it yet — while his
			# surprise freeze is live he is skipped, so the first mover is someone who
			# watched it happen.
			if p.react_blind and sim.clock < p.react_freeze:
				continue
			var hit := intercept(sim, p)
			var t: float = hit[0] - (TacticalAwareness.mental(p, "anticipation") - 0.5) * 0.18
			if p.is_gk and not sim.keeper.may_come_for(sim, p, hit[1]):
				continue
			if p.id == sim.ball.target_id:
				t -= 0.35
			if t < chase_time[team]:
				chase_time[team] = t
				chaser[team] = p.id
				chase_point[team] = hit[1]

func _free_ball_targets(sim) -> void:
	var ball = sim.ball
	if ball.owner >= 0:
		return
	for team in 2:
		var id: int = chaser[team]
		if id >= 0:
			var p = sim.players[id]
			# Phase 5: a reaction delay means the retarget to the ball waits — he keeps his
			# last target while his freeze is live (he has not reacted yet).
			if sim.clock < p.react_freeze:
				continue
			var ball_g: Vector2 = ball.ground()
			var close_slow: bool = ball.vel.length() < 4.0 and p.pos.distance_to(ball_g) < 5.0
			p.target = ball_g if close_slow else chase_point[team]
			p.sprint = not close_slow and absf(chase_time[team] - chase_time[1 - team]) < 0.9 and p.pos.distance_to(p.target) > 2.0
			p.pace = 1.2
			p.hurry = 4.6
	if ball.target_id >= 0 and sim.players[ball.target_id].action == "":
		var r = sim.players[ball.target_id]
		if not (r.is_gk) and sim.clock >= r.react_freeze:
			var hit := intercept(sim, r)
			r.target = hit[1]
			r.sprint = r.pos.distance_to(r.target) > 6.0 and ball.vel.length() > 8.0
			r.pace = 1.2
			r.hurry = 4.0

func _separate(sim) -> void:
	for team in 2:
		var list: Array = sim.team_players(team)
		for i in range(1, list.size()):
			for j in range(i + 1, list.size()):
				var a = list[i]
				var b = list[j]
				var d: Vector2 = b.target - a.target
				var l := d.length()
				if l < 4.0 and a.id != sim.ball.owner and b.id != sim.ball.owner:
					var push := (d / l if l > 0.01 else Vector2(0, 1)) * (4.0 - l) * 0.5
					a.target -= push
					b.target += push

func _referee(sim) -> void:
	var b: Vector2 = sim.ball.ground()
	var side := -1.0 if b.y > 0.0 else 1.0
	sim.referee.target = Vector2(clampf(b.x - 7.0 * signf(b.x + 0.01), -44.0, 44.0), clampf(b.y + side * 11.0, -28.0, 28.0))

# ------------------------------------------------------------------ set pieces
func choose_taker(sim, type: String, team: int, spot: Vector2) -> int:
	var list: Array = sim.team_players(team)
	if type == "goalkick":
		return list[0].id
	var wanted := {"kickoff": ["ST"], "corner": ["W", "AM"], "throwin": ["FB", "W", "CM"], "freekick": ["CM", "AM", "DM", "CB", "FB", "W"], "penalty": ["ST", "AM", "W"]}
	if type == "freekick" and sim.local(spot, team).x < -38.0:
		return list[0].id
	var best = sim.team_player(team, 1)
	var best_cost := 1e9
	for p in list:
		if p.is_gk:
			continue
		var rank: int = wanted[type].find(p.role)
		var cost: float = p.pos.distance_to(spot) + (rank * 3.0 if rank >= 0 else 40.0)
		if type == "penalty":
			cost = rank * 100.0 if rank >= 0 else 1000.0
		if cost < best_cost:
			best_cost = cost
			best = p
	return best.id

func taker_stand(sim, type: String, team: int, spot: Vector2) -> Vector2:
	if type == "throwin":
		return spot + Vector2(0.0, signf(spot.y) * 0.25)
	var look := restart_look(sim, type, team, spot)
	# A corner taker needs space for a natural multi-step approach, not a toe-to-ball start.
	var retreat := 2.0 if type == "corner" else 0.45
	return spot - (look - spot).normalized() * retreat

func restart_look(sim, type: String, team: int, spot: Vector2) -> Vector2:
	match type:
		"kickoff":
			return sim.world(-12.0, 4.0, team)
		"throwin":
			return Vector2(spot.x + sim.dir(team) * 6.0, spot.y * 0.55)
		"corner":
			return sim.world(44.0, 0.0, team)
		"goalkick":
			return sim.world(0.0, 0.0, team)
	return sim.goal_of(team)

func _restart_targets(sim) -> void:
	var r: Dictionary = sim.restart
	var type: String = r.type
	var team: int = r.team
	var spot: Vector2 = r.spot
	var taker = sim.players[r.taker]
	var wall_positions: Dictionary = {}
	if type == "freekick" and not bool(r.get("indirect", false)) and spot.distance_to(sim.goal_of(team)) < 32.0 and absf(sim.local(spot, team).y) < 18.0:
		var defenders: Array = sim.team_players(1 - team).filter(func(q): return not q.is_gk and not q.dismissed)
		defenders.sort_custom(func(a, b): return a.pos.distance_to(spot) < b.pos.distance_to(spot))
		var toward_goal: Vector2 = (sim.goal_of(team) - spot).normalized()
		var across: Vector2 = Vector2(-toward_goal.y, toward_goal.x)
		var wall_center: Vector2 = spot + toward_goal * 9.3
		for wi in mini(4, defenders.size()):
			wall_positions[defenders[wi].id] = wall_center + across * (float(wi) - float(mini(4, defenders.size()) - 1) * 0.5) * 1.15
	for t in 2:
		var attacking := t == team
		var bl: Vector2 = sim.local(spot, t)
		for p in sim.team_players(t):
			p.sprint = false
			p.hurry = 0.0
			p.pace = 1.15
			var goal: Vector2
			if type == "kickoff":
				goal = kickoff_position(sim, p)
				if attacking and p.role == "AM" or attacking and p.slot == "LCM":
					goal = sim.world(-2.5, 7.0, t)
				if not attacking and not p.is_gk and goal.length() < 9.6:
					goal = goal.normalized() * 9.8 if goal.length() > 0.1 else sim.world(-10.0, 0.0, t)
			elif wall_positions.has(p.id):
				goal = wall_positions[p.id]
				p.pace = 1.0
			elif p.is_gk:
				goal = sim.world(-50.5, clampf(bl.y * 0.08, -2.5, 2.5), t)
				if not attacking and type == "freekick" and bl.x < -25.0:
					goal = sim.world(-51.0, -signf(bl.y + 0.001) * 1.5, t)
				if not attacking and type == "penalty":
					goal = sim.world(-52.2, 0.0, t)
			elif type == "penalty":
				# Everyone else waits along the edge of the area and the arc.
				var edge := {"CB": 14.0, "FB": 22.0, "DM": 19.0, "CM": 11.0, "AM": 8.0, "W": 15.0, "ST": 10.0}
				var lat: float = float(p.shape.ip[1]) * 0.7 + (1.5 if attacking else -1.5)
				var u: float = (34.0 - float(edge[p.role]) * 0.25) if attacking else (-33.0 + float(edge[p.role]) * 0.2)
				if absf(lat) < 9.0:
					u += -3.0 if attacking else 2.0
				goal = sim.world(u, lat, t)
			elif type == "corner":
				goal = _corner_position(sim, p, t, attacking, signf(spot.y))
				p.pace = 1.0
			else:
				var s: Array = p.shape.ip if attacking else p.shape.oop
				var u: float
				var lat: float
				if attacking:
					u = clampf(float(s[0]) + float(s[2]) * (bl.x + 4.0), s[4], s[5])
					lat = float(s[1]) + float(s[3]) * bl.y
					if type == "goalkick":
						if p.role == "CB":
							u = -42.0
							lat = signf(float(s[1])) * 15.0
						elif p.role == "FB":
							u = -33.0
							lat = signf(float(s[1])) * 28.0
						elif p.role == "DM":
							u = -30.0
				else:
					var line := clampf(0.75 * bl.x - 14.0, -42.0, 0.0)
					u = line + float(s[0])
					lat = float(s[1]) * 0.85 + bl.y * 0.4
					if type == "goalkick":
						u = maxf(u, -2.0) if u < 20.0 else minf(u, 33.0)
				goal = sim.world(clampf(u, -49.0, 47.0), clampf(lat, -31.0, 31.0), t)
				if type == "throwin" and attacking and p.role in ["CM", "W", "ST", "DM"] and p.pos.distance_to(spot) < 24.0:
					var offset := {"CM": Vector2(0, 9), "W": Vector2(10, 5), "ST": Vector2(14, 14), "DM": Vector2(-8, 11)}
					var o: Vector2 = offset[p.role]
					goal = spot + Vector2(o.x * sim.dir(t), -signf(spot.y) * o.y)
				# Opponents give the legal distance.
				if not attacking:
					var keep := 2.5 if type == "throwin" else 9.3
					var away: Vector2 = goal - spot
					if away.length() < keep:
						goal = spot + (away.normalized() if away.length() > 0.1 else (sim.world(-52.5, 0.0, t) - spot).normalized()) * keep
						goal.x = clampf(goal.x, -51.5, 51.5)
						goal.y = clampf(goal.y, -33.0, 33.0)
			p.target = goal
	taker.target = taker_stand(sim, type, team, spot)
	taker.pace = 1.5
	taker.hurry = 5.5
	taker.sprint = taker.pos.distance_to(taker.target) > 5.0

func kickoff_position(sim, p, kicking: int = -1) -> Vector2:
	var at := _kickoff_slot(sim, p)
	# The side not kicking off waits outside the centre circle.
	if kicking >= 0 and p.team != kicking and not p.is_gk and at.length() < 9.8:
		at = at.normalized() * 9.8 if at.length() > 0.1 else sim.world(-9.8, 0.0, p.team)
	return at

func _kickoff_slot(sim, p) -> Vector2:
	var s: Array = p.shape.ip
	if p.is_gk:
		return sim.world(-47.0, 0.0, p.team)
	var u := clampf(float(s[0]) * 0.55 - 16.0, -40.0, -2.0)
	return sim.world(u, float(s[1]) * 0.9, p.team)

func _corner_position(sim, p, team: int, attacking: bool, side_world: float) -> Vector2:
	var cl: float = side_world * sim.dir(team)     # corner side in this team's lat
	if attacking:
		var spots := {"RCB": Vector2(43.0, 1.0), "LCB": Vector2(42.0, -4.0), "ST": Vector2(47.5, 2.5),
			"AM": Vector2(36.0, 0.0), "RCM": Vector2(41.0, 5.0), "LCM": Vector2(33.0, -8.0),
			"LDM": Vector2(33.0, 7.0), "RDM": Vector2(12.0, 0.0), "DM": Vector2(14.0, 0.0),
			"RB": Vector2(10.0, -12.0), "LB": Vector2(44.0, -6.0), "RW": Vector2(45.0, -2.0), "LW": Vector2(40.0, 2.0)}
		var q: Vector2 = spots.get(p.slot, Vector2(20.0, 0.0))
		return sim.world(q.x, q.y * cl, team)
	var defend := {"RCB": Vector2(-47.0, 0.5), "LCB": Vector2(-45.0, -3.5), "ST": Vector2(-30.0, 0.0),
		"RB": Vector2(-50.5, 3.2), "LB": Vector2(-47.0, -6.0), "DM": Vector2(-43.0, 1.5), "RDM": Vector2(-43.0, 2.0),
		"LDM": Vector2(-44.0, -1.0), "RCM": Vector2(-41.0, 4.0), "LCM": Vector2(-40.0, -4.0),
		"AM": Vector2(-37.0, 2.0), "RW": Vector2(-36.0, -8.0), "LW": Vector2(-42.0, 8.0)}
	var d: Vector2 = defend.get(p.slot, Vector2(-30.0, 0.0))
	return sim.world(d.x, d.y * -cl if p.slot in ["RB", "LW", "RW"] else d.y, team)

func _celebration(sim) -> void:
	var scoring: int = sim.restart.scoring
	var scorer: int = sim.restart.scorer
	var corner: Vector2 = sim.world(49.0, 29.0 * (1.0 if sim.ball.pos.z * sim.dir(scoring) >= 0.0 else -1.0), scoring)
	for p in sim.players:
		p.sprint = false
		p.hurry = 0.0
		p.celebrate = false
		p.celebrate_style = (p.id * 7 + sim.score[scoring] * 3 + int(sim.clock)) % 4
		p.celebrate_phase = fposmod(float(p.id) * 0.37, 1.0)
		if p.team == scoring and not p.is_gk and sim.phase_t > sim.CELEBRATE_END:
			# Celebration over: back to their own half for the kick-off.
			var home: Vector2 = kickoff_position(sim, p)
			p.target = home
			p.pace = 1.0
			p.sprint = p.pos.distance_to(home) > 25.0
		elif p.team == scoring and not p.is_gk:
			var lead: Vector2 = sim.players[scorer].pos if scorer >= 0 else corner
			if p.id == scorer:
				p.target = corner
				p.sprint = sim.phase_t < 3.0
				p.celebrate = sim.phase_t > 0.55
			elif p.role != "CB":
				p.target = lead + Vector2.from_angle(p.id * 1.7) * 1.8
				p.pace = 1.2
				var stagger := 0.25 * float(p.id % 4)
				p.celebrate = p.pos.distance_to(p.target) < 3.4 and sim.phase_t > 0.9 + stagger
		else:
			p.target = kickoff_position(sim, p) if sim.phase_t > 3.0 else p.pos
			p.pace = 0.5
