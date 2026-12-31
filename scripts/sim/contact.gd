# Physical contact between players: bodies with mass that push each other aside,
# collisions that stagger or floor the weaker man, shoulder-to-shoulder duels for
# the ball and shielding with the body.
extends RefCounted

const BODY := 0.33          # half a shoulder width, m
const REACH := 1.05         # inside this the arms come into play
const BOUNCE := 0.15        # restitution: bodies absorb most of an impact

func update(sim, dt: float) -> void:
	var play: bool = sim.phase == "play"
	var at: Vector2 = sim.ball.ground()
	for p in sim.players:
		p.contact_id = -1
		p.contact_d = REACH
		p.shield = false
		p.bump_cd = maxf(0.0, p.bump_cd - dt)
		p.duel_t = maxf(0.0, p.duel_t - dt)
		if p.duel_t == 0.0:
			p.duel_id = -1
	var count: int = sim.players.size()
	for i in count:
		for j in range(i + 1, count):
			var a = sim.players[i]
			var b = sim.players[j]
			var d: Vector2 = b.pos - a.pos
			if absf(d.x) > 1.6 or absf(d.y) > 1.6:
				continue
			var l := d.length()
			var n := d / l if l > 0.001 else Vector2(1, 0)
			if a.down() or b.down():
				# The man on the grass stays put; others step round him.
				if l < 0.5:
					if not b.down():
						b.pos += n * (0.5 - l) * 0.35
					elif not a.down():
						a.pos -= n * (0.5 - l) * 0.35
				continue
			var rivals: bool = a.team != b.team
			var near_ball: bool = sim.ball.owner == a.id or sim.ball.owner == b.id or ((a.pos + b.pos) * 0.5).distance_to(at) < 5.0
			if l < REACH and rivals:
				if l < a.contact_d:
					a.contact_d = l
					a.contact_id = b.id
				if l < b.contact_d:
					b.contact_d = l
					b.contact_id = a.id
			var closing: float = (a.vel - b.vel).dot(n)
			# Players see each other coming and ease off, less so when actively contesting the ball.
			if l < 1.9 and l > 2.0 * BODY and closing > 1.0:
				var ease: float = closing * minf(1.0, dt * 4.0) * (0.22 if rivals and near_ball else 0.55)
				if not a.busy():
					a.vel -= n * ease
					a.pos -= Vector2(-n.y, n.x) * ease * dt * 0.5
				if not b.busy():
					b.vel += n * ease
					b.pos += Vector2(-n.y, n.x) * ease * dt * 0.5
			if l >= 2.0 * BODY:
				continue
			var wa := _give(a, n)
			var wb := _give(b, -n)
			if wa + wb <= 0.0:
				continue
			var overlap := 2.0 * BODY - l
			a.pos -= n * overlap * 0.8 * wa / (wa + wb)
			b.pos += n * overlap * 0.8 * wb / (wa + wb)
			if closing <= 0.0:
				continue
			var impulse := (1.0 + BOUNCE) * closing / (wa + wb)
			var da := -n * impulse * wa
			var db := n * impulse * wb
			a.vel += da
			b.vel += db
			if closing > 0.7:
				_jolt(a, da)
				_jolt(b, db)
			if play and closing > 2.2 and (near_ball or closing > 4.0):
				_collide(sim, a, b, n, closing, wa / (wa + wb))
				if sim.phase != "play":
					return
	if play:
		_duels(sim, dt)

# How readily a body is moved: inverse of effective mass, planted/braced stance counting extra.
func _give(p, into: Vector2 = Vector2.ZERO) -> float:
	if p.is_gk and p.busy():
		return 0.0                      # a diving keeper is not nudged off line
	var mass: float = p.r.mass
	var brace := 1.0
	if p.action == "header":
		mass *= 0.72                    # off the ground
	else:
		var spd: float = p.vel.length()
		var planted := clampf(1.0 - spd / 4.5, 0.0, 1.0)
		var stance := 0.5 + 0.5 * absf(p.face.dot(into)) if into.length_squared() > 0.1 else 0.5
		brace += planted * (0.32 * float(p.r.strength) + 0.18 * float(p.r.balance)) * stance
	return 1.0 / (mass * brace)

func _jolt(p, dv: Vector2) -> void:
	p.jolt = dv
	p.jolt_serial += 1

# A real bump: who stays up, and whether it was a foul.
func _collide(sim, a, b, n: Vector2, closing: float, share: float) -> void:
	if a.bump_cd > 0.0 or b.bump_cd > 0.0:
		return
	a.bump_cd = 2.0
	b.bump_cd = 2.0
	var rivals: bool = a.team != b.team
	# The man who drove into the contact is the one who may be penalised.
	var charger = a if a.vel.dot(n) + closing * share > -b.vel.dot(n) + closing * (1.0 - share) else b
	var other = b if charger == a else a
	var behind: bool = other.face.dot((charger.pos - other.pos).normalized()) < -0.35
	for p in [a, b]:
		if p.busy() and not p.action in ["control", "chest", "pass", "shot", "cross", "header", "tackle"]:
			continue
		if p.is_gk:
			continue
		var away: Vector2 = -n if p == a else n
		var weight: float = (share if p == a else 1.0 - share) * 2.0
		var severity: float = (closing - 1.0) * weight * (1.35 - 0.7 * float(p.r.balance))
		if p == other and behind:
			severity *= 1.4              # not braced for it
		if p == charger:
			severity *= 0.75             # he saw it coming
		if not rivals:
			severity *= 0.6
		if p.action == "header":
			severity *= 1.25
		severity += sim.gauss(0.35)
		var shove: Vector2 = away * closing * weight * 0.45
		# Bodies ride a collision and keep their balance: only a heavy one breaks stride.
		if severity > float(sim.tune.stumble_at) and not p.busy():
			sim.stagger(p, shove)
	if not rivals or charger.is_gk:
		return
	var involved: bool = sim.ball.owner == other.id or other.pos.distance_to(sim.ball.ground()) < 3.0
	if not involved or sim.ball.owner == charger.id or closing < 2.4:
		return
	var chance: float = float(sim.tune.charge_foul) * (1.0 if behind else 0.3) * clampf((closing - 1.8) / 2.5, 0.2, 1.4)
	var l: Vector2 = sim.local(other.pos, other.team)
	if l.x > 36.0 and absf(l.y) < 20.0:
		chance *= 0.15                   # referees want more in the box
	if sim.rng.randf() < chance:
		sim.foul(charger, other, clampf((closing - 2.2) / 5.5 + (0.18 if behind else 0.0), 0.0, 1.0))

# Running side by side with the man on the ball: strength, balance and position
# decide who comes away with it.
func _duels(sim, dt: float) -> void:
	var ball = sim.ball
	if ball.owner < 0 or ball.held:
		return
	var c = sim.players[ball.owner]
	if c.is_gk or c.contact_id < 0 or c.down():
		return
	var o = sim.players[c.contact_id]
	if o.is_gk or o.busy():
		return
	var rel: Vector2 = o.pos - c.pos
	var along := rel.dot(c.face)
	var speed: float = c.vel.length()
	if speed < 2.4:
		# Only shield if a marker is actually blocking the forward/goalward path;
		# never shield and face own goal when there is open space in front.
		var ahead_clear: float = sim.nearest_distance(c.pos + Vector2(sim.dir(c.team), 0.0) * 2.6, 1 - c.team)
		var marker_ahead := rel.dot(Vector2(sim.dir(c.team), 0.0)) > -0.15
		c.shield = c.contact_d < 0.88 and marker_ahead and ahead_clear < 2.1
		return
	if c.contact_d > 0.92 or absf(along) > 0.6 or o.vel.dot(c.vel) < 0.5 * o.vel.length() * speed:
		return
	c.duel_id = o.id
	o.duel_id = c.id
	c.duel_t = 0.2
	o.duel_t = 0.2
	# Shoulders locked: they lean on each other.
	var n := rel.normalized()
	o.pos -= n * maxf(0.0, o.pos.distance_to(c.pos) - 2.0 * BODY) * minf(1.0, 3.0 * dt)
	o.duel_cd -= dt
	if o.duel_cd > 0.0 or c.protect > 0.0:
		return
	o.duel_cd = float(sim.tune.duel_interval)
	var agility: float = float(c.physical.get("agility", 0.65))
	var hold: float = 0.52 * float(c.r.strength) + 0.34 * float(c.r.balance) + 0.14 * agility + sim.gauss(0.15)
	var push: float = 0.68 * float(o.r.strength) + 0.32 * float(o.r.tackling) + (0.1 if along > 0.1 else -0.05) + sim.gauss(0.15)
	var edge := push - hold
	var winner = o if edge > 0.0 else c
	var loser = c if edge > 0.0 else o
	var way: Vector2 = (loser.pos - winner.pos).normalized()
	var force := 0.7 + minf(1.4, absf(edge) * 3.0)
	loser.vel += way * force
	winner.vel -= way * force * 0.3
	_jolt(loser, way * force)
	_jolt(winner, -way * force * 0.5)
	sim.stats[winner.team].duels += 1
	if sim.rng.randf() < float(sim.tune.shove_foul) * clampf(absf(edge) * 3.0, 0.3, 1.5):
		sim.foul(winner, loser)
		return
	if edge > 0.27:
		sim.stats[o.team].tackles += 1
		sim.role_stats[o.role].tackles += 1
		c.touch_cd = 0.9
		# Muscled off the ball, but he stays balanced: the jolt above shows the contact.
		if ball.owner == c.id:
			sim.give_ball(o)
	elif edge > 0.06:
		# Bundled off it: the ball runs loose.
		if ball.owner == c.id:
			c.touch_cd = 0.45
			sim.loose(c, ball.vel * 1.15 + Vector3(way.x, 0.0, way.y) * 0.8)
	elif edge < -0.34:
		o.tackle_cd = 1.6
		c.protect = 0.8
