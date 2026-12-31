# ProceduralLocomotion: a reusable component that replaces the leg and locomotion animation of any
# character with planted / swinging feet, two-bone leg IK, pelvis crouch and bob, forward lean,
# torso counter-twist and opposed arm swing, written onto the character's real skeleton.
#
# Use on any player or AI character:
#   var loco := ProceduralLocomotion.new()
#   character.add_child(loco)
#   loco.setup(skeleton, character_root)            # measures the real bones; tune the exports
#   # every frame, after your AnimationTree / AnimationPlayer has posed the skeleton:
#   loco.update(delta, velocity_2d, facing_2d, leg_w, upper_w)
# velocity_2d and facing_2d are in "rig space": x along the pitch, y = the world's -z. leg_w and
# upper_w (0..1) say how much of the clip is replaced: 1 for running, 0 for a goalkeeper dive. They
# are smoothed by `clip_blend_time`, so switching to a clip and back never pops.
# Pass `external_core` (a LocomotionCore stepped elsewhere, e.g. in the simulation) to render its feet
# instead of stepping an own one. Foot positions are then identical for the simulation and the picture.
#
# Cost: no allocation per frame (only Vector3 / Basis values), two leg solves and a handful of bone
# rotations. `legs_max_detail` / `upper_max_detail` switch parts off for far characters.
extends Node

const Core := preload("res://scripts/locomotion_core.gd")
const Anatomy := preload("res://scripts/body_anatomy.gd")

@export_group("Stride")
## Stance length = leg length * (stance_base + stance_per_speed * speed).
@export var stance_base := 0.56
@export var stance_per_speed := 0.19
@export var stance_min := 0.40
@export var stance_max := 1.25
@export var swing_time_slow := 0.50
@export var swing_time_stop := 0.30
@export var swing_time_fast := 0.36
@export var swing_time_per_speed := 0.025
@export var lift_slow := 0.07
@export var lift_fast := 0.22
@export var crouch_fast := 0.07
## Deprecated: swings now alternate at every speed; kept so old data loads.
@export var fly_speed := 5.2
## Gate floor at full sprint: earliest fraction of the partner swing a lift may start.
@export var overlap_start := 0.55
@export_range(0.35, 0.55, 0.01) var recovery_overlap_floor := 0.48
@export_range(0.20, 0.48, 0.01) var yaw_recovery_overlap_floor := 0.30
## How fast the flight window opens with speed.
@export var overlap_per_speed := 0.055
@export var lag_factor := 0.50
@export var land_lead_per_speed := 0.05
@export var land_lead_min := 0.0
@export var land_lead_max := 0.18
@export var land_lead_walk_max := 0.36
## Model geometry fact (models/player/player.glb): the boot soles hang this far BELOW the toe joint (the rig treats the toe joint as ground level);
## model origin in the rest pose. The ankle placement and pelvis height add it, so
## the visible sole stands ON the ground instead of 3.3 cm under the pitch.
@export var sole_below_root := 0.0361
@export_range(0.0, 2.0, 0.05) var land_accel_scale := 1.0
@export_range(0.0, 0.5, 0.01) var land_accel_max := 0.24
@export var side_limit := 0.28
@export var idle_limit := 0.22
@export var turn_limit := 0.80
## Foot-yaw error the hip absorbs (footballer ER/IR composites) before a planted boot pivots
## on the ground. Keep in sync with data/body_profile.json footballer values; the anatomy
## profile overwrites these for the view's own core (see push_tuning).
@export var hip_yaw_pivot_out := 0.7156
@export var hip_yaw_pivot_in := 0.5585
## How fast a planted boot pivots on the grass during a turn, rad/s.
@export var pivot_rate := 10.0
@export var min_stance_time := 0.06
@export var stretch_limit := 0.98
@export var bob_max := 0.10
@export var heel_rise_slow := 0.045
@export var heel_rise_fast := 0.09
@export_group("Legs")
## Multiplies the leg length measured from the skeleton.
@export var leg_length_scale := 1.0
@export var foot_mass := 4.0
@export var kick_power := 1.0
@export var max_foot_speed := 24.0
@export var touch_reach := 0.55
@export var inside_yaw := 1.35
@export var inside_fwd := 0.06
@export var inside_side := 0.045
@export var outside_yaw := 1.05
@export var outside_fwd := 0.10
@export var outside_side := 0.045
@export var outside_toe_yaw := 0.48
@export var outside_toe_fwd := 0.145
@export var outside_toe_side := 0.065
@export_group("Upper body")
@export var lean_per_speed := 0.020
@export var lean_max := 0.26
@export var twist_amount := 0.20
@export var arm_swing_amount := 0.90
@export var elbow_walk := 0.30
@export var elbow_run := 1.10
## CMU gait curve blend: when on (and data/mocap_ref/gait_blend.json loads), the
## upper-body amplitudes above become speed-anchored measured human baselines;
## the exported scalars are then the no-data fallback (scripts/gait_reference.gd).
@export var gait_ref_enabled := true
## Shoulders turn against the pelvis by this many times the pelvis twist.
@export var chest_counter := 1.1
@export_group("Rig")
@export var bone_names := {
        "pelvis": "Bip01 Pelvis", "spine1": "Bip01 Spine1", "spine2": "Bip01 Spine2", "neck": "Bip01 Neck",
        "thigh_l": "Bip01 L Thigh", "calf_l": "Bip01 L Calf", "foot_l": "Bip01 L Foot",
        "thigh_r": "Bip01 R Thigh", "calf_r": "Bip01 R Calf", "foot_r": "Bip01 R Foot",
        "uarm_l": "Bip01 L UpperArm", "farm_l": "Bip01 L Forearm", "hand_l": "Bip01 L Hand",
        "uarm_r": "Bip01 R UpperArm", "farm_r": "Bip01 R Forearm", "hand_r": "Bip01 R Hand",
        "waist": "Bip01 Spine",
}
## Any other LocomotionCore property by name, e.g. {"foot_mass": 5.0}.
@export var extra_tuning := {}
@export_group("Cost and blending")
## Leg replacement is skipped for characters whose level of detail is above this (0 full, 2 far).
@export var legs_max_detail := 2
@export var upper_max_detail := 0
@export var clip_blend_time := 0.12

var ready_ok := false
var core: Core                            # the own core (used when no external one is given)
var leg_metres := 0.8
var ankle_metres := 0.085

var _skel: Skeleton3D
var _root: Node3D
var _pelvis := -1
var _waist := -1
var _spine1 := -1
var _spine2 := -1
var _neck := -1
var _thigh := PackedInt32Array([-1, -1])
var _calf := PackedInt32Array([-1, -1])
var _foot := PackedInt32Array([-1, -1])
var _uarm := PackedInt32Array([-1, -1])
var _farm := PackedInt32Array([-1, -1])
var _hand := PackedInt32Array([-1, -1])
var _toe := PackedInt32Array([-1, -1])
var _toe_local: Array[Vector3] = [Vector3(1, 0, 0), Vector3(1, 0, 0)]
var _ankle_neutral := PackedFloat32Array([PI * 0.5, PI * 0.5])
var _len_a := 40.0                        # thigh and calf, skeleton units
var _len_b := 40.0
var _frame_thigh: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]
var _frame_calf: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]
var _foot_rest: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]
var _w_leg := 0.0
var _w_up := 0.0
var _ankle_units := 0.0
var _sole_metres := 0.0329                   # sole_below_root at the body's current scale, metres

# The arm is a linked chain, not a single rigid pendulum. The upper arm leads,
# the forearm follows with a little delay, and the wrist follows the forearm.
# These are presentation-only filters; the deterministic gait core remains unchanged.
@export_group("Arm follow-through")
@export_range(0.02, 0.12, 0.005) var upper_arm_response := 0.045
@export_range(0.03, 0.18, 0.005) var forearm_response := 0.085
@export_range(0.02, 0.15, 0.005) var wrist_response := 0.065
@export_range(0.0, 0.25, 0.005) var elbow_flex_variation := 0.10
@export_range(0.0, 0.15, 0.005) var wrist_follow_amount := 0.045
var _arm_upper_angle := PackedFloat32Array([0.0, 0.0])
var _arm_fore_angle := PackedFloat32Array([0.0, 0.0])
var _arm_wrist_angle := PackedFloat32Array([0.0, 0.0])

func setup(skeleton: Skeleton3D, root: Node3D) -> bool:
        _skel = skeleton
        _root = root
        ready_ok = false
        var n := bone_names
        _pelvis = _skel.find_bone(n.pelvis)
        _waist = _skel.find_bone(n.waist)
        _spine1 = _skel.find_bone(n.spine1)
        _spine2 = _skel.find_bone(n.spine2)
        _neck = _skel.find_bone(n.neck)
        for i in 2:
                var s := "l" if i == 0 else "r"
                _thigh[i] = _skel.find_bone(n["thigh_" + s])
                _calf[i] = _skel.find_bone(n["calf_" + s])
                _foot[i] = _skel.find_bone(n["foot_" + s])
                _uarm[i] = _skel.find_bone(n["uarm_" + s])
                _farm[i] = _skel.find_bone(n["farm_" + s])
                _hand[i] = _skel.find_bone(n["hand_" + s])
                _toe[i] = _skel.find_bone("Bip01 %s Toe0" % ("L" if i == 0 else "R"))
                if _toe[i] >= 0:
                        # The ankle's neutral calf-to-toe angle and the toe axis in the
                        # foot bone's own space: with these the exact ankle ROM clamp
                        # below can measure the real joint, not an approximation.
                        var rf := _skel.get_bone_global_rest(_foot[i])
                        var rt := _skel.get_bone_global_rest(_toe[i])
                        var rk := _skel.get_bone_global_rest(_calf[i])
                        _toe_local[i] = (rf.basis.inverse() * (rt.origin - rf.origin)).normalized()
                        _ankle_neutral[i] = (rk.origin - rf.origin).normalized().angle_to((rt.origin - rf.origin).normalized())
        for id in [_pelvis, _waist, _spine1, _spine2, _neck, _thigh[0], _thigh[1], _calf[0], _calf[1], _foot[0], _foot[1], _uarm[0], _uarm[1], _farm[0], _farm[1], _hand[0], _hand[1]]:
                if id < 0:
                        push_warning("ProceduralLocomotion: a bone from bone_names is missing in the skeleton; the component stays off.")
                        return false
        # Real bone lengths and the axes the leg bends about, from the rest pose.
        _len_a = _skel.get_bone_rest(_calf[0]).origin.length()
        _len_b = _skel.get_bone_rest(_foot[0]).origin.length()
        for i in 2:
                var axis_t := _skel.get_bone_rest(_calf[i]).origin.normalized()
                var hinge_t := _skel.get_bone_global_rest(_thigh[i]).basis.inverse() * Vector3(0, 0, 1)
                _frame_thigh[i] = _frame(axis_t, hinge_t).inverse()
                var axis_c := _skel.get_bone_rest(_foot[i]).origin.normalized()
                var hinge_c := _skel.get_bone_global_rest(_calf[i]).basis.inverse() * Vector3(0, 0, 1)
                _frame_calf[i] = _frame(axis_c, hinge_c).inverse()
        core = Core.new()
        _measure()
        push_tuning(core)
        apply_anatomy()
        ready_ok = true
        return true

# Loads/refreshes the anatomical joint limits for THIS body (its own flexibility)
# and writes them over the fallback exports. Data over code: tune
# data/body_profile.json, not these numbers.
func apply_anatomy() -> void:
        if not use_anatomy:
                return
        if _anatomy == null:
                _anatomy = Anatomy.new()
        _anatomy.configure(flexibility)
        hip_flex = _anatomy.limit("hip", "flexion")
        hip_ext = -_anatomy.limit("hip", "extension")
        hip_abd = _anatomy.limit("hip", "abduction")
        hip_add = -_anatomy.limit("hip", "adduction")
        hip_ir = _anatomy.limit("hip", "internal_rotation")
        hip_er = _anatomy.limit("hip", "external_rotation")
        kick_ir = _anatomy.limit("hip", "kick_internal_rotation")
        kick_er = _anatomy.limit("hip", "kick_external_rotation")
        ankle_twist = _anatomy.limit("ankle", "twist")
        knee_min = _anatomy.min_knee_angle()
        ankle_dorsi = _anatomy.limit("ankle", "dorsiflexion")
        ankle_plantar = -_anatomy.limit("ankle", "plantarflexion")

# Call once with the skeleton in a flat-footed standing pose (e.g. the idle clip at time 0): it
# records the boot orientation and the ankle height, which the rest pose does not give.
# The rest pose of these rigs is a flat-footed stand, so no clip is needed to calibrate.
func calibrate_from_rest() -> void:
        if _skel == null:
                return
        for i in 2:
                _foot_rest[i] = _skel.get_bone_global_rest(_foot[i]).basis.orthonormalized()
        var toe := _skel.find_bone(bone_names.get("toe_l", "Bip01 L Toe0"))
        var unit := _skel.global_transform.basis.y.length()
        var drop := _skel.get_bone_global_rest(_foot[0]).origin.y - (_skel.get_bone_global_rest(toe).origin.y if toe >= 0 else _skel.get_bone_global_rest(_foot[0]).origin.y - 0.1 / maxf(0.0001, unit))
        # 3 cm floor for the ankle height, expressed in this skeleton's own units:
        # the legacy avatars are centimetre skeletons at 0.01 scale, P90_Player_01
        # is metres at 1.0 — 0.03 / unit gives 3.0 for the former and 0.03 for the latter.
        _ankle_units = maxf(0.03 / maxf(0.0001, unit), drop)
        ankle_metres = _ankle_units * unit
        _measure()
        push_tuning(core)

func calibrate() -> void:
        if _skel == null:
                return
        for i in 2:
                _foot_rest[i] = _skel.get_bone_global_pose(_foot[i]).basis.orthonormalized()
        var ankle := _skel.global_transform * _skel.get_bone_global_pose(_foot[0]).origin
        ankle_metres = maxf(0.03, ankle.y - _root.global_position.y)
        _ankle_units = ankle_metres / maxf(0.0001, _skel.global_transform.basis.y.length())
        _measure()
        push_tuning(core)

# After the character was rescaled (another body, another height).
func refresh() -> void:
        if not ready_ok:
                return
        if _ankle_units > 0.0:
                ankle_metres = _ankle_units * _skel.global_transform.basis.y.length()
        _measure()
        push_tuning(core)
        apply_anatomy()
func _measure() -> void:
        var unit := _skel.global_transform.basis.y.length()
        # sole_below_root is authored at native model scale; scale it with the body like
        # every other measurement (a 0.94-scale squad player otherwise stands 2 mm wrong).
        _sole_metres = sole_below_root * unit
        leg_metres = (_len_a + _len_b) * unit * leg_length_scale
        var hips := _skel.get_bone_global_rest(_thigh[0]).origin.distance_to(_skel.get_bone_global_rest(_thigh[1]).origin) * 0.5 * unit
        core.leg_length = leg_metres
        core.ankle_height = ankle_metres
        core.hip_half_width = hips
        core.stance_half_width = hips * 1.1

# Copies the exported tuning (and extra_tuning) into a core. Also used for an external core.
func push_tuning(c) -> void:
        # Keep the view's core identical to the values loaded from match.json.
        # This explicit list contains every public locomotion tuning field on LocomotionCore.
        for key in ["stance_base", "stance_per_speed", "stance_min", "stance_max",
                        "swing_time_slow", "swing_time_stop", "swing_time_fast", "swing_time_per_speed",
                        "lift_slow", "lift_fast", "crouch_fast", "fly_speed",
                        "overlap_start", "overlap_per_speed", "recovery_overlap_floor", "yaw_recovery_overlap_floor", "lag_factor",
                        "land_lead_per_speed", "land_lead_min", "land_lead_max", "land_lead_walk_max", "sole_below_root",
                        "land_accel_scale", "land_accel_max",
                        "side_limit", "idle_limit", "turn_limit", "hip_yaw_pivot_out", "hip_yaw_pivot_in", "pivot_rate", "min_stance_time",
                        "stretch_limit", "bob_max", "heel_rise_slow", "heel_rise_fast", "heel_strike_rise", "foot_flat_time",
                        "lean_per_speed", "lean_max", "twist_amount", "arm_swing_amount", "elbow_walk", "elbow_run", "gait_ref_enabled",
                        "foot_mass", "kick_power", "max_foot_speed", "touch_reach",
                        "inside_yaw", "inside_fwd", "inside_side",
                        "outside_yaw", "outside_fwd", "outside_side",
                        "outside_toe_yaw", "outside_toe_fwd", "outside_toe_side"]:
                c.set(key, get(key))
        for key in extra_tuning:
                if key in c:
                        c.set(key, extra_tuning[key])
        # The view's own core is anatomy-driven: the planted-boot pivot budgets are the
        # footballer composites (hip ER/IR + ankle twist) from the profile, not whatever
        # the tuning file carries. The SIMULATION's cores (foot_physics.gd) read
        # match.json only — data kept in sync and checked by tests/anatomy_limits.gd.
        if use_anatomy and _anatomy != null and hip_er > 0.0:
                c.hip_yaw_pivot_out = hip_er + ankle_twist
                c.hip_yaw_pivot_in = hip_ir + ankle_twist

func reset() -> void:
        if core != null:
                core._initialised = false
        _w_leg = 0.0
        _w_up = 0.0

# Foot positions are in the core's convention: sim space, z mirrored from the world's.
func update(dt: float, velocity: Vector2, face: Vector2, leg_w: float, upper_w: float, detail: int = 0, external_core = null, back: float = 0.0) -> void:
        if not ready_ok:
                return
        var c = external_core if external_core != null else core
        if external_core == null:
                var g := _root.global_position
                c.step(dt, Vector2(g.x, -g.z), velocity, face)
                back = 0.0
        var k := 1.0 - exp(-dt / maxf(0.01, clip_blend_time))
        _w_leg = lerpf(_w_leg, leg_w if detail <= legs_max_detail else 0.0, k)
        _w_up = lerpf(_w_up, upper_w if detail <= upper_max_detail else 0.0, k)
        if dt <= 0.0:
                _w_leg = leg_w if detail <= legs_max_detail else 0.0
                _w_up = upper_w if detail <= upper_max_detail else 0.0
        if _w_leg < 0.01 and _w_up < 0.01:
                return
        if _w_leg >= 0.01:
                _pelvis_pose(c, _w_leg)
        if _w_up >= 0.01:
                _upper_pose(c, _w_up, dt)
        if _w_leg >= 0.01:
                for i in 2:
                        _leg_pose(c, i, back, _w_leg)

# Fraction of the clip replaced right now (for callers that layer more on top).
func leg_weight() -> float:
        return _w_leg

func upper_weight() -> float:
        return _w_up

# ---- pelvis ------------------------------------------------------------------------------------------
# Position-only: the rig composes the pelvis ROTATION itself (pose_rig.solve) because of
# the Godot 4.7 bone-global cache; this writes the pelvis position under the solved legs.
func _pelvis_position(c, w: float, extra: Vector3 = Vector3.ZERO) -> void:
        var inv := _skel.global_transform.affine_inverse()
        var mid := (_skel.get_bone_global_pose(_thigh[0]).origin + _skel.get_bone_global_pose(_thigh[1]).origin) * 0.5
        var g := _root.global_position
        var left := Vector3(-c.fwd.y, 0.0, -c.fwd.x)           # the sim's left, in the world
        # The core's hip height is built for its own leg and ankle sizes; this skeleton's may differ a little.
        var h: float = c.pelvis_h + (leg_metres + ankle_metres + _sole_metres) - (c.leg_length + c.ankle_height)
        var target: Vector3 = inv * (Vector3(g.x, g.y + h, g.z) + left * c.sway + extra)
        var parent := _skel.get_bone_parent(_pelvis)
        var parent_basis := _skel.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_pose_position(_pelvis) + parent_basis.inverse() * ((target - mid) * w))

# Legacy whole-pelvis pose (the update() path): the yaw twist + the position.
func _pelvis_pose(c, w: float, extra: Vector3 = Vector3.ZERO) -> void:
        _twist(_pelvis, Vector3.UP, c.pelvis_yaw * w)
        _pelvis_position(c, w, extra)

# ---- trunk and arms ---------------------------------------------------------------------------------
func _upper_pose(c, w: float, dt: float) -> void:
        _trunk_pose(c, w)
        # A footballer's arm swing is a shoulder-led chain. The upper arm follows
        # the gait, the forearm trails it, and the hand makes a smaller final follow.
        # Exponential filters are stable at both 30 Hz simulation and 60 Hz rendering.
        var upper_alpha := 1.0 - exp(-dt / maxf(0.001, upper_arm_response))
        var fore_alpha := 1.0 - exp(-dt / maxf(0.001, forearm_response))
        var wrist_alpha := 1.0 - exp(-dt / maxf(0.001, wrist_response))
        for i in 2:
                var swing: float = c.arm_swing[i]
                _arm_upper_angle[i] = lerpf(_arm_upper_angle[i], swing, upper_alpha)

                # Elbow flex is not locked at one angle through the whole stride.
                # It opens slightly on the rear swing and closes as the arm drives forward.
                var elbow_phase: float = sin(_arm_upper_angle[i] * 1.8)
                # c is intentionally generic (it may be an external LocomotionCore),
                # so cast its dynamic elbow value before doing typed angle math.
                var elbow_target: float = float(c.elbow) + elbow_phase * elbow_flex_variation
                var fore_target: float = _arm_upper_angle[i] + elbow_target
                _arm_fore_angle[i] = lerpf(_arm_fore_angle[i], fore_target, fore_alpha)

                # Small wrist compensation keeps the hand from looking bolted to the forearm.
                var wrist_target: float = (_arm_fore_angle[i] - fore_target) * wrist_follow_amount
                _arm_wrist_angle[i] = lerpf(_arm_wrist_angle[i], wrist_target, wrist_alpha)

                _aim_sagittal(_uarm[i], _farm[i], _arm_upper_angle[i], w)
                _aim_sagittal(_farm[i], _hand[i], _arm_fore_angle[i], w)
                _twist(_hand[i], Vector3(0, 0, 1), _arm_wrist_angle[i] * w)

# Lean, bank and shoulders against the hips (no arms).
func _trunk_pose(c, w: float) -> void:
        # Forward lean and bank, measured on the trunk the clip gave and moved to where the core wants it.
        var d := _skel.get_bone_global_pose(_neck).origin - _skel.get_bone_global_pose(_waist).origin
        var cur_f := atan2(d.x, d.y)
        var cur_s := atan2(d.z, d.y)
        var df: float = (c.lean_fwd - cur_f) * w
        var ds: float = (-c.lean_side - cur_s) * w         # +Z is the right: leaning left is negative
        _twist(_spine1, Vector3(0, 0, 1), -df * 0.5)
        _twist(_spine2, Vector3(0, 0, 1), -df * 0.5)
        _twist(_spine1, Vector3(1, 0, 0), ds * 0.5)
        _twist(_spine2, Vector3(1, 0, 0), ds * 0.5)
        # Shoulders against the hips.
        _twist(_spine1, Vector3.UP, -c.pelvis_yaw * chest_counter * w)

# Rotates `bone` about the skeleton's sideways axis so that the line to `child` makes angle `want`
# with straight down in the forward plane (+ is forward). Roll and out-of-plane pose are kept.
func _aim_sagittal(bone: int, child: int, want: float, w: float) -> void:
        var d := _skel.get_bone_global_pose(child).origin - _skel.get_bone_global_pose(bone).origin
        var cur := atan2(d.x, -d.y)
        _twist(bone, Vector3(0, 0, 1), wrapf(want - cur, -PI, PI) * w)

# ---- legs ---------------------------------------------------------------------------------------------
func _leg_pose(c, i: int, back: float, w: float) -> void:
        foot_world(c, i, back)
        _leg_to(i, fw_ankle, fw_yaw, fw_pitch, w)

# The core's foot i as a world-space ankle position, boot yaw (sim convention) and pitch.
@export_group("Joint limits")
## Turns the human range of motion on or off for the legs.
@export var limit_joints := true
## Joint limits come from data/body_profile.json (AAOS/VA norms + football data
## + documented allowances) scaled by `flexibility`. The values below remain as
## fallback for a body without the profile file.
@export var use_anatomy := true
## Per-body flexibility multiplier (0.94..1.06 seeded, roster may override).
@export var flexibility := 1.0
## Smallest knee angle (radians; PI is a straight leg).
@export var knee_min := 0.55
@export var hip_flex := 2.0      # thigh raised forward, rad from hanging
@export var hip_ext := -0.45     # thigh swung back
@export var hip_abd := 0.85      # out to the side
@export var hip_add := -0.35     # across the other leg
## Hip long-axis rotation (the thigh's twist): internal = toes toward the midline,
## external = toes outward. Footballer values (Figueroa-Mayordomo 2026) from
## data/body_profile.json; these drive the knee-flexion plane's facing.
@export var hip_ir := 0.419     # internal rotation limit, rad
@export var hip_er := 0.576      # external rotation limit, rad
## Functional hip rotation budget while the hip is flexed for a strike (inside/outside-of-boot
## surfaces; assumption band from kicking kinematics, data/body_profile.json footballer).
@export var kick_ir := 0.785
@export var kick_er := 1.047
## Transverse play of the boot against the shin (ankle/subtalar complex), rad.
## The visible boot yaw may only lead the solved shin by this much.
@export var ankle_twist := 0.14
# Ankle (boot pitch): negative = plantarflexion (toes down), positive = dorsiflexion.
# Applied to every leg solve; the gait core's authored pitch curves were previously
# the only bound, so a kick could dorsiflex the boot ~29 deg against a ~20-25 deg ankle.
var ankle_dorsi := 0.436
var ankle_plantar := -0.96
var _anatomy = null               # BodyAnatomy when the profile is in use

var fw_ankle := Vector3.ZERO
var fw_yaw := 0.0
var fw_pitch := 0.0
var fw_kick := false                     # this foot is the core's kick foot (authored surface yaw)
func foot_world(c, i: int, back: float) -> void:
        var f: Vector3 = c.sample_foot(i, back)           # (x, sole height, z) in sim space
        fw_yaw = c.s_yaw
        fw_pitch = c.s_pitch
        fw_kick = i == c.kick_foot
        if fw_kick and c.kick_t - back < c.kick_contact_t:
                # The drawn boot OPENS from the yaw it entered the kick with to the authored
                # strike yaw over the wind-up, instead of snapping in one tick. The
                # simulation's foot_yaw (and with it every strike sphere and the ball
                # flight) stays exact; this is presentation-only. At contact the ramp is
                # complete, so the boot meets the ball exactly the way the sim aims.
                var u := smoothstep(0.0, 1.0, clampf((c.kick_t - back) / maxf(0.001, c.kick_contact_t), 0.0, 1.0))
                fw_yaw = lerp_angle(c.kick_entry_yaw, fw_yaw, u)
        var heel := maxf(0.0, -fw_pitch)
        fw_ankle = Vector3(f.x, f.y + ankle_metres + _sole_metres + 0.12 * sin(heel), -f.z)

# Two-bone leg IK to a world-space ankle with the boot turned to `yaw` (sim convention) and pitched.
# The ankle range of motion is applied INSIDE, between the calf and the boot (see the
# exact joint clamp below), so the joint angle - not the world-space boot angle - stays human.
func _leg_to(i: int, ankle_world: Vector3, yaw: float, pitch: float, w: float) -> void:
        var inv := _skel.global_transform.affine_inverse()
        var toes_world := Vector3(cos(yaw), 0.0, -sin(yaw))
        var fwd := (inv.basis * toes_world).normalized()
        var up := (inv.basis * Vector3.UP).normalized()
        # Hip rotation DOF: a real leg carries the boot's yaw at the HIP (internal/external
        # rotation), and the boot may only lead the shin by the ankle's small transverse
        # play. Without this DOF the knee-flexion plane stayed body-forward while the boot
        # turned, which read as an ankle twist (Phase 2 gait_metrics: reverse-180 measured
        # 1.63 rad of planted-foot yaw; the sim-side pivot now caps the error, and this
        # solver makes the DRAWN leg honest: the knee plane faces where the rotated thigh
        # points it). The kick foot keeps the authored surface yaw: the strike geometry is
        # solved against it, so the boot must render exactly what the sim aims.
        var pole := (Vector3(1, 0, 0) * 0.65 + fwd * 0.35).normalized()
        if limit_joints and not fw_kick:
                # The pelvis's ANATOMICAL forward: the body's forward (skeleton X) carried
                # through the pelvis's pose delta (pose * rest^-1, the same frame
                # _limit_hip uses). The pelvis bone's own X axis will not do: Bip01-style
                # rigs author the pelvis frame tilted, and using it rotated both leg
                # planes by that tilt (the Phase 3 audit caught it as ~50 deg of phantom
                # hip rotation).
                var pelvis_fwd := _skel.get_bone_global_pose(_pelvis).basis.orthonormalized() \
                                * _skel.get_bone_global_rest(_pelvis).basis.orthonormalized().inverse() * Vector3(1, 0, 0)
                pelvis_fwd.y = 0.0
                if pelvis_fwd.length_squared() > 0.000001 and hip_er > 0.0 and hip_ir > 0.0:
                        pelvis_fwd = pelvis_fwd.normalized()
                        fwd.y = 0.0
                        fwd = fwd.normalized() if fwd.length_squared() > 0.000001 else pelvis_fwd
                        # Left-positive yaw from the pelvis forward to the boot forward.
                        var e := atan2(pelvis_fwd.z * fwd.x - pelvis_fwd.x * fwd.z,
                                        pelvis_fwd.x * fwd.x + pelvis_fwd.z * fwd.z)
                        var s := 1.0 if i == 0 else -1.0
                        # External (outward) is positive on the leg's own side.
                        var ext := clampf(e * s, -hip_ir, hip_er)
                        var rot := ext * s
                        # What the hip cannot absorb is the ankle's transverse play, not more.
                        var tw := clampf(e - rot, -ankle_twist, ankle_twist)
                        pole = _yaw_about_up(pelvis_fwd, rot)
                        fwd = _yaw_about_up(pelvis_fwd, rot + tw)
        var fx := fwd
        var fy := (up - fx * up.dot(fx)).normalized()

        var hip := _skel.get_bone_global_pose(_thigh[i]).origin
        var to: Vector3 = inv * ankle_world - hip
        var dist := to.length()
        if dist < 0.0001:
                return
        var dir := to / dist
        var a := _len_a
        var b := _len_b
        if limit_joints:
                dir = _limit_hip(i, dir)
        var reach := clampf(dist, maxf(absf(a - b) + a * 0.02, sqrt(a * a + b * b - 2.0 * a * b * cos(knee_min))), (a + b) * 0.995)
        var ang := acos(clampf((a * a + reach * reach - b * b) / (2.0 * a * reach), -1.0, 1.0))
        # `pole` was chosen above: the pelvis forward rotated by the clamped hip rotation.
        var perp := pole - dir * pole.dot(dir)
        perp = perp.normalized() if perp.length_squared() > 0.000001 else Vector3(1, 0, 0)
        var knee := hip + dir * (a * cos(ang)) + perp * (a * sin(ang))
        var ankle := hip + dir * reach
        var hinge := dir.cross(perp).normalized()
        # Ankle ROM is between the CALF and the boot, not the boot and the world. First keep
        # the authored boot pitch inside its own channel range, then measure the ACTUAL
        # calf-to-toe joint angle of the solved leg and correct the pitch until the joint
        # (not the world-space boot) is inside the human ankle range. A shin leaning over a
        # flat planted foot is real dorsiflexion (measured up to 70 deg before this clamp).
        if limit_joints:
                pitch = clampf(pitch, ankle_plantar, ankle_dorsi)
        var foot_basis := Basis(fx, fy, fx.cross(fy)) * Basis(Vector3(0, 0, 1), pitch) * _foot_rest[i]
        if limit_joints and _toe[i] >= 0:
                var calf_up := (knee - ankle).normalized()
                for _it in 2:
                        var rel := calf_up.angle_to((foot_basis * _toe_local[i]).normalized()) - _ankle_neutral[i]
                        var fix := 0.0
                        if rel > -ankle_plantar:
                                fix = rel + ankle_plantar
                        elif rel < -ankle_dorsi:
                                fix = rel + ankle_dorsi
                        if absf(fix) < 0.001:
                                break
                        pitch += fix
                        foot_basis = Basis(fx, fy, fx.cross(fy)) * Basis(Vector3(0, 0, 1), pitch) * _foot_rest[i]
        apply_leg(i, hip, knee, ankle, hinge, foot_basis, w)

# Keeps the thigh inside the hip's range of motion. `dir` is hip -> ankle in skeleton space.
func _limit_hip(i: int, dir: Vector3) -> Vector3:
        var body := _skel.get_bone_global_pose(_pelvis).basis.orthonormalized() * _skel.get_bone_global_rest(_pelvis).basis.orthonormalized().inverse()
        var l := body.inverse() * dir
        var out_sign := -1.0 if i == 0 else 1.0            # skeleton +Z is the right: a left leg goes out towards -Z
        var out := l.z * out_sign
        var elev := asin(clampf(out, -1.0, 1.0))
        var sag := atan2(l.x, -l.y)
        var sag_c := clampf(sag, hip_ext, hip_flex)
        var elev_c := clampf(elev, hip_add, hip_abd)
        if is_equal_approx(sag, sag_c) and is_equal_approx(elev, elev_c):
                return dir
        var ce := cos(elev_c)
        var limited := Vector3(ce * sin(sag_c), -ce * cos(sag_c), sin(elev_c) * out_sign)
        return (body * limited).normalized()

# Writes a leg from joint positions (skeleton space): thigh toward the knee, calf toward the ankle, both
# hinged about `hinge` (the knee's flexion axis); the boot takes `foot_basis`. Lengths are the rig's own.
func apply_leg(i: int, hip: Vector3, knee: Vector3, ankle: Vector3, hinge: Vector3, foot_basis: Basis, w: float) -> void:
        var a := _len_a
        var b_thigh := _frame((knee - hip) / a, hinge) * _frame_thigh[i]
        var b_calf := _frame((ankle - knee).normalized(), hinge) * _frame_calf[i]

        var parent := _skel.get_bone_parent(_thigh[i])
        var parent_basis := _skel.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
        var q_thigh := (parent_basis.inverse() * b_thigh).orthonormalized().get_rotation_quaternion()
        var q_calf := (b_thigh.inverse() * b_calf).orthonormalized().get_rotation_quaternion()
        var q_foot := (b_calf.inverse() * foot_basis).orthonormalized().get_rotation_quaternion()
        _blend_rotation(_thigh[i], q_thigh, w)
        _blend_rotation(_calf[i], q_calf, w)
        _blend_rotation(_foot[i], q_foot, w)

func _blend_rotation(bone: int, target: Quaternion, w: float) -> void:
        if w >= 0.999:
                _skel.set_bone_pose_rotation(bone, target)
                return
        var cur := _skel.get_bone_pose_rotation(bone)
        _skel.set_bone_pose_rotation(bone, cur.slerp(target if cur.dot(target) >= 0.0 else -target, w))

# ---- helpers ------------------------------------------------------------------------------------------
# Rotate a horizontal vector about the vertical axis; positive turns towards -Z (the left).
static func _yaw_about_up(v: Vector3, a: float) -> Vector3:
        var c := cos(a)
        var s := sin(a)
        return Vector3(v.x * c + v.z * s, 0.0, -v.x * s + v.z * c).normalized()

# Orthonormal frame with x along `a` and z as near to `h` as it can be.
static func _frame(a: Vector3, h: Vector3) -> Basis:
        var x := a.normalized()
        var z := h - x * h.dot(x)
        z = z.normalized() if z.length_squared() > 0.00000001 else x.cross(Vector3.UP).normalized()
        return Basis(x, z.cross(x), z)

# Rotates a bone about an axis given in skeleton space (X forward, Y up, Z to the right).
func _twist(bone: int, axis: Vector3, angle: float) -> void:
        if absf(angle) < 0.0005:
                return
        var own := _skel.get_bone_global_pose(bone).basis
        var parent_id := _skel.get_bone_parent(bone)
        var parent := _skel.get_bone_global_pose(parent_id).basis if parent_id >= 0 else Basis.IDENTITY
        var local := parent.inverse() * (Basis(axis, angle) * own)
        _skel.set_bone_pose_rotation(bone, local.orthonormalized().get_rotation_quaternion())
