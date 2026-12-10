# Reads the real match state and decides what the camera operator would frame:
# which way the play is going, where the ball will be, who is making the attack,
# how much space to leave ahead of it and who has to stay in shot.
# Rig space (X along the pitch, Z across, Y up). No gameplay state is stored here.
extends RefCounted

const Motion := preload("res://scripts/camera/camera_motion.gd")

# Outputs read by the controller.
var composition := Vector2.ZERO      # where the lens should point (x, z)
var dir_blend := 1.0                 # -1..1, smoothed attacking direction the camera favours
var dir_target := 1.0                # direction of the confirmed possession
var predicted := Vector2.ZERO        # where the ball is about to be
var attack_center := Vector2.ZERO
var attack_center_valid := false
var defence_line_x := 0.0
var defence_line_valid := false
var situation := "build-up"
var zoom_floor := 0.0                # 0..1 of the lens range that must not be exceeded (tighter)
var ball_speed := 0.0
var look_ahead := Vector2.ZERO
var subjects := PackedVector3Array()
var subject_head := PackedInt32Array()
var subject_count := 0
var counter_t := 0.0

var _dir_vel := 0.0
var _poss_confirmed := -1
var _poss_pending := -1
var _poss_timer := 0.0
var _fwd := 0.0
var _initialised := false
var _keeper := Vector3.ZERO
var _keeper_valid := false
var _run_score := PackedFloat32Array([-1.0e9, -1.0e9, -1.0e9])
var _run_pos := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
var _run_n := 0
var _def_dist := PackedFloat32Array([1.0e9, 1.0e9])
var _def_pos := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
var _def_n := 0

func _init() -> void:
	subjects.resize(16)
	subject_head.resize(16)

func analyze(cam, ball: Vector3, players: PackedVector3Array, dt: float) -> void:
	var c: Dictionary = cam.c
	var hl: float = c.pitch_half_length
	var vel: Vector3 = cam.ball_vel
	var vflat := Vector2(vel.x, vel.z)
	ball_speed = vflat.length()
	var live: bool = cam.phase == "play"
	_update_direction(cam, ball, dt, live, c)
	var sgn: float = 1.0 if dir_target >= 0.0 else -1.0
	var ball2 := Vector2(ball.x, ball.z)
	var local_x: float = ball.x * sgn
	var fwd_speed: float = vflat.x * sgn
	if not _initialised:
		_fwd = fwd_speed
	else:
		_fwd += (fwd_speed - _fwd) * (1.0 - exp(-dt / 0.4))
	var airborne: bool = ball.y > 0.5 or absf(vel.y) > 2.5
	_predict(cam, ball2, ball.y, vel, airborne, c)
	_scan_players(cam, ball2, players, sgn, c)

	var final_third: bool = local_x > hl * 0.33
	var in_box: bool = local_x > hl - 16.5 and absf(ball.z) < 20.2
	var loose: bool = cam.ball_owner < 0 and ball_speed < 6.0
	var scale := 1.0
	var base := float(c.look_midfield)
	zoom_floor = 0.2
	if not live:
		situation = "dead ball"
		scale = 0.5 if cam.phase == "restart" else 0.0
		zoom_floor = 0.25
	elif cam.owner_is_keeper:
		situation = "keeper"
		base = c.look_keeper
		zoom_floor = 0.5
	elif counter_t > 0.0 and _fwd > 3.5:
		situation = "counter-attack"
		base = c.look_counter
		zoom_floor = 0.6
	elif in_box:
		situation = "penalty area"
		base = c.look_box
		zoom_floor = 0.1
	elif final_third:
		situation = "wing attack" if absf(ball.z) > 22.0 else "final third"
		base = c.look_final_third
		zoom_floor = 0.05
	elif cam.flight == 2:
		situation = "cross"
		base = c.look_forward_pass
		zoom_floor = 0.4
	elif airborne and ball_speed > 12.0:
		situation = "long ball"
		base = c.look_forward_pass
		zoom_floor = 0.45
	elif cam.flight == 1 and _fwd > 8.0:
		situation = "forward pass"
		base = c.look_forward_pass
		zoom_floor = 0.3
	elif loose:
		situation = "loose ball"
		base = c.look_loose
		zoom_floor = 0.3
	else:
		situation = "build-up"

	# Space left ahead of the attack, in the direction the camera currently favours.
	var look: float = minf(base + 0.18 * clampf(maxf(_fwd, 0.0), 0.0, 25.0), float(c.max_total_lead))
	look_ahead = Vector2(dir_blend * look * scale, 0.0)

	# The ball is going somewhere: bring that place into the composition.
	var pull_w := 0.0
	if ball_speed >= 3.0:
		pull_w = 0.65 if (airborne or cam.flight > 0) else 0.3
	var pull: Vector2 = ((predicted - ball2) * pull_w * scale).limit_length(16.0)

	# The group making the attack, so runners and support are not left behind.
	var att := Vector2.ZERO
	if attack_center_valid:
		att = Vector2((attack_center.x - ball.x) * float(c.attack_pull), (attack_center.y - ball.z) * 0.15) * scale
		att = att.limit_length(8.0)

	# Near the goal the defensive line and the goal itself belong in the picture.
	var def_pull := Vector2.ZERO
	var goal_pull := Vector2.ZERO
	if final_third and live:
		if defence_line_valid and absf(defence_line_x - ball.x) < 30.0:
			def_pull = Vector2((defence_line_x - ball.x) * 0.3, 0.0).limit_length(6.0)
		goal_pull = Vector2((hl * sgn - ball.x) * float(c.goal_context), 0.0)

	var lead: Vector2 = (look_ahead + pull + att + def_pull + goal_pull)
	lead.x = clampf(lead.x, -float(c.max_total_lead), float(c.max_total_lead))
	var follow: float = c.depth_follow
	if absf(ball.z) > 22.0:
		follow *= 0.85          # keep the centre of the pitch in the picture on the wing
	var z: float = (ball.z + pull.y + att.y) * follow + float(c.aim_z)
	var mx: float = c.max_focus_x
	var mz: float = float(c.max_focus_z) + 12.0
	composition = Vector2(clampf(ball.x + lead.x, -mx, mx), clampf(z, -mz, mz))

	_build_subjects(cam, ball, local_x, final_third, hl)
	counter_t = maxf(0.0, counter_t - dt)
	_initialised = true

# Confirmed possession decides the direction; it changes only after the new team
# has kept the ball for a moment, and then the camera blends over to it.
func _update_direction(cam, ball: Vector3, dt: float, live: bool, c: Dictionary) -> void:
	var team: int = cam.possession_team
	var attack_dir: float = cam.attack_dir
	if not _initialised or not live:
		_poss_confirmed = team
		_poss_pending = -1
		_poss_timer = 0.0
		if attack_dir != 0.0:
			dir_target = attack_dir
		if not _initialised:
			dir_blend = dir_target
	elif team != _poss_confirmed:
		if team != _poss_pending:
			_poss_pending = team
			_poss_timer = 0.0
		_poss_timer += dt
		if _poss_timer >= float(c.possession_confirm):
			_poss_confirmed = team
			_poss_pending = -1
			if attack_dir != 0.0:
				dir_target = attack_dir
			# An attack that starts deep, from a turnover, is a counter-attack.
			if ball.x * dir_target < 10.0:
				counter_t = c.counter_window
	else:
		_poss_pending = -1
		_poss_timer = 0.0
	var r: Vector2 = Motion.smooth_damp(dir_blend, dir_target, _dir_vel, float(c.direction_blend_time), dt)
	dir_blend = r.x
	_dir_vel = r.y

func _predict(cam, ball2: Vector2, height: float, vel: Vector3, airborne: bool, c: Dictionary) -> void:
	var v := Vector2(vel.x, vel.z)
	var spd: float = v.length()
	if spd < 0.5:
		predicted = ball2
		return
	if airborne:
		var g := 9.81
		var h: float = maxf(0.0, height - 0.11)
		var t_land: float = (vel.y + sqrt(maxf(0.0, vel.y * vel.y + 2.0 * g * h))) / g
		t_land = clampf(t_land, 0.0, 2.4)
		predicted = ball2 + v * t_land * 0.88
	else:
		var a := 1.6
		var t: float = minf(float(c.predict_seconds), spd / a)
		predicted = ball2 + v / spd * (spd * t - 0.5 * a * t * t)
	# A pass is going to a named player: frame where he is, not just the line of the ball.
	if cam.receiver_valid and (cam.flight == 1 or cam.flight == 2 or cam.flight == 4):
		var r: Vector2 = cam.receiver_pos
		if r.distance_to(ball2) < 45.0:
			predicted = predicted.lerp(r, 0.5)

func _scan_players(cam, ball2: Vector2, players: PackedVector3Array, sgn: float, c: Dictionary) -> void:
	var team: int = _poss_confirmed if _poss_confirmed >= 0 else int(cam.possession_team)
	var radius: float = c.attack_radius
	var r2: float = radius * radius
	var sum := Vector2.ZERO
	var wsum := 0.0
	_run_n = 0
	_def_n = 0
	_keeper_valid = false
	for k in 3:
		_run_score[k] = -1.0e9
	for k in 2:
		_def_dist[k] = 1.0e9
	var d1 := -1.0e9
	var d2 := -1.0e9
	var d3 := -1.0e9
	for i in players.size():
		var p: Vector3 = players[i]
		if absf(p.x) > 500.0:
			continue
		var pt := Vector2(p.x, p.z)
		var is_gk: bool = cam.keepers[i] == 1
		if cam.teams[i] == team:
			if is_gk:
				continue
			if pt.distance_squared_to(ball2) > r2:
				continue
			var ahead: float = (p.x - ball2.x) * sgn
			var w := 2.0 if ahead > 3.0 else 1.0
			sum += pt * w
			wsum += w
			if ahead > 2.0:
				_insert_runner(ahead, pt)
		else:
			if is_gk:
				_keeper = Vector3(p.x, 0.0, p.z)
				_keeper_valid = true
				continue
			var lx: float = p.x * sgn
			if lx > d1:
				d3 = d2
				d2 = d1
				d1 = lx
			elif lx > d2:
				d3 = d2
				d2 = lx
			elif lx > d3:
				d3 = lx
			_insert_defender(pt.distance_squared_to(ball2), pt)
	attack_center_valid = wsum > 0.0
	if attack_center_valid:
		attack_center = sum / wsum
	defence_line_valid = d3 > -1.0e8
	if defence_line_valid:
		defence_line_x = (d1 + d2 + d3) / 3.0 * sgn

func _insert_runner(score: float, pt: Vector2) -> void:
	var at := -1
	for j in 3:
		if score > _run_score[j]:
			at = j
			break
	if at < 0:
		return
	var m := 2
	while m > at:
		_run_score[m] = _run_score[m - 1]
		_run_pos[m] = _run_pos[m - 1]
		m -= 1
	_run_score[at] = score
	_run_pos[at] = pt
	_run_n = mini(_run_n + 1, 3)

func _insert_defender(dsq: float, pt: Vector2) -> void:
	if dsq < _def_dist[0]:
		_def_dist[1] = _def_dist[0]
		_def_pos[1] = _def_pos[0]
		_def_dist[0] = dsq
		_def_pos[0] = pt
	elif dsq < _def_dist[1]:
		_def_dist[1] = dsq
		_def_pos[1] = pt
	_def_n = mini(_def_n + 1, 2)

# The people and places that have to stay in the picture: not all 22 players.
func _build_subjects(cam, ball: Vector3, local_x: float, final_third: bool, hl: float) -> void:
	subject_count = 0
	_add_subject(Vector3(ball.x, minf(ball.y, 8.0), ball.z), 0)
	if predicted.distance_to(Vector2(ball.x, ball.z)) > 4.0:
		_add_subject(Vector3(predicted.x, 0.0, predicted.y), 0)
	if cam.receiver_valid:
		_add_subject(Vector3(cam.receiver_pos.x, 0.0, cam.receiver_pos.y), 1)
	for k in _run_n:
		_add_subject(Vector3(_run_pos[k].x, 0.0, _run_pos[k].y), 1)
	for k in _def_n:
		_add_subject(Vector3(_def_pos[k].x, 0.0, _def_pos[k].y), 1)
	if final_third and defence_line_valid:
		_add_subject(Vector3(defence_line_x, 0.0, ball.z), 0)
	if local_x > hl * 0.5 and _keeper_valid:
		_add_subject(_keeper, 1)

func _add_subject(p: Vector3, head: int) -> void:
	if subject_count >= subjects.size():
		return
	subjects[subject_count] = p
	subject_head[subject_count] = head
	subject_count += 1

# How quickly the lens follows: calm in slow play, quicker when the ball is flying,
# and a little slower while the attack direction is changing over.
func pan_time(base: float) -> float:
	var t: float = base * lerpf(1.25, 0.7, smoothstep(2.0, 18.0, ball_speed))
	if absf(dir_blend - dir_target) > 0.3:
		t *= 1.2
	return t
