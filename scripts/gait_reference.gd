# Human gait baselines measured from the CMU Graphics Lab Motion Capture Database,
# consumed at runtime by LocomotionCore._upper_body() (data over code: match.json's
# flat scalars remain the fallback; these anchors are what they become when
# gait_ref_enabled is on, so the tuning always has a human-derived source).
#
# data/mocap_ref/gait_blend.json is emitted by tools/mocap/cmu_gait_reference.py
# (--blend-only derives it from the committed gait_library.json; no BVH sources
# needed). One anchor per gait class (walk / jog / run): median speed plus pelvis
# yaw peak-to-peak, forearm pitch peak-to-peak, elbow flexion and trunk lean.
#
# Between anchors the sampler interpolates linearly. Above the fastest measured
# human (4.26 m/s; CMU's fastest clip is 4.9 m/s, amateur actors) each channel
# has its own documented policy, so nothing is silently extrapolated:
#
#   pelvis_yaw_amp   HOLD    humans twist the pelvis LESS the faster they go
#                            (CMU: walk 23.1 deg p2p -> run 12.3 deg). The sprint
#                            value stays at the run anchor; the legacy constant
#                            had walk and sprint sharing one amplitude, which is
#                            backwards.
#   arm_swing_amp    RAMP    the CMU run clips are amateurs; the game's sprint
#                            (5.84 m/s) is elite pace where arm swing is larger.
#                            Above the run anchor the amplitude ramps linearly
#                            back to the legacy design value, reaching it at
#                            sprint speed: measured humans below, design above.
#   elbow            HOLD    measured run flexion (109.5 deg) already exceeds the
#                            legacy run value, so it is held above the anchor.
#   trunk_lean       SLOPE   keep extrapolating the measured jog->run slope
#                            (~0.048 rad per m/s), capped at the legacy design
#                            lean for the same speed (never lean more than the
#                            old tuning allowed at the same speed).
#
# Per-player style: LocomotionCore.arm_style / twist_style / lean_style are
# multiplicative deviations from these human baselines (see foot_physics.gd
# _style), so a player's signature stays a signature relative to a real human,
# not relative to a hand-tuned constant.
#
# Fallback: a missing, unparseable or implausible file leaves ok == false;
# LocomotionCore then keeps its hand-tuned constants and the game runs unchanged.
extends RefCounted

const BLEND_PATH := "res://data/mocap_ref/gait_blend.json"

# Plausibility bands for the incoming anchors (degrees) - a broken extractor or a
# hand-edited file must fail closed into the fallback, not animate nonsense.
const SPEED_BAND := [0.5, 6.0]
const PELVIS_PP_BAND := [4.0, 45.0]
const ARM_PP_BAND := [8.0, 120.0]
const ELBOW_BAND := [10.0, 130.0]
const LEAN_BAND := [-15.0, 15.0]

var ok := false
var sprint_speed := 5.84

# Parallel anchor arrays, ascending speed. Angles converted to radians at load:
# pelvis/arm amplitudes are HALF the peak-to-peak (the core writes +/- amplitude).
var _speeds := PackedFloat32Array()
var _pelvis_amp := PackedFloat32Array()
var _arm_amp := PackedFloat32Array()
var _elbow := PackedFloat32Array()
var _lean := PackedFloat32Array()

static var _shared = null

## Shared read-only instance (loaded once per process, headless included).
static func shared() -> RefCounted:
	if _shared == null:
		var g := new()
		g.load_file(BLEND_PATH)
		_shared = g
	return _shared

## Parse and validate the blend file. Returns true when the anchors are usable.
func load_file(path: String) -> bool:
	ok = false
	_speeds.clear()
	_pelvis_amp.clear()
	_arm_amp.clear()
	_elbow.clear()
	_lean.clear()
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_warning("gait_reference: no blend data at %s (fallback tuning)" % path)
		return false
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_warning("gait_reference: %s does not parse (fallback tuning)" % path)
		return false
	sprint_speed = clampf(float(parsed.get("meta", {}).get("sprint_speed_ms", 5.84)), 4.0, 8.0)
	var classes: Array = parsed.get("classes", [])
	if classes.size() != 3:
		push_warning("gait_reference: expected 3 anchors, got %d (fallback tuning)" % classes.size())
		return false
	var speeds := PackedFloat32Array()
	var pelvis := PackedFloat32Array()
	var arm := PackedFloat32Array()
	var elbow := PackedFloat32Array()
	var lean := PackedFloat32Array()
	for c in classes:
		if not (c is Dictionary):
			return false
		var s := float(c.get("speed_ms", NAN))
		var pp := float(c.get("pelvis_yaw_pp_deg", NAN))
		var ap := float(c.get("arm_pitch_pp_deg", NAN))
		var el := float(c.get("elbow_flexion_deg", NAN))
		var ln := float(c.get("trunk_lean_deg", NAN))
		if s != s or pp != pp or ap != ap or el != el or ln != ln:
			return false
		if not (_in_band(s, SPEED_BAND) and _in_band(pp, PELVIS_PP_BAND) and _in_band(ap, ARM_PP_BAND)
				and _in_band(el, ELBOW_BAND) and _in_band(ln, LEAN_BAND)):
			return false
		speeds.append(s)
		pelvis.append(deg_to_rad(pp) * 0.5)
		arm.append(deg_to_rad(ap) * 0.5)
		elbow.append(deg_to_rad(el))
		lean.append(deg_to_rad(ln))
	for i in range(1, speeds.size()):
		if speeds[i] <= speeds[i - 1]:
			push_warning("gait_reference: anchors are not ascending by speed (fallback tuning)")
			return false
	_speeds = speeds
	_pelvis_amp = pelvis
	_arm_amp = arm
	_elbow = elbow
	_lean = lean
	ok = true
	return true

func _in_band(v: float, band: Array) -> bool:
	return v >= band[0] and v <= band[1]

## Piecewise-linear between anchors, clamped at both ends (never extrapolates).
func _anchor(vals: PackedFloat32Array, speed: float) -> float:
	var n := _speeds.size()
	if speed <= _speeds[0]:
		return vals[0]
	if speed >= _speeds[n - 1]:
		return vals[n - 1]
	for i in range(n - 1):
		if speed <= _speeds[i + 1]:
			var t := (speed - _speeds[i]) / (_speeds[i + 1] - _speeds[i])
			return lerpf(vals[i], vals[i + 1], t)
	return vals[n - 1]

## Pelvis twist amplitude (rad). HOLD above the run anchor: humans twist less at speed.
func pelvis_yaw_amp(speed: float, legacy: float = 0.24) -> float:
	if not ok:
		return NAN
	return _anchor(_pelvis_amp, speed)

## Arm swing amplitude (rad). Measured up to the run anchor, then ramps linearly
## back to the legacy design value, reaching it at sprint speed.
func arm_swing_amp(speed: float, legacy: float) -> float:
	if not ok:
		return NAN
	var a := _anchor(_arm_amp, speed)
	var top := _speeds[_speeds.size() - 1]
	if speed > top:
		var over := clampf((speed - top) / maxf(0.5, sprint_speed - top), 0.0, 1.0)
		a = lerpf(a, maxf(a, legacy), over)
	return a

## Elbow flexion (rad). HOLD at the run anchor above it (measured 109.5 deg at
## 4.26 m/s already exceeds the legacy 1.6 rad run value).
func elbow(speed: float, legacy: float = 1.6) -> float:
	if not ok:
		return NAN
	return _anchor(_elbow, speed)

## Trunk lean baseline (rad, forward positive). SLOPE: continues the measured
## jog->run slope above the run anchor, capped at the legacy design lean for the
## same speed (a straight-line legacy such as lean_per_speed * speed).
func trunk_lean(speed: float, legacy: float) -> float:
	if not ok:
		return NAN
	var n := _speeds.size()
	var v := _anchor(_lean, speed)
	if speed > _speeds[n - 1]:
		var slope := (_lean[n - 1] - _lean[n - 2]) / maxf(0.1, _speeds[n - 1] - _speeds[n - 2])
		v = _lean[n - 1] + (speed - _speeds[n - 1]) * slope
		v = minf(v, maxf(legacy, _lean[n - 1]))
	return v
