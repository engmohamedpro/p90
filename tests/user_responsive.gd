extends SceneTree
## Run: godot --headless --path . --script res://tests/user_responsive.gd   -> USER-RESPONSIVE-PASS
const MatchSim := preload("res://scripts/sim/match_sim.gd")
const UserControl := preload("res://scripts/sim/user_control.gd")
var fails := 0

func _init() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var sim = MatchSim.new()
	sim.setup(cfg, meta, 5)
	sim.user = UserControl.new()
	sim.user.team = 0
	sim.user.enabled = true
	for f in 60:
		sim.step(1.0 / 30.0)
	var u = sim.user
	var p = sim.players[u.active_id]
	# Off the ball: hold the stick one way, then reverse.
	if sim.ball.owner == p.id:
		u.active_id = sim.user._nearest_to_ball(sim, p.id)
		p = sim.players[u.active_id]
	p.vel = Vector2.ZERO
	u.stick = Vector2(1, 0)
	u.sprint = false
	var t_speed := -1.0
	for i in 30:
		sim.step(1.0 / 30.0)
		if t_speed < 0.0 and p.vel.length() > 3.5:
			t_speed = (i + 1) / 30.0
	print("time to 3.5 m/s: ", t_speed)
	if t_speed < 0.0 or t_speed > 0.5: fails += 1; print("FAIL slow start")
	u.stick = Vector2(-1, 0)
	var t_turn := -1.0
	for i in 30:
		sim.step(1.0 / 30.0)
		if t_turn < 0.0 and p.vel.x < 0.0:
			t_turn = (i + 1) / 30.0
	print("time to reverse: ", t_turn)
	if t_turn < 0.0 or t_turn > 0.4: fails += 1; print("FAIL slow reverse")
	print("USER-RESPONSIVE-PASS" if fails == 0 else "USER-RESPONSIVE-FAIL")
	quit(0 if fails == 0 else 1)
