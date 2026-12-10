# Intelligent broadcast camera: a fixed elevated sideline gantry with a pan/tilt/zoom
# lens, operated like a television cameraman. It follows the attack rather than the
# ball: it leaves space ahead of the play, anticipates passes, widens for counter-attacks
# and eases from one attacking direction to the other when possession changes.
#
# Rig space: X = pitch length, Z = pitch width (camera on the -Z side), Y = up. Metres.
# The presentation layer sets the match context fields below, then calls step().
extends RefCounted

const Config := preload("res://scripts/camera/camera_config.gd")
const Motion := preload("res://scripts/camera/camera_motion.gd")
const Intelligence := preload("res://scripts/camera/camera_intelligence.gd")

# ---- match context (authoritative values copied from the simulation each frame)
var possession_team := 0
var attack_dir := 1.0          # direction (+1/-1 along X) the possessing team attacks
var ball_vel := Vector3.ZERO   # m/s, simulation time
var ball_owner := -1
var owner_is_keeper := false
var flight := 0                # 0 free/other, 1 pass, 2 cross, 3 shot, 4 long clearance
var receiver_valid := false
var receiver_pos := Vector2.ZERO
var phase := "play"
var time_scale := 1.0
var teams := PackedInt32Array()      # team of each tracked player
var keepers := PackedInt32Array()    # 1 when that player is a goalkeeper

# ---- camera state, same names the presentation already uses
var c: Dictionary
var base_config: Dictionary
var yaw := 0.0       # degrees, + towards +X
var pitch := 0.0     # degrees, + looks down
var vfov := 17.0     # degrees
var debug := false
var brain: Intelligence

var _focus := Vector2.ZERO
var _yaw_vel := 0.0
var _pitch_vel := 0.0
var _fov_vel := 0.0
var _zoom_target := 17.0
var _frame_edge := 0.0
var _initialised := false

func _init(config: Dictionary) -> void:
	base_config = config
	c = Config.build(config)
	teams.resize(22)
	keepers.resize(22)
	brain = Intelligence.new()
	vfov = c.max_vfov
	_zoom_target = vfov

# Lens limits scaled for the close camera; 1.0 is the normal broadcast lens range.
func set_lens(factor: float) -> void:
	c = Config.build(base_config)
	c.min_vfov = float(c.min_vfov) * factor
	c.max_vfov = float(c.max_vfov) * factor

func camera_position() -> Vector3:
	return Vector3(float(c.cam_x), float(c.height), -float(c.distance_z))

func step(ball: Vector3, players: PackedVector3Array, aspect: float, dt: float) -> void:
	if _initialised and dt <= 0.0:
		return
	var d: float = maxf(dt, 0.0)
	brain.analyze(self, ball, players, d)

	# The point the lens aims at only moves once the play leaves a small dead zone.
	var comp: Vector2 = brain.composition
	if not _initialised:
		_focus = comp
	else:
		var to: Vector2 = comp - _focus
		var dist: float = to.length()
		var dz: float = c.target_dead_zone
		if dist > dz:
			_focus += to * ((dist - dz) / dist)
	var mx: float = c.max_focus_x
	var mz: float = float(c.max_focus_z) + 12.0
	var aim: Vector2 = _angles(Vector3(clampf(_focus.x, -mx, mx), 0.0, clampf(_focus.y, -mz, mz)))

	# Pan and tilt: critically damped, speed limited. The operator moves sooner when
	# the ball drifts toward the edge of the picture.
	var edge: float = _edge_of(ball, aspect, yaw, pitch, vfov)
	_frame_edge = edge
	var urgency: float = smoothstep(float(c.soft_margin), float(c.ball_hard_limit), edge)
	var pan_t: float = brain.pan_time(float(c.pan_smooth_time)) * lerpf(1.0, 0.4, urgency)
	pan_t /= sqrt(clampf(time_scale, 1.0, 8.0))
	if not _initialised:
		yaw = aim.x
		pitch = aim.y
		_yaw_vel = 0.0
		_pitch_vel = 0.0
	else:
		var yw: Vector2 = Motion.smooth_damp(yaw, aim.x, _yaw_vel, pan_t, d, float(c.max_pan_speed))
		yaw = yw.x
		_yaw_vel = yw.y
		var pt: Vector2 = Motion.smooth_damp(pitch, aim.y, _pitch_vel, pan_t, d, float(c.max_tilt_speed))
		pitch = pt.x
		_pitch_vel = pt.y

	# Zoom: fit the people who matter, never tighter than the situation allows, and
	# only retarget on a real change so the lens does not hunt.
	var want: float = _fit_vfov(aspect, aim.x, aim.y)
	var lo: float = c.min_vfov
	var hi: float = c.max_vfov
	want = maxf(want, lerpf(lo, hi, brain.zoom_floor))
	if not _initialised or absf(want - _zoom_target) > float(c.zoom_step):
		_zoom_target = want
	if not _initialised:
		vfov = _zoom_target
		_fov_vel = 0.0
	else:
		var zt: float = c.zoom_out_smooth_time if _zoom_target > vfov else c.zoom_in_smooth_time
		var f: Vector2 = Motion.smooth_damp(vfov, _zoom_target, _fov_vel, zt, d, float(c.max_zoom_speed))
		vfov = clampf(f.x, lo, hi)
		_fov_vel = f.y

	_keep_ball_in_frame(ball, aspect)
	_initialised = true

# Normalised screen position; |x|,|y| <= 1 is on screen. Returns (10, 10) when behind.
func project(p: Vector3, aspect: float) -> Vector2:
	return _project_with(p, aspect, yaw, pitch, vfov)

func _project_with(p: Vector3, aspect: float, yw: float, pt: float, vf: float) -> Vector2:
	var sy: float = sin(deg_to_rad(yw))
	var cy: float = cos(deg_to_rad(yw))
	var sp: float = sin(deg_to_rad(pt))
	var cp: float = cos(deg_to_rad(pt))
	var dx: float = p.x - float(c.cam_x)
	var dy: float = p.y - float(c.height)
	var dz: float = p.z + float(c.distance_z)
	var f: float = dx * sy * cp - dy * sp + dz * cy * cp
	if f <= 0.01:
		return Vector2(10.0, 10.0)
	var r: float = dx * cy - dz * sy
	var u: float = dx * sy * sp + dy * cp + dz * cy * sp
	var tan_v: float = tan(deg_to_rad(vf * 0.5))
	return Vector2(r / f / (tan_v * aspect), u / f / tan_v)

func _edge_of(p: Vector3, aspect: float, yw: float, pt: float, vf: float) -> float:
	var s: Vector2 = _project_with(p, aspect, yw, pt, vf)
	return maxf(absf(s.x), absf(s.y))

func _angles(p: Vector3) -> Vector2:
	var dx: float = p.x - float(c.cam_x)
	var dy: float = p.y - float(c.height)
	var dz: float = p.z + float(c.distance_z)
	return Vector2(rad_to_deg(atan2(dx, dz)), rad_to_deg(atan2(-dy, sqrt(dx * dx + dz * dz))))

# Smallest lens that keeps every subject inside the safe frame, judged from where the
# camera is about to point (not where it lags), at the widest lens.
func _fit_vfov(aspect: float, yw: float, pt: float) -> float:
	var vmax: float = c.max_vfov
	var worst := 0.0
	for i in brain.subject_count:
		var p: Vector3 = brain.subjects[i]
		worst = maxf(worst, _edge_of(p, aspect, yw, pt, vmax))
		if brain.subject_head[i] == 1:
			worst = maxf(worst, _edge_of(p + Vector3(0.0, 1.9, 0.0), aspect, yw, pt, vmax))
	var t: float = tan(deg_to_rad(vmax * 0.5)) * worst / float(c.safe_frame)
	return clampf(rad_to_deg(2.0 * atan(t)), float(c.min_vfov), vmax)

# Last line of defence: the ball is never allowed to leave the picture.
func _keep_ball_in_frame(ball: Vector3, aspect: float) -> void:
	var a: Vector2 = _angles(ball)
	var tan_v: float = tan(deg_to_rad(vfov * 0.5))
	var limit: float = c.ball_hard_limit
	var max_p: float = rad_to_deg(atan(tan_v * limit))
	pitch = clampf(pitch, a.y - max_p, a.y + max_p)
	var max_y: float = rad_to_deg(atan(tan_v * aspect * limit))
	yaw = clampf(yaw, a.x - max_y, a.x + max_y)

func debug_text() -> String:
	return "CAMERA  %s\nattack dir %+.2f (blend %+.2f)  possession team %d\nball speed %.1f m/s  predicted (%.1f, %.1f)\ntarget (%.1f, %.1f)  look-ahead %.1f m\nvfov %.1f (target %.1f)  ball edge %.2f\nphase %s  counter %.1fs  subjects %d" % [
		brain.situation, brain.dir_target, brain.dir_blend, possession_team,
		brain.ball_speed, brain.predicted.x, brain.predicted.y,
		brain.composition.x, brain.composition.y, brain.look_ahead.x,
		vfov, _zoom_target, _frame_edge,
		phase, brain.counter_t, brain.subject_count]
