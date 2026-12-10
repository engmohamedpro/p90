# RagdollBody: a real articulated rigid-body fall, used only for falling over (tackled, tripped, injured).
#
# 15 point masses (pelvis, chest, head, shoulders, elbows, wrists, hips, knees, ankles) joined by the
# character's own bone lengths, integrated with position-based dynamics (Verlet): gravity, air drag, a
# ground plane with restitution and friction, and distance links that give the torso its stiffness and
# stop knees and elbows folding the wrong way. It runs in the character's root frame (the simulation
# keeps moving the root, so a slide that the simulation decelerates carries the body with it).
#
# Why not PhysicalBone3D: these skeletons are scaled by 0.01 (physics bodies under a scaled skeleton
# are unreliable), the match has no collision world to put a ground in, and a Godot physics body per
# player would have to be kept in lock step with a deterministic simulation. This keeps the same
# idea (bodies, joints, gravity, ground contact) in about 200 lines, with a fixed cost per frame.
#
# While `active`, apply() writes the pose onto the skeleton. When the fall ends, PoseRig's get-up takes
# over: capture() keeps the last pose so the view can cross-fade from it.
extends RefCounted

const PEL := 0
const CHE := 1
const HED := 2
const SHL := 3
const SHR := 4
const ELL := 5
const ELR := 6
const WRL := 7
const WRR := 8
const HPL := 9
const HPR := 10
const KNL := 11
const KNR := 12
const ANL := 13
const ANR := 14
const N := 15

var active := false
var gravity := 9.81
var drag := 0.4
var restitution := 0.18
var friction := 0.55
var iterations := 5
var settled := 0.0                         # seconds the body has been (almost) at rest

var _skel: Skeleton3D
var _root: Node3D
var _rig
var _x := PackedVector3Array()             # positions, root frame: x = forward, y = up, z = left (metres)
var _o := PackedVector3Array()             # previous positions
var _r := PackedFloat32Array()             # radius of each point
var _link_a := PackedInt32Array()
var _link_b := PackedInt32Array()
var _link_len := PackedFloat32Array()
var _link_min := PackedFloat32Array()      # fraction of the rest length below which it may not shrink (0 = rope-like only)
var _link_k := PackedFloat32Array()
var _sep_a := PackedInt32Array()           # pairs that may not come closer than _sep_d (no self-intersection)
var _sep_b := PackedInt32Array()
var _sep_d := PackedFloat32Array()
var _acc := 0.0
var _bone := {}
var saved_q: Array[Quaternion] = []
var saved_pelvis := Vector3.ZERO

func setup(rig, skeleton: Skeleton3D, root: Node3D) -> void:
	_rig = rig
	_skel = skeleton
	_root = root
	_x.resize(N)
	_o.resize(N)
	_r.resize(N)
	for i in N:
		_r[i] = 0.06
	_r[HED] = 0.11
	_r[CHE] = 0.12
	_r[PEL] = 0.11
	_r[WRL] = 0.04
	_r[WRR] = 0.04
	_r[ANL] = 0.05
	_r[ANR] = 0.05

# Starts the fall from the pose the skeleton is in now. `v`: the player's velocity in the body frame
# (forward, up, left) m/s; `push`: an extra shove on the upper body, e.g. from a tackle; `forward`: which
# way he topples.
func start(v: Vector3, push: Vector3, forward: bool) -> void:
	_read_pose()
	_build_links()
	var topple := 1.0 if forward else -1.0
	for i in N:
		var h := clampf(_x[i].y / 1.7, 0.0, 1.0)             # higher points move more: he tips over his feet
		var dv := Vector3(v.x * 0.6 + push.x + topple * 2.2 * h * h, 0.0, v.z * 0.6 + push.z)
		if i >= HPL:
			dv *= 0.35
		_o[i] = _x[i] - dv / 60.0
	active = true
	settled = 0.0
	_acc = 0.0

func _joint(name: String) -> Vector3:
	var id := _skel.find_bone(name)
	return _skel.global_transform * _skel.get_bone_global_pose(id).origin

func _to_body(world: Vector3) -> Vector3:
	var d := world - _root.global_position
	return Vector3(d.dot(_rig._fw), d.y, d.dot(_rig._lw))

func _read_pose() -> void:
	var names := [
		"Bip01 Pelvis", "Bip01 Spine2", "Bip01 Head", "Bip01 L UpperArm", "Bip01 R UpperArm", "Bip01 L Forearm", "Bip01 R Forearm",
		"Bip01 L Hand", "Bip01 R Hand", "Bip01 L Thigh", "Bip01 R Thigh", "Bip01 L Calf", "Bip01 R Calf", "Bip01 L Foot", "Bip01 R Foot"]
	for i in N:
		_x[i] = _to_body(_joint(names[i]))
		_o[i] = _x[i]

func _build_links() -> void:
	_link_a.clear()
	_link_b.clear()
	_link_len.clear()
	_link_min.clear()
	_link_k.clear()
	# Bones: rigid.
	for pair in [[PEL, CHE], [CHE, HED], [CHE, SHL], [CHE, SHR], [SHL, ELL], [SHR, ELR], [ELL, WRL], [ELR, WRR],
			[PEL, HPL], [PEL, HPR], [HPL, KNL], [HPR, KNR], [KNL, ANL], [KNR, ANR]]:
		_link(pair[0], pair[1], _x[pair[0]].distance_to(_x[pair[1]]), 1.0, false)
	# Torso bracing: shoulders and hips stay a body width apart, the chest does not fold into the pelvis.
	for pair in [[SHL, SHR], [HPL, HPR], [PEL, SHL], [PEL, SHR], [CHE, HPL], [CHE, HPR], [HED, SHL], [HED, SHR], [HPL, SHR], [HPR, SHL]]:
		_link(pair[0], pair[1], _x[pair[0]].distance_to(_x[pair[1]]), 0.85, false)
	# Joint limits as rods over two bones: a knee or elbow cannot fold shut nor hyperextend.
	_link(HPL, ANL, _x[HPL].distance_to(_x[KNL]) + _x[KNL].distance_to(_x[ANL]), 0.40, true)
	_link(HPR, ANR, _x[HPR].distance_to(_x[KNR]) + _x[KNR].distance_to(_x[ANR]), 0.40, true)
	_link(SHL, WRL, _x[SHL].distance_to(_x[ELL]) + _x[ELL].distance_to(_x[WRL]), 0.30, true)
	_link(SHR, WRR, _x[SHR].distance_to(_x[ELR]) + _x[ELR].distance_to(_x[WRR]), 0.30, true)
	_sep_a.clear()
	_sep_b.clear()
	_sep_d.clear()
	for sp in [[WRL, PEL, 0.14], [WRR, PEL, 0.14], [WRL, CHE, 0.14], [WRR, CHE, 0.14], [ELL, CHE, 0.13], [ELR, CHE, 0.13], [ELL, PEL, 0.13], [ELR, PEL, 0.13],
			[WRL, HED, 0.15], [WRR, HED, 0.15], [WRL, WRR, 0.08], [ANL, KNR, 0.12], [ANR, KNL, 0.12], [WRL, HPL, 0.12], [WRR, HPR, 0.12], [WRL, HPR, 0.12], [WRR, HPL, 0.12],
			[KNL, KNR, 0.14], [ANL, ANR, 0.12]]:
		_sep_a.append(sp[0])
		_sep_b.append(sp[1])
		_sep_d.append(sp[2])
	# Legs cannot pass through each other.
	_link(KNL, KNR, 0.25, 0.4, false)
	_link(ANL, ANR, 0.20, 0.4, false)

# `rest` = the length; `min_frac` = shortest allowed as a fraction of it; `rod` = the pair may not be
# farther apart than `rest` either (bones and joint limits). A non-rod with min_frac < 1 is a strut / brace.
func _link(a: int, b: int, rest: float, min_frac: float, rod: bool) -> void:
	_link_a.append(a)
	_link_b.append(b)
	_link_len.append(rest)
	_link_min.append(min_frac)
	_link_k.append(1.0 if rod else 0.0)

func step(dt: float) -> void:
	if not active:
		return
	_acc += minf(dt, 0.1)
	var h := 1.0 / 90.0
	var energy := 0.0
	while _acc >= h:
		_acc -= h
		energy = _integrate(h)
	if energy < 0.05:
		settled += dt
	else:
		settled = 0.0

func _integrate(h: float) -> float:
	var damp := exp(-drag * h)
	var v_in := PackedFloat32Array()
	v_in.resize(N)
	for i in N:
		var v := (_x[i] - _o[i]) * damp
		_o[i] = _x[i]
		_x[i] += v + Vector3(0.0, -gravity * h * h, 0.0)
		v_in[i] = _x[i].y - _o[i].y
	var touched := PackedByteArray()
	touched.resize(N)
	for it in iterations:
		for l in _link_a.size():
			var a := _link_a[l]
			var b := _link_b[l]
			var rest := _link_len[l]
			var d := _x[b] - _x[a]
			var dist := maxf(0.0001, d.length())
			var target := dist
			if _link_k[l] > 0.5:
				target = clampf(dist, rest * _link_min[l], rest)           # a rod: bounded both ways
			elif _link_min[l] >= 0.999:
				target = rest
			else:
				target = clampf(dist, rest * _link_min[l], rest * 1.15)     # a brace: bounded band
			var corr := (dist - target) / dist * 0.5
			_x[a] += d * corr
			_x[b] -= d * corr
		for q in _sep_a.size():
			var d2 := _x[_sep_b[q]] - _x[_sep_a[q]]
			var l2 := maxf(0.0001, d2.length())
			if l2 < _sep_d[q]:
				var push := d2 / l2 * (_sep_d[q] - l2) * 0.5
				_x[_sep_a[q]] -= push
				_x[_sep_b[q]] += push
		for i in N:
			var floor_y := _r[i] * 0.6
			if _x[i].y < floor_y:
				_x[i] = Vector3(_x[i].x, floor_y, _x[i].z)
				touched[i] = 1
	var moving := 0.0
	for i in N:
		if touched[i] == 1:
			# Bounce and friction, once per step: the vertical velocity is reflected and scaled, the
			# sideways velocity loses a share to the ground.
			_o[i] = Vector3(lerpf(_o[i].x, _x[i].x, friction), _x[i].y + minf(0.0, v_in[i]) * restitution, lerpf(_o[i].z, _x[i].z, friction))
		moving += (_x[i] - _o[i]).length()
	return moving / h / N

# ---- the skeleton ----------------------------------------------------------------------------------------------
func apply() -> void:
	if not active:
		return
	var rig = _rig
	var inv := _skel.global_transform.affine_inverse()
	var g := _root.global_position
	var fw: Vector3 = rig._fw
	var lw: Vector3 = rig._lw
	# Body frame -> skeleton space.
	var p := PackedVector3Array()
	p.resize(N)
	for i in N:
		var w := g + fw * _x[i].x + Vector3.UP * _x[i].y + lw * _x[i].z
		p[i] = inv * w
	rig._to_rest()
	# Pelvis and torso frames from the points: x = forward, y = up, z = right (skeleton convention).
	var up_t: Vector3 = (p[CHE] - p[PEL]).normalized()
	var right_h: Vector3 = (p[HPR] - p[HPL]).normalized()
	var right_s: Vector3 = (p[SHR] - p[SHL]).normalized()
	var pel_basis := _basis(up_t, right_h)
	_set_global_rotation(rig._pelvis, pel_basis)
	var pelvis_origin: Vector3 = _skel.get_bone_global_pose(rig._pelvis).origin
	var hip_mid: Vector3 = (_skel.get_bone_global_pose(rig.loco._thigh[0]).origin + _skel.get_bone_global_pose(rig.loco._thigh[1]).origin) * 0.5
	var want_mid: Vector3 = (p[HPL] + p[HPR]) * 0.5
	var parent := _skel.get_bone_parent(rig._pelvis)
	var pb := _skel.get_bone_global_pose(parent).basis if parent >= 0 else Basis.IDENTITY
	_skel.set_bone_pose_position(rig._pelvis, _skel.get_bone_pose_position(rig._pelvis) + pb.inverse() * (want_mid - hip_mid))
	var che_basis := _basis(up_t, right_s)
	_set_global_rotation(rig._waist, pel_basis.slerp(che_basis, 0.34))
	_set_global_rotation(rig._spine1, pel_basis.slerp(che_basis, 0.67))
	_set_global_rotation(rig._spine2, che_basis)
	var head_up: Vector3 = (p[HED] - p[CHE]).normalized()
	var head_basis := _basis(head_up, right_s)
	_set_global_rotation(rig._neck, che_basis.slerp(head_basis, 0.5))
	_set_global_rotation(rig._head, head_basis)
	# Limbs from joint positions. Elbows and knees bend about the torso's sideways axis.
	var loco = rig.loco
	for i in 2:
		var hip := _skel.get_bone_global_pose(loco._thigh[i]).origin
		var knee: Vector3 = hip + (p[KNL + i] - p[HPL + i]).normalized() * loco._len_a
		var ankle: Vector3 = knee + (p[ANL + i] - p[KNL + i]).normalized() * loco._len_b
		var foot_basis := Basis.IDENTITY
		loco.apply_leg(i, hip, knee, ankle, right_h, foot_basis, 1.0)
		_skel.set_bone_pose_rotation(loco._foot[i], _skel.get_bone_rest(loco._foot[i]).basis.get_rotation_quaternion())
	for i in 2:
		var s := _skel.get_bone_global_pose(rig._uarm[i]).origin
		var elbow: Vector3 = s + (p[ELL + i] - p[SHL + i]).normalized() * rig._len_u[i]
		var wrist: Vector3 = elbow + (p[WRL + i] - p[ELL + i]).normalized() * rig._len_f[i]
		var hinge := (wrist - elbow).normalized().cross((elbow - s).normalized())
		if hinge.length_squared() < 0.0004:
			hinge = -right_s
		rig.apply_arm(i, s, elbow, wrist, hinge)

# Basis with y along `up` and z as near to `right` as possible; x = forward.
func _basis(up: Vector3, right: Vector3) -> Basis:
	var y := up.normalized()
	var z := right - y * right.dot(y)
	z = z.normalized() if z.length_squared() > 0.000001 else Vector3(0, 0, 1)
	var x := y.cross(z)
	return Basis(x, y, z)

func _set_global_rotation(bone: int, b: Basis) -> void:
	var pid := _skel.get_bone_parent(bone)
	var parent := _skel.get_bone_global_pose(pid).basis if pid >= 0 else Basis.IDENTITY
	# The bone's rest orientation relative to the skeleton's axes is baked in its rest pose: keep it.
	var rest_global := _skel.get_bone_global_rest(bone).basis.orthonormalized()
	var global := b * rest_global
	_skel.set_bone_pose_rotation(bone, (parent.inverse() * global).orthonormalized().get_rotation_quaternion())

# The last pose, for the cross-fade into the get-up.
func capture() -> void:
	saved_q.clear()
	for id in _rig._bones:
		saved_q.append(_skel.get_bone_pose_rotation(id))
	saved_pelvis = _skel.get_bone_pose_position(_rig._pelvis)

func stop() -> void:
	active = false

# Pulls the controlled bones back towards the captured ragdoll pose: w = 1 is all ragdoll, 0 all rig.
func blend(w: float) -> void:
	if saved_q.is_empty() or w <= 0.002:
		return
	for i in saved_q.size():
		var id: int = _rig._bones[i]
		var cur := _skel.get_bone_pose_rotation(id)
		var tgt := saved_q[i]
		if cur.dot(tgt) < 0.0:
			tgt = -tgt
		_skel.set_bone_pose_rotation(id, cur.slerp(tgt, w))
	_skel.set_bone_pose_position(_rig._pelvis, _skel.get_bone_pose_position(_rig._pelvis).lerp(saved_pelvis, w))

# Which way the body lies, as a turn about the root's forward (+ = to the left): the head's direction from the
# pelvis. A get-up from the back starts with the head pointing the other way, so that half-turn is removed.
func lying_yaw(on_back: bool) -> float:
	var d := _x[HED] - _x[PEL]
	var ang := atan2(d.z, d.x)
	if on_back:
		ang = wrapf(ang - PI, -PI, PI)
	return ang
