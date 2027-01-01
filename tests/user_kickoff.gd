extends SceneTree
## The person takes his side's kick-off, and a player left alone stands still.
const MatchSim := preload("res://scripts/sim/match_sim.gd")
const UserControl := preload("res://scripts/sim/user_control.gd")

var fails := 0

func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		fails += 1

func run(sim, seconds: float) -> void:
	for i in int(seconds * 30.0):
		sim.step(1.0 / 30.0)
		sim.events.clear()

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	cfg.tuning.match_variety = 0.0        # team 0 kicks off
	for command in ["pass", "tap_pass"]:
		var sim = MatchSim.new()
		sim.setup(cfg.duplicate(true), meta, 7)
		sim.user = UserControl.new()
		sim.user.team = 0
		sim.user.enabled = true
		sim.user.queue("pass")             # pressed too early: must not count
		run(sim, 20.0)
		check(sim.phase == "restart" and sim.ball.owner >= 0, "the kick-off waits for the person")
		check(sim.clock < 0.1, "the clock waits too (%.1f s)" % sim.clock)
		check(sim.user.active_id == sim.ball.owner, "the man on the centre spot is the selected one")
		if command == "pass":
			sim.user.queue("pass")
		else:
			sim.user.queue_data("tap_pass", {"point": Vector2(-8, 4), "lofted": false})
		run(sim, 2.0)
		check(sim.phase != "restart" or String(sim.restart.type) != "kickoff", "a %s starts the game" % command)

	var sim2 = MatchSim.new()
	sim2.setup(cfg.duplicate(true), meta, 7)
	sim2.user = UserControl.new()
	sim2.user.team = 0
	sim2.user.enabled = true
	sim2.phase = "play"
	var p = sim2.team_players(0)[5]
	var holder = sim2.team_players(1)[5]
	sim2.ball.owner = holder.id
	sim2.ball.pos = Vector3(holder.pos.x, 0.11, holder.pos.y)
	sim2.user.active_id = p.id
	sim2.user._manual_t = 100.0
	p.vel = Vector2(6, 0)
	run(sim2, 1.0)
	var at: Vector2 = p.pos
	run(sim2, 1.0)
	check(sim2.user.active_id == p.id and p.pos.distance_to(at) < 0.4 and p.vel.length() < 0.3,
		"controls idle: he pulls up and stands (moved %.2f m, %.2f m/s)" % [p.pos.distance_to(at), p.vel.length()])

	print("USER-KICKOFF-%s (%d)" % ["OK" if fails == 0 else "FAIL", fails])
	quit(1 if fails else 0)
