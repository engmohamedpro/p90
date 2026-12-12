# Broadcast presentation director: keeps the main TV broadcast camera consistent
# without jarring angle cuts, while coordinating goal replay timing and wipe stingers.
extends RefCounted

enum Cut { LIVE, CELEBRATION, SET_PIECE, REACTION }

var cut := Cut.LIVE
var _pending_goal_replay := false
var _goal_delay := 0.0

var replay_angles: Array[Dictionary] = []
var replay_angle_idx := 0
var replay_time := 0.0

# Stinger wipe state (0..1 progress, -1 = inactive)
var stinger_t := -1.0
var stinger_label := ""
var _stinger_speed := 2.4

func reset() -> void:
	cut = Cut.LIVE
	_pending_goal_replay = false
	_goal_delay = 0.0
	stinger_t = -1.0

func trigger_stinger(label: String = "") -> void:
	stinger_t = 0.0
	stinger_label = label

func on_event(kind: String, _sim, _views: Array, _ball_world: Vector3) -> void:
	match kind:
		# Goal replays are disabled; live broadcast presentation continues uninterrupted.
		"half", "full":
			trigger_stinger("HALF TIME" if kind == "half" else "FULL TIME")

func on_phase_changed(prev_phase: String, sim, _views: Array, _ball_world: Vector3) -> void:
	if prev_phase == "halftime" and sim.phase == "restart":
		trigger_stinger("SECOND HALF")
	elif prev_phase == "goal" and sim.phase == "restart":
		trigger_stinger("")

func step(delta: float, _sim, _views: Array, _ball_world: Vector3, _camera_mode: int) -> bool:
	if stinger_t >= 0.0:
		stinger_t += delta * _stinger_speed
		if stinger_t >= 1.0:
			stinger_t = -1.0

	if _pending_goal_replay:
		_goal_delay -= delta
		if _goal_delay <= 0.0:
			_pending_goal_replay = false
			return true
	return false

# Same camera always during live play: never override the main broadcast rig.
func apply_live_camera(_camera: Camera3D, _sim, _views: Array, _delta: float) -> bool:
	cut = Cut.LIVE
	return false

# Single continuous broadcast-angle slow-motion replay (same camera, no angle cuts).
func setup_goal_replay(frames: Array[Dictionary], _scorer_id: int) -> void:
	replay_angles.clear()
	replay_angle_idx = 0
	replay_time = 0.0
	if frames.is_empty():
		return
	replay_angles.append({
		"name": "SLOW MOTION",
		"start_idx": 0.0,
		"end_idx": float(frames.size() - 1),
		"speed": 0.45,
	})
	trigger_stinger("GOAL REPLAY")

func apply_replay_camera(camera: Camera3D, _ball_pos: Vector3, frame: Dictionary) -> void:
	camera.global_transform = frame.camera
	camera.fov = float(frame.fov)
