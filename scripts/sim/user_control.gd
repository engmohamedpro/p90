# Human control of one team. The simulation stays the same: this only takes the
# decisions of ONE outfield player of the controlled team (the "active" player) away
# from the AI and replaces them with the person's input. Everybody else, the
# keepers and all restarts stay AI.
#
# Input (set every frame by touch_controls.gd or the keyboard):
#   stick   direction in pitch space, length 0..1 (already camera-relative)
#   sprint  held
#   press   held, no ball: close down the ball / carrier on his own
#   shoot_held  held while the ball is at his feet: charges the shot
#   queue("pass" | "through" | "lob" | "shoot" | "tackle" | "slide" | "switch" | "switch_nearest")
#   queue_data("tap_pass" | "swipe_shot", payload)   (swipe gestures, see touch_controls.gd)
#
# Hooks in the sim: update() before decisions, apply() before movement, and
# drive_carrier() from Decisions.update when the active player owns the ball.
extends RefCounted

# ---- input buffer (command pattern) -------------------------------------------------------------
# Every press becomes a Command: what to do, its payload and how long it stays valid. The player may be
# busy (kick recovery, tackle, falling), not yet on the ball (it is still arriving) or a tackle may be a
# step out of reach; the command waits and runs the first frame it CAN, and is dropped when it expires.
# A command that cannot run is kept, not lost. Ground rules:
#   - each action type has its own window (a stale tackle is worse than a late pass)
#   - at most MAX_QUEUE waiting; the oldest goes first
#   - the same action pressed again within DUPLICATE_GAP replaces the first (no double-fire from a shaky tap)
#   - ball commands do not age while the ball is on its way to the active player (early passes/shots
#     queue up for the first touch), up to ARRIVAL_HOLD seconds
#   - when one ball command runs, the other ball commands waiting are cleared (one intention, one kick)
const BUFFER := 0.3
const MAX_QUEUE := 3
const DUPLICATE_GAP := 0.08
const ARRIVAL_HOLD := 0.9
const WINDOWS := {"pass": 0.4, "through": 0.4, "lob": 0.4, "shoot": 0.45, "tap_pass": 0.45, "swipe_shot": 0.45,
	"tackle": 0.25, "slide": 0.2, "switch": 0.15, "switch_nearest": 0.15}
const BALL_CMDS := ["pass", "through", "lob", "shoot", "tap_pass", "swipe_shot"]

# ---- automatic switching (without the ball) ------------------------------------------------------
# Players are compared by how many seconds they need to reach the ball or the carrier. A new touch,
# pass or turnover is a fresh picture and needs only a small gain; otherwise the gain must be larger,
# larger still while the stick is held, so control does not hop about under the thumb.
const SWITCH_GAIN_EVENT := 0.2
const SWITCH_GAIN_IDLE := 0.45
const SWITCH_GAIN_STEERING := 0.9
const SWITCH_COOLDOWN := 0.5
const MANUAL_HOLD := 1.5           # a hand-picked player stays this long

class Command:
	var action: String
	var data: Dictionary
	var ttl: float
	var age := 0.0
	var waited := 0.0          # time spent frozen while the ball was coming
	func _init(a: String, d: Dictionary, t: float) -> void:
		action = a
		data = d
		ttl = t

var enabled := false
var team := 0
var active_id := -1
var stick := Vector2.ZERO
var sprint := false
var press := false
var shoot_held := false
var shoot_charge := 0.0

var _queue: Array = []              # Command, oldest first
var _auto_cd := 0.0                 # no automatic switch before this runs out
var _manual_t := 0.0                # a manual pick still holds
var _last_play := []                # owner, last touch and target when last looked at
var stats := {"passes": 0, "shots": 0, "tackles": 0, "switches": 0}

var _data: Dictionary = {}          # payload of the action last taken by _pop
var _set_piece := false             # the ball is placed: struck from where it lies

const IDLE_BRAKE := 14.0            # m/s2, how fast he pulls up when the controls are let go
const RECEIVE_RADIUS := 2.5         # with the controls idle he still takes a ball arriving this close

func queue(action: String) -> void:
	_push(action, {})

# Same, with a payload (touch gestures):
#   "tap_pass"   {point: Vector2 pitch space, lofted: bool}
#   "swipe_shot" {shot_type, aim: -1..1 or null, power: 0..1}
func queue_data(action: String, data: Dictionary) -> void:
	_push(action, data)

func _push(action: String, data: Dictionary) -> void:
	if not enabled:
		return
	for c in _queue:
		if c.action == action and c.age < DUPLICATE_GAP:
			c.data = data
			c.age = 0.0
			return
	_queue.append(Command.new(action, data, float(WINDOWS.get(action, BUFFER))))
	while _queue.size() > MAX_QUEUE:
		_queue.pop_front()

func clear_commands() -> void:
	_queue.clear()

# The centre spot is ours: nothing happens until the person passes (or shoots).
func take_kickoff(sim, p) -> void:
	if stick.length() > 0.3:
		p.face = stick.normalized()
	var cmd = _peek(BALL_CMDS)
	if cmd == null:
		return
	_data = cmd.data
	_set_piece = true
	if _ball_action(sim, p, cmd.action):
		_done(cmd)
	else:
		_queue.erase(cmd)
	_set_piece = false

func pending_commands() -> int:
	return _queue.size()

func controls(p) -> bool:
	return enabled and p.id == active_id and not p.is_gk

# "ball" when the active player has it at his feet, otherwise "chase".
func mode(sim) -> String:
	return "ball" if enabled and sim.ball.owner == active_id and active_id >= 0 and not sim.ball.held else "chase"

# The oldest waiting command among `names`, or null. It stays queued until _done().
func _peek(names: Array):
	for c in _queue:
		if c.action in names:
			return c
	return null

func _done(cmd) -> void:
	_queue.erase(cmd)
	if cmd.action in BALL_CMDS:
		for i in range(_queue.size() - 1, -1, -1):
			if _queue[i].action in BALL_CMDS:
				_queue.remove_at(i)

# ------------------------------------------------------------------ who is active
func update(sim, dt: float) -> void:
	if not enabled:
		active_id = -1
		return
	var incoming: bool = active_id >= 0 and sim.ball.owner < 0 and sim.ball.target_id == active_id \
			and sim.ball.kind == "pass"
	for i in range(_queue.size() - 1, -1, -1):
		var c = _queue[i]
		if incoming and c.action in BALL_CMDS and c.waited < ARRIVAL_HOLD:
			c.waited += dt                  # the ball is coming: this press is for his first touch
			continue
		c.age += dt
		if c.age >= c.ttl:
			_queue.remove_at(i)
	_auto_cd = maxf(0.0, _auto_cd - dt)
	_manual_t = maxf(0.0, _manual_t - dt)
	shoot_charge = minf(1.0, shoot_charge + dt / 0.9) if shoot_held else 0.0
	var ball = sim.ball
	var current = sim.players[active_id] if active_id >= 0 else null
	if current != null and (current.is_gk or current.dismissed or current.team != team):
		current = null
		active_id = -1
	var play := [ball.owner, ball.last_id, ball.target_id]
	var fresh: bool = play != _last_play
	_last_play = play
	# The man who has the ball is the man you play.
	if ball.owner >= 0 and sim.players[ball.owner].team == team and not sim.players[ball.owner].is_gk:
		active_id = ball.owner
		return
	# So is the team-mate it is on its way to: pass, cross, long ball, throw or header.
	if ball.owner < 0 and ball.target_id >= 0 and ball.kind != "shot" and ball.age < 3.5:
		var mate = sim.players[ball.target_id]
		if mate.team == team and not mate.is_gk and not mate.dismissed and not mate.down():
			active_id = mate.id
			return
	# Our keeper holds it: nothing to chase.
	if ball.owner >= 0 and sim.players[ball.owner].team == team:
		if current == null:
			active_id = _nearest_to_ball(sim, -1)
		return
	# Theirs, or nobody's.
	var lost: bool = current == null or current.down()
	if not lost and (_manual_t > 0.0 or current.busy() or (_auto_cd > 0.0 and not fresh)):
		return
	var times := _reach_times(sim)
	var best := -1
	var best_t := 1e9
	for id in times:
		if float(times[id]) < best_t:
			best_t = times[id]
			best = id
	if best < 0 or best == active_id:
		return
	if not lost:
		var need: float = SWITCH_GAIN_EVENT if fresh else (SWITCH_GAIN_STEERING if stick.length() > 0.2 else SWITCH_GAIN_IDLE)
		if float(times.get(active_id, 1e9)) - best_t < need:
			return
		stats["switches"] += 1
	active_id = best
	_auto_cd = SWITCH_COOLDOWN

# Seconds each outfield player needs to do something about the ball, by player id.
func _reach_times(sim) -> Dictionary:
	var ball = sim.ball
	var men: Array = []
	for q in sim.team_players(team):
		if not (q.is_gk or q.dismissed or q.down()):
			men.append(q)
	var out := {}
	if ball.owner >= 0:
		# Defending: get to where the carrier is heading, from the goal side.
		var carrier = sim.players[ball.owner]
		var own_goal: Vector2 = sim.world(-52.5, 0.0, team)
		var at: Vector2 = carrier.pos + carrier.vel * 0.5
		at += (own_goal - at).normalized() * 1.5
		for q in men:
			var t: float = sim.decisions._arrival_time(q, at)
			if sim.local(q.pos, team).x > sim.local(carrier.pos, team).x + 1.0:
				t += 0.7                       # already beaten: chasing from behind
			out[q.id] = t
		return out
	# Loose: follow the ball's path and find where each man can first meet it.
	var pos: Vector3 = ball.pos
	var vel: Vector3 = ball.vel
	var spin: Vector3 = ball.spin
	var clock := 0.0
	for i in 30:
		for k in 3:
			var step: Array = ball.advance(pos, vel, spin, 1.0 / 30.0)
			pos = step[0]
			vel = step[1]
			spin = step[2]
		clock += 0.1
		if pos.y > 2.2 or absf(pos.x) > sim.HL or absf(pos.z) > sim.HW:
			continue
		for q in men:
			if not out.has(q.id) and sim.decisions._arrival_time(q, Vector2(pos.x, pos.z)) <= clock:
				out[q.id] = clock
	var rest: Vector2 = sim.decisions._inside(sim, Vector2(pos.x, pos.z))
	for q in men:
		if not out.has(q.id):
			out[q.id] = maxf(clock, sim.decisions._arrival_time(q, rest))
	return out

func _nearest_to_ball(sim, exclude: int) -> int:
	var best := -1
	var best_d := 1e9
	var at: Vector2 = sim.ball.ground()
	for q in sim.team_players(team):
		if q.is_gk or q.id == exclude or q.dismissed or q.down():
			continue
		var d: float = q.pos.distance_to(at)
		if d < best_d:
			best_d = d
			best = q.id
	return best

# Manual switch: the team-mate in the direction of the stick, else the next one to the ball.
func _switch(sim) -> void:
	var from = sim.players[active_id] if active_id >= 0 else null
	var pick := -1
	if from != null and stick.length() > 0.3:
		var dir: Vector2 = stick.normalized()
		var best_score := 0.45
		for q in sim.team_players(team):
			if q.is_gk or q.id == active_id or q.dismissed:
				continue
			var rel: Vector2 = q.pos - from.pos
			var d: float = rel.length()
			if d < 2.0 or d > 30.0:
				continue
			var score: float = dir.dot(rel / d) - d * 0.012
			if score > best_score:
				best_score = score
				pick = q.id
	if pick < 0:
		pick = _nearest_to_ball(sim, active_id)
	if pick >= 0:
		active_id = pick
		_manual_t = MANUAL_HOLD
		stats["switches"] += 1

# ------------------------------------------------------------------ on the ball
func drive_carrier(sim, p, dt: float) -> void:
	var d = sim.decisions
	d.since_think = 0.0
	if p.busy():
		return
	if not p.pending.is_empty():
		d._run_pending(sim, p, dt)
		return
	var cmd = _peek(BALL_CMDS)
	if cmd != null:
		_data = cmd.data
		if _ball_action(sim, p, cmd.action):
			_done(cmd)
			return
	var sp: float = stick.length()
	if sp > 0.15:
		var way: Vector2 = stick / sp
		d.carry_dir = way
		d.carry_point = d._inside(sim, p.pos + way * lerpf(3.0, 8.0, sp))
		d.carry_sprint = sprint and sp > 0.5
		p.target = d.carry_point
		p.sprint = d.carry_sprint
		p.pace = 1.0
		p.hurry = lerpf(1.3, 4.4, sp)
		p.drive = stick
	else:
		# Standing over it: the ball settles at his feet.
		d.carry_point = p.pos + p.face * 0.7
		d.carry_dir = Vector2.ZERO
		d.carry_sprint = false
		p.target = p.pos
		p.sprint = false
		p.pace = 1.0
		p.hurry = 0.0

func _ball_action(sim, p, act: String) -> bool:
	var d = sim.decisions
	match act:
		"tap_pass":
			var tp: Dictionary = _tap_pass_data(sim, p, _data)
			if tp.is_empty():
				return false
			d._execute(sim, p, "pass", _placed(tp))
			stats["passes"] += 1
			return true
		"swipe_shot":
			var sd: Dictionary = _data
			var chance2: float = d.xg(sim, p, p.pos)
			var shot := {"xg": chance2, "shot_type": String(sd.get("shot_type", "driven")),
				"power": clampf(float(sd.get("power", 0.7)), 0.3, 1.0)}
			if sd.get("aim") != null:
				shot["user_aim"] = clampf(float(sd["aim"]), -1.0, 1.0)
			d._execute(sim, p, "shot", _placed(shot))
			stats["shots"] += 1
			return true
		"pass", "through", "lob":
			var data: Dictionary = _pass_data(sim, p, act)
			if data.is_empty():
				return false
			if act == "lob" and data.has("is_cross"):
				d._execute(sim, p, "cross", _placed(data))
			else:
				d._execute(sim, p, "pass", _placed(data))
			stats["passes"] += 1
			return true
		"shoot":
			var chance: float = d.xg(sim, p, p.pos)
			var data := {"xg": chance, "shot_type": d._select_shot_type(sim, p, chance, d.pressure_on(sim, p)),
				"power": maxf(0.3, shoot_charge)}
			if stick.length() > 0.35:
				data["user_aim"] = stick.y         # aimed with the stick: left or right of the keeper
			shoot_charge = 0.0
			d._execute(sim, p, "shot", _placed(data))
			stats["shots"] += 1
			return true
	return false

func _placed(data: Dictionary) -> Dictionary:
	if _set_piece:
		data["set"] = true
	return data

# A tap on the pitch: on (or beside) a team-mate it is a pass to him; in open space it is a
# through ball into that space for the team-mate nearest to it. data.lofted = double tap.
func _tap_pass_data(sim, p, data: Dictionary) -> Dictionary:
	var at: Vector2 = data.get("point", p.pos + p.face * 10.0)
	var lofted: bool = bool(data.get("lofted", false))
	var best = null
	var best_d := 1e9
	for q in sim.team_players(p.team):
		if q == p or q.down() or q.dismissed:
			continue
		var dq: float = q.pos.distance_to(at)
		if dq < best_d:
			best_d = dq
			best = q
	if best == null:
		return {}
	var out: Dictionary
	if best_d <= 4.5:
		var dist: float = best.pos.distance_to(p.pos)
		out = {"receiver": best.id, "point": best.pos + best.vel * clampf(dist / 16.0, 0.2, 1.4),
			"lofted": lofted or dist > 30.0, "arrive": 6.0}
	else:
		var spot: Vector2 = sim.decisions._inside(sim, at)
		out = {"receiver": best.id, "point": spot, "lofted": lofted or best.pos.distance_to(p.pos) > 28.0,
			"arrive": 3.5, "through": true}
	if lofted:
		out["arrive"] = 4.5
	return out

# The team-mate the stick points at (or the one he is facing), by angle, distance,
# space and an open lane. Returns the pass for Decisions._execute, or {}.
func _pass_data(sim, p, kind: String) -> Dictionary:
	var d = sim.decisions
	var lofted: bool = kind == "lob"
	if lofted:
		var cross: Array = d._first_cross_option(sim, p, p.pos)
		if not cross.is_empty():
			var c: Dictionary = (cross[2] as Dictionary).duplicate()
			return c
	var dir: Vector2 = stick.normalized() if stick.length() > 0.3 else p.face
	var best = null
	var best_score := -1e9
	if _set_piece and stick.length() <= 0.3:
		dir = Vector2(-sim.dir(p.team), 0.0)      # kick-off with no aim: play it back
	for min_cos in ([0.55, -0.2, -1.0] if _set_piece else [0.55, -0.2]):
		for q in sim.team_players(p.team):
			if q == p or q.down() or q.dismissed:
				continue
			var rel: Vector2 = q.pos - p.pos
			var dist: float = rel.length()
			if dist < 3.5 or dist > (60.0 if lofted else 42.0) or (lofted and dist < 12.0):
				continue
			var cosang: float = dir.dot(rel / dist)
			if cosang < min_cos:
				continue
			var point: Vector2 = q.pos + q.vel * clampf(dist / 16.0, 0.2, 1.4)
			var score: float = cosang * 2.0 - dist * 0.03 + clampf(sim.nearest_distance(q.pos, 1 - p.team) / 6.0, 0.0, 1.0) * 0.8
			score += d.lane(sim, p, point, lofted or dist > 30.0, 6.0) * 0.8
			if q.is_gk:
				score -= 0.6
			if score > best_score:
				best_score = score
				best = q
		if best != null:
			break
	if best == null:
		return {}
	var rel2: Vector2 = best.pos - p.pos
	var dist2: float = rel2.length()
	var data := {"receiver": best.id, "point": best.pos + best.vel * clampf(dist2 / 16.0, 0.2, 1.4),
		"lofted": lofted or dist2 > 30.0, "arrive": 6.0}
	if kind == "through":
		var ql: Vector2 = sim.local(best.pos, p.team)
		data["point"] = sim.world(clampf(ql.x + 9.0, -50.0, 47.5), ql.y, p.team)
		data["arrive"] = 3.5
		data["through"] = true
		data["lofted"] = dist2 > 24.0
	return data

# ------------------------------------------------------------------ off the ball
func apply(sim, dt: float) -> void:
	if not enabled or active_id < 0:
		return
	var p = sim.players[active_id]
	var ball = sim.ball
	var sw = _peek(["switch"])
	if sw != null:
		_done(sw)
		_switch(sim)
		return
	sw = _peek(["switch_nearest"])
	if sw != null:
		_done(sw)
		if ball.owner < 0 or sim.players[ball.owner].team != team:
			var pick := _nearest_to_ball(sim, -1)
			if pick == active_id:
				pick = _nearest_to_ball(sim, active_id)
			if pick >= 0:
				active_id = pick
				_manual_t = MANUAL_HOLD
				stats["switches"] += 1
		return
	if p.busy() or p.down() or ball.owner == p.id or p.dismissed:
		return
	var tk = _peek(["tackle", "slide"])
	if tk != null and _tackle(sim, p, tk.action == "slide"):
		_done(tk)
		return
	var sp: float = stick.length()
	if sp > 0.15:
		p.target = p.pos + (stick / sp) * 10.0
		p.sprint = sprint or press
		p.pace = 1.0
		p.hurry = lerpf(1.5, 4.4, sp)
		p.drive = stick
		_press_tackle(sim, p)
		return
	if press:
		var at: Vector2 = ball.ground()
		if ball.owner >= 0 and sim.players[ball.owner].team != team:
			var carrier = sim.players[ball.owner]
			var to_goal: Vector2 = (sim.world(-52.5, 0.0, team) - carrier.pos).normalized()
			at = carrier.pos + carrier.vel * 0.3 + to_goal * 1.6      # stay goal-side
		p.target = at
		p.sprint = p.pos.distance_to(at) > 5.0
		p.pace = 1.2
		p.hurry = 4.5
		_press_tackle(sim, p)
		return
	# Controls idle: he stops and stands. Only a ball arriving right at him is still taken.
	if ball.owner < 0 and ball.ground().distance_to(p.pos) < RECEIVE_RADIUS \
			and Vector2(ball.vel.x, ball.vel.z).dot(p.pos - ball.ground()) > 0.0:
		return
	p.target = p.pos
	p.sprint = false
	p.hurry = 0.0
	p.vel = p.vel.move_toward(Vector2.ZERO, IDLE_BRAKE * dt)

# Holding the press: when he is right on the carrier the tackle goes in on its own.
func _press_tackle(sim, p) -> void:
	var ball = sim.ball
	if press and ball.owner >= 0 and sim.players[ball.owner].team != team and p.tackle_cd <= 0.0 \
			and p.pos.distance_to(sim.players[ball.owner].pos) < 2.0:
		_tackle(sim, p, false)

func _tackle(sim, p, slide: bool) -> bool:
	var ball = sim.ball
	if p.tackle_cd > 0.0 or ball.held or (ball.owner >= 0 and sim.players[ball.owner].team == team):
		return false
	var at: Vector2 = ball.ground()
	var carrier = sim.players[ball.owner] if ball.owner >= 0 else null
	var reach: float = 5.0 if slide else 3.0
	if p.pos.distance_to(at) > reach:
		return false
	var way: Vector2
	if slide:
		way = (at + (carrier.vel * 0.3 if carrier != null else Vector2.ZERO) - p.pos).normalized()
	else:
		way = (at + Vector2(ball.vel.x, ball.vel.z) * 0.18 - p.pos).normalized()
	var left := Vector2(-way.y, way.x)
	var foot := -1.0 if (at - p.pos).dot(left) > 0.0 else 1.0
	if slide:
		var hook: bool = carrier != null and absf(way.angle_to(carrier.vel)) > 0.65
		p.tackle_cd = 5.0
		p.vel = way * 6.5
		p.face = way
		sim.start_action(p, "slide", 1.15, {"face": way, "foot": foot, "variant": "hook" if hook else "straight"})
	else:
		var behind: bool = carrier != null and carrier.face.dot((p.pos - carrier.pos).normalized()) < -0.2
		var variant := "poke" if behind else ("block" if p.pos.distance_to(at) < 1.0 else "lunge")
		p.tackle_cd = 1.7
		p.vel = way * clampf(p.vel.length() + 0.8, 2.0, 4.6)
		sim.start_action(p, "tackle", 1.25, {"face": way, "foot": foot, "variant": variant})
	stats["tackles"] += 1
	return true
