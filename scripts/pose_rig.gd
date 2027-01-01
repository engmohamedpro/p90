# PoseRig: writes the WHOLE body of a character from numbers, with no animation clip underneath.
#
# Every frame the controlled bones go back to the skeleton's rest pose and are then rebuilt:
#   1. the pelvis: the gait core's height and sway, plus the action's lift / offset / body rotation
#   2. the trunk: lean and counter-twist from the gait core, plus the action's spine and head angles
#   3. the arms: two-bone IK to a hand target (the gait core's arm swing, or an action's target)
#   4. the legs: two-bone IK to a foot (the gait core's planted / swinging foot, or an action's target)
#
# An action (see action_poses.gd) only writes TARGETS into the `tgt` channels. Each channel is a
# critically damped spring, so every pose change is continuous and has the lag and overshoot of a
# body with mass; nothing is looked up from a recording. Positions are metres in the body frame
# (forward, up, left) measured from the ground under the character's root; angles are radians.
#
# Channel meaning (see the CH_ constants): hands and feet have a weight. Weight 0 = the gait core
# decides (swinging arms, planted and swinging feet); weight 1 = the action's target decides.
#
# Cost: no allocation per frame; ~35 bone writes and four two-bone solves.
extends RefCounted

const Loco := preload("res://scripts/procedural_locomotion.gd")
const Anatomy := preload("res://scripts/body_anatomy.gd")

const CH_LIFT := 0          # pelvis height above the standing height, m
const CH_FWD := 1           # pelvis offset forward, m
const CH_SIDE := 2          # pelvis offset to the left, m
const CH_PITCH := 3         # whole body forward lean about the pelvis (+ = forward)
const CH_ROLL := 4          # whole body roll about the pelvis (+ = to the left)
const CH_YAW := 5           # whole body turn about the pelvis (+ = to the left)
const CH_SPITCH := 6        # spine forward bend relative to the pelvis
const CH_SROLL := 7         # spine side bend (+ left)
const CH_SYAW := 8          # shoulders turned (+ left)
const CH_HPITCH := 9        # head nod (+ down)
const CH_HYAW := 10         # head turn (+ left)
const CH_ARM := 11          # left arm: fwd, up, left, weight; right arm follows (4 each)
const CH_LEG := 19          # left foot: fwd, up (sole height), left, weight, pitch; right follows (5 each)
const CHANNELS := 29

# Spring stiffness (rad/s, higher = snappier); change before setup() or call refresh_stiffness().
var k_body := 16.0
var k_trunk := 18.0
var k_hand := 24.0
var k_foot := 24.0
var k_weight := 14.0

var loco = null                       # ProceduralLocomotion (gait core, leg and trunk maths)
var tgt := PackedFloat32Array()
var cur := PackedFloat32Array()
var vel := PackedFloat32Array()
var omega := PackedFloat32Array()
var face := Vector2(1, 0)             # the sim's facing, rig space
var stand_h := 0.9                    # standing pelvis height of this body, m
var limit_joints := true              # human range of motion on arms, spine and head (legs: see the component)
# Joint limits below are the FALLBACK: with use_anatomy on, they are overwritten from
# data/body_profile.json (AAOS/VA norms + football data + documented allowances),
# scaled by this body's flexibility. Tune the data, not these numbers.
var use_anatomy := true
var flexibility := 1.0                # per-body multiplier on every anatomical limit
var _anatomy = null                   # BodyAnatomy when the profile is in use
var elbow_min := 0.45                 # smallest elbow angle, rad (PI = straight)
var arm_back := 1.0                   # how far behind the body an arm may go, rad
var arm_cross := 0.10                 # how far a hand may cross the midline, m
var spine_pitch_lim := Vector2(-0.6, 1.25)
var spine_roll_lim := 0.6
var spine_yaw_lim := 0.9
var head_pitch_lim := Vector2(-0.7, 0.8)
var head_yaw_lim := 1.2
var ground_clearance := 0.04          # hands may not go below this height above the grass, m
var airborne := 0.0
var plant_f := [false, false]         # a foot / hand target that is pinned in the world once it is put down
var plant_h := [false, false]
var _anchor_f: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _anchor_h: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _held_f := [false, false]
var _held_h := [false, false]                   # 0..1, for callers that want to know the feet left the grass
# Per-arm gait filters: shoulder leads, elbow/forearm trails. Reset on first solve.
var _arm_upper_phase := PackedFloat32Array([0.0, 0.0])
var _arm_fore_phase := PackedFloat32Array([0.0, 0.0])
var _arm_upper_velocity := PackedFloat32Array([0.0, 0.0])
var _arm_fore_velocity := PackedFloat32Array([0.0, 0.0])
var _arm_phase_ready := [false, false]
const ARM_UPPER_OMEGA := 22.0
const ARM_FOREARM_OMEGA := 12.5

var _skel: Skeleton3D
var _root: Node3D
var _bones := PackedInt32Array()
var _rest_q: Array[Quaternion] = []
var _pelvis := -1
var _clav := PackedInt32Array([-1, -1])
var _uarm := PackedInt32Array([-1, -1])
var _farm := PackedInt32Array([-1, -1])
var _hand := PackedInt32Array([-1, -1])
var _spine1 := -1
var _spine2 := -1
var _waist := -1
var _neck := -1
var _head := -1
var _len_u := PackedFloat32Array([28.0, 28.0])
var _len_f := PackedFloat32Array([27.0, 27.0])
var _frame_u: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]
var _frame_f: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]
var _fw := Vector3.ZERO               # world forward / left of the character
var _lw := Vector3.ZERO
var _g := Vector3.ZERO
var ready_ok := false
# Pelvis rotation, composed in LOCAL space (see solve): one axis per channel, the
# skeleton-space twist axis conjugated through the pelvis parent's constant global.
var _pelvis_yaw_axis := Vector3.UP
var _pelvis_pitch_axis := Vector3(0, 0, 1)
var _pelvis_roll_axis := Vector3(1, 0, 0)
var _last_pelvis_yaw := 0.0            # the total pelvis yaw written by the last solve
# Pelvis opened toward an authored strike yaw (inside/outside of the boot), rad.
# View-only compensation; see _solve_kick_open.
var _kick_open := 0.0
const KICK_OPEN_MAX := 0.5            # the pelvis may open at most ~29 deg for a strike
const KICK_OPEN_RESPONSE := 0.09      # s; the open eases in/out like a real pelvic swing

# The avatar is modelled with its palms down; a relaxed arm turns the forearm until the palm faces the thigh.
const FOREARM_ROLL := -1.35
var _axis_f: Array[Vector3] = [Vector3.RIGHT, Vector3.RIGHT]

func setup(p_loco, skeleton: Skeleton3D, root: Node3D, p_seed := 0) -> bool:
        loco = p_loco
        _skel = skeleton
        _root = root
        # Deterministic per-body organic phases: the caller (PlayerView) hands this rig
        # a draw from its own seeded RNG, so replays of the same body are identical.
        var rng := RandomNumberGenerator.new()
        rng.seed = p_seed
        _o_breath = rng.randf() * TAU
        _o_shift = rng.randf() * TAU
        var n := func(bone_name: String) -> int: return _skel.find_bone(bone_name)
        _pelvis = n.call("Bip01 Pelvis")
        _waist = n.call("Bip01 Spine")
        _spine1 = n.call("Bip01 Spine1")
        _spine2 = n.call("Bip01 Spine2")
        _neck = n.call("Bip01 Neck")
        _head = n.call("Bip01 Head")
        _bones.clear()
        _rest_q.clear()
        for id in [_pelvis, _waist, _spine1, _spine2, _neck, _head]:
                _add(id)
        for i in 2:
                var s := "L" if i == 0 else "R"
                _clav[i] = n.call("Bip01 %s Clavicle" % s)
                _uarm[i] = n.call("Bip01 %s UpperArm" % s)
                _farm[i] = n.call("Bip01 %s Forearm" % s)
                _hand[i] = n.call("Bip01 %s Hand" % s)
                for part in ["Clavicle", "UpperArm", "Forearm", "Hand", "Thigh", "Calf", "Foot", "Toe0"]:
                        _add(n.call("Bip01 %s %s" % [s, part]))
        for id in [_pelvis, _waist, _spine1, _spine2, _neck, _clav[0], _clav[1], _uarm[0], _uarm[1], _farm[0], _farm[1], _hand[0], _hand[1]]:
                if id < 0:
                        push_warning("PoseRig: a bone is missing; the rig stays off.")
                        return false
        for i in 2:
                # Arm segments and the plane the elbow bends in, from the rest pose.
                var s0 := _skel.get_bone_global_rest(_uarm[i]).origin
                var e0 := _skel.get_bone_global_rest(_farm[i]).origin
                var h0 := _skel.get_bone_global_rest(_hand[i]).origin
                _len_u[i] = s0.distance_to(e0)
                _len_f[i] = e0.distance_to(h0)
                var dir := (h0 - s0).normalized()
                var off := (e0 - s0) - dir * (e0 - s0).dot(dir)
                off = off.normalized() if off.length_squared() > 0.0001 else Vector3(-1, 0, 0)
                var hinge := dir.cross(off).normalized()
                var bu := _skel.get_bone_global_rest(_uarm[i]).basis
                var bf := _skel.get_bone_global_rest(_farm[i]).basis
                var axis_u := _skel.get_bone_rest(_farm[i]).origin.normalized()
                var axis_f := _skel.get_bone_rest(_hand[i]).origin.normalized()
                _frame_u[i] = Loco._frame(axis_u, bu.inverse() * hinge).inverse()
                _frame_f[i] = Loco._frame(axis_f, bf.inverse() * hinge).inverse()
                _axis_f[i] = axis_f
        # The pelvis rotation channels compose in LOCAL space (see solve): each axis is
        # the skeleton-space twist axis conjugated through the pelvis parent's constant
        # global (the parent bone is never posed, so its rest global is its live global).
        var pp := _skel.get_bone_parent(_pelvis)
        var pg: Basis = _skel.get_bone_global_rest(pp).basis.orthonormalized() if pp >= 0 else Basis.IDENTITY
        var pgi := pg.inverse()
        _pelvis_yaw_axis = (pgi * Vector3(0, 1, 0)).normalized()
        _pelvis_pitch_axis = (pgi * Vector3(0, 0, 1)).normalized()
        _pelvis_roll_axis = (pgi * Vector3(1, 0, 0)).normalized()
        tgt.resize(CHANNELS)
        cur.resize(CHANNELS)
        vel.resize(CHANNELS)
        omega.resize(CHANNELS)
        _set_stiffness()
        apply_anatomy_limits()
        ready_ok = true
        return true

# Loads the anatomical profile for THIS body (its own flexibility) and overwrites
# the spine/head/arm limits. Called by setup(); safe to call again if flexibility changes.
func apply_anatomy_limits() -> void:
        if not use_anatomy:
                return
        if _anatomy == null:
                _anatomy = Anatomy.new()
        _anatomy.configure(flexibility)
        spine_pitch_lim = _anatomy.range_lo_hi("spine", "extension", "flexion")
        spine_roll_lim = _anatomy.limit("spine", "lateral")
        spine_yaw_lim = _anatomy.limit("spine", "rotation")
        head_pitch_lim = _anatomy.range_lo_hi("neck", "extension", "flexion")
        head_yaw_lim = _anatomy.limit("neck", "rotation")
        elbow_min = _anatomy.min_elbow_angle()
        arm_back = _anatomy.limit("shoulder", "extension")

func _add(id: int) -> void:
        if id >= 0:
                _bones.append(id)
                _rest_q.append(_skel.get_bone_rest(id).basis.get_rotation_quaternion())

func refresh_stiffness() -> void:
        _set_stiffness()

func _set_stiffness() -> void:
        for c in CHANNELS:
                omega[c] = k_body
        for c in [CH_SPITCH, CH_SROLL, CH_SYAW, CH_HPITCH, CH_HYAW]:
                omega[c] = k_trunk
        for i in 2:
                for j in 3:
                        omega[CH_ARM + i * 4 + j] = k_hand
                        omega[CH_LEG + i * 5 + j] = k_foot
                omega[CH_ARM + i * 4 + 3] = k_weight
                omega[CH_LEG + i * 5 + 3] = k_weight
                omega[CH_LEG + i * 5 + 4] = k_foot

# ---- what an action writes -------------------------------------------------------------------------------
# Targets persist until changed, so a generator calls clear_targets() first and then sets what it needs.
func clear_targets() -> void:
        for c in CHANNELS:
                tgt[c] = 0.0
        plant_f[0] = false
        plant_f[1] = false
        plant_h[0] = false
        plant_h[1] = false

func body(lift: float, fwd: float, side: float, pitch: float, roll: float, yaw: float) -> void:
        tgt[CH_LIFT] = lift
        tgt[CH_FWD] = fwd
        tgt[CH_SIDE] = side
        tgt[CH_PITCH] = pitch
        tgt[CH_ROLL] = roll
        tgt[CH_YAW] = yaw

func trunk(pitch: float, roll: float, yaw: float, head_pitch: float = 0.0, head_yaw: float = 0.0) -> void:
        tgt[CH_SPITCH] = pitch
        tgt[CH_SROLL] = roll
        tgt[CH_SYAW] = yaw
        tgt[CH_HPITCH] = head_pitch
        tgt[CH_HYAW] = head_yaw

# side 0 = left arm, 1 = right arm. Position in body frame (forward, up, left), metres from the ground.
func hand(side: int, f: float, u: float, l: float, w: float = 1.0, planted: bool = false) -> void:
        plant_h[side] = planted
        var b := CH_ARM + side * 4
        tgt[b] = f
        tgt[b + 1] = u
        tgt[b + 2] = l
        tgt[b + 3] = w

func foot(side: int, f: float, u: float, l: float, w: float = 1.0, pitch: float = 0.0, planted: bool = false) -> void:
        plant_f[side] = planted
        var b := CH_LEG + side * 5
        tgt[b] = f
        tgt[b + 1] = u
        tgt[b + 2] = l
        tgt[b + 3] = w
        tgt[b + 4] = pitch

# A world position as (forward, up, left) from the ground under the character, for hand and foot targets.
func to_frame(world: Vector3) -> Vector3:
        var d := world - _root.global_position
        return Vector3(d.dot(_fw), d.y, d.dot(_lw))

# Jump the springs to the targets (a new character, a replay seek).
func snap() -> void:
        for c in CHANNELS:
                cur[c] = tgt[c]
                vel[c] = 0.0

func _spring(dt: float) -> void:
        if dt <= 0.0:
                return
        for c in CHANNELS:
                var w: float = omega[c]
                var x: float = cur[c] - tgt[c]
                var v: float = vel[c]
                var e := exp(-w * dt)
                var tmp := (v + w * x) * dt
                cur[c] = tgt[c] + (x + tmp) * e
                vel[c] = (v - w * tmp) * e

# The body frame for this frame (needed before solve() by callers that read it, e.g. the ragdoll).
func set_frame(face_dir: Vector2) -> void:
        face = face_dir
        _g = _root.global_position
        _fw = Vector3(face.x, 0.0, -face.y)
        _lw = Vector3(-face.y, 0.0, -face.x)

# ---- the solve ----------------------------------------------------------------------------------------------
# velocity / face_dir: rig space. `ext_core`: a LocomotionCore stepped by the simulation (or null: the
# component's own core is stepped here). `back`: seconds to look back when the sim ticked after the frame.
func solve(dt: float, velocity: Vector2, face_dir: Vector2, ext_core, back: float, detail: int) -> void:
        if not ready_ok:
                return
        face = face_dir
        _g = _root.global_position
        _fw = Vector3(face.x, 0.0, -face.y)
        _lw = Vector3(-face.y, 0.0, -face.x)
        var c = ext_core
        if c == null:
                c = loco.core
                c.step(dt, Vector2(_g.x, -_g.z), velocity, face)
                back = 0.0
        stand_h = loco.leg_metres + loco.ankle_metres
        _spring(dt)
        _to_rest()
        # 1. pelvis
        # ONE explicit local-space rotation compose. Godot 4.7 caches bone globals:
        # set_bone_pose_rotation does not refresh get_bone_global_pose until the skeleton
        # updates, so the old sequential _twist calls on the pelvis each composed on a
        # STALE global and overwrote each other — only the last write before the flush
        # landed (measured: a 0.6 rad yaw twist vanished when a later roll twist ran in
        # the same frame). The channels now compose on the bone's LOCAL pose, read fresh
        # (get_bone_pose_rotation is not cached), and land as one write in the same
        # order the _twist sequence intended: yaw, pitch, roll.
        # The yaw carries the pelvis-open: the view-only compensation that opens the
        # pelvis toward an authored strike yaw (see _solve_kick_open).
        _kick_open = _solve_kick_open(c, dt, back, cur[CH_YAW])
        var pq: Quaternion = _skel.get_bone_pose_rotation(_pelvis)          # rest, after _to_rest
        pq = Quaternion(_pelvis_yaw_axis, cur[CH_YAW] + c.pelvis_yaw + _kick_open) * pq
        pq = Quaternion(_pelvis_pitch_axis, -cur[CH_PITCH]) * pq
        _o_phase(c, dt)
        pq = Quaternion(_pelvis_roll_axis, -cur[CH_ROLL] - _o_pelvis_roll) * pq
        _skel.set_bone_pose_rotation(_pelvis, pq)
        # What the renderer will draw: the pelvis's total anatomical yaw this frame. The
        # headless audit reads this (the bone-global cache cannot read the pelvis back
        # inside the same frame — see the Phase 4 report).
        _last_pelvis_yaw = cur[CH_YAW] + c.pelvis_yaw + _kick_open
        var extra := _fw * cur[CH_FWD] + Vector3.UP * cur[CH_LIFT] + _lw * cur[CH_SIDE]
        loco._pelvis_position(c, 1.0, extra)
        # 2. trunk (the core's lean, then the action's bend on top; the body's own pitch is not doubled)
        # The spine starts from rest (upright, level with the pelvis), so the core's lean is applied as is.
        _twist(_spine1, Vector3(0, 0, 1), -c.lean_fwd * 0.5)
        _twist(_spine2, Vector3(0, 0, 1), -c.lean_fwd * 0.5)
        _twist(_spine1, Vector3(1, 0, 0), -c.lean_side * 0.5)
        _twist(_spine2, Vector3(1, 0, 0), -c.lean_side * 0.5)
        # Distribute chest counter-rotation across both spine joints.
        _twist(_spine1, Vector3.UP, -c.pelvis_yaw * loco.chest_counter * 0.55)
        _twist(_spine2, Vector3.UP, -c.pelvis_yaw * loco.chest_counter * 0.45)
        var sp := cur[CH_SPITCH]
        var sr := cur[CH_SROLL]
        var sy := cur[CH_SYAW]
        var hp := cur[CH_HPITCH]
        var hy := cur[CH_HYAW]
        if limit_joints:
                # The anatomical limit is on the TOTAL bend of this trunk: the gait's
                # lean and the action's bend share ONE spine, so clamp the sum. The
                # lean terms are then removed again, so only the action part shrinks.
                sp = clampf(c.lean_fwd + sp, spine_pitch_lim.x, spine_pitch_lim.y) - c.lean_fwd
                sr = clampf(-c.lean_side + sr, -spine_roll_lim, spine_roll_lim) + c.lean_side
                var chest: float = -c.pelvis_yaw * loco.chest_counter
                sy = clampf(chest + sy, -spine_yaw_lim, spine_yaw_lim) - chest
                hp = clampf(hp, head_pitch_lim.x, head_pitch_lim.y)
                hy = clampf(hy, -head_yaw_lim, head_yaw_lim)
        _twist(_spine1, Vector3(0, 0, 1), -sp * 0.45)
        _twist(_spine2, Vector3(0, 0, 1), -sp * 0.55)
        _twist(_spine1, Vector3(1, 0, 0), -sr * 0.5)
        _twist(_spine2, Vector3(1, 0, 0), -sr * 0.5)
        _twist(_spine1, Vector3.UP, sy * 0.5)
        _twist(_spine2, Vector3.UP, sy * 0.5)
        _twist(_neck, Vector3(0, 0, 1), -hp * 0.5)
        _twist(_head, Vector3(0, 0, 1), -hp * 0.5)
        _twist(_head, Vector3.UP, hy)
        _organic(c, dt)
        _keep_trunk_above_ground()
        # 3. arms
        for i in 2:
                _arm(c, i, dt)
        # 4. legs
        for i in 2:
                _leg(c, i, back)

# The captured clips own the legs and trunk, but their retargeted arms hang limp across the belly. This puts
# the gait's arms back on top of the clip pose: the arm bones go to rest and _arm swings them against the
# clip's own legs (swing[i] is the arm swing of arm i, from the opposite foot's reach).
func solve_arms_only(dt: float, face_dir: Vector2, c, swing: Array, elbow: float) -> void:
        if not ready_ok or c == null:
                return
        face = face_dir
        _g = _root.global_position
        _fw = Vector3(face.x, 0.0, -face.y)
        _lw = Vector3(-face.y, 0.0, -face.x)
        var saved := [float(c.arm_swing[0]), float(c.arm_swing[1])]
        var saved_elbow: float = c.elbow
        c.elbow = elbow
        for i in 2:
                c.arm_swing[i] = float(swing[i])
                for b in [_clav[i], _uarm[i], _farm[i], _hand[i]]:
                        _skel.set_bone_pose_rotation(b, _skel.get_bone_rest(b).basis.get_rotation_quaternion())
                var bb := CH_ARM + i * 4
                cur[bb + 3] = 0.0
                tgt[bb + 3] = 0.0
                _arm(c, i, dt)
        c.arm_swing[0] = saved[0]
        c.arm_swing[1] = saved[1]
        c.elbow = saved_elbow

func _to_rest() -> void:
        for k in _bones.size():
                _skel.set_bone_pose_rotation(_bones[k], _rest_q[k])
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_rest(_pelvis).origin)

# The pelvis's total anatomical yaw written this frame (the sum the renderer draws).
func pelvis_yaw_now() -> float:
        return _last_pelvis_yaw

# The authored strike yaws (inside/outside of the boot, locomotion_core.gd inside_yaw /
# outside_yaw) sit wider than even a flexed kicking hip: the strike geometry — and with it
# the ball flight — is solved against them, so the boot must keep its yaw. The pelvis
# OPENS toward the striking boot until the boot-vs-pelvis composite sits inside the
# functional kick budget (kick_er / kick_ir + the ankle's transverse play). This is a real
# passer's pelvic swing, it is VIEW-ONLY (the simulation's foot, its strike sphere and the
# ball impulse are untouched), and it covers every core-driven strike: passes, shots,
# crosses and dribbling touches, through the follow-through swing. A capped residual over
# budget is accepted rather than detaching the boot from the ball.
func _solve_kick_open(c, dt: float, back: float, body_yaw: float) -> float:
        if not limit_joints or c == null or loco == null or loco.kick_er <= 0.0 or dt <= 0.0:
                return _kick_open
        var target := 0.0
        for i in 2:
                loco.foot_world(c, i, back)
                # The kick foot's open aims at the FINAL strike yaw (the core's raw
                # authored yaw, not the view-side wind-up ramp), so the pelvis opens
                # during the wind-up the way a real passer opens his hips — and is
                # already there when the ramped boot reaches the strike yaw at contact.
                var yaw_use: float = c.s_yaw if loco.fw_kick else loco.fw_yaw
                # Left-positive yaw from the pelvis without the open (body heading + the
                # pose's pelvis yaw + the gait core's pelvis counter-twist) to this boot's
                # drawn yaw — the same quantity the leg solver and the audit measure.
                var d := wrapf(yaw_use - (face.angle() + body_yaw + c.pelvis_yaw), -PI, PI)
                var s := 1.0 if i == 0 else -1.0
                var ext := d * s                       # + = external on this foot's own side
                var budget: float = (loco.kick_er + loco.ankle_twist) if ext >= 0.0 \
                                else (loco.kick_ir + loco.ankle_twist)
                if absf(ext) <= budget:
                        continue
                var o: float = signf(d) * clampf(absf(d) - budget, 0.0, KICK_OPEN_MAX)
                if absf(o) > absf(target):
                        target = o
        return lerpf(_kick_open, target, 1.0 - exp(-dt / KICK_OPEN_RESPONSE))

func _leg(c, i: int, back: float) -> void:
        loco.foot_world(c, i, back)
        var b := CH_LEG + i * 5
        var w := clampf(cur[b + 3], 0.0, 1.0)
        if w < 0.004:
                _held_f[i] = false
                loco._leg_to(i, loco.fw_ankle, loco.fw_yaw, loco.fw_pitch, 1.0)
                return
        # typed: loco is untyped, so loco.ankle_metres breaks := inference
        var want: Vector3 = _g + _fw * cur[b] + Vector3.UP * (cur[b + 1] + loco.ankle_metres) + _lw * cur[b + 2]
        if plant_f[i]:
                # A planted boot stays where it was put down while the body moves over it.
                if not _held_f[i]:
                        _held_f[i] = true
                        _anchor_f[i] = want
                want = _anchor_f[i]
        else:
                _held_f[i] = false
        var ankle: Vector3 = loco.fw_ankle.lerp(want, w)
        loco._leg_to(i, ankle, loco.fw_yaw, lerpf(loco.fw_pitch, cur[b + 4], w), 1.0)

# Exact critically-damped second-order response. The forearm uses a lower natural
# frequency than the upper arm, so elbow motion trails the shoulder instead of
# being a second copy of the same rotation.
static func _critical_spring(value: float, velocity: float, target: float, omega_value: float, dt: float) -> Vector2:
        var error := value - target
        var decay := exp(-omega_value * dt)
        var term := (velocity + omega_value * error) * dt
        return Vector2(
                target + (error + term) * decay,
                (velocity - omega_value * term) * decay
        )

func _arm(c, i: int, dt: float) -> void:
        var inv := _skel.global_transform.affine_inverse()
        var upm := inv.basis.y.length()
        var s := _skel.get_bone_global_pose(_uarm[i]).origin
        var sgn := -1.0 if i == 0 else 1.0                         # skeleton +Z is the right
        # Default: the gait core's swing and elbow, as a hand position in the sagittal plane.
        var th_target: float = c.arm_swing[i]
        var a_fwd: float = clampf(c.accel.dot(c.fwd), -9.0, 9.0)
        var a_side: float = clampf(c.accel.dot(Vector2(-c.fwd.y, c.fwd.x)), -9.0, 9.0)
        var turn_load: float = clampf(c.yaw_rate * c.speed, -10.0, 10.0)
        # The upper arm follows the gait first. The forearm follows later, so
        # the elbow opens/closes naturally instead of the whole arm rotating as one rod.
        var th2_target: float = th_target + c.elbow + clampf(a_fwd * 0.012, -0.10, 0.10)
        if not _arm_phase_ready[i] or dt <= 0.0 or dt > 0.20:
                _arm_upper_phase[i] = th_target
                _arm_fore_phase[i] = th2_target
                _arm_upper_velocity[i] = 0.0
                _arm_fore_velocity[i] = 0.0
                _arm_phase_ready[i] = true
        else:
                var upper_state := _critical_spring(_arm_upper_phase[i], _arm_upper_velocity[i], th_target, ARM_UPPER_OMEGA, dt)
                var fore_state := _critical_spring(_arm_fore_phase[i], _arm_fore_velocity[i], th2_target, ARM_FOREARM_OMEGA, dt)
                _arm_upper_phase[i] = upper_state.x
                _arm_upper_velocity[i] = upper_state.y
                _arm_fore_phase[i] = fore_state.x
                _arm_fore_velocity[i] = fore_state.y
        var th: float = _arm_upper_phase[i]
        var th2: float = _arm_fore_phase[i]
        # The clavicle carries a small part of the arm swing. Without this,
        # the upper arm pivots too much from a fixed shoulder like a rigid mannequin.
        _twist(_clav[i], Vector3(0, 0, 1), th * 0.18)
        _twist(_clav[i], Vector3(1, 0, 0), -a_side * 0.006)
        s = _skel.get_bone_global_pose(_uarm[i]).origin
        var a: float = _len_u[i]
        var b: float = _len_f[i]
        var hang := s + Vector3(
                sin(th) * a + sin(th2) * b - clampf(a_fwd * 0.010, -0.09, 0.09) * upm,
                -cos(th) * a - cos(th2) * b - clampf(c.pelvis_vy * 0.012, -0.025, 0.025) * upm,
                sgn * (0.045 + 0.008 * smoothstep(1.0, 6.0, c.speed) + clampf(absf(turn_load) * 0.004, 0.0, 0.05)) * upm
                        - clampf(a_side * 0.006, -0.055, 0.055) * upm
        )
        var goal := hang
        var bb := CH_ARM + i * 4
        var w := clampf(cur[bb + 3], 0.0, 1.0)
        # The elbow plane follows the arm's gait phase instead of pointing to one
        # fixed spot. The elbow trails the upper arm on the forward swing, opens
        # slightly with speed, and moves outward under turning load.
        var run_blend := smoothstep(1.0, 6.0, c.speed)
        var pole := Vector3(
                -0.34 - 0.18 * sin(th) - clampf(a_fwd * 0.008, -0.06, 0.06),
                -0.22 - 0.06 * run_blend + 0.04 * cos(th2 - th),
                sgn * (0.16 + 0.02 * run_blend + clampf(absf(turn_load) * 0.004, 0.0, 0.04))
                        - clampf(a_side * 0.008, -0.06, 0.06)
        )
        if w > 0.004:
                var world := _g + _fw * cur[bb] + Vector3.UP * cur[bb + 1] + _lw * cur[bb + 2]
                if plant_h[i]:
                        if not _held_h[i]:
                                _held_h[i] = true
                                _anchor_h[i] = world
                        world = _anchor_h[i]
                else:
                        _held_h[i] = false
                var wl := world
                wl.y = maxf(wl.y, _g.y + ground_clearance)        # a hand does not go into the grass
                goal = hang.lerp(inv * wl, w)
                # Hands above the shoulders lift the collar bones with them.
                var up := clampf((goal.y - s.y) / (a + b), -0.2, 1.0)
                if up > 0.3:
                        _twist(_clav[i], Vector3(1, 0, 0), -sgn * (up - 0.3) * 0.45)
                        s = _skel.get_bone_global_pose(_uarm[i]).origin
        if w <= 0.004:
                _held_h[i] = false
        if limit_joints:
                goal = _limit_arm(i, s, goal, upm, sgn)
        # A raised hand changes how the elbow hangs: reaching up, the elbow sits under
        # the shoulder in the elevation plane; the gait's backward trail (right for a
        # hanging arm) pushes it ~100 deg behind the body and reads as a chicken wing.
        var raise_w := clampf((goal.y - s.y) / maxf(0.01, a + b), 0.0, 1.0)
        if raise_w > 0.0:
                pole.x *= 1.0 - 0.78 * raise_w
        _arm_to(i, s, goal, pole, a, b)
        # The hand is a separate joint: let it trail the forearm slightly instead
        # of leaving the palm locked to the forearm's rest orientation.
        var wrist_follow := clampf((th2 - th) * 0.16 - a_fwd * 0.002, -0.12, 0.12)
        _twist(_hand[i], Vector3(0, 0, 1), wrist_follow)

# Keeps the hand where an arm can put it: not far behind the body, not far across the chest.
func _limit_arm(i: int, s: Vector3, goal: Vector3, upm: float, sgn: float) -> Vector3:
        var rel := goal - s
        var span := rel.length()
        if span < 0.0001:
                return goal
        var back_max := -sin(arm_back) * span
        if rel.x < back_max:
                rel.x = back_max
        var centre_z := _skel.get_bone_global_pose(_spine2).origin.z
        var min_z := centre_z - sgn * arm_cross * upm           # the midline, a hand's breadth past it
        var z := s.z + rel.z
        if sgn > 0.0:
                z = maxf(z, min_z)
        else:
                z = minf(z, min_z)
        rel.z = z - s.z
        return s + rel

func _arm_to(i: int, s: Vector3, target: Vector3, pole: Vector3, a: float, b: float) -> void:
        var to := target - s
        var dist := to.length()
        if dist < 0.0001:
                return
        var dir := to / dist
        var reach := clampf(dist, maxf(absf(a - b) + a * 0.02, sqrt(a * a + b * b - 2.0 * a * b * cos(elbow_min))) if limit_joints else absf(a - b) + a * 0.02, (a + b) * 0.99)
        var ang := acos(clampf((a * a + reach * reach - b * b) / (2.0 * a * reach), -1.0, 1.0))
        var perp := pole - dir * pole.dot(dir)
        perp = perp.normalized() if perp.length_squared() > 0.000001 else Vector3(0, -1, 0)
        var elbow := s + dir * (a * cos(ang)) + perp * (a * sin(ang))
        var wrist := s + dir * reach
        apply_arm(i, s, elbow, wrist, dir.cross(perp).normalized())

# Writes an arm from joint positions (skeleton space), hinged about the elbow's flexion axis.
func apply_arm(i: int, s: Vector3, elbow: Vector3, wrist: Vector3, hinge: Vector3) -> void:
        var a: float = _len_u[i]
        var b_u := Loco._frame((elbow - s) / a, hinge.normalized()) * _frame_u[i]
        var hinge_n := hinge.normalized()
        var b_f := Loco._frame((wrist - elbow).normalized(), hinge_n) * _frame_f[i] * Basis(_axis_f[i], FOREARM_ROLL * (1.0 if i == 0 else -1.0))
        var parent := _skel.get_bone_parent(_uarm[i])
        var parent_basis := _skel.get_bone_global_pose(parent).basis
        _skel.set_bone_pose_rotation(_uarm[i], (parent_basis.inverse() * b_u).orthonormalized().get_rotation_quaternion())
        _skel.set_bone_pose_rotation(_farm[i], (b_u.inverse() * b_f).orthonormalized().get_rotation_quaternion())

# Rotates a bone about a skeleton-space axis (X forward, Y up, Z right).
func _twist(bone: int, axis: Vector3, angle: float) -> void:
        if absf(angle) < 0.0004:
                return
        var own := _skel.get_bone_global_pose(bone).basis
        var pid := _skel.get_bone_parent(bone)
        var parent := _skel.get_bone_global_pose(pid).basis if pid >= 0 else Basis.IDENTITY
        _skel.set_bone_pose_rotation(bone, (parent.inverse() * (Basis(axis, angle) * own)).orthonormalized().get_rotation_quaternion())

# The pelvis, hips, chest, shoulders and head may not sink into the grass: if a pose puts one below its
# clearance, the whole body is lifted by the worst case (the limbs are solved afterwards from the new pelvis).
func _keep_trunk_above_ground() -> void:
        # Only the pelvis is allowed to drive a whole-body ground correction.
        # Using the animated spine, head, arms or thighs here made their normal
        # stride/action motion move the pelvis vertically every frame. That hard
        # max() correction showed up as the entire upper body popping up/down.
        var pelvis_world: Vector3 = _skel.global_transform * _skel.get_bone_global_pose(_pelvis).origin
        var correction := 0.10 - (pelvis_world.y - _g.y)
        if correction <= 0.004:
                return
        var inv := _skel.global_transform.affine_inverse()
        var parent := _skel.get_bone_parent(_pelvis)
        var pb := _skel.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_pose_position(_pelvis) + pb.inverse() * (inv.basis * Vector3(0.0, correction, 0.0)))


# ---- the organic layer ---------------------------------------------------------------------------------------
# What makes a body look like flesh on a frame rather than a stack of rigid parts, added on top of whatever the
# action asked for. Every term is driven by the gait core or by the body's own motion:
#  - the pelvis drops on the side of the swinging leg and the spine leans back over the standing leg
#  - the head stays level against all of that
#  - the trunk and the head are soft masses on springs, kicked by the vertical deceleration of each footfall,
#    so every step shakes the chest and nods the head a little (more at pace)
#  - the chest and shoulders rise and fall with breathing, quicker the harder the player runs
#  - standing still, the weight moves slowly from one leg to the other
var _o_pelvis_roll := 0.0
var _o_tilt := 0.0                    # smoothed: +1 left leg swinging, -1 right leg swinging
var _o_chest := Vector2.ZERO          # pitch of the chest on its spring: [value, velocity]
var _o_head := Vector2.ZERO
var _o_side := Vector2.ZERO           # chest roll lagging the sideways acceleration
var _o_prev_vy := 0.0
var _o_clock := 0.0
var _o_breath := 0.0                 # seeded per body in setup(), never the unseeded global randf()
var _o_shift := 0.0

func _o_swing(c, i: int) -> float:
        if c.swinging[i] == 0:
                return 0.0
        return sin(PI * clampf(c.swing_t[i] / maxf(0.01, c.swing_T[i]), 0.0, 1.0))

func _o_phase(c, dt: float) -> void:
        var sp := smoothstep(0.3, 6.5, c.speed)
        var target := _o_swing(c, 0) - _o_swing(c, 1)
        if c.kick_foot >= 0 and not c.kick_done:
                target = 0.0
        _o_tilt = lerpf(_o_tilt, target, 1.0 - exp(-dt / 0.04)) if dt > 0.0 else target
        # A still player shifts weight slowly: the same hip drop, at a lazy rhythm.
        var idle := 1.0 - smoothstep(0.2, 1.2, c.speed)
        var weight_shift := sin(_o_clock * 0.55 + _o_shift) * 0.035 * idle
        _o_pelvis_roll = 0.075 * sp * _o_tilt + weight_shift

static func _o_spring(s: Vector2, target: float, k: float, d: float, force: float, dt: float) -> Vector2:
        var left := minf(dt, 0.1)
        while left > 0.0001:
                var h := minf(left, 1.0 / 120.0)
                left -= h
                s.y += ((target - s.x) * k - s.y * d + force) * h
                s.x += s.y * h
        return s

func _organic(c, dt: float) -> void:
        if dt <= 0.0:
                return
        _o_clock += dt
        var sp := smoothstep(0.3, 6.5, c.speed)
        var ay: float = clampf((c.pelvis_vy - _o_prev_vy) / dt, -30.0, 30.0)
        _o_prev_vy = c.pelvis_vy
        var a_side: float = clampf(c.accel.dot(Vector2(-c.fwd.y, c.fwd.x)), -8.0, 8.0)
        # Footfall impacts: a soft chest, and a head that lags behind it.
        _o_chest = _o_spring(_o_chest, 0.0, 75.0, 7.5, 0.07 * ay, dt)
        _o_head = _o_spring(_o_head, 0.0, 45.0, 5.0, 0.10 * ay, dt)
        _o_side = _o_spring(_o_side, 0.0, 55.0, 6.0, -0.035 * a_side, dt)
        var tilt := _o_tilt * sp
        # Spine back over the standing leg, shoulders level, head level.
        var spine_roll := -0.05 * tilt - _o_side.x * 0.5
        _twist(_spine1, Vector3(1, 0, 0), -spine_roll)
        _twist(_spine2, Vector3(1, 0, 0), -spine_roll)
        _twist(_head, Vector3(1, 0, 0), 0.03 * tilt + 0.0 * _o_side.x)
        # Soft chest: pitch kicked by each footfall; the head follows with a lag and keeps the eyes level.
        var chest_nod := clampf(_o_chest.x, -0.065, 0.065)
        _twist(_spine2, Vector3(0, 0, 1), -chest_nod)
        _twist(_head, Vector3(0, 0, 1), (clampf(_o_head.x, -0.08, 0.08) - 0.6 * chest_nod) * -1.0)
        # Breathing.
        var rate := 1.3 + 2.4 * sp
        var breath := sin(_o_clock * rate + _o_breath)
        _twist(_spine2, Vector3(0, 0, 1), -breath * (0.010 + 0.016 * sp))
        for i in 2:
                _twist(_clav[i], Vector3(1, 0, 0), (-1.0 if i == 0 else 1.0) * (breath * 0.012 + clampf(_o_chest.x, -0.1, 0.1) * 0.5))
