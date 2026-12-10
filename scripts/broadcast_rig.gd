# Camera framing math, a port of BroadcastRig.cs.
# Rig space: X = pitch length, Z = pitch width (camera on the -Z side), Y = up. Metres.
extends RefCounted

var c: Dictionary
var yaw := 0.0    # degrees, + towards +X
var pitch := 0.0  # degrees, + looks down
var vfov := 24.0  # degrees

var _prev_ball := Vector3.ZERO
var _vel := Vector2.ZERO
var _focus := Vector2.ZERO
var _yaw_vel := 0.0
var _pitch_vel := 0.0
var _fov_vel := 0.0
var _initialised := false

func _init(config: Dictionary) -> void:
	c = config

func camera_position() -> Vector3:
	return Vector3(0.0, c.height, -c.distance_z)

func step(ball: Vector3, players: PackedVector3Array, aspect: float, dt: float) -> void:
	if not _initialised:
		_prev_ball = ball
		_vel = Vector2.ZERO
		_focus = Vector2(ball.x, ball.z)
	elif dt <= 0.0:
		return
	else:
		var a := 1.0 - exp(-dt / maxf(0.01, c.velocity_smooth_time))
		_vel.x += ((ball.x - _prev_ball.x) / dt - _vel.x) * a
		_vel.y += ((ball.z - _prev_ball.z) / dt - _vel.y) * a
		_prev_ball = ball

	var to := Vector2(ball.x, ball.z) - _focus
	var dist := to.length()
	if dist > c.dead_zone:
		_focus += to * ((dist - c.dead_zone) / dist)

	var lead: Vector2 = (_vel * float(c.lead_seconds)).limit_length(c.max_lead)
	var tx := clampf(_focus.x + lead.x, -c.max_focus_x, c.max_focus_x)
	var tz := clampf((_focus.y + lead.y) * c.depth_follow + float(c.get("aim_z", 0.0)), -c.max_focus_z - 12.0, c.max_focus_z + 12.0)
	var target := _angles(Vector3(tx, 0.0, tz))

	if not _initialised:
		yaw = target.x
		pitch = target.y
	else:
		var y := _smooth_damp(yaw, target.x, _yaw_vel, c.pan_smooth_time, dt)
		yaw = y.x
		_yaw_vel = y.y
		var p := _smooth_damp(pitch, target.y, _pitch_vel, c.pan_smooth_time, dt)
		pitch = p.x
		_pitch_vel = p.y

	var target_fov := _fit_vfov(ball, players, aspect)
	if not _initialised:
		vfov = target_fov
		_yaw_vel = 0.0
		_pitch_vel = 0.0
		_fov_vel = 0.0
	else:
		var t: float = c.zoom_out_smooth_time if target_fov > vfov else c.zoom_in_smooth_time
		var f := _smooth_damp(vfov, target_fov, _fov_vel, t, dt)
		vfov = clampf(f.x, c.min_vfov, c.max_vfov)
		_fov_vel = f.y

	_keep_ball_in_frame(ball, aspect)
	_initialised = true

# Normalised screen position; |x|,|y| <= 1 is on screen. Returns (10, 10) when behind.
func project(p: Vector3, aspect: float) -> Vector2:
	var sy := sin(deg_to_rad(yaw))
	var cy := cos(deg_to_rad(yaw))
	var sp := sin(deg_to_rad(pitch))
	var cp := cos(deg_to_rad(pitch))
	var dx := p.x
	var dy: float = p.y - c.height
	var dz: float = p.z + c.distance_z
	var f := dx * sy * cp - dy * sp + dz * cy * cp
	if f <= 0.01:
		return Vector2(10, 10)
	var r := dx * cy - dz * sy
	var u := dx * sy * sp + dy * cp + dz * cy * sp
	var tan_v := tan(deg_to_rad(vfov * 0.5))
	return Vector2(r / f / (tan_v * aspect), u / f / tan_v)

func _angles(p: Vector3) -> Vector2:
	var dx := p.x
	var dy: float = p.y - c.height
	var dz: float = p.z + c.distance_z
	return Vector2(rad_to_deg(atan2(dx, dz)), rad_to_deg(atan2(-dy, sqrt(dx * dx + dz * dz))))

func _fit_vfov(ball: Vector3, players: PackedVector3Array, aspect: float) -> float:
	var near: Array = []
	var radius_sq: float = c.key_player_radius * c.key_player_radius
	for p in players:
		var d := (p.x - ball.x) * (p.x - ball.x) + (p.z - ball.z) * (p.z - ball.z)
		if d <= radius_sq:
			near.append([d, p])
	near.sort_custom(func(a, b): return a[0] < b[0])

	var saved := vfov
	vfov = c.max_vfov
	var worst := _extent(ball, aspect)
	for i in mini(int(c.key_players), near.size()):
		var p: Vector3 = near[i][1]
		worst = maxf(worst, _extent(p, aspect))
		worst = maxf(worst, _extent(p + Vector3(0, 1.9, 0), aspect))
	vfov = saved

	var t: float = tan(deg_to_rad(c.max_vfov * 0.5)) * worst / c.safe_frame
	return clampf(rad_to_deg(2.0 * atan(t)), c.min_vfov, c.max_vfov)

func _extent(p: Vector3, aspect: float) -> float:
	var s := project(p, aspect)
	return maxf(absf(s.x), absf(s.y))

func _keep_ball_in_frame(ball: Vector3, aspect: float) -> void:
	var a := _angles(ball)
	var tan_v := tan(deg_to_rad(vfov * 0.5))
	var max_p: float = rad_to_deg(atan(tan_v * c.ball_hard_limit))
	pitch = clampf(pitch, a.y - max_p, a.y + max_p)
	var max_y: float = rad_to_deg(atan(tan_v * aspect * c.ball_hard_limit))
	yaw = clampf(yaw, a.x - max_y, a.x + max_y)

# Critically damped spring. Returns (value, velocity).
func _smooth_damp(cur: float, target: float, v: float, smooth_time: float, dt: float) -> Vector2:
	var omega := 2.0 / maxf(0.0001, smooth_time)
	var e := exp(-omega * dt)
	var change := cur - target
	var temp := (v + omega * change) * dt
	return Vector2(target + (change + temp) * e, (v - omega * temp) * e)
