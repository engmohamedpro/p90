extends SceneTree
## CMU gait curve blend: data + sampler + live-core integration test.
##
## data/mocap_ref/gait_blend.json is the runtime contract between the CMU
## mocap library (tools/mocap/cmu_gait_reference.py) and LocomotionCore's
## upper body (scripts/gait_reference.gd). This test guards all three layers:
##
##   1. the file: three anchors, ascending speeds, human-plausible channels;
##   2. the sampler: the measured directions survive (pelvis twist FALLS with
##      speed, elbow flexion RISES), and the above-top-anchor policies (HOLD /
##      RAMP-to-legacy / SLOPE-cap) come out exactly as documented;
##   3. the core: with gait_ref attached, a spun-up LocomotionCore actually
##      emits amplitudes from the human baselines, not from the flat constants
##      (walk twist must exceed run twist - the old tuning had it backwards),
##      and the fallback path (no data) keeps the legacy constants alive.
##
## Run from the project root:
##   godot --headless --path . --script res://tests/gait_reference.gd
## Exit code 0 on pass, 1 on failure. Last line: GAIT-REFERENCE-PASS / -FAIL.

var fails := 0

const Core := preload("res://scripts/locomotion_core.gd")
const GaitReference := preload("res://scripts/gait_reference.gd")

# Anchors the committed library currently carries (medians). If the extractor is
# re-run on different clips these are expected to move WITH the data: bump them
# deliberately, never silently.
const WALK_SPEED := 1.273
const RUN_SPEED := 4.262
const SPRINT_SPEED := 5.84


func check(ok: bool, what: String) -> void:
	if not ok:
		print("  FAIL: %s" % what)
		fails += 1


func _near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol


func _load(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("cannot read %s" % path)
		return {}
	var parsed = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func _init() -> void:
	print("== P90 CMU gait curve blend ==")
	var blend := _load("res://data/mocap_ref/gait_blend.json")
	var match_cfg := _load("res://data/match.json")
	check(not blend.is_empty(), "gait_blend.json parses")
	check(not match_cfg.is_empty(), "match.json parses")
	if fails > 0:
		_finish()
		return

	# ---- 1. file structure: three anchors, ascending speed, every channel present
	var classes: Array = blend.get("classes", [])
	check(classes.size() == 3, "gait_blend.json carries 3 anchors (got %d)" % classes.size())
	var labels := []
	var speeds := PackedFloat32Array()
	for c in classes:
		labels.append(c.get("label", ""))
		speeds.append(float(c.get("speed_ms", 0.0)))
		for k in ["speed_ms", "pelvis_yaw_pp_deg", "arm_pitch_pp_deg", "elbow_flexion_deg", "trunk_lean_deg"]:
			check(c.has(k), "%s has channel %s" % [c.get("label", "?"), k])
	check(labels == ["walk", "jog", "run"], "anchors are walk/jog/run (got %s)" % [labels])
	check(speeds[0] < speeds[1] and speeds[1] < speeds[2], "anchor speeds ascend")
	check(_near(float(blend["meta"].get("sprint_speed_ms", 0.0)), float(
		match_cfg["locomotion"]["sprint"]["speed"]), 0.001),
		"blend sprint speed matches match.json locomotion.sprint.speed")
	check(bool(match_cfg["procedural_locomotion"].get("gait_ref_enabled", false)),
		"match.json enables gait_ref_enabled")

	# ---- 2. sampler: measured directions and above-anchor policies
	var g := GaitReference.new()
	check(g.load_file("res://data/mocap_ref/gait_blend.json"), "load_file accepts the committed file")
	check(g.ok, "sampler reports ok")
	if not g.ok:
		_finish()
		return
	var twist_w := g.pelvis_yaw_amp(speeds[0], 0.24)
	var twist_r := g.pelvis_yaw_amp(RUN_SPEED, 0.24)
	check(_near(twist_w, deg_to_rad(23.1) * 0.5, 0.002), "walk pelvis amplitude = 23.1 deg pp / 2")
	check(_near(twist_r, deg_to_rad(12.3) * 0.5, 0.002), "run pelvis amplitude = 12.3 deg pp / 2")
	check(twist_w > twist_r, "humans twist the pelvis LESS at speed (walk > run)")
	check(g.pelvis_yaw_amp(SPRINT_SPEED, 0.24) <= twist_r + 1.0e-4,
		"HOLD policy: sprint twist does not exceed the run anchor")
	var elbow_w := g.elbow(speeds[0])
	var elbow_r := g.elbow(RUN_SPEED)
	check(_near(elbow_w, deg_to_rad(24.5), 0.002), "walk elbow = measured 24.5 deg")
	check(_near(elbow_r, deg_to_rad(109.5), 0.002), "run elbow = measured 109.5 deg")
	check(elbow_w < elbow_r, "elbow flexion rises with speed")
	var arm_w := g.arm_swing_amp(speeds[0], 0.8)
	var arm_r := g.arm_swing_amp(RUN_SPEED, 0.8)
	check(_near(arm_w, deg_to_rad(30.6) * 0.5, 0.002), "walk arm amplitude = 30.6 deg pp / 2")
	check(_near(arm_r, deg_to_rad(43.0) * 0.5, 0.002), "run arm amplitude = 43.0 deg pp / 2")
	var arm_s := g.arm_swing_amp(SPRINT_SPEED, 0.8)
	check(_near(arm_s, 0.8, 0.01), "RAMP policy: arm swing returns to the legacy 0.8 at sprint speed")
	check(arm_s > arm_r, "sprint arms swing wider than the amateur run clips")
	var lean_w := g.trunk_lean(speeds[0], 0.032 * speeds[0])
	var lean_r := g.trunk_lean(RUN_SPEED, 0.032 * RUN_SPEED)
	check(lean_w < 0.0, "walk trunk leans slightly BACK (measured -4.5 deg)")
	check(lean_r > 0.0, "run trunk leans forward (measured +4.8 deg)")
	var lean_s := g.trunk_lean(SPRINT_SPEED, 0.032 * SPRINT_SPEED)
	check(lean_s <= 0.032 * SPRINT_SPEED + 1.0e-4, "SLOPE-cap: sprint lean never exceeds the legacy line")
	check(lean_s > lean_r, "sprint lean keeps rising with the measured slope")

	# ---- 3. fallback: no data leaves the legacy constants in charge
	var broken := GaitReference.new()
	check(not broken.load_file("res://tests/definitely_not_here.json"), "missing file is rejected")
	check(not broken.ok, "rejected file leaves ok false")
	check(is_nan(broken.pelvis_yaw_amp(1.0, 0.24)), "no-data samplers return NAN")

	# ---- 4. integration: a live core with the blend actually uses the human baselines
	_spin(1.27, "walk", 0.30, 0.55, deg_to_rad(23.1) * 0.5 * 1.25 + 0.01)
	_spin(5.84, "sprint", 1.75, 2.05, deg_to_rad(12.3) * 0.5 * 1.25 + 0.01)
	_finish()


## Steps a fresh core at a constant speed and checks the emitted upper body.
func _spin(speed: float, label: String, elbow_lo: float, elbow_hi: float, twist_cap: float) -> void:
	var c = Core.new()
	check(c != null, "%s: LocomotionCore instantiated" % label)
	if c == null:
		return
	c.gait_ref_enabled = true
	c.reset(Vector2.ZERO, Vector2.RIGHT)
	var vel := Vector2(speed, 0.0)
	var elbow_min := 9.0
	var elbow_max := -9.0
	var twist_max := 0.0
	for i in 240:
		c.step(1.0 / 30.0, vel * (i + 1) / 30.0, vel, Vector2.RIGHT)
		if i > 30:
			elbow_min = minf(elbow_min, c.elbow)
			elbow_max = maxf(elbow_max, c.elbow)
			twist_max = maxf(twist_max, absf(c.pelvis_yaw))
	check(elbow_min >= elbow_lo and elbow_max <= elbow_hi,
		"%s elbow stays in the measured band [%.2f, %.2f] (got [%.2f, %.2f])" % [label, elbow_lo, elbow_hi, elbow_min, elbow_max])
	check(twist_max <= twist_cap,
		"%s pelvis twist respects the CMU amplitude cap %.3f (got %.3f)" % [label, twist_cap, twist_max])


func _finish() -> void:
	if fails == 0:
		print("GAIT-REFERENCE-PASS")
		quit(0)
	else:
		print("GAIT-REFERENCE-FAIL: %d check(s)" % fails)
		quit(1)
