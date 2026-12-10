# On-screen controls for playing a team on a phone (and WASD + J K L I on a keyboard).
#   left side   floating joystick: touch and drag anywhere on the left half
#   right side  four action buttons, labelled for the moment:
#                 with the ball      PASS  THRU  LOB(cross)  SHOOT (hold to charge, stick aims)
#                 without the ball   TACK  SLIDE PRESS(hold) SWITCH
#               and SPRINT (hold) beside them
#   top right   PLAY/WATCH (hand the team back to the AI), PAUSE, CAM
# The stick is camera-relative: up on the stick is "away from the camera".
extends CanvasLayer

const NAMES := ["A", "B", "X", "Y"]
const LABELS_BALL := {"A": "PASS", "B": "THRU", "X": "LOB", "Y": "SHOOT"}
const LABELS_CHASE := {"A": "TACKLE", "B": "SLIDE", "X": "PRESS", "Y": "SWITCH"}

var _main
var _pad: Control
var _enabled := false

var _stick_finger := -1
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _fingers := {}                    # finger index -> button btn
var _held := {"A": false, "B": false, "X": false, "Y": false, "SPRINT": false}
var _kb_prev := {"A": false, "B": false, "X": false, "Y": false}
var _stick_value := Vector2.ZERO      # screen space, y down, length 0..1
var _drawn_mode := ""
var _drawn_charge := -2

func setup(main) -> void:
	_main = main
	layer = 5
	_pad = Control.new()
	_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pad.draw.connect(_draw_pad)
	add_child(_pad)

# The GFX button shows the quality tier, so redraw when it changes.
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

# ------------------------------------------------------------------ layout
func _cluster() -> Vector2:
	var s: Vector2 = get_viewport().get_visible_rect().size
	var u := _unit()
	return Vector2(s.x - 170.0 * u, s.y - 160.0 * u)

func _button_center(btn: String) -> Vector2:
	var c := _cluster()
	var u := _unit()
	match btn:
		"A": return c + Vector2(0.0, 80.0 * u)
		"B": return c + Vector2(80.0 * u, 0.0)
		"X": return c + Vector2(-80.0 * u, 0.0)
		"Y": return c + Vector2(0.0, -80.0 * u)
		"SPRINT": return c + Vector2(-230.0 * u, 70.0 * u)
	return c

func _button_radius(btn: String) -> float:
	return (40.0 if btn == "SPRINT" else 44.0) * _unit()

func _menu_rect(index: int) -> Rect2:
	var s: Vector2 = get_viewport().get_visible_rect().size
	var u := _unit()
	return Rect2(Vector2(s.x - 116.0 * u, 112.0 * u + float(index) * 50.0 * u), Vector2(100.0 * u, 40.0 * u))

# ------------------------------------------------------------------ input
func _input(event: InputEvent) -> void:
	if _main == null or _main.sim == null:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			if _press(t.index, t.position):
				get_viewport().set_input_as_handled()
		else:
			if _release(t.index):
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and _enabled:
		var d := event as InputEventScreenDrag
		if d.index == _stick_finger:
			_move_stick(d.position)
			get_viewport().set_input_as_handled()

func _press(finger: int, at: Vector2) -> bool:
	# Menu buttons work whether or not the team is being played.
	for i in 4:
		if _menu_rect(i).has_point(at):
			match i:
				0: _main.set_play_mode(not _main.play_mode)
				1: _main.hud.toggle_pause()
				2: _main.cycle_camera_mode()
				3: _main.cycle_quality()
			_pad.queue_redraw()
			return true
	if not _enabled:
		return false
	for btn in NAMES + ["SPRINT"]:
		if at.distance_to(_button_center(btn)) <= _button_radius(btn) * 1.2:
			_fingers[finger] = btn
			_held[btn] = true
			_button_down(btn)
			_pad.queue_redraw()
			return true
	var s: Vector2 = get_viewport().get_visible_rect().size
	if _stick_finger < 0 and at.x < s.x * 0.5 and at.y > s.y * 0.2:
		_stick_finger = finger
		_stick_origin = at
		_stick_pos = at
		_stick_value = Vector2.ZERO
		_pad.queue_redraw()
		return true
	return false

func _release(finger: int) -> bool:
	if finger == _stick_finger:
		_stick_finger = -1
		_stick_value = Vector2.ZERO
		_pad.queue_redraw()
		return true
	if _fingers.has(finger):
		var btn: String = _fingers[finger]
		_fingers.erase(finger)
		_held[btn] = false
		_button_up(btn)
		_pad.queue_redraw()
		return true
	return false

func _release_all() -> void:
	_stick_finger = -1
	_stick_value = Vector2.ZERO
	for btn in _held.keys():
		if _held[btn] and btn != "SPRINT":
			_button_up(btn)
		_held[btn] = false
	_fingers.clear()

func _move_stick(at: Vector2) -> void:
	var radius := 90.0 * _unit()
	var off := at - _stick_origin
	if off.length() > radius:
		_stick_origin += off.normalized() * (off.length() - radius)       # the base follows the thumb
		off = at - _stick_origin
	_stick_pos = at
	var v := off / radius
	_stick_value = Vector2.ZERO if v.length() < 0.12 else v.limit_length(1.0)
	_pad.queue_redraw()

# ------------------------------------------------------------------ buttons -> sim
func _mode() -> String:
	return _main.sim.user.mode(_main.sim) if _main.sim.user != null else "chase"

func _button_down(btn: String) -> void:
	var user = _main.sim.user
	if user == null:
		return
	var ball: bool = _mode() == "ball"
	match btn:
		"A": user.queue("pass" if ball else "tackle")
		"B": user.queue("through" if ball else "slide")
		"X":
			if ball:
				user.queue("lob")
			else:
				user.press = true
		"Y":
			if ball:
				user.shoot_held = true
			else:
				user.queue("switch")

func _button_up(btn: String) -> void:
	var user = _main.sim.user
	if user == null:
		return
	match btn:
		"X": user.press = false
		"Y":
			if user.shoot_held:
				user.shoot_held = false
				user.queue("shoot")

# ------------------------------------------------------------------ per frame
func _process(_delta: float) -> void:
	if _main == null or _main.sim == null or _main.sim.user == null:
		return
	var user = _main.sim.user
	user.enabled = _enabled
	if not _enabled:
		return
	var stick := _stick_value
	var sprint: bool = _held["SPRINT"]
	# Keyboard: WASD, Shift to sprint, J K L I as the four buttons.
	var kx := float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A))
	var ky := float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W))
	if kx != 0.0 or ky != 0.0:
		stick = Vector2(kx, ky).normalized()
	sprint = sprint or Input.is_physical_key_pressed(KEY_SHIFT)
	var keys := {"A": KEY_J, "B": KEY_K, "X": KEY_L, "Y": KEY_I}
	for btn in NAMES:
		var down: bool = Input.is_physical_key_pressed(keys[btn])
		if down and not _kb_prev[btn]:
			_button_down(btn)
		elif not down and _kb_prev[btn]:
			_button_up(btn)
		_kb_prev[btn] = down
	user.stick = _to_pitch(stick)
	user.sprint = sprint
	# The pad only changes with the mode (PASS/TACKLE labels) and the shot charge ring; touches,
	# the stick and enabling redraw it themselves. It used to be repainted every single frame.
	var mode := _mode()
	var charge := int(user.shoot_charge * 50.0) if user.shoot_held else -1
	if mode != _drawn_mode or charge != _drawn_charge:
		_drawn_mode = mode
		_drawn_charge = charge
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
	var font: Font = ThemeDB.fallback_font
	var u := _unit()
	var labels := LABELS_BALL if (_main != null and _main.sim != null and _main.sim.user != null and _mode() == "ball") else LABELS_CHASE
	# Menu buttons.
	var titles := ["WATCH" if _enabled else "PLAY", "PAUSE", "CAM", "GFX " + String(_main.quality_tier).to_upper()]
	for i in 4:
		var r := _menu_rect(i)
		_pad.draw_rect(r, Color(0.05, 0.08, 0.12, 0.62), true)
		_pad.draw_rect(r, Color(1, 1, 1, 0.35), false, 1.5)
		_pad.draw_string(font, r.position + Vector2(0.0, r.size.y * 0.66), titles[i], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, int(18.0 * u), Color.WHITE)
	if not _enabled:
		return
	# Joystick: faint at rest where the thumb will land, under the thumb when held.
	var s: Vector2 = get_viewport().get_visible_rect().size
	var origin := _stick_origin if _stick_finger >= 0 else Vector2(150.0 * u, s.y - 150.0 * u)
	var knob := _stick_pos if _stick_finger >= 0 else origin
	var base_alpha := 0.34 if _stick_finger >= 0 else 0.18
	_pad.draw_circle(origin, 90.0 * u, Color(1, 1, 1, base_alpha * 0.5))
	_pad.draw_arc(origin, 90.0 * u, 0.0, TAU, 48, Color(1, 1, 1, base_alpha + 0.2), 3.0)
	_pad.draw_circle(origin + (knob - origin).limit_length(90.0 * u), 36.0 * u, Color(1, 1, 1, base_alpha + 0.2))
	# Buttons.
	var colors := {"A": Color(0.25, 0.75, 0.35), "B": Color(0.95, 0.75, 0.2), "X": Color(0.3, 0.55, 0.95), "Y": Color(0.9, 0.3, 0.3)}
	for btn in NAMES:
		var c := _button_center(btn)
		var rad := _button_radius(btn)
		var held: bool = _held[btn]
		var col: Color = colors[btn]
		_pad.draw_circle(c, rad, Color(col.r, col.g, col.b, 0.62 if held else 0.34))
		_pad.draw_arc(c, rad, 0.0, TAU, 40, Color(1, 1, 1, 0.75), 3.0)
		_pad.draw_string(font, c + Vector2(-rad, rad * 0.14), labels[btn], HORIZONTAL_ALIGNMENT_CENTER, rad * 2.0, int(17.0 * u), Color.WHITE)
	# Shot charge ring around SHOOT.
	if _main.sim.user.shoot_held:
		var yc := _button_center("Y")
		_pad.draw_arc(yc, _button_radius("Y") + 7.0 * u, -PI / 2.0, -PI / 2.0 + TAU * _main.sim.user.shoot_charge, 40, Color(1, 1, 0.3), 6.0)
	var sc := _button_center("SPRINT")
	var sr := _button_radius("SPRINT")
	_pad.draw_circle(sc, sr, Color(1, 1, 1, 0.5 if _held["SPRINT"] else 0.22))
	_pad.draw_arc(sc, sr, 0.0, TAU, 32, Color(1, 1, 1, 0.75), 3.0)
	_pad.draw_string(font, sc + Vector2(-sr, sr * 0.14), "SPRINT", HORIZONTAL_ALIGNMENT_CENTER, sr * 2.0, int(15.0 * u), Color.WHITE)
