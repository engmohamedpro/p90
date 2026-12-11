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

func setup(p_loco, skeleton: Skeleton3D, root: Node3D) -> bool:
        loco = p_loco
        _skel = skeleton
        _root = root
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
        tgt.resize(CHANNELS)
        cur.resize(CHANNELS)
        vel.resize(CHANNELS)
        omega.resize(CHANNELS)
        _set_stiffness()
        ready_ok = true
        return true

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
        _twist(_pelvis, Vector3.UP, cur[CH_YAW])
        _twist(_pelvis, Vector3(0, 0, 1), -cur[CH_PITCH])
        _twist(_pelvis, Vector3(1, 0, 0), -cur[CH_ROLL])
        var extra := _fw * cur[CH_FWD] + Vector3.UP * cur[CH_LIFT] + _lw * cur[CH_SIDE]
        loco._pelvis_pose(c, 1.0, extra)
        # 2. trunk (the core's lean, then the action's bend on top; the body's own pitch is not doubled)
        # The spine starts from rest (upright, level with the pelvis), so the core's lean is applied as is.
        _twist(_spine1, Vector3(0, 0, 1), -c.lean_fwd * 0.5)
        _twist(_spine2, Vector3(0, 0, 1), -c.lean_fwd * 0.5)
        _twist(_spine1, Vector3(1, 0, 0), -c.lean_side * 0.5)
        _twist(_spine2, Vector3(1, 0, 0), -c.lean_side * 0.5)
        _twist(_spine1, Vector3.UP, -c.pelvis_yaw * loco.chest_counter)
        var sp := cur[CH_SPITCH]
        var sr := cur[CH_SROLL]
        var sy := cur[CH_SYAW]
        var hp := cur[CH_HPITCH]
        var hy := cur[CH_HYAW]
        if limit_joints:
                sp = clampf(sp, spine_pitch_lim.x, spine_pitch_lim.y)
                sr = clampf(sr, -spine_roll_lim, spine_roll_lim)
                sy = clampf(sy, -spine_yaw_lim, spine_yaw_lim)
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
        _keep_trunk_above_ground()
        # 3. arms
        for i in 2:
                _arm(c, i)
        # 4. legs
        for i in 2:
                _leg(c, i, back)

func _to_rest() -> void:
        for k in _bones.size():
                _skel.set_bone_pose_rotation(_bones[k], _rest_q[k])
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_rest(_pelvis).origin)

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

func _arm(c, i: int) -> void:
        var inv := _skel.global_transform.affine_inverse()
        var upm := inv.basis.y.length()
        var s := _skel.get_bone_global_pose(_uarm[i]).origin
        var sgn := -1.0 if i == 0 else 1.0                         # skeleton +Z is the right
        # Default: the gait core's swing and elbow, as a hand position in the sagittal plane.
        var th: float = c.arm_swing[i]
        var th2: float = th + c.elbow
        var a: float = _len_u[i]
        var b: float = _len_f[i]
        var hang := s + Vector3(sin(th) * a + sin(th2) * b, -cos(th) * a - cos(th2) * b, sgn * 0.075 * upm)
        var goal := hang
        var bb := CH_ARM + i * 4
        var w := clampf(cur[bb + 3], 0.0, 1.0)
        var pole := Vector3(-0.5, -0.35, sgn * 0.75)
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
        _arm_to(i, s, goal, pole, a, b)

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
        var b_f := Loco._frame((wrist - elbow).normalized(), hinge_n) * _frame_f[i]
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
        var worst := 0.0
        var parts := [[_pelvis, 0.10], [_spine2, 0.12], [_head, 0.10], [_uarm[0], 0.06], [_uarm[1], 0.06], [loco._thigh[0], 0.08], [loco._thigh[1], 0.08]]
        for part in parts:
                var o: Vector3 = _skel.global_transform * _skel.get_bone_global_pose(part[0]).origin
                worst = maxf(worst, float(part[1]) - (o.y - _g.y))
        if worst <= 0.004:
                return
        var inv := _skel.global_transform.affine_inverse()
        var parent := _skel.get_bone_parent(_pelvis)
        var pb := _skel.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_pose_position(_pelvis) + pb.inverse() * (inv.basis * Vector3(0.0, worst, 0.0)))
