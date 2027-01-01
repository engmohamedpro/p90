extends SceneTree
## Which player the person is given, with and without the ball.
const MatchSim := preload("res://scripts/sim/match_sim.gd")
const UserControl := preload("res://scripts/sim/user_control.gd")

var fails := 0

func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1

# Everybody parked far away in a corner, then the few who matter are placed.
func make() -> Array:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 7)
	sim.phase = "play"
	var user = UserControl.new()
	user.team = 0
	user.enabled = true
	for p in sim.players:
		p.pos = Vector2(-48.0 + p.id, 30.0)
		p.vel = Vector2.ZERO
	sim.ball.owner = -1
	sim.ball.held = false
	sim.ball.target_id = -1
	sim.ball.kind = "loose"
	sim.ball.pos = Vector3(0, 0.11, 0)
	sim.ball.vel = Vector3.ZERO
	sim.ball.spin = Vector3.ZERO
	return [sim, user]

func outfield(sim, team: int) -> Array:
	return sim.team_players(team).filter(func(q): return not q.is_gk)

func _init() -> void:
	var m := make()
	var sim = m[0]
	var user = m[1]
	var mine := outfield(sim, 0)
	var theirs := outfield(sim, 1)
	var a = mine[0]
	var b = mine[1]

	user.active_id = a.id
	sim.ball.owner = b.id
	user.update(sim, 1.0 / 60.0)
	check(user.active_id == b.id, "the team-mate with the ball is selected")

	for kind in ["pass", "cross", "long", "throw", "header"]:
		sim.ball.owner = -1
		sim.ball.target_id = a.id
		sim.ball.kind = kind
		sim.ball.age = 0.2
		user.active_id = b.id
		user.update(sim, 1.0 / 60.0)
		check(user.active_id == a.id, "the receiver of a %s is selected" % kind)

	m = make()
	sim = m[0]
	user = m[1]
	mine = outfield(sim, 0)
	theirs = outfield(sim, 1)
	a = mine[0]
	b = mine[1]
	var carrier = theirs[0]
	carrier.pos = Vector2(0, 0)
	sim.ball.owner = carrier.id
	var back: Vector2 = (sim.world(-52.5, 0.0, 0) - carrier.pos).normalized()
	a.pos = -back * 20.0                 # left behind
	b.pos = back * 5.0                   # goal side
	user.active_id = a.id
	user.stick = Vector2(1, 0)
	user.update(sim, 1.0 / 60.0)
	check(user.active_id == b.id, "defending: goes to the man goal side, even while the stick is held")

	a.pos = back * 5.5 + Vector2(0, 0.5)
	b.pos = back * 5.0
	user.active_id = a.id
	for i in 120:
		user.update(sim, 1.0 / 60.0)
	check(user.active_id == a.id, "two men about as close: no flicking between them")

	sim.ball.owner = -1
	sim.ball.pos = Vector3(0, 0.11, 0)
	sim.ball.vel = Vector3(9, 0, 0)
	a.pos = Vector2(-8, 0)               # nearer the ball now, but it is running away from him
	b.pos = Vector2(13, 0)
	user.active_id = a.id
	user.update(sim, 1.0 / 60.0)
	check(user.active_id == b.id, "loose ball: the man in its path, not just the nearest")

	user.active_id = a.id
	user._manual_t = UserControl.MANUAL_HOLD
	sim.ball.last_id = carrier.id
	user.update(sim, 1.0 / 60.0)
	check(user.active_id == a.id, "a hand-picked player is kept")
	for i in 120:
		user.update(sim, 1.0 / 60.0)
	check(user.active_id == b.id, "...for a moment only")

	print("AUTO-SWITCH-%s (%d)" % ["OK" if fails == 0 else "FAIL", fails])
	quit(1 if fails else 0)
