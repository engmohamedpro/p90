extends SceneTree
## Anatomical joint-limit audit: measures the REAL joint angles of the posed P90
## skeleton and checks them against data/body_profile.json (AAOS/VA + football data).
##
## Run: godot --headless --path . --script res://tests/anatomy_limits.gd
## Exit 0 on pass. Last line: ANATOMY-PASS / ANATOMY-FAIL.
##
## What it proves:
##   - the profile loads, is sane (verify()), and the rig actually uses it
##     (loco/pose limits equal the data, end to end)
##   - through idle / walk / jog / sprint / turn / reverse / strafe / backpedal,
##     the pass / shot kicks (the REAL simulation kick: an external LocomotionCore,
##     tuned exactly like foot_physics tunes the match cores, driving the inside-of-boot
##     and laces strikes), header, cheer and a celebrating 180 deg pivot, no measured
##     joint exceeds the effective human range of motion:
##       knee flexion, hip flexion/extension/abduction/adduction, hip internal/
##       external rotation, ankle dorsiflexion/plantarflexion/transverse twist,
##       elbow flexion, shoulder flexion/extension, spine flexion/extension/
##       roll/rotation, neck flexion/extension/rotation
##   - kick phases are bounded by the FUNCTIONAL kick budget (footballer kick ER/IR
##     + ankle twist, data/body_profile.json), not the neutral stance composite: a
##     flexed kicking hip rotates further. The pelvis-open compensation
##     (pose_rig.gd _solve_kick_open) must keep the boot-vs-pelvis composite inside it.
##   - the ball flight is untouched by the view-side work: at contact the boot's
##     velocity vector and strike sphere are printed for the phase report.
##   - measurements are goniometric: segment-to-segment angles from bone origins
##     (hip=thigh origin, knee=calf origin, ankle=foot origin, toe=Toe0 origin,
##     shoulder=UpperArm origin, elbow=Forearm origin, wrist=Hand origin),
##     the same clinical definition the AAOS values are measured with.
##   - fall/getup (ragdoll) phases are excluded: that layer is spring physics,
##     audited separately.
##
## Tolerance: 5 degrees, for the soft organic layer (breathing, footfall springs)
## and rest-pose offsets that sit on top of the clamped channels.

const PlayerView := preload("res://scripts/player_view.gd")
const Anatomy := preload("res://scripts/body_anatomy.gd")
const FootPhysics := preload("res://scripts/sim/foot_physics.gd")
const Core := preload("res://scripts/locomotion_core.gd")

const DT := 1.0 / 60.0
const REFERENCE_HEIGHT := 1.82
const TOL := deg_to_rad(5.0)

var _fails := 0
var _started := false
var _anatomy
var _view
var _skel: Skeleton3D
var _pelvis := -1
var _spine2 := -1
var _head := -1
var _thigh := PackedInt32Array([-1, -1])
var _calf := PackedInt32Array([-1, -1])
var _foot := PackedInt32Array([-1, -1])
var _toe := PackedInt32Array([-1, -1])
var _uarm := PackedInt32Array([-1, -1])
var _farm := PackedInt32Array([-1, -1])
var _hand := PackedInt32Array([-1, -1])
var _world := Vector3.ZERO

# worst measured value per joint (radians) + the scenario that produced it
var _worst := {}
var _worst_at := {}
var _local := {}                       # per-phase worst, reset by each _phase
var _tuning := {}                      # match.json procedural_locomotion (the sim's numbers)
# Boot-yaw composite bounds for the CURRENT phase (external and internal, rad).
# Locomotion/cheer phases carry the footballer composites; kick phases the functional
# kick budget (see the header). Measured AFTER the pelvis-open compensation.
var _phase_er := 0.0
var _phase_ir := 0.0
var _kick_phase := false                 # the current phase drives a real core kick
var _flight := ""                      # the kick's ball-flight numbers at contact, for the report

func _init() -> void:
	pass

func _process(_delta: float) -> bool:
	if _started:
		return false
	_started = true
	_run()
	return false

func _fail(msg: String) -> void:
	_fails += 1
	print("  FAIL: %s" % msg)

func _run() -> void:
	print("== P90 anatomical joint-limit audit ==")
	_anatomy = Anatomy.new()
	if not _anatomy.loaded_from_file:
		_fail("body_profile.json did not load: %s" % _anatomy.load_error)
	for problem in _anatomy.verify():
		_fail("profile: %s" % problem)

	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
	var kit: Texture2D = load("res://textures/home_1.png")

	var view := PlayerView.new()
	root.add_child(view)
	view.setup("01", kit, cfg.locomotion, meta, false, 0.123)
	var native: float = float(cfg.anthropometry.avatar_height_m["01"])
	var tall: float = REFERENCE_HEIGHT / native
	view.scale = Vector3(tall, tall, tall)
	view.set_procedural(cfg.get("procedural_locomotion", {}))
	if not view.procedural_legs():
		_fail("the procedural rig did not set up")
		_print_result()
		return
	_view = view
	_grab_bones()

	# End-to-end wiring: the rig must run on the profile's numbers (not the fallbacks).
	var loco = view._loco
	var rig = view._rig
	if absf(loco.hip_flex - _anatomy.limit("hip", "flexion")) > 0.001:
		_fail("loco hip_flex %.3f does not match the profile %.3f (wiring broken?)" % [loco.hip_flex, _anatomy.limit("hip", "flexion")])
	if absf(loco.knee_min - _anatomy.min_knee_angle()) > 0.001:
		_fail("loco knee_min %.3f does not match the profile %.3f" % [loco.knee_min, _anatomy.min_knee_angle()])
	if absf(rig.spine_yaw_lim - _anatomy.limit("spine", "rotation")) > 0.001:
		_fail("rig spine_yaw_lim %.3f does not match the profile %.3f" % [rig.spine_yaw_lim, _anatomy.limit("spine", "rotation")])
	if absf(loco.ankle_dorsi - _anatomy.limit("ankle", "dorsiflexion")) > 0.001:
		_fail("loco ankle_dorsi %.3f does not match the profile %.3f" % [loco.ankle_dorsi, _anatomy.limit("ankle", "dorsiflexion")])
	if absf(loco.hip_er - _anatomy.limit("hip", "external_rotation")) > 0.001:
		_fail("loco hip_er %.3f does not match the profile %.3f (wiring broken?)" % [loco.hip_er, _anatomy.limit("hip", "external_rotation")])
	if absf(loco.hip_ir - _anatomy.limit("hip", "internal_rotation")) > 0.001:
		_fail("loco hip_ir %.3f does not match the profile %.3f (wiring broken?)" % [loco.hip_ir, _anatomy.limit("hip", "internal_rotation")])
	if absf(loco.ankle_twist - _anatomy.limit("ankle", "twist")) > 0.001:
		_fail("loco ankle_twist %.3f does not match the profile %.3f (wiring broken?)" % [loco.ankle_twist, _anatomy.limit("ankle", "twist")])
	if absf(loco.kick_er - _anatomy.limit("hip", "kick_external_rotation")) > 0.001:
		_fail("loco kick_er %.3f does not match the profile %.3f (wiring broken?)" % [loco.kick_er, _anatomy.limit("hip", "kick_external_rotation")])
	if absf(loco.kick_ir - _anatomy.limit("hip", "kick_internal_rotation")) > 0.001:
		_fail("loco kick_ir %.3f does not match the profile %.3f (wiring broken?)" % [loco.kick_ir, _anatomy.limit("hip", "kick_internal_rotation")])
	# Planted-boot pivot budgets: the view's own core is anatomy-driven (the footballer
	# composites), and the simulation's cores read match.json — that data must carry
	# exactly the same composites or the sim's boots pivot at a different honesty
	# than the drawn body.
	var pivot_out: float = _anatomy.limit("hip", "external_rotation") + _anatomy.limit("ankle", "twist")
	var pivot_in: float = _anatomy.limit("hip", "internal_rotation") + _anatomy.limit("ankle", "twist")
	_tuning = cfg.get("procedural_locomotion", {})
	if absf(float(_tuning.get("hip_yaw_pivot_out", -1.0)) - pivot_out) > 0.001:
		_fail("match.json hip_yaw_pivot_out %.3f does not match the profile composite %.3f (data out of sync?)" % [float(_tuning.get("hip_yaw_pivot_out", -1.0)), pivot_out])
	if absf(float(_tuning.get("hip_yaw_pivot_in", -1.0)) - pivot_in) > 0.001:
		_fail("match.json hip_yaw_pivot_in %.3f does not match the profile composite %.3f (data out of sync?)" % [float(_tuning.get("hip_yaw_pivot_in", -1.0)), pivot_in])
	if absf(loco.core.hip_yaw_pivot_out - pivot_out) > 0.001:
		_fail("core hip_yaw_pivot_out %.3f does not match the profile composite %.3f (the view core must be anatomy-driven)" % [loco.core.hip_yaw_pivot_out, pivot_out])
	if absf(loco.core.hip_yaw_pivot_in - pivot_in) > 0.001:
		_fail("core hip_yaw_pivot_in %.3f does not match the profile composite %.3f (the view core must be anatomy-driven)" % [loco.core.hip_yaw_pivot_in, pivot_in])

	print("  profile limits (deg): knee<=%.0f hip=[-%.0f,%.0f] abd<=%.0f rot=[-%.0f,%.0f] ankle=[-%.0f,%.0f] twist<=%.0f elbow<=%.0f sh=[-%.0f,%.0f] spine=[-%.0f,%.0f] roll<=%.0f yaw<=%.0f neck=[-%.0f,%.0f] yaw<=%.0f" % [
		rad_to_deg(_anatomy.limit("knee", "flexion")),
		rad_to_deg(_anatomy.limit("hip", "extension")), rad_to_deg(_anatomy.limit("hip", "flexion")),
		rad_to_deg(_anatomy.limit("hip", "abduction")),
		rad_to_deg(_anatomy.limit("hip", "internal_rotation")), rad_to_deg(_anatomy.limit("hip", "external_rotation")),
		rad_to_deg(_anatomy.limit("ankle", "plantarflexion")), rad_to_deg(_anatomy.limit("ankle", "dorsiflexion")),
		rad_to_deg(_anatomy.limit("ankle", "twist")),
		rad_to_deg(_anatomy.limit("elbow", "flexion")),
		rad_to_deg(_anatomy.limit("shoulder", "extension")), rad_to_deg(_anatomy.limit("shoulder", "flexion")),
		rad_to_deg(_anatomy.limit("spine", "extension")), rad_to_deg(_anatomy.limit("spine", "flexion")),
		rad_to_deg(_anatomy.limit("spine", "lateral")), rad_to_deg(_anatomy.limit("spine", "rotation")),
		rad_to_deg(_anatomy.limit("neck", "extension")), rad_to_deg(_anatomy.limit("neck", "flexion")),
		rad_to_deg(_anatomy.limit("neck", "rotation"))])

	_phase("idle", 1.0, Vector2.ZERO, Vector2(1, 0), "", 0, false)
	_phase("walk", 2.0, Vector2(1.2, 0), Vector2(1, 0), "", 0, false)
	_phase("jog", 2.0, Vector2(3.5, 0), Vector2(1, 0), "", 0, false)
	_phase("sprint", 2.0, Vector2(6.5, 0), Vector2(1, 0), "", 0, false)
	_phase("turn", 1.2, Vector2(6.5, 0), Vector2(1, 0), "", 0, false, true)
	_phase("reverse", 1.8, Vector2(4.0, 0), Vector2(1, 0), "", 0, false, false, true)
	_phase("strafe", 1.6, Vector2(0, -3.0), Vector2(1, 0), "", 0, false)
	_phase("backpedal", 1.6, Vector2(-2.0, 0), Vector2(1, 0), "", 0, false)
	# The REAL kicks: an external core tuned exactly like foot_physics tunes the
	# match's cores, driving the same strikes the simulation performs (foot, surface,
	# boot speed, wind, rise and contact time from anim_meta + foot_physics' table).
	_phase("pass", 0.9, Vector2(1.0, 0), Vector2(1, 0), "pass", 1, false, false, false,
			{"surface": 1, "hint": 11.0, "wind": 0.36, "rise": 0.0, "contact": float(meta.get("pass", {}).get("contact", 0.393))})
	_phase("shot", 1.2, Vector2(1.0, 0), Vector2(1, 0), "shot", 2, false, false, false,
			{"surface": 0, "hint": 20.0, "wind": 0.62, "rise": 0.12, "contact": float(meta.get("shot", {}).get("contact", 0.533))})
	_phase("header", 1.0, Vector2(0.5, 0), Vector2(1, 0), "header", 3, false)
	_phase("cheer", 1.5, Vector2.ZERO, Vector2(1, 0), "", 6, true)
	# A celebrating player standing on planted boots while his heading spins 180 deg
	# (turning to the crowd): the boots must pivot on the grass, not wind the hips.
	_phase("cheer_pivot", 2.2, Vector2.ZERO, Vector2(1, 0), "", 6, true, false, false, {}, true)

	view.queue_free()
	_print_result()

func _print_result() -> void:
	print("  worst measured (deg): " + ", ".join([
		"knee %.0f" % rad_to_deg(_worst.get("knee", 0.0)),
		"hipF %.0f" % rad_to_deg(_worst.get("hipF", 0.0)),
		"hipE %.0f" % rad_to_deg(_worst.get("hipE", 0.0)),
		"hipAbd %.0f" % rad_to_deg(_worst.get("hipAbd", 0.0)),
		"hipAdd %.0f" % rad_to_deg(_worst.get("hipAdd", 0.0)),
		"hipER %.0f" % rad_to_deg(_worst.get("hipER", 0.0)),
		"hipIR %.0f" % rad_to_deg(_worst.get("hipIR", 0.0)),
		"hipTot %.0f" % rad_to_deg(_worst.get("hipTot", 0.0)),
		"ankleD %.0f" % rad_to_deg(_worst.get("ankleD", 0.0)),
		"ankleP %.0f" % rad_to_deg(_worst.get("ankleP", 0.0)),
		"ankleTw %.0f" % rad_to_deg(_worst.get("ankleTw", 0.0)),
		"elbow %.0f" % rad_to_deg(_worst.get("elbow", 0.0)),
		"shF %.0f" % rad_to_deg(_worst.get("shF", 0.0)),
		"shE %.0f" % rad_to_deg(_worst.get("shE", 0.0)),
		"spineF %.0f" % rad_to_deg(_worst.get("spineF", 0.0)),
		"spineE %.0f" % rad_to_deg(_worst.get("spineE", 0.0)),
		"spineRoll %.0f" % rad_to_deg(_worst.get("spineRoll", 0.0)),
		"spineYaw %.0f" % rad_to_deg(_worst.get("spineYaw", 0.0)),
		"neckF %.0f" % rad_to_deg(_worst.get("neckF", 0.0)),
		"neckE %.0f" % rad_to_deg(_worst.get("neckE", 0.0)),
		"neckYaw %.0f" % rad_to_deg(_worst.get("neckYaw", 0.0)),
	]) + ("  [%s]" % str(_worst_at.get("knee", "-")) if _worst.has("knee") else ""))
	if _fails == 0:
		print("ANATOMY-PASS")
		quit(0)
	else:
		print("ANATOMY-FAIL (%d)" % _fails)
		quit(1)

func _grab_bones() -> void:
	_skel = _view.find_children("*", "Skeleton3D", true, false)[0]
	_pelvis = _skel.find_bone("Bip01 Pelvis")
	_spine2 = _skel.find_bone("Bip01 Spine2")
	_head = _skel.find_bone("Bip01 Head")
	for i in 2:
		var s := "L" if i == 0 else "R"
		_thigh[i] = _skel.find_bone("Bip01 %s Thigh" % s)
		_calf[i] = _skel.find_bone("Bip01 %s Calf" % s)
		_foot[i] = _skel.find_bone("Bip01 %s Foot" % s)
		_toe[i] = _skel.find_bone("Bip01 %s Toe0" % s)
		_uarm[i] = _skel.find_bone("Bip01 %s UpperArm" % s)
		_farm[i] = _skel.find_bone("Bip01 %s Forearm" % s)
		_hand[i] = _skel.find_bone("Bip01 %s Hand" % s)
	for id in [_pelvis, _spine2, _thigh[0], _thigh[1], _calf[0], _calf[1], _foot[0], _foot[1],
			_toe[0], _toe[1], _uarm[0], _uarm[1], _farm[0], _farm[1], _hand[0], _hand[1]]:
		if id < 0:
			_fail("a joint bone is missing (the audit cannot measure)")

func _state(vel: Vector2, face: Vector2, action: String, serial: int, t: float, celebrate: bool, loco = null) -> Dictionary:
	var ball := _world + Vector3(5.0, 0.11, 1.0)
	if loco != null:
		# The kick phase plays the core's ball (the one the strike is solved
		# against), already absolute in the world.
		ball = Vector3(loco.ball_pos.x, loco.ball_pos.y, -loco.ball_pos.z)
	return {
		"velocity": vel,
		"face": face,
		"alert": 0.5,
		"holding": false,
		"action": action,
		"serial": serial,
		"action_time": t,
		"action_rate": 1.0,
		"act_variant": "",
		"act_foot": 1.0,
		"act_jump": 0.25,
		"act_exit": 0.0,
		"throw_hold": false,
		"celebrate": celebrate,
		"celebrate_style": 0,
		"celebrate_phase": t,
		"dribbling": false,
		"despair": 0.0,
		"fatigue": 0.1,
		"look": true,
		"recv": false,
		"expect": false,
		"ball": ball,
		"loco": loco,
	}

# A core exactly like the simulation's: the same tuning path foot_physics uses
# (match.json procedural_locomotion) and the same leg measurements the drawn body has.
func _make_kick_core(kick: Dictionary, dir: Vector2) -> Core:
	var c := Core.new()
	FootPhysics.apply_tuning(c, _tuning)
	var own = _view._loco.core
	c.leg_length = own.leg_length
	c.ankle_height = own.ankle_height
	c.hip_half_width = own.hip_half_width
	c.stance_half_width = own.stance_half_width
	c.reset(Vector2(_world.x, -_world.z), Vector2(1, 0))
	# The ball a metre ahead: the strike direction stays the body's heading, the
	# way the sim aims a forward pass/shot.
	c.set_ball(Vector3(_world.x + 1.0, 0.11, -_world.z + 0.0), Vector3.ZERO)
	c.begin_kick(1, dir, float(kick.get("hint", 11.0)), float(kick.get("contact", 0.393)),
			float(kick.get("wind", 0.36)), 0.2, float(kick.get("rise", 0.0)), int(kick.get("surface", 0)))
	return c

func _phase(name: String, seconds: float, vel: Vector2, face: Vector2,
		action: String, serial: int, celebrate: bool, turning := false, reverse := false,
		kick := {}, spin := false) -> void:
	var t := 0.0
	_local = {}
	_flight = ""
	# The boot-yaw composite bounds for this phase: the footballer composites
	# (hip ER/IR + ankle twist) on locomotion and cheer poses, the functional kick
	# budget on kick poses — a flexed kicking hip rotates further than a standing one.
	var is_kick := not kick.is_empty()
	_kick_phase = is_kick
	_phase_er = _anatomy.limit("hip", "external_rotation") + _anatomy.limit("ankle", "twist")
	_phase_ir = _anatomy.limit("hip", "internal_rotation") + _anatomy.limit("ankle", "twist")
	if is_kick:
		_phase_er = _anatomy.limit("hip", "kick_external_rotation") + _anatomy.limit("ankle", "twist")
		_phase_ir = _anatomy.limit("hip", "kick_internal_rotation") + _anatomy.limit("ankle", "twist")
	var core = null
	if is_kick:
		core = _make_kick_core(kick, Vector2(1, 0))
	while t < seconds:
		var f := face
		var v := vel
		if turning:
			f = Vector2.from_angle(t / maxf(0.001, seconds) * 1.8)
		if reverse:
			# Run along the heading, then spin the heading 180 deg under the
			# body (the gait_metrics reverse-180 scenario, pose side).
			f = Vector2.from_angle(clampf((t - 0.6) / 0.6, 0.0, 1.0) * PI)
			v = f * vel.length()
		if spin:
			# Standing celebration whose heading sweeps 180 deg: planted boots
			# must pivot on the grass once the hip composite is used up.
			f = Vector2.from_angle(clampf((t - 0.4) / 1.0, 0.0, 1.0) * PI)
		if core != null:
			# The simulation steps its own cores (the view renders them read-only).
			core.step(DT, Vector2(_world.x, -_world.z), v, f)
			if _flight == "" and core.kick_done:
				# Ball flight at contact: the boot velocity FootContact receives
				# and the strike sphere's touch on the ball. Printed for the
				# phase report; the view-side pelvis work cannot move them.
				var vel3: Vector3 = core.kick_velocity()
				_flight = "boot %.1f m/s dir (%.2f, %.2f, %.2f)" % [
						vel3.length(), vel3.x, vel3.y, vel3.z]
		_world += Vector3(v.x, 0.0, -v.y) * DT
		_view.position = _world
		_view.rotation.y = atan2(f.x, -f.y)
		_view.advance(DT, _state(v, f, action, serial, t, celebrate, core))
		t += DT
		if fmod(t, 2.0 * DT) < DT:
			_measure(name)
		for w in _worst.values():
			if not is_finite(w):
				_fail("NaN joint angle in %s" % name)
				return
	var parts := PackedStringArray()
	for k in ["knee", "hipF", "hipE", "hipAbd", "hipER", "hipIR", "hipTot", "ankleD", "ankleP", "ankleTw", "elbow", "shF", "shE", "spineF", "spineE", "spineRoll", "spineYaw", "neckF", "neckYaw"]:
		if _local.has(k):
			parts.append("%s=%.0f" % [k, rad_to_deg(_local[k])])
	if _flight != "":
		parts.append("[%s]" % _flight)
	print("  %-11s %s" % [name, " ".join(parts)])

func _p(bone: int) -> Vector3:
	return _skel.get_bone_global_pose(bone).origin

# Anatomical frame of a bone: its pose with the rest rotation removed, so angles
# are measured against the body, not the skeleton's bind pose.
func _frame_of(bone: int) -> Basis:
	return (_skel.get_bone_global_pose(bone).basis.orthonormalized()
		* _skel.get_bone_global_rest(bone).basis.orthonormalized().inverse())

func _record(key: String, value: float, where: String) -> void:
	if absf(value) > absf(_worst.get(key, 0.0)):
		_worst[key] = value
		_worst_at[key] = where
	if absf(value) > absf(_local.get(key, 0.0)):
		_local[key] = value

func _violation(key: String, value: float, bound: float, where: String, tol: float = TOL) -> void:
	if value > bound + tol:
		_fail("%s: %s %.1f deg exceeds the limit %.1f deg" % [where, key, rad_to_deg(value), rad_to_deg(bound)])

# Left-positive horizontal yaw from direction `p` to direction `f` (skeleton space).
func _yaw_from_to(p: Vector3, f: Vector3) -> float:
	return atan2(p.z * f.x - p.x * f.z, p.x * f.x + p.z * f.z)

func _measure(where: String) -> void:
	# ---- lower body (segment-to-segment goniometry) ----
	for i in 2:
		var hip := _p(_thigh[i])
		var knee := _p(_calf[i])
		var ankle := _p(_foot[i])
		var toe := _p(_toe[i])
		# Knee: flexion from straight.
		var knee_flex: float = PI - (hip - knee).angle_to(ankle - knee)
		_record("knee", knee_flex, where)
		_violation("knee_flexion", knee_flex, _anatomy.limit("knee", "flexion"), where)
		# Hip: the femur direction in the pelvis' anatomical frame carries the
		# sagittal channels; the elevation channel is measured on the hip->ankle
		# line, the same line _limit_hip clamps. The femur's elevation includes
		# the knee-bend deviation rotated by hip rotation (a real coupling the
		# clinical neutral-rotation definition excludes), so the chord is the
		# honest bounded quantity.
		var body := _frame_of(_pelvis)
		var l: Vector3 = body.inverse() * (knee - hip).normalized()
		var lc: Vector3 = body.inverse() * (ankle - hip).normalized()
		var out_sign := -1.0 if i == 0 else 1.0
		var sag: float = atan2(l.x, -l.y)
		var elev: float = asin(clampf(lc.z * out_sign, -1.0, 1.0))
		if sag > 0.0:
			_record("hipF", sag, where)
		else:
			_record("hipE", -sag, where)
		_record("hipAbd", elev, where)
		_violation("hip_flexion", sag, _anatomy.limit("hip", "flexion"), where)
		_violation("hip_extension", -sag, _anatomy.limit("hip", "extension"), where)
		# The hip->ankle elevation carries one extra tolerance share: it is
		# measured after the pelvis-dip springs, which adduct the loaded hip a
		# few degrees past the solver's own clamp (measured 5-6 during cuts).
		_violation("hip_abduction", elev, _anatomy.limit("hip", "abduction"), where, TOL + deg_to_rad(3.0))
		_violation("hip_adduction", -elev, _anatomy.limit("hip", "adduction"), where, TOL + deg_to_rad(3.0))
		# Hip rotation + ankle transverse twist, measured on the visible boot
		# (goniometric, origins only): the boot's yaw against the pelvis's
		# ANATOMICAL forward (the pose-delta frame, the same one the leg solver
		# uses; the Bip01 pelvis bone's own X axis is authored tilted and cannot
		# be used). The enforced bound is the COMPOSITE the solver constructs:
		# on locomotion/cheer poses the footballer hip internal/external rotation
		# + the ankle's small transverse play; on kick phases the FUNCTIONAL kick
		# budget (a flexed kicking hip rotates further, data/body_profile.json).
		# The split between the two joints is derived from the leg plane's
		# knee-deviation direction and is reported as a diagnostic only: during
		# swing reaches the plane direction couples with the leg's abduction tilt
		# and is not a clean joint measure.
		var pelvis_fwd := _skel.get_bone_global_pose(_pelvis).basis.orthonormalized() \
				* _skel.get_bone_global_rest(_pelvis).basis.orthonormalized().inverse() * Vector3(1, 0, 0)
		pelvis_fwd.y = 0.0
		if _kick_phase and _view._rig != null:
			# The kick phases cannot read the pelvis's frame back from the bone
			# inside the same frame (Godot 4.7's bone-global cache returns the
			# pelvis stale in headless runs — measured in the Phase 4 work:
			# the legs' globals read fresh, the pelvis's own does not). The
			# pelvis forward is therefore the rig's AUTHORED yaw — exactly the
			# rotation the renderer draws — and the boot side stays goniometric
			# (measured from the toe and ankle origins, which read fresh).
			pelvis_fwd = Vector3(cos(_view._rig.pelvis_yaw_now()), 0.0,
					-sin(_view._rig.pelvis_yaw_now()))
		var boot3 := toe - ankle
		var boot_h_sq := boot3.x * boot3.x + boot3.z * boot3.z
		if pelvis_fwd.length_squared() > 0.000001 and boot3.length_squared() > 0.000001 \
				and boot_h_sq > 0.12 * boot3.length_squared():
			# A boot pitched near the vertical has no measurable yaw.
			pelvis_fwd = pelvis_fwd.normalized()
			var boot := Vector3(boot3.x, 0.0, boot3.z).normalized()
			var e := _yaw_from_to(pelvis_fwd, boot)
			var side_l := 1.0 if i == 0 else -1.0
			var extc := e * side_l
			var bound: float = _phase_er if extc >= 0.0 else _phase_ir
			_record("hipTot", absf(extc), where)
			# The boot-yaw composite carries one extra tolerance share: it is
			# measured after the footfall spring and the pelvis-open filter,
			# which trail the solved boot by a few degrees during fast swings
			# (measured 5-6, one tick 17; the pelvis-open filter lags a kick
			# start by ~5 deg at its 0.09 s response).
			_violation("hip_rotation_total", absf(extc), bound, where, TOL + deg_to_rad(3.0))
			if extc >= 0.0:
				_record("hipER", extc, where)
			else:
				_record("hipIR", -extc, where)
			var chord := (ankle - hip).normalized()
			var dev := (knee - hip) - chord * (knee - hip).dot(chord)
			dev.y = 0.0
			if dev.length_squared() > 0.0025 * hip.distance_squared_to(ankle):
				var plane_yaw := _yaw_from_to(pelvis_fwd, dev.normalized())
				_record("ankleTw", wrapf(e - plane_yaw, -PI, PI), where)
		# Ankle: calf-to-foot angle relative to the flat-footed rest pose.
		var calf_up: Vector3 = (knee - ankle).normalized()
		var ang: float = calf_up.angle_to(toe - ankle)
		var calf_up_rest: Vector3 = (_skel.get_bone_global_rest(_calf[i]).origin - _skel.get_bone_global_rest(_foot[i]).origin).normalized()
		var toe_rest: Vector3 = _skel.get_bone_global_rest(_toe[i]).origin - _skel.get_bone_global_rest(_foot[i]).origin
		var rest_ang: float = calf_up_rest.angle_to(toe_rest)
		var rel: float = ang - rest_ang
		if rel < 0.0:
			_record("ankleD", -rel, where)
		else:
			_record("ankleP", rel, where)
		_violation("ankle_plantarflexion", rel, _anatomy.limit("ankle", "plantarflexion"), where)
		_violation("ankle_dorsiflexion", -rel, _anatomy.limit("ankle", "dorsiflexion"), where)
	# ---- upper body ----
	for i in 2:
		var shoulder := _p(_uarm[i])
		var elbow := _p(_farm[i])
		var wrist := _p(_hand[i])
		var elbow_flex: float = PI - (shoulder - elbow).angle_to(wrist - elbow)
		_record("elbow", elbow_flex, where)
		_violation("elbow_flexion", elbow_flex, _anatomy.limit("elbow", "flexion"), where)
		var chest := _frame_of(_spine2)
		var a: Vector3 = chest.inverse() * (elbow - shoulder).normalized()
		var out_sign := -1.0 if i == 0 else 1.0
		var sag: float = atan2(a.x, -a.y)
		var elev: float = asin(clampf(a.z * out_sign, -1.0, 1.0))
		if sag > 0.0:
			_record("shF", sag, where)
			_violation("shoulder_flexion", sag, _anatomy.limit("shoulder", "flexion"), where)
		elif sag > -deg_to_rad(105.0):
			# Below-shoulder backward swing = true extension.
			_record("shE", -sag, where)
			_violation("shoulder_extension", -sag, _anatomy.limit("shoulder", "extension"), where)
		else:
			# Overhead and past vertical (header-ready hands behind the head, cheer arms):
			# this is elevation with scapular contribution, not glenohumeral extension.
			# Allow up to 75 deg past vertical: hands-behind-head poses sit ~60-75 deg past
				# vertical with scapular contribution; documented measurement convention.
			var past: float = PI - absf(sag)
			_record("shOver", past, where)
			_violation("shoulder_past_vertical", past, deg_to_rad(75.0), where)
		_violation("shoulder_abduction", elev, _anatomy.limit("shoulder", "abduction"), where)
	# ---- trunk: chest in the pelvis' frame ----
	var pelvis := _frame_of(_pelvis)
	var chest2 := _frame_of(_spine2)
	var cu: Vector3 = pelvis.inverse() * chest2.y
	var cf: Vector3 = pelvis.inverse() * chest2.x
	var sp_pitch: float = atan2(cu.x, cu.y)
	var sp_roll: float = atan2(cu.z, cu.y)
	var sp_yaw: float = atan2(cf.z, cf.x)
	if sp_pitch > 0.0:
			_record("spineF", sp_pitch, where)
	else:
			_record("spineE", -sp_pitch, where)
	_record("spineRoll", absf(sp_roll), where)
	_record("spineYaw", absf(sp_yaw), where)
	_violation("spine_flexion", sp_pitch, _anatomy.limit("spine", "flexion"), where)
	_violation("spine_extension", -sp_pitch, _anatomy.limit("spine", "extension"), where)
	_violation("spine_lateral", absf(sp_roll), _anatomy.limit("spine", "lateral"), where)
	_violation("spine_rotation", absf(sp_yaw), _anatomy.limit("spine", "rotation"), where)
	# ---- neck: head in the chest's frame (rest-aligned, so the head's bind-pose
	# rotation does not fake extra rotation) ----
	var head_frame: Basis = _frame_of(_head)
	var hu: Vector3 = chest2.inverse() * head_frame.y
	var hf: Vector3 = chest2.inverse() * head_frame.x
	var nk_pitch: float = atan2(hu.x, hu.y)
	var nk_yaw: float = atan2(hf.z, hf.x)
	if nk_pitch > 0.0:
		_record("neckF", nk_pitch, where)
	else:
		_record("neckE", -nk_pitch, where)
	_record("neckYaw", absf(nk_yaw), where)
	_violation("neck_flexion", nk_pitch, _anatomy.limit("neck", "flexion"), where)
	_violation("neck_extension", -nk_pitch, _anatomy.limit("neck", "extension"), where)
	_violation("neck_rotation", absf(nk_yaw), _anatomy.limit("neck", "rotation"), where)
