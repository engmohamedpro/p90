# Swipe-gesture controls for playing a team on a phone (keyboard: WASD, Shift, J K L I, Q).
#
#   LEFT   a fixed analog stick, bottom left: moves the selected player.
#          One press anywhere else on the left half: select the player nearest the ball.
#   RIGHT  gestures anywhere on the right half
#     with the ball
#       tap            pass: on a team-mate = to him, in open space = through ball to the nearest one
#       double tap     the same, as a long high ball
#       line swipe     shot (straight at the goal: a normal shot, to a side: aimed that way)
#       ^ or v swipe   an unfinished triangle: ^ = curled shot (up), v = placed low shot (down)
#       hold           sprint (while moving the stick)
#     without the ball
#       tap            tackle           double tap   slide tackle
#       hold           press: sprint at the carrier and tackle when on him
# The stick is camera-relative: up on the stick is "away from the camera".
extends CanvasLayer

const Gesture := preload("res://scripts/gesture_classifier.gd")
const DOUBLE_WINDOW := 0.20      # short: a single tap waits only this long to see if a second follows
const STICK_R := 90.0

var _main
var _pad: Control
var _enabled := false

var _stick_finger := -1
var _stick_pos := Vector2.ZERO
var _stick_value := Vector2.ZERO      # screen space, y down, length 0..1

var _g_finger := -1                   # gesture finger on the right half
var _g_points := PackedVector2Array()
var _g_t0 := 0.0
var _g_hold := false
var _pending := {}                    # first tap waiting for a possible second: {pos, t}
var _fx: Array = []                   # visual feedback: [kind, pos, age]
var _kb_prev := {"J": false, "K": false, "L": false, "I": false, "Q": false}
var _kb_hold := false
var _drawn_mode := ""

func setup(main) -> void:
	_main = main
	layer = 5
	_pad = Control.new()
	_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pad.draw.connect(_draw_pad)
	add_child(_pad)

func refresh() -> void:
	if _pad != null:
		_pad.queue_redraw()

func set_enabled(on: bool) -> void:
	_enabled = on
	if not on:
		_release_all()
	_pad.queue_redraw()

func _unit() -> float:
	var s: Vector2 = get_viewport().get_visible_rect().size
	return clampf(minf(s.x, s.y) / 720.0, 0.6, 1.8)

func _stick_center() -> Vector2:
	var s: Vector2 = get_viewport().get_visible_rect().size
	var u := _unit()
	return Vector2(150.0 * u, s.y - 150.0 * u)

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0

# ------------------------------------------------------------------ input
func _input(event: InputEvent) -> void:
	if _main == null or _main.sim == null or not _enabled:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		var used := _press(t.index, t.position) if t.pressed else _release(t.index, t.position)
		if used:
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == _stick_finger:
			_move_stick(d.position)
			get_viewport().set_input_as_handled()
		elif d.index == _g_finger:
			_g_points.append(d.position)
			_pad.queue_redraw()
			get_viewport().set_input_as_handled()

func _press(finger: int, at: Vector2) -> bool:
	var s: Vector2 = get_viewport().get_visible_rect().size
	var u := _unit()
	if at.x < s.x * 0.5:
		if _stick_finger < 0 and at.distance_to(_stick_center()) <= STICK_R * u * 1.7:
			_stick_finger = finger
			_move_stick(at)
			return true
		# a press on the left that is not the stick: pick the player nearest the ball
		if at.y > s.y * 0.12:
			_fx.append(["switch", at, 0.0])
			var user = _main.sim.user
			if user != null:
				user.queue("switch_nearest")
			_pad.queue_redraw()
			return true
		return false
	if _g_finger < 0 and at.y > s.y * 0.12:
		_g_finger = finger
		_g_points = PackedVector2Array([at])
		_g_t0 = _now()
		_g_hold = false
		return true
	return false

func _release(finger: int, at: Vector2) -> bool:
	if finger == _stick_finger:
		_stick_finger = -1
		_stick_value = Vector2.ZERO
		_pad.queue_redraw()
		return true
	if finger == _g_finger:
		_g_points.append(at)
		var dur := _now() - _g_t0
		var r: Dictionary = Gesture.classify(_g_points, dur, _unit())
		_g_finger = -1
		_g_hold = false
		_finish_gesture(r, _g_points[0])
		_g_points = PackedVector2Array()
		_pad.queue_redraw()
		return true
	return false

func _release_all() -> void:
	_stick_finger = -1
	_stick_value = Vector2.ZERO
	_g_finger = -1
	_g_hold = false
	_g_points = PackedVector2Array()
	_pending = {}

func _move_stick(at: Vector2) -> void:
	var radius := STICK_R * _unit()
	var off := at - _stick_center()
	_stick_pos = _stick_center() + off.limit_length(radius)
	var v := off / radius
	_stick_value = Vector2.ZERO if v.length() < 0.12 else v.limit_length(1.0)
	_pad.queue_redraw()

# ------------------------------------------------------------------ gestures -> sim
func _mode() -> String:
	return _main.sim.user.mode(_main.sim) if _main.sim.user != null else "chase"

func _finish_gesture(r: Dictionary, start: Vector2) -> void:
	var user = _main.sim.user
	if user == null:
		return
	match String(r["kind"]):
		"tap":
			var u := _unit()
			if not _pending.is_empty() and _now() - float(_pending["t"]) <= DOUBLE_WINDOW \
					and start.distance_to(_pending["pos"]) < 140.0 * u:
				var at: Vector2 = _pending["pos"]
				_pending = {}
				_fire_tap(at, true)
			else:
				_pending = {"pos": start, "t": _now()}
			_fx.append(["tap", start, 0.0])
		"line", "tri_up", "tri_down":
			_pending = {}
			_fire_swipe(r)
		_:
			pass                         # a hold has already done its work

func _fire_tap(at: Vector2, double: bool) -> void:
	var user = _main.sim.user
	if user == null:
		return
	if _mode() == "ball":
		var g = _ground_point(at)
		if g != null:
			user.queue_data("tap_pass", {"point": g, "lofted": double})
	else:
		user.queue("slide" if double else "tackle")

func _fire_swipe(r: Dictionary) -> void:
	var user = _main.sim.user
	if user == null or _mode() != "ball":
		return
	var u := _unit()
	var kind := String(r["kind"])
	var dir_s: Vector2 = r["dir"]
	var power := clampf(0.45 + float(r["speed"]) / (2200.0 * u), 0.45, 1.0)
	var data := {"power": power}
	var pitch_dir := _to_pitch(dir_s)
	var p = _main.sim.players[user.active_id] if user.active_id >= 0 else null
	var to_goal := Vector2.ZERO
	if p != null:
		to_goal = (_main.sim.goal_of(p.team) - p.pos).normalized()
	match kind:
		"line":
			data["shot_type"] = "driven"
			# Straight at the goal: the normal shot picks its own corner. Off to a side: aim there.
			if p != null and pitch_dir.dot(to_goal) < 0.9 and absf(pitch_dir.y) > 0.3:
				data["aim"] = clampf(pitch_dir.y * 1.5, -1.0, 1.0)
		"tri_up":
			data["shot_type"] = "finesse"
			data["aim"] = signf(_to_pitch(Vector2(signf(dir_s.x), 0.0)).y) * 0.8
		"tri_down":
			data["shot_type"] = "placed"
			data["aim"] = signf(_to_pitch(Vector2(signf(dir_s.x), 0.0)).y) * 0.85
	user.queue_data("swipe_shot", data)
	_fx.append(["swipe", _g_points[0] if _g_points.size() > 0 else Vector2.ZERO, 0.0])

# Screen point -> a point on the grass, in pitch space (x, -z). null when the ray misses.
func _ground_point(at: Vector2):
	var cam: Camera3D = _main.camera
	var o := cam.project_ray_origin(at)
	var n := cam.project_ray_normal(at)
	if absf(n.y) < 0.001:
		return null
	var t := -o.y / n.y
	if t < 0.0:
		return null
	var w := o + n * t
	return Vector2(w.x, -w.z)

# ------------------------------------------------------------------ per frame
func _process(delta: float) -> void:
	if _main == null or _main.sim == null or _main.sim.user == null:
		return
	var user = _main.sim.user
	user.enabled = _enabled
	if not _enabled:
		return
	var u := _unit()
	var now := _now()
	# A lone tap becomes a single tap once the second one can no longer come.
	if not _pending.is_empty() and now - float(_pending["t"]) > DOUBLE_WINDOW:
		var at: Vector2 = _pending["pos"]
		_pending = {}
		_fire_tap(at, false)
	# Holding still on the right = hold.
	if _g_finger >= 0 and not _g_hold and now - _g_t0 >= Gesture.HOLD_TIME:
		var far := 0.0
		for q in _g_points:
			far = maxf(far, q.distance_to(_g_points[0]))
		if far < Gesture.TAP_MAX_MOVE * u:
			_g_hold = true
			_pending = {}
			_fx.append(["hold", _g_points[0], 0.0])
	var stick := _stick_value
	# Keyboard: WASD, Shift or Q = hold, J pass, K through, L lob, I shoot.
	var kx := float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	var ky := float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
	if kx != 0.0 or ky != 0.0:
		stick = Vector2(kx, ky).normalized()
	var ball: bool = _mode() == "ball"
	var keys := {"J": KEY_J, "K": KEY_K, "L": KEY_L, "I": KEY_I, "Q": KEY_Q}
	for k in keys:
		var down: bool = Input.is_physical_key_pressed(keys[k])
		if down and not _kb_prev[k]:
			match k:
				"J": user.queue("pass" if ball else "tackle")
				"K": user.queue("through" if ball else "slide")
				"L": user.queue("lob" if ball else "switch_nearest")
				"I": user.queue("shoot" if ball else "switch")
		_kb_prev[k] = down
	_kb_hold = Input.is_physical_key_pressed(KEY_SHIFT)
	var holding := _g_hold or _kb_hold
	user.stick = _to_pitch(stick)
	user.sprint = holding
	user.press = holding and not ball
	user.shoot_held = false
	# Feedback ages.
	for i in range(_fx.size() - 1, -1, -1):
		_fx[i][2] += delta
		if float(_fx[i][2]) > 0.5:
			_fx.remove_at(i)
	var mode := _mode()
	if mode != _drawn_mode or _g_finger >= 0 or not _fx.is_empty() or holding:
		_drawn_mode = mode
		_pad.queue_redraw()

# Screen direction (y down) -> pitch direction, relative to where the camera looks.
func _to_pitch(v: Vector2) -> Vector2:
	if v == Vector2.ZERO:
		return Vector2.ZERO
	var b: Basis = _main.camera.global_transform.basis
	var f := Vector3(-b.z.x, 0.0, -b.z.z)
	if f.length() < 0.2:
		f = Vector3(b.y.x, 0.0, b.y.z)        # looking straight down: the top of the screen
	f = f.normalized()
	var r := Vector3(b.x.x, 0.0, b.x.z).normalized()
	var w := r * v.x + f * (-v.y)
	return Vector2(w.x, -w.z)                # Godot world -> pitch space

# ------------------------------------------------------------------ drawing
func _draw_pad() -> void:
	if not _enabled or _main == null or _main.sim == null:
		return
	var font: Font = ThemeDB.fallback_font
	var u := _unit()
	var s: Vector2 = get_viewport().get_visible_rect().size
	var origin := _stick_center()
	var held := _stick_finger >= 0
	var a := 0.34 if held else 0.2
	var knob := _stick_pos if held else origin
	_pad.draw_circle(origin, STICK_R * u, Color(1, 1, 1, a * 0.5))
	_pad.draw_arc(origin, STICK_R * u, 0.0, TAU, 48, Color(1, 1, 1, a + 0.2), 3.0)
	_pad.draw_circle(knob, 36.0 * u, Color(1, 1, 1, a + 0.2))
	# What the right side does right now.
	var ball: bool = _mode() == "ball"
	var hint := "TAP pass   2x TAP lob   SWIPE shoot   ^ / v curl, place   HOLD sprint" if ball \
		else "TAP tackle   2x TAP slide   HOLD press   LEFT tap: switch"
	if ball and _main.sim.phase == "restart":
		hint = "TAP a team-mate to kick off"
	_pad.draw_string(font, Vector2(s.x * 0.5, s.y - 12.0 * u), hint, HORIZONTAL_ALIGNMENT_CENTER, s.x * 0.62, int(13.0 * u), Color(1, 1, 1, 0.45))
	# Trail of the stroke in progress.
	if _g_finger >= 0 and _g_points.size() > 1 and not _g_hold:
		_pad.draw_polyline(_g_points, Color(1, 0.95, 0.35, 0.85), 6.0 * u, true)
	if _g_hold:
		_pad.draw_arc(_g_points[0], 46.0 * u, 0.0, TAU, 40, Color(1, 0.95, 0.35, 0.8), 5.0 * u)
	for e in _fx:
		var t: float = float(e[2]) / 0.5
		var c := Color(1, 1, 1, 0.7 * (1.0 - t))
		match String(e[0]):
			"tap": _pad.draw_arc(e[1], (14.0 + 40.0 * t) * u, 0.0, TAU, 32, c, 3.0)
			"switch": _pad.draw_arc(e[1], (14.0 + 40.0 * t) * u, 0.0, TAU, 32, Color(0.4, 0.8, 1, 0.7 * (1.0 - t)), 4.0)
