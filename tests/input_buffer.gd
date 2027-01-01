extends SceneTree
## Input buffer (command pattern) rules. Run: godot --headless --path . --script res://tests/input_buffer.gd -> INPUT-BUFFER-PASS
const UserControl := preload("res://scripts/sim/user_control.gd")
var fails := 0

func ok(name: String, cond: bool) -> void:
	if not cond:
		fails += 1; print("FAIL ", name)

func _init() -> void:
	var u = UserControl.new()
	u.enabled = true
	u.queue("pass")
	ok("queued", u.pending_commands() == 1)
	u.queue("pass")                                   # shaky double press: replaced, not doubled
	ok("duplicate replaced", u.pending_commands() == 1)
	var c = u._peek(UserControl.BALL_CMDS)
	ok("peek keeps it queued (a failed attempt is retried)", c != null and u.pending_commands() == 1)
	u.queue("tackle"); u.queue("slide"); u.queue("switch")
	ok("queue capped", u.pending_commands() == UserControl.MAX_QUEUE)
	ok("oldest dropped first", u._peek(["pass"]) == null)
	u = UserControl.new(); u.enabled = true
	u.queue("shoot"); u.queue_data("tap_pass", {"point": Vector2.ZERO})
	u._done(u._peek(["shoot"]))
	ok("running one ball command clears the other ball commands", u.pending_commands() == 0)
	u.queue("tackle")
	u._queue[0].age = 0.26                            # older than the 0.25 s tackle window
	u._queue[0].age += 0.0
	var expired: bool = u._queue[0].age >= u._queue[0].ttl
	ok("tackle window is short", expired and u._queue[0].ttl < u.WINDOWS["pass"])
	u.enabled = false
	u = UserControl.new()
	u.queue("pass")
	ok("disabled control takes no input", u.pending_commands() == 0)
	print("INPUT-BUFFER-PASS" if fails == 0 else "INPUT-BUFFER-FAIL")
	quit(0 if fails == 0 else 1)
