# BodyAnatomy: the single anatomical source of truth for P90's joint limits.
#
# Loads data/body_profile.json (AAOS/VA normative ROM + football-specific data + documented
# allowances) and turns it into the radian limits the rig consumes. Numbers live in DATA,
# not code: pose_rig.gd and procedural_locomotion.gd ask this module instead of hard-coding
# "what a human can do", so balance/anatomy tuning is one file.
#
# Effective limit = (normative_deg + allowance_deg) * flexibility * age_scale, converted to radians.
# - allowance: documented athletic/pelvic effects (each one has a reason in the JSON).
# - flexibility: per-player presentation multiplier (0.94..1.06 seeded, roster override,
#   or anything the caller wants).
# - age_scale: applied only when a body has a real age (the current roster has none).
#
# Conventions:
# - Sagittal pairs are exposed as (-extension, +flexion) etc. via range_lo_hi().
# - Knee/elbow flexion is exposed through min_knee_angle()/min_elbow_angle() in the rig's
#   "smallest angle between segments, PI = straight" convention.
# - Ankle pitch: NEGATIVE is plantarflexion (toes down), POSITIVE is dorsiflexion, matching
#   LocomotionCore.s_pitch. clamp_ankle() enforces it.
#
# If the file is missing or malformed the built-in defaults below keep the game running;
# every default equals the JSON on main, so behaviour only changes when the data changes.
extends RefCounted

const PROFILE_PATH := "res://data/body_profile.json"

# Baked fallback (mirrors data/body_profile.json; the file wins when it loads).
const _DEFAULTS := {
	"hip": {"flexion": 120.0, "extension": 20.0, "abduction": 40.0, "adduction": 20.0,
		"internal_rotation": 45.0, "external_rotation": 45.0},
	"knee": {"flexion": 135.0},
	"ankle": {"dorsiflexion": 20.0, "plantarflexion": 50.0, "twist": 8.0},
	"shoulder": {"flexion": 180.0, "extension": 50.0, "abduction": 170.0},
	"elbow": {"flexion": 145.0},
	"spine": {"flexion": 90.0, "extension": 30.0, "rotation": 30.0, "lateral": 30.0},
	"neck": {"flexion": 45.0, "extension": 45.0, "rotation": 80.0, "lateral": 45.0},
}
const _DEFAULT_ALLOWANCE := {
	"hip": {"flexion": 12.0, "extension": 8.0, "abduction": 4.0, "adduction": 0.0},
	"knee": {"flexion": 10.0},
	"ankle": {"dorsiflexion": 5.0, "plantarflexion": 5.0},
	"shoulder": {"extension": 5.0},
	"elbow": {},
	"spine": {"rotation": 5.0},
	"neck": {},
}
const _DEFAULT_FOOTBALLER := {
	"hip_internal_rotation": 24.0,
	"hip_external_rotation": 33.0,
	# Functional rotation budget while the hip is flexed for a strike (inside/
	# outside-of-boot surfaces). Assumption band from kicking kinematics literature,
	# see data/body_profile.json meta.sources; not a single-study mean.
	"kick_external_rotation": 60.0,
	"kick_internal_rotation": 45.0,
}

var joints: Dictionary = {}          # joint -> dof -> EFFECTIVE radians (positive magnitudes)
var allowance_used: Dictionary = {}  # joint -> dof -> degrees actually applied (for tests/docs)
var _reason_keys: Dictionary = {}    # joint -> dof -> true when the profile documents the allowance's reason
var flexibility := 1.0
var age_scale := 1.0
var loaded_from_file := false
var load_error := ""

func _init(path: String = PROFILE_PATH) -> void:
	_configure_from(path, 1.0, -1.0)

func _configure_from(path: String, p_flexibility: float, age_years: float) -> void:
	joints = _DEFAULTS.duplicate(true)
	var allow := _DEFAULT_ALLOWANCE.duplicate(true)
	var footballer := _DEFAULT_FOOTBALLER.duplicate()
	var age_cfg := {"peak_age": 21.0, "loss_per_year_after": 0.003, "min_scale": 0.85}
	loaded_from_file = false
	load_error = ""
	if path != "" and FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			loaded_from_file = true
			var root: Dictionary = parsed
			_merge_degrees(joints, root.get("joints", {}))
			_merge_degrees(allow, root.get("allowance", {}))
			var fb: Dictionary = root.get("footballer", {})
			for key in ["hip_internal_rotation", "hip_external_rotation",
					"kick_external_rotation", "kick_internal_rotation"]:
				if fb.get(key) != null:
					footballer[key] = float(fb[key])
			var a: Dictionary = root.get("age", {})
			for key in age_cfg:
				if a.get(key) != null:
					age_cfg[key] = float(a[key])
		else:
			load_error = "body_profile.json is not valid JSON; baked defaults are in use."
			push_warning("BodyAnatomy: " + load_error)
	else:
		load_error = "body_profile.json not found; baked defaults are in use."
	# Footballer values replace the AAOS hip rotation norms (measured on players).
	if footballer.get("hip_internal_rotation") != null:
		joints["hip"]["internal_rotation"] = float(footballer["hip_internal_rotation"])
	if footballer.get("hip_external_rotation") != null:
		joints["hip"]["external_rotation"] = float(footballer["hip_external_rotation"])
	# The kick budgets ride through the same flexibility scaling as the norms below
	# (they enter joints.hip as raw degrees; the loop converts them with the scale).
	joints["hip"]["kick_external_rotation"] = float(footballer.get("kick_external_rotation", 60.0))
	joints["hip"]["kick_internal_rotation"] = float(footballer.get("kick_internal_rotation", 45.0))
	flexibility = clampf(p_flexibility, 0.8, 1.2)
	age_scale = _age_scale_for(age_years, age_cfg)
	var scale: float = flexibility * age_scale
	allowance_used.clear()
	for joint in joints:
		for dof in joints[joint]:
			var deg: float = float(joints[joint][dof])
			var extra: float = float(allow.get(joint, {}).get(dof, 0.0))
			allowance_used[joint] = allowance_used.get(joint, {})
			allowance_used[joint][dof] = extra
			if allow.get(joint, {}).get("reason_%s" % dof, null) != null or allow.get(joint, {}).get("reason", null) != null:
				_reason_keys[joint] = _reason_keys.get(joint, {})
				_reason_keys[joint][dof] = true
			joints[joint][dof] = deg_to_rad(maxf(0.0, (deg + extra) * scale))

func _merge_degrees(target: Dictionary, source: Dictionary) -> void:
	for joint in source:
		if source[joint] is Dictionary and not (target.has(joint) and target[joint] is Dictionary):
			target[joint] = {}
		if source[joint] is Dictionary and target.get(joint) is Dictionary:
			for dof in source[joint]:
				target[joint][dof] = float(source[joint][dof])

static func _age_scale_for(age_years: float, cfg: Dictionary) -> float:
	if age_years < 0.0:
		return 1.0
	var peak: float = float(cfg.get("peak_age", 21.0))
	var loss: float = float(cfg.get("loss_per_year_after", 0.003))
	var floor_scale: float = float(cfg.get("min_scale", 0.85))
	var decline: float = maxf(0.0, age_years - peak) * loss
	return clampf(1.0 - decline, floor_scale, 1.05)

# Re-derive the effective limits for this body: its own flexibility and, when known, age.
func configure(p_flexibility: float, age_years: float = -1.0, path: String = PROFILE_PATH) -> void:
	_configure_from(path, p_flexibility, age_years)

# Positive magnitude of one degree of freedom, in radians.
func limit(joint: String, dof: String) -> float:
	var j: Dictionary = joints.get(joint, {})
	return float(j.get(dof, 0.0))

# Signed range for an opposed pair, e.g. range_lo_hi("hip", "extension", "flexion")
# returns (-effective_extension_rad, +effective_flexion_rad).
func range_lo_hi(joint: String, neg_dof: String, pos_dof: String) -> Vector2:
	return Vector2(-limit(joint, neg_dof), limit(joint, pos_dof))

# The rig's knee/elbow convention: the smallest angle between the two segments,
# PI = straight. A flexion limit of F degrees becomes PI - deg2rad(F).
func min_knee_angle() -> float:
	return PI - limit("knee", "flexion")

func min_elbow_angle() -> float:
	return PI - limit("elbow", "flexion")

# Ankle pitch clamp in the gait core's sign convention:
# negative = plantarflexion (toes down), positive = dorsiflexion (toes up).
func clamp_ankle(pitch: float) -> float:
	return clampf(pitch, -limit("ankle", "plantarflexion"), limit("ankle", "dorsiflexion"))

# Data sanity for the test suite: every limit positive, every allowance modest,
# flexibility inside the documented band. Returns the list of problems (empty = healthy).
func verify() -> PackedStringArray:
	var problems := PackedStringArray()
	for joint in _DEFAULTS:
		if not joints.has(joint):
			problems.append("missing joint '%s'" % joint)
			continue
		for dof in _DEFAULTS[joint]:
			if not joints[joint].has(dof):
				problems.append("missing '%s.%s'" % [joint, dof])
				continue
			var effective_deg: float = rad_to_deg(float(joints[joint][dof]))
			var norm_deg: float = float(_DEFAULTS[joint][dof])
			if effective_deg < norm_deg * 0.5:
				problems.append("'%s.%s' effective %.1f deg is less than half the normative %.1f" % [joint, dof, effective_deg, norm_deg])
			# An allowance over 20 deg is only acceptable when the profile documents its
			# reason (sprint backswing, pelvic tilt, ...); silent big allowances are data bugs.
			var cap: float = 35.0 if _reason_keys.get(joint, {}).get(dof, false) else 20.0
			if effective_deg > norm_deg + cap:
				problems.append("'%s.%s' effective %.1f deg adds more than %.0f deg over the normative %.1f" % [joint, dof, effective_deg, cap, norm_deg])
	if flexibility < 0.8 or flexibility > 1.2:
		problems.append("flexibility %.3f is outside the documented 0.8..1.2 band" % flexibility)
	if not loaded_from_file and load_error == "":
		problems.append("profile not loaded from file but no error was recorded")
	return problems
