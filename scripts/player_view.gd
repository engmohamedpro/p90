# Presentation of one player. The simulation owns position, facing and actions;
# this node blends the animations, leans with acceleration, adds running cuts and
# stops, gives the body spring (trunk, arms and knees that yield, overshoot and
# settle), turns the head to the ball, and moves arms, hands or boots onto the
# ball or an opponent with two-bone IK.
# On top of that (see set_body, _soft_joints, _vitality): every player has his own
# frame (muscle, waist, face, head size, hair) through blend shapes on the shared
# avatars, hands, forearms, shoulders and head trail the captured pose like loose
# joints, and tired players breathe harder, hunch and sweat.
extends Node3D

const ProceduralLocomotion := preload("res://scripts/procedural_locomotion.gd")
const PoseRig := preload("res://scripts/pose_rig.gd")
const ActionPoses := preload("res://scripts/action_poses.gd")
const RagdollBody := preload("res://scripts/ragdoll_body.gd")
const GAITS := ["walk", "jog", "sprint"]
# Actions whose legs come from the procedural kick swing (when the simulation has one running);
# every other action keeps its captured legs.
const PROCEDURAL_KICKS := ["pass", "shot", "cross"]
const ARM_BONES := ["Clavicle", "UpperArm", "Forearm", "Hand", "Finger"]
const BODY_SHAPES := ["muscle", "waist", "face_slim", "head_small", "hair_crop"]
# Blend2 nodes with sync on evaluate BOTH inputs every frame even at weight 0, so every player
# evaluated all eight animation clips (80 bones each) every frame although one or two are showing.
# Every clip is placed by an explicit seek each frame, so skipping a branch that has weight 0 gives
# the same pose for a fraction of the work. Set to false to get the old behaviour back.
const SKIP_ZERO_WEIGHT_CLIPS := true
# Animation parameter paths, built once (they were formatted into new strings every frame).
static var _fabric_nrm: ImageTexture = null

static func _get_fabric_normal() -> ImageTexture:
        if _fabric_nrm != null:
                return _fabric_nrm
        const S := 256
        var img := Image.create(S, S, false, Image.FORMAT_RGB8)
        for y in S:
                for x in S:
                        var nx := 0.5 + 0.14 * sin(float(x) * TAU / 4.0)
                        var ny := 0.5 + 0.14 * cos(float(y) * TAU / 4.0)
                        img.set_pixel(x, y, Color(nx, ny, 1.0))
        img.generate_mipmaps()
        _fabric_nrm = ImageTexture.create_from_image(img)
        return _fabric_nrm
# Joints that follow the captured pose through a damped rotational spring, so the
# hands flick, the head settles and the shoulders roll instead of moving rigidly:
# [bone, natural frequency (Hz), damping ratio]. Low ratios overshoot more.
const SOFT_JOINTS := [
        ["Bip01 Head", 6.0, 0.85],
        ["Bip01 Neck", 6.5, 0.9],
        ["Bip01 L Clavicle", 5.0, 0.9],
        ["Bip01 R Clavicle", 5.0, 0.9],
        ["Bip01 L Forearm", 8.0, 0.78],
        ["Bip01 R Forearm", 8.0, 0.78],
        ["Bip01 L Hand", 9.0, 0.7],
        ["Bip01 R Hand", 9.0, 0.7],
]

var _c: Dictionary
var _meta: Dictionary
var _lean: Node3D
var _skel: Skeleton3D
var _length := {}
var _arms := []                     # [[upper, fore, hand], [upper, fore, hand]]
var _legs := []                     # [[thigh, calf, foot], [thigh, calf, foot]], left first
var _spine := -1
var _waist := -1
var _neck := -1
var _head := -1
var _pelvis := 0
var _chest := -1
var _clavicles := []                # left, right
var _avatar := ""
var _blend_meshes: Array = []       # mesh instances that carry the body blend shapes
var _tint := Color.WHITE
var _stamina := 0.72                # fit players breathe less for the same effort
var _tired := 0.0                   # smoothed 0..1 fatigue
# One deterministic RNG per body: every idle-phase offset (breath, scan, hem,
# match wait) draws from it after setup() seeds it — never the unseeded global
# randf() — so the same body moves identically in every replay; the anatomy
# audit depends on that determinism.
var _rng := RandomNumberGenerator.new()
var _breath := 0.0
var _sweat := 0.0                   # tiredness last written to the skin
var _soft_bone := PackedInt32Array()
var _soft_q: Array = []             # current rotation of each soft joint
var _soft_w := PackedVector3Array() # its angular velocity
var _soft_k := PackedFloat32Array()
var _soft_c := PackedFloat32Array()
var _soft_ready := false

# Damped springs layered over the captured poses: [value, velocity].
var _trunk_f := Vector2.ZERO        # forward bend
var _trunk_l := Vector2.ZERO        # side bend, + to the left
var _trunk_y := Vector2.ZERO        # shoulders turned ahead of the hips
var _neck_f := Vector2.ZERO
var _arm_out := Vector2.ZERO        # arms thrown out for balance
var _arm_swing := Vector2.ZERO
var _dip := Vector2.ZERO            # knees giving, metres
var _jolt_serial := -1
var _prev_accel := Vector2.ZERO
var _prev_height := -1.0
var _prev_fall := 0.0               # vertical speed of the hips
var _brace := 0.0                   # arm held against an opponent
var _brace_arm := 0

var _posture := 0.0                 # crouched, arms-out dribbling stance
# Personal movement signature: cadence, forward lean at pace, arm carriage.
var _despair := 0.0
var _flinch := 0.0                   # Phase 5: seconds of face-ball flinch left (head away, hands up)
var gait_rate := 1.0
# Per-body flexibility: scales every anatomical joint limit (presentation only,
# deterministic per slot+serial, or the roster's own "flexibility" value).
var flexibility := 1.0
var head_scale := 0.95             # real heads are ~12.5% of stature; the scanned heads run large
var run_lean := 0.0
var arm_carry := 0.0
var _scan_t := 0.0                 # shoulder checks: pros look around before the ball arrives
var _scan_side := 1.0
var _look := Vector2.ZERO           # smoothed (yaw, downward pitch) of the head
var _last_face := Vector2.ZERO
var _turning := 0.0                 # smoothed turn rate, rad/s, + to the left
var _move_clip := ""                # running cut or stop played over the gait
var _move_t := 0.0
var _move_weight := 0.0
var _move_wait := 0.0

# Motion matching (see motion_db.gd): per-gait phase offsets kept in step by foot pose.
var _loco = null                    # ProceduralLocomotion (gait core and leg maths)
var _rig = null                     # PoseRig: writes the whole skeleton
var _poses = null                   # ActionPoses: a pose generator per action
var _ragdoll = null                 # RagdollBody: falls only
var _is_keeper := false
var _fall_serial := -1
var _fade := 0.0                    # cross-fade from the ragdoll's last pose into the get-up
var _gait_off := [0.0, 0.0, 0.0]
var _match_wait := 0.0

var detail := 0
var _lod_dt := 0.0
var _lod_frame := 0

var _phase := 0.0
var _shuffle_phase := 0.0
var _clock := 0.0
var _cloth_mats: Array = []          # the shirt and shorts materials that move like cloth
var _fabric: Node = null            # guarded GPU cloth bridge; legacy springs remain the fallback
var _hem := Vector3.ZERO           # world-space hem displacement on a spring
var _hem_v := Vector3.ZERO
var _hem_prev := Vector3.ZERO
var _hem_phase := 0.0
var _speed := 0.0
var _gait_weights := Vector3.ZERO   # smoothed walk, jog and sprint blend
var _local := Vector2.ZERO          # smoothed (forward, left) velocity
var _prev_velocity := Vector2.ZERO
var _accel := Vector2.ZERO
var _alert := 0.0
var _side := 0.0
var _carry := 0.0
var _act_weight := 0.0
var _act_clip := ""
var _act_time := 0.0
var _act_serial := -1
var _idle_style := 0

# Real captured locomotion (CMU mocap, models/player/
# player.glb). Assigned from data/match.json > cm_mocap BEFORE
# setup(); when enabled the match model is the CMU variant and the baked
# clips drive plain locomotion and strikes (see _cm_decide).
var cm_mocap := {}
var _cm: CMMotionPlayer = null
var _cm_own := false
var _cm_kick_serial := -1
var _cm_kick_prev := false
var _cm_handoff := false

func setup(avatar_id: String, kit: Texture2D, config: Dictionary, meta: Dictionary, keeper: bool, start_phase: float) -> void:
        _c = config
        _meta = meta
        # P90 uses one canonical character asset for outfield players, keepers and referee.
        _avatar = "01"
        # Deterministic per-body phase offsets: the seed depends only on the body's
        # identity inputs (avatar, start phase, role), never the clock or the OS.
        _rng.seed = hash("%s|%+.6f|%d" % [avatar_id, start_phase, int(keeper)])
        _breath = _rng.randf() * TAU
        _scan_t = _rng.randf() * 3.0
        _match_wait = _rng.randf() * 0.12
        _hem_phase = _rng.randf() * TAU
        for gi in 3:
                _gait_off[gi] = float(config[GAITS[gi]].left_foot_phase)
        _lean = Node3D.new()
        add_child(_lean)
        const MODEL_PATH := "res://models/player/player.glb"
        const MODEL_PATH_CMU := "res://models/player/player.glb"
        var model_path := MODEL_PATH_CMU if bool(cm_mocap.get("enabled", false)) else MODEL_PATH
        var model_resource: Resource = load(model_path)
        if not model_resource is PackedScene:
                push_error("P90 player contract failed: required runtime model is missing or is not a PackedScene: " + model_path)
                get_tree().quit(1)
                return
        if kit == null:
                push_error("P90 player contract failed: kit texture is required.")
                get_tree().quit(1)
                return
        var body: Node3D = (model_resource as PackedScene).instantiate()
        if body == null:
                push_error("P90 player contract failed: the player model could not be instantiated.")
                get_tree().quit(1)
                return
        _lean.add_child(body)
        for mesh: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
                mesh.lod_bias = 1.2
                if mesh.get_blend_shape_count() > 0:
                        _blend_meshes.append(mesh)
                for i in mesh.mesh.get_surface_count():
                        var material: StandardMaterial3D = mesh.mesh.surface_get_material(i)
                        if material.resource_name.begins_with("body"):
                                var own: StandardMaterial3D = material.duplicate()
                                own.albedo_texture = kit
                                own.roughness = 0.84              # athletic polyester micro-sheen
                                own.metallic_specular = 0.30
                                own.normal_enabled = true
                                own.normal_texture = _get_fabric_normal()
                                own.normal_scale = 0.20
                                own.rim_enabled = true
                                own.rim = 0.30
                                own.rim_tint = 0.65
                                mesh.set_surface_override_material(i, own)
        var skeletons: Array = body.find_children("*", "Skeleton3D", true, false)
        if skeletons.size() != 1:
                push_error("P90 player contract failed: the player model must contain exactly one Skeleton3D.")
                get_tree().quit(1)
                return
        _skel = skeletons[0] as Skeleton3D
        if _skel.get_bone_count() < 53:
                push_error("P90 player contract failed: expected at least the canonical 53 P90 bones, got %d." % _skel.get_bone_count())
                get_tree().quit(1)
                return
        const REQUIRED_BONES := [
                "Bip01 Pelvis", "Bip01 Spine", "Bip01 Spine1", "Bip01 Spine2", "Bip01 Neck", "Bip01 Head",
                "Bip01 L Clavicle", "Bip01 R Clavicle", "Bip01 L UpperArm", "Bip01 R UpperArm",
                "Bip01 L Forearm", "Bip01 R Forearm", "Bip01 L Hand", "Bip01 R Hand",
                "Bip01 L Thigh", "Bip01 R Thigh", "Bip01 L Calf", "Bip01 R Calf",
                "Bip01 L Foot", "Bip01 R Foot", "Bip01 L Toe0", "Bip01 R Toe0"
        ]
        for bone_name: String in REQUIRED_BONES:
                if _skel.find_bone(bone_name) < 0:
                        push_error("P90 player contract failed: required bone is missing: " + bone_name)
                        get_tree().quit(1)
                        return
        _fabric = load("res://scripts/fabric_simulation.gd").new()
        body.add_child(_fabric)
        _fabric.setup(body, _skel)
        for side in ["L", "R"]:
                _arms.append([_skel.find_bone("Bip01 %s UpperArm" % side), _skel.find_bone("Bip01 %s Forearm" % side), _skel.find_bone("Bip01 %s Hand" % side)])
                _legs.append([_skel.find_bone("Bip01 %s Thigh" % side), _skel.find_bone("Bip01 %s Calf" % side), _skel.find_bone("Bip01 %s Foot" % side)])
        _pelvis = _skel.find_bone("Bip01 Pelvis")
        _spine = _skel.find_bone("Bip01 Spine1")
        _waist = _skel.find_bone("Bip01 Spine")
        _neck = _skel.find_bone("Bip01 Neck")
        _head = _skel.find_bone("Bip01 Head")
        _chest = _skel.find_bone("Bip01 Spine2")
        for side in ["L", "R"]:
                _clavicles.append(_skel.find_bone("Bip01 %s Clavicle" % side))
        if bool(cm_mocap.get("enabled", false)):
                var cm := CMMotionPlayer.new()
                cm.walk_max_speed = float(cm_mocap.get("walk_max_speed", 1.9))
                cm.jog_max_speed = float(cm_mocap.get("jog_max_speed", 3.4))
                cm.walk_reference_speed_mps = float(cm_mocap.get("walk_reference_speed_mps", 1.1134))
                cm.jog_reference_speed_mps = float(cm_mocap.get("jog_reference_speed_mps", 3.0086))
                cm.run_reference_speed_mps = float(cm_mocap.get("run_reference_speed_mps", 4.3855))
                cm.crossfade_time = float(cm_mocap.get("crossfade_time", 0.18))
                cm.kick_peak_time = float(cm_mocap.get("kick_peak_time", 0.5))
                body.add_child(cm)
                if not cm.has_clips():
                        push_error("P90 player contract failed: player.glb carries no CMU clips.")
                        get_tree().quit(1)
                        return
                _cm = cm
        _idle_style = int(round(absf(start_phase) * 97.0)) % 3
        for joint in SOFT_JOINTS:
                var bone := _skel.find_bone(joint[0])
                if bone < 0:
                        continue
                var omega: float = TAU * float(joint[1])
                _soft_bone.append(bone)
                _soft_q.append(_skel.get_bone_pose_rotation(bone))
                _soft_w.append(Vector3.ZERO)
                _soft_k.append(omega * omega)
                _soft_c.append(2.0 * float(joint[2]) * omega)

        for clip in _meta:
                _length[clip] = float(_meta[clip].length)
        _is_keeper = keeper
        _phase = fposmod(start_phase, 1.0)
        _clock = start_phase * 7.3

# s: velocity (Vector2, rig space), face (Vector2), alert, holding, action,
# action_time (seconds into the clip), action_rate, serial, celebrate, throw_hold,
# dribbling, look (bool), ball (world position), jolt (velocity change from a
# bump, rig space), jolt_serial, duel, shield, lean (Vector2 towards an opponent),
# recv (a receiving action aimed at a free ball), expect (a pass is on its way to him)
func advance(dt: float, s: Dictionary) -> void:
        if detail >= 2 and dt > 0.0:
                _lod_frame += 1
                _lod_dt += dt
                if _lod_frame % 2 == 1:
                        return
                dt = _lod_dt
                _lod_dt = 0.0
        _clock += dt
        var velocity: Vector2 = s.velocity
        var face: Vector2 = s.face
        var local := Vector2(velocity.dot(face), velocity.dot(Vector2(-face.y, face.x)))
        var k := 1.0 - exp(-dt / maxf(0.001, _c.speed_smooth_time))
        _local = _local.lerp(local, k)
        _speed = lerpf(_speed, velocity.length(), k)
        if dt > 0.0:
                var a := (local - _prev_velocity) / dt
                _accel = _accel.lerp(a.limit_length(8.0), 1.0 - exp(-dt / 0.25))
        _prev_velocity = local
        if dt > 0.0:
                var turned := _last_face.angle_to(face) / dt if _last_face != Vector2.ZERO else 0.0
                _turning = lerpf(_turning, clampf(turned, -8.0, 8.0), 1.0 - exp(-dt / 0.12))
        _last_face = face
        _update_cloth(dt, velocity)
        # Turning on the spot still takes steps.
        var speed := maxf(_speed, minf(absf(_turning) * 0.3, 1.1))
        var backwards := _local.x < -0.4 * speed and speed > 0.3
        var sideways := 0.0
        if speed > 0.25:
                sideways = smoothstep(0.55, 0.85, absf(_local.y) / maxf(0.01, speed)) * (1.0 - smoothstep(3.2, 4.2, speed)) * smoothstep(0.25, 0.8, speed)
        _side = move_toward(_side, sideways, 5.0 * dt)

        # Forward / backward gaits: idle -> walk -> jog -> sprint.
        var walk: float = _c.walk.speed
        var jog: float = _c.jog.speed
        var sprint: float = _c.sprint.speed
        var g := minf(speed, jog) if backwards else speed
        var t := [0.0, 0.0, 0.0]
        var weights := [0.0, 0.0, 0.0]
        if g <= walk:
                t[0] = smoothstep(_c.idle_speed, walk, g)
                weights[0] = t[0]
        elif g <= jog:
                t = [1.0, (g - walk) / (jog - walk), 0.0]
                weights = [1.0 - t[1], t[1], 0.0]
        else:
                t = [1.0, 1.0, clampf((g - jog) / (sprint - jog), 0.0, 1.0)]
                weights = [0.0, 1.0 - t[2], t[2]]
        var total := 0.0
        var natural := 0.0
        var stride := 0.0
        for i in 3:
                var gait: Dictionary = _c[GAITS[i]]
                total += weights[i]
                natural += weights[i] * gait.speed
                stride += weights[i] * gait.speed * _length[GAITS[i]]
        if total > 0.0:
                natural /= total
                stride /= total
                # The captured cycles cover `natural` m/s for a body of the avatar's own height;
                # a taller or shorter body covers proportionally more or less ground per step.
                var rate := clampf(speed / maxf(0.01, natural * scale.y), _c.min_rate, _c.max_rate)
                _phase = fposmod(_phase + dt * rate * gait_rate * natural / maxf(0.01, stride) * (-1.0 if backwards else 1.0), 1.0)
        # Smooth the blend independently from speed smoothing. This prevents visible
        # gait snapping when a player crosses walk/jog/sprint thresholds.
        var gait_target := Vector3(weights[0], weights[1], weights[2])
        _gait_weights = _gait_weights.lerp(gait_target, 1.0 - exp(-dt / 0.085))
        _alert = move_toward(_alert, s.alert, 3.0 * dt)
        _carry = move_toward(_carry, 1.0 if s.holding else 0.0, 4.0 * dt)
        var action: String = s.action
        var standing_action := action != "" and not action.begins_with("fall") and not action.begins_with("getup")
        _act_weight = move_toward(_act_weight, 1.0 if standing_action else 0.0, dt / 0.12)
        if _cm_decide(dt, s, action, speed, backwards):
                # The captured clip owns this frame's base pose; only the additive
                # life layers run on top (see _cm_layers).
                _cm_layers(dt, s, action)
                return
        _rig_update(dt, s, action, speed)
        if detail >= 1:
                # Keep the eight lightweight soft joints alive at broadcast LOD.
                # This adds shoulder/forearm/hand follow-through without running the
                # expensive close-player presentation layers below.
                _soft_joints(dt)
        if _head >= 0 and head_scale != 1.0:
                _skel.set_bone_pose_scale(_head, Vector3.ONE * head_scale)
        if detail >= 1:
                # Keep broadcast-distance aerial lifts and celebration silhouettes readable too.
                _broadcast_silhouette(s)
                _apply_lean()
                return
        _soft_joints(dt)
        _dribble_posture(dt, s.dribbling and action == "")
        _personal(smoothstep(1.0, 5.0, _speed))
        _vitality(dt, s)
        _spring_body(dt, s)
        _athletic_biomechanics(s)
        _receive_pose(dt, s)
        _cloth(dt)
        _watch(dt, s.look and (action == "" or action in ["pass", "shot", "cross", "control", "chest"]), s.ball)
        _flinch = float(s.get("flinch", 0.0))
        _flinch_pose(s.ball)
        _keeper_ready(s)

        _apply_lean()

# Shirt and shorts are loose cloth: the hem lags behind changes of pace and direction,
# is blown back by the run, billows with each stride and swings with the thighs.
# Driven through the cloth blend shapes baked into the avatars (tools/add_cloth_shapes.py):
# shirt_fwd, shirt_side, shirt_flare, shorts_fwd, shorts_flare. Each is a damped spring.
const CLOTH := ["shirt_fwd", "shirt_side", "shirt_flare", "shorts_fwd", "shorts_flare"]
var _cloth_q := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]   # [value, velocity]
var _cloth_idx: Array = []                       # per blend mesh: index of each cloth shape (-1 if absent)
var _cloth_written := PackedFloat32Array([9.0, 9.0, 9.0, 9.0, 9.0])   # last weight sent to the meshes
func _cloth(dt: float) -> void:
        if dt <= 0.0 or _blend_meshes.is_empty():
                return
        if _fabric != null and _fabric.is_simulating():
                return
        var run := smoothstep(1.0, 6.5, _speed)
        var a := _accel
        var flutter := 0.5 + 0.5 * sin(_clock * 21.0 + _breath)
        var stride := sin(_phase * TAU)
        var step := 0.5 + 0.5 * sin(_phase * TAU * 2.0 + 1.1)
        var target := [
                clampf(-a.x * 0.09, -0.7, 0.7) - 0.3 * run,                       # shirt hem: back when speeding up, blown back at pace
                clampf(a.y * 0.09, -0.7, 0.7),                                    # pushed to the side opposite the turn
                0.08 + run * (0.2 + 0.25 * step * (0.7 + 0.3 * flutter)),         # billows with each step
                clampf(-a.x * 0.07, -0.5, 0.5) + 0.35 * run * stride,             # shorts trail the swinging thighs
                0.1 + run * (0.15 + 0.3 * step),                                  # and flare as the knee comes up
        ]
        var left := minf(dt, 0.25)
        while left > 0.0001:
                var h := minf(left, 1.0 / 90.0)
                left -= h
                for i in 5:
                        _cloth_q[i] = _step_spring(_cloth_q[i], target[i], 150.0, 7.5, h)
        # Cloth shape indices are looked up once per mesh, and a weight is only written when it moved:
        # every write makes the renderer re-blend the whole mesh, and a settled cloth does not move.
        if _cloth_idx.size() != _blend_meshes.size():
                _cloth_idx.clear()
                for mesh: MeshInstance3D in _blend_meshes:
                        var ids := PackedInt32Array()
                        for shape_name in CLOTH:
                                ids.append(mesh.find_blend_shape_by_name(shape_name))
                        _cloth_idx.append(ids)
        for i in 5:
                var value := clampf(_cloth_q[i].x, -1.2, 1.2)
                if absf(value - _cloth_written[i]) < 0.012:
                        continue
                _cloth_written[i] = value
                for m in _blend_meshes.size():
                        var index: int = _cloth_idx[m][i]
                        if index >= 0:
                                (_blend_meshes[m] as MeshInstance3D).set_blend_shape_value(index, value)

# Lean into accelerations, sprints (~15 deg athletic lean), turns (centrifugal bank), and cuts.
# Final anatomical guard on the shoulders: several presentation layers each add a
# small arm rotation and none of them sees the TOTAL (the audit's P2 finding). After
# every writer has run, pull back any upper arm that ended up beyond the body's
# anatomical extension range (from data/body_profile.json), rotating the whole arm
# forward about the sagittal axis by exactly the excess.
func _enforce_shoulder_rom() -> void:
        if _rig == null or not _rig.limit_joints or _rig._anatomy == null:
                return
        var ext: float = _rig._anatomy.limit("shoulder", "extension")
        var chest_basis := _skel.get_bone_global_pose(_chest).basis.orthonormalized() * _skel.get_bone_global_rest(_chest).basis.orthonormalized().inverse()
        # The excess is measured in the chest's anatomical frame, so the correction must
        # rotate about THAT frame's sagittal axis (mapped into skeleton space). Twisting
        # about raw skeleton Z left several degrees of excess whenever the chest was
        # tilted and the arm target far over (header windup) — the anatomy audit flickered
        # exactly there. A rotation about the chest Z shifts the chest-frame XY projection
        # (the atan2 inputs) by exactly the twist angle, so one pass converges; the loop
        # only polishes float rounding.
        var sagittal_axis: Vector3 = (chest_basis * Vector3(0, 0, 1)).normalized()
        for i in 2:
                for _it in 3:
                        var s: Vector3 = _skel.get_bone_global_pose(_arms[i][0]).origin
                        var e: Vector3 = _skel.get_bone_global_pose(_arms[i][1]).origin
                        if s.distance_to(e) < 0.001:
                                break
                        var l: Vector3 = chest_basis.inverse() * (e - s).normalized()
                        var sag: float = atan2(l.x, -l.y)
                        var over := -ext - sag
                        if over <= 0.001:
                                break
                        _twist(_arms[i][0], sagittal_axis, over)

func _apply_lean() -> void:
        # The shoulder guard runs after every pose writer and before the root lean.
        _enforce_shoulder_rom()
        # The presentation root follows the simulation's facing. Lean the complete visual
        # rig into acceleration and turns; keep the response bounded to avoid tipping.
        var sprint_lean := smoothstep(3.0, 7.5, _speed) * 0.08
        var bank := clampf(-_turning * smoothstep(0.5, 3.0, _speed) * 0.045, -0.18, 0.18)
        var forward_lean := clampf(_accel.x * 0.016 + sprint_lean, -0.10, 0.22)
        var lateral_lean := clampf(-_accel.y * 0.004 + bank, -0.18, 0.18)
        _lean.rotation.x = forward_lean
        _lean.rotation.z = lateral_lean

# Vertical pelvis offset in metres: positive lifts into an aerial jump without anchoring boots.
func _lift_pelvis(amount: float) -> void:
        if absf(amount) < 0.004:
                return
        var above: int = _skel.get_bone_parent(_pelvis)
        var parent: Basis = _skel.get_bone_global_pose(above).basis if above >= 0 else Basis.IDENTITY
        var unit: float = _skel.global_transform.basis.y.length()
        var shift: Vector3 = parent.inverse() * Vector3(0.0, amount / maxf(0.001, unit), 0.0)
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_pose_position(_pelvis) + shift)

func _broadcast_silhouette(_s: Dictionary) -> void:
        pass

func _athletic_biomechanics(s: Dictionary) -> void:
        var action: String = s.action
        if action != "" or bool(s.celebrate):
                return
        if s.holding:
                return
        # PoseRig derives shoulder-led arm swing and chest counter-rotation from the
        # simulation gait core; a second view-clocked arm cycle would double the motion.
        if s.dribbling and _speed > 1.2:
                var low_cog := smoothstep(1.2, 5.2, _speed) * 0.042
                _bend_knees(low_cog)
                _twist(_spine, Vector3(1, 0, 0), clampf(-_turning * 0.055, -0.18, 0.18))
        elif float(s.alert) > 0.35 and _speed < 3.8:
                _bend_knees(0.042 * float(s.alert))
                for i in 2:
                        _twist(_arms[i][0], Vector3(1, 0, 0), 0.08 * float(s.alert) * (1.0 if i == 0 else -1.0))
        elif _speed < 0.38:
                _idle_life()

# Phase 5: a ball struck at head/face height - after the reaction delay the man
# turns his face away from it and puts his hands up between himself and where it
# came from. Runs after _watch so the flinch overrides the ball gaze for its window.
func _flinch_pose(ball: Vector3) -> void:
        if _flinch <= 0.0:
                return
        var w := minf(smoothstep(0.0, 0.07, 0.45 - _flinch), smoothstep(0.0, 0.22, _flinch))
        if w <= 0.01:
                return
        var inverse := _skel.global_transform.affine_inverse()
        var eye := _skel.get_bone_global_pose(_head).origin
        var ball_sk := inverse * ball
        var to: Vector3 = (ball_sk - eye).normalized()
        var lateral := Vector3.UP.cross(to).normalized()
        # Face away from the ball, chin tucked.
        var yaw := -clampf(atan2(-to.z, to.x), -1.05, 1.05)
        _twist(_neck, Vector3.UP, yaw * 0.45 * w)
        _twist(_head, Vector3.UP, yaw * 0.65 * w)
        # Hands rise in front of the face, elbows wide.
        for i in 2:
                var hand_at := eye + to * 0.16 + lateral * (0.14 if i == 0 else -0.14) - Vector3.UP * 0.10
                _two_bone(_arms[i][0], _arms[i][1], _arms[i][2], hand_at, w * 0.85)

# Phase 5: the keeper's set position - elbows out, forearms forward, hands open at
# hip height (the feet are widened by his gait core, which the sim drives).
func _keeper_ready(s: Dictionary) -> void:
        if not _is_keeper or _flinch > 0.0:
                return
        var alert := float(s.alert)
        if alert < 0.35 or _speed > 3.8 or bool(s.holding) or s.action != "":
                return
        for i in 2:
                var side := 1.0 if i == 0 else -1.0
                _twist(_arms[i][0], Vector3(1, 0, 0), side * 0.55 * alert)
                _twist(_arms[i][1], Vector3(0, 1, 0), -side * 0.60 * alert)

func _idle_life() -> void:
        var sway := sin(_clock * 1.4 + _breath)
        match _idle_style:
                0:
                        # Relaxed hip weight shift & loose arm hang
                        _twist(_waist, Vector3(1, 0, 0), 0.05 * sway)
                        _twist(_spine, Vector3(0, 0, 1), -0.03 * _tired)
                1:
                        # Alert crouch bounce on toes
                        _bend_knees(0.022 * (0.5 + 0.5 * sway))
                        _twist(_spine, Vector3(0, 0, 1), -0.05)
                _:
                        # Hands on hips / open chest breather when winded
                        var hand_pose := clampf(0.45 + _tired * 0.65, 0.3, 1.0)
                        _twist(_arms[0][0], Vector3(1, 0, 0), 0.28 * hand_pose)
                        _twist(_arms[1][0], Vector3(1, 0, 0), -0.28 * hand_pose)
                        _twist(_arms[0][1], Vector3(0, 1, 0), -0.42 * hand_pose)
                        _twist(_arms[1][1], Vector3(0, 1, 0), 0.42 * hand_pose)

func _step_spring(state: Vector2, target: float, stiffness: float, damping: float, dt: float) -> Vector2:
        state.y += ((target - state.x) * stiffness - state.y * damping) * dt
        state.x += state.y * dt
        return state

# The body is not rigid: the trunk trails changes of pace and bumps, then swings
# back past upright; arms fly out for balance; knees give on landings and stops.
func _spring_body(dt: float, s: Dictionary) -> void:
        var action: String = s.action
        var grounded := action.begins_with("fall") or action.begins_with("getup") or action.begins_with("gk_dive") or action == "slide"
        var face: Vector2 = s.face
        var serial: int = s.get("jolt_serial", 0)
        if serial != _jolt_serial:
                if _jolt_serial >= 0:
                        var jolt: Vector2 = s.get("jolt", Vector2.ZERO).limit_length(3.5)
                        var f := jolt.dot(face)
                        var l := jolt.dot(Vector2(-face.y, face.x))
                        # Struck about the shoulders, so the upper body goes first.
                        _trunk_f.y += f * 2.4
                        _trunk_l.y += l * 2.4
                        _neck_f.y -= f * 1.6
                        _arm_out.y += jolt.length() * 2.6
                        _arm_swing.y -= f * 2.0
                        _dip.y += jolt.length() * 0.16
                _jolt_serial = serial
        if dt <= 0.0:
                return
        var change := (_accel - _prev_accel).limit_length(6.0)
        _prev_accel = _accel
        _trunk_f.y -= change.x * 0.06
        _trunk_l.y -= change.y * 0.06
        _arm_swing.y -= change.x * 0.07

        # Landing: the hips were falling and have just been stopped.
        var height := _skel.get_bone_global_pose(_pelvis).origin.y * _skel.global_transform.basis.y.length()
        var fall := (height - _prev_height) / dt if _prev_height >= 0.0 and dt < 0.1 else 0.0
        _prev_height = height
        if _prev_fall < -0.9 and fall > _prev_fall * 0.35 and not grounded:
                _dip.y += minf(-_prev_fall, 2.5) * 0.35
        _prev_fall = fall

        var lean: Vector2 = s.get("lean", Vector2.ZERO)
        var shield: bool = s.get("shield", false)
        var side_to := lean.dot(Vector2(-face.y, face.x))
        var ahead_to := lean.dot(face)
        var turn_to := clampf(_turning * 0.07, -0.32, 0.32) * smoothstep(0.5, 2.0, _speed)
        var left_dt := minf(dt, 0.25)
        while left_dt > 0.0001:
                var h := minf(left_dt, 1.0 / 90.0)
                left_dt -= h
                _trunk_f = _step_spring(_trunk_f, ahead_to * 0.12, 85.0, 9.5, h)
                _trunk_l = _step_spring(_trunk_l, side_to * 0.17, 85.0, 9.5, h)
                _trunk_y = _step_spring(_trunk_y, turn_to, 60.0, 9.0, h)
                _neck_f = _step_spring(_neck_f, 0.0, 130.0, 11.0, h)
                _arm_out = _step_spring(_arm_out, minf(0.08, absf(_turning) * 0.018) + absf(_trunk_l.x) * 0.16, 55.0, 6.5, h)
                _arm_swing = _step_spring(_arm_swing, 0.0, 50.0, 6.0, h)
                _dip = _step_spring(_dip, (0.075 if shield else clampf(-_accel.x * 0.012, 0.0, 0.07)) + _tired * 0.02, 140.0, 15.0, h)
        _trunk_f.x = clampf(_trunk_f.x, -0.45, 0.45)
        _trunk_l.x = clampf(_trunk_l.x, -0.45, 0.45)
        var amount := 0.2 if grounded else 1.0
        if grounded:
                _dip = Vector2.ZERO

        _bend_knees(clampf(_dip.x, -0.03, 0.2) * (1.0 - _act_weight * 0.5))
        for bone in [_waist, _spine]:
                _twist(bone, Vector3(0, 0, 1), -_trunk_f.x * 0.5 * amount)
                _twist(bone, Vector3(1, 0, 0), -_trunk_l.x * 0.5 * amount)
                _twist(bone, Vector3.UP, _trunk_y.x * 0.5 * amount)
        _twist(_neck, Vector3(0, 0, 1), (_trunk_f.x * 0.55 - _neck_f.x) * amount)
        _twist(_neck, Vector3(1, 0, 0), _trunk_l.x * 0.55 * amount)
        var out_cap := 0.14 if s.dribbling else 0.24
        var out := clampf(_arm_out.x, -0.06, out_cap) * amount
        var swing := clampf(_arm_swing.x, -0.5, 0.5) * amount
        for i in 2:
                _twist(_arms[i][0], Vector3(1, 0, 0), out * (1.0 if i == 0 else -1.0))
                _twist(_arms[i][0], Vector3(0, 0, 1), swing)

# Receiving poses, layered over the captured control/chest clips and the run-up to them.
#  - expecting: the man a pass is meant for gets low, opens his arms a little and watches it in.
#  - control:   the receiving boot is put on the ball (stretching for a wide one, leaning
#               and reaching with the arms for balance), the body folds over it.
#  - chest:     he leans back and turns his chest to the ball, arms wide.
# Timing follows the clip's own contact frame, so the touch and the pose agree.
var _recv := 0.0
var _expect := 0.0
func _receive_pose(dt: float, s: Dictionary) -> void:
        var action: String = s.action
        var receiving: bool = s.get("recv", false) and (action == "control" or action == "chest")
        var wanted := 0.0
        if receiving:
                var contact: float = float(_meta[action].contact)
                var t: float = s.action_time
                wanted = smoothstep(0.0, maxf(0.05, contact), t) * (1.0 - smoothstep(contact + 0.1, contact + 0.35, t))
        _recv = move_toward(_recv, wanted, dt / 0.05)
        _expect = move_toward(_expect, 1.0 if (s.get("expect", false) and action == "") else 0.0, dt / 0.25)
        if _recv < 0.02 and _expect < 0.02:
                return
        var inverse := _skel.global_transform.affine_inverse()
        var unit := inverse.basis.x.length()
        var ball_world: Vector3 = s.ball
        var to: Vector3 = inverse * ball_world - _skel.get_bone_global_pose(_pelvis).origin
        var stretch := clampf((Vector2(to.x, to.z).length() / unit - 0.5) / 0.7, 0.0, 1.0)
        var yaw := clampf(atan2(-to.z, to.x), -0.9, 0.9)
        if _expect > 0.02:
                _bend_knees(0.035 * _expect)
                for bone in [_waist, _spine]:
                        _twist(bone, Vector3(0, 0, 1), -0.06 * _expect)
                for i in 2:
                        _twist(_arms[i][0], Vector3(1, 0, 0), 0.09 * _expect * (1.0 if i == 0 else -1.0))
        if _recv < 0.02:
                return
        var variant: String = String(s.get("act_variant", ""))
        var w := _recv
        if action == "chest" or variant in ["chest", "chest_turn"]:
                return
        # Fit receiving boot to ball location without overwriting specialized thigh/sole_roll lifts or widening arms.
        var lean_l := -signf(to.z) * 0.20 * stretch * w
        for bone in [_waist, _spine]:
                _twist(bone, Vector3(1, 0, 0), -lean_l * 0.4)
                _twist(bone, Vector3.UP, yaw * 0.18 * w)

# Lowers the hips by `amount` metres and bends the legs so the boots stay put.
func _bend_knees(amount: float) -> void:
        if absf(amount) < 0.004:
                return
        var feet := [_skel.get_bone_global_pose(_legs[0][2]), _skel.get_bone_global_pose(_legs[1][2])]
        var above := _skel.get_bone_parent(_pelvis)
        var parent := _skel.get_bone_global_pose(above).basis if above >= 0 else Basis.IDENTITY
        var unit := _skel.global_transform.basis.y.length()
        var drop := parent.inverse() * Vector3(0.0, -amount / unit, 0.0)
        _skel.set_bone_pose_position(_pelvis, _skel.get_bone_pose_position(_pelvis) + drop)
        for i in 2:
                _two_bone(_legs[i][0], _legs[i][1], _legs[i][2], feet[i].origin, 1.0)
                # The sole keeps its angle to the grass, but the ANKLE keeps its human range:
                # a pelvis dip over a level boot is real dorsiflexion and previously left the
                # joint free (measured ~35 deg at walk). Same joint-space clamp the gait solver
                # uses, measured against the re-solved calf.
                var foot_target: Basis = feet[i].basis
                if _loco != null and _loco.limit_joints and _loco._toe[i] >= 0:
                        var knee_pos: Vector3 = _skel.get_bone_global_pose(_legs[i][1]).origin
                        var calf_up: Vector3 = (knee_pos - feet[i].origin).normalized()
                        for _it in 2:
                                var toe_dir: Vector3 = (foot_target * _loco._toe_local[i]).normalized()
                                var rel: float = calf_up.angle_to(toe_dir) - _loco._ankle_neutral[i]
                                var fix := 0.0
                                if rel > -_loco.ankle_plantar:
                                        fix = rel + _loco.ankle_plantar
                                elif rel < -_loco.ankle_dorsi:
                                        fix = rel + _loco.ankle_dorsi
                                if absf(fix) < 0.001:
                                        break
                                # Pitch about the boot's own lateral axis: the HORIZONTAL forward of
                                # the toes crossed with up. Using the pitched toe direction itself tilts
                                # the axis off the hinge and leaks the correction into the boot's yaw
                                # (an ankle twist whenever the boot is pitched and turned).
                                var fwd_h: Vector3 = toe_dir
                                fwd_h.y = 0.0
                                fwd_h = fwd_h.normalized() if fwd_h.length_squared() > 0.000001 else Vector3(1, 0, 0)
                                var axis: Vector3 = fwd_h.cross(Vector3.UP).normalized()
                                foot_target = Basis(axis, fix) * foot_target
                var calf := _skel.get_bone_global_pose(_legs[i][1]).basis
                _skel.set_bone_pose_rotation(_legs[i][2], (calf.inverse() * foot_target).orthonormalized().get_rotation_quaternion())

# An arm against an opponent: holding him off, feeling for him, leaning on him.
func brace(dt: float, target: Vector3, wanted: float) -> void:
        _brace = move_toward(_brace, wanted, (5.0 if wanted > _brace else 3.0) * dt)
        if _brace <= 0.02:
                return
        var inverse := _skel.global_transform.affine_inverse()
        var unit := inverse.basis.x.length()
        var goal := inverse * target
        var chest := _skel.get_bone_global_pose(_chest).origin
        if _brace < 0.15:
                _brace_arm = 0 if goal.z < chest.z else 1            # -Z is the left side
        var upper: int = _arms[_brace_arm][0]
        var shoulder := _skel.get_bone_global_pose(upper).origin
        var reach := goal.distance_to(shoulder) / unit
        if reach < 0.05:
                return
        var near := clampf(1.0 - (reach - 0.85) / 0.4, 0.0, 1.0)
        # Nobody reaches far across his own chest or behind his back.
        var own := (goal.z - chest.z) / unit * (1.0 if _brace_arm == 0 else -1.0)
        near *= clampf(1.0 - (own - 0.15) / 0.3, 0.0, 1.0)
        near *= clampf(1.0 + ((goal.x - shoulder.x) / unit + 0.1) / 0.3, 0.25, 1.0)
        _two_bone(upper, _arms[_brace_arm][1], _arms[_brace_arm][2], goal, _brace * near * 0.85)

func chest_position() -> Vector3:
        return _skel.global_transform * _skel.get_bone_global_pose(_chest).origin

# Rotates a bone about an axis given in skeleton space (X forward, Y up, -Z left).
func _twist(bone: int, axis: Vector3, angle: float) -> void:
        if absf(angle) < 0.001:
                return
        var own := _skel.get_bone_global_pose(bone).basis
        var parent := _skel.get_bone_global_pose(_skel.get_bone_parent(bone)).basis
        var local := parent.inverse() * (Basis(axis.normalized(), angle) * own)
        _skel.set_bone_pose_rotation(bone, local.orthonormalized().get_rotation_quaternion())

# Over the ball: knees stay with the gait, trunk comes forward, arms spread for balance.
func _personal(on_run: float) -> void:
        _twist(_spine, Vector3(0, 0, 1), -run_lean * on_run)
        var carry := clampf(arm_carry, -0.05, 0.06)
        _twist(_arms[0][0], Vector3(1, 0, 0), carry * on_run)
        _twist(_arms[1][0], Vector3(1, 0, 0), -carry * on_run)

# Shadow casting is the costly part of a distant player; the soft blob stays.
func set_detail(level: int) -> void:
        if level == detail:
                return
        detail = level
        var casting := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if level >= 2 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
        for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                mesh.cast_shadow = casting

# Low-end rendering (quality.gd). The kit and skin lose their normal map and rim light, which are
# extra texture reads and per-light maths on every pixel, and the meshes drop to their lower
# levels of detail sooner. The first values are remembered, so switching back restores them.
var _lite := false

func set_lite(on: bool) -> void:
        if on == _lite:
                return
        _lite = on
        _lite_pass(on)

func _lite_pass(on: bool) -> void:
        for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                mesh.lod_bias = 2.0 if on else 1.2
                for i in mesh.mesh.get_surface_count():
                        var own = mesh.get_surface_override_material(i)
                        if not own is StandardMaterial3D:
                                continue
                        if on:
                                if not own.has_meta("full_rim"):
                                        own.set_meta("full_rim", own.rim_enabled)
                                        own.set_meta("full_normal", own.normal_enabled)
                                own.rim_enabled = false
                                own.normal_enabled = false
                        elif own.has_meta("full_rim"):
                                own.rim_enabled = bool(own.get_meta("full_rim"))
                                own.normal_enabled = bool(own.get_meta("full_normal"))

# The player's own copy of a surface material (made once, then reused).
func _own_material(mesh: MeshInstance3D, surface: int) -> StandardMaterial3D:
        var own = mesh.get_surface_override_material(surface)
        if own == null:
                var base: StandardMaterial3D = mesh.mesh.surface_get_material(surface)
                if base == null:
                        return null
                own = base.duplicate()
                mesh.set_surface_override_material(surface, own)
        return own

func set_skin(tint: Color) -> void:
        _tint = tint
        for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                for i in mesh.mesh.get_surface_count():
                        var material: StandardMaterial3D = mesh.mesh.surface_get_material(i)
                        if material == null:
                                continue
                        if material.resource_name == "head":
                                var own := _own_material(mesh, i)
                                own.albedo_color = tint
                                own.roughness = 0.62
                                own.rim_enabled = true
                                own.rim = 0.2
                                own.rim_tint = 0.7
                        elif material.resource_name == "opacity":
                                # Hair cards share the head's tint, so hair and scalp stay one colour.
                                _own_material(mesh, i).albedo_color = tint
                        elif material.resource_name == "avatar_head":
                                var face := _own_material(mesh, i)
                                face.albedo_color = Color(lerpf(1.0, tint.r, 0.8), lerpf(1.0, tint.g, 0.8), lerpf(1.0, tint.b, 0.8))
                                face.roughness = 0.6
                        elif material.resource_name == "Human.body":
                                # The P90 body (face, arms, legs) is one pale texture; the tone multiplies onto it.
                                var skin := _own_material(mesh, i)
                                skin.albedo_color = Color(lerpf(1.0, tint.r, 0.8), lerpf(1.0, tint.g, 0.8), lerpf(1.0, tint.b, 0.8))
                                skin.roughness = 0.62
        _sweat = 0.0
        if _lite:
                _lite_pass(true)

# ---- kit colours and goalkeeper gloves --------------------------------------------------------
const KIT_SHADER := preload("res://shaders/kit.gdshader")
# garment (a part of the baked material's name) -> [kit group, shader `garment` id]
const KIT_PARTS := {
        "polo_shirt": ["shirt", 0],
        "jeans_shorts": ["shorts", 1],
        "crude_high_socks": ["socks", 2],
        "shoes02": ["boots", 3],
}

# Dresses the avatar in a kit from Kits (patterns, trim and boots are drawn by shaders/kit.gdshader).
func set_kit(kit: Dictionary) -> void:
        for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                for i in mesh.mesh.get_surface_count():
                        var base: StandardMaterial3D = mesh.mesh.surface_get_material(i)
                        if base == null or base.albedo_texture == null:
                                continue
                        for part: String in KIT_PARTS:
                                if not base.resource_name.contains(part):
                                        continue
                                var group: String = KIT_PARTS[part][0]
                                var own := ShaderMaterial.new()
                                own.shader = KIT_SHADER
                                own.set_shader_parameter("kit_tex", base.albedo_texture)
                                own.set_shader_parameter("garment", int(KIT_PARTS[part][1]))
                                var spec: Dictionary = kit[group]
                                for key: String in spec:
                                        own.set_shader_parameter(key, spec[key])
                                mesh.set_surface_override_material(i, own)
                                if int(KIT_PARTS[part][1]) <= 1:
                                        _cloth_mats.append(own)
                                if int(KIT_PARTS[part][1]) == 0:
                                        _kit_shirt_mats.append(own)
                                elif int(KIT_PARTS[part][1]) == 1:
                                        _kit_shorts_mats.append(own)
        _kit = kit
        if kit.has("gloves") and _is_keeper:
                add_gloves(kit.gloves)
        if _identity.size() > 0:
                set_kit_identity(_identity.number, _identity.name, _identity.crest, _identity.sponsor)

var _kit: Dictionary = {}
var _identity: Dictionary = {}
var _kit_shirt_mats: Array = []
var _kit_shorts_mats: Array = []

# Text goes to the shader as indices into textures/kit_glyphs.png: digits 0-9, A-Z 10-35, . - ' 36-38.
static func glyph_codes(text: String, count: int) -> PackedInt32Array:
        var out := PackedInt32Array()
        out.resize(count)
        out.fill(39)
        var i := 0
        for ch in text.to_upper():
                if i >= count:
                        break
                var u: int = ch.unicode_at(0)
                var c := 39
                if u >= 48 and u <= 57:
                        c = u - 48
                elif u >= 65 and u <= 90:
                        c = 10 + u - 65
                elif ch == ".":
                        c = 36
                elif ch == "-":
                        c = 37
                elif ch == "'":
                        c = 38
                out[i] = c
                i += 1
        return out

# Shirt number, back name, crest initials and chest sponsor (all invented, see Kits.identity).
func set_kit_identity(number: int, shirt_name: String, crest: String, sponsor: String) -> void:
        _identity = {"number": number, "name": shirt_name, "crest": crest, "sponsor": sponsor}
        var atlas: Texture2D = load("res://textures/kit_glyphs.png")
        var shirt: Dictionary = _kit.get("shirt", {})
        var name_s: String = shirt_name.substr(0, 12)
        var crest_s: String = crest.substr(0, 3)
        var sponsor_s: String = sponsor.substr(0, 14)
        for m: ShaderMaterial in _kit_shirt_mats + _kit_shorts_mats:
                m.set_shader_parameter("glyph_tex", atlas)
                m.set_shader_parameter("jersey_number", number)
        for m: ShaderMaterial in _kit_shirt_mats:
                m.set_shader_parameter("name_chars", glyph_codes(name_s, 12))
                m.set_shader_parameter("name_len", name_s.length())
                m.set_shader_parameter("sponsor_chars", glyph_codes(sponsor_s, 14))
                m.set_shader_parameter("sponsor_len", sponsor_s.length())
                m.set_shader_parameter("crest_chars", glyph_codes(crest_s, 3))
                m.set_shader_parameter("crest_len", crest_s.length())
                if shirt.has("color_a"):
                        m.set_shader_parameter("crest_color_a", shirt.get("sleeve_color", shirt.color_a))
                        m.set_shader_parameter("crest_color_b", shirt.get("number_color", Color.WHITE))
                        m.set_shader_parameter("sponsor_color", shirt.get("number_color", Color.WHITE))

var _gloves: Array = []
# Goalkeeper gloves, grown from the body mesh itself: every triangle whose three corners are
# weighted to a hand or finger bone is copied, pushed out along its normals, and skinned to the same
# skeleton, so the glove follows every finger exactly.
func add_gloves(colour: Color) -> void:
        for glove: MeshInstance3D in _gloves:
                glove.queue_free()
        _gloves.clear()
        for body: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                if body.mesh == null or body.skin == null or not body.mesh.surface_get_material(0).resource_name == "Human.body":
                        continue
                var arrays := body.mesh.surface_get_arrays(0)
                var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
                var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
                var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
                var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
                var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
                var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
                var per: int = bones.size() / verts.size()
                # Which of the mesh's bind slots are hand or finger bones.
                var is_hand := {}
                for b in body.skin.get_bind_count():
                        var bone_name := body.skin.get_bind_name(b)
                        if bone_name == "" and body.skin.get_bind_bone(b) >= 0:
                                bone_name = _skel.get_bone_name(body.skin.get_bind_bone(b))
                        if bone_name.contains("Hand") or bone_name.contains("Finger"):
                                is_hand[b] = true
                var hand_w := PackedFloat32Array()
                hand_w.resize(verts.size())
                for v in verts.size():
                        var sum := 0.0
                        for k in per:
                                if is_hand.has(bones[v * per + k]):
                                        sum += weights[v * per + k]
                        hand_w[v] = sum
                var remap := {}
                var out_v := PackedVector3Array()
                var out_n := PackedVector3Array()
                var out_uv := PackedVector2Array()
                var out_b := PackedInt32Array()
                var out_w := PackedFloat32Array()
                var out_i := PackedInt32Array()
                for t in range(0, indices.size(), 3):
                        var a := indices[t]
                        var b := indices[t + 1]
                        var c := indices[t + 2]
                        if hand_w[a] < 0.55 or hand_w[b] < 0.55 or hand_w[c] < 0.55:
                                continue
                        for vi in [a, b, c]:
                                if not remap.has(vi):
                                        remap[vi] = out_v.size()
                                        out_v.append(verts[vi] + normals[vi] * 0.0045)
                                        out_n.append(normals[vi])
                                        out_uv.append(uvs[vi] if uvs.size() == verts.size() else Vector2.ZERO)
                                        for k in per:
                                                out_b.append(bones[vi * per + k])
                                                out_w.append(weights[vi * per + k])
                                out_i.append(remap[vi])
                if out_i.is_empty():
                        return
                var glove_arrays := []
                glove_arrays.resize(Mesh.ARRAY_MAX)
                glove_arrays[Mesh.ARRAY_VERTEX] = out_v
                glove_arrays[Mesh.ARRAY_NORMAL] = out_n
                glove_arrays[Mesh.ARRAY_TEX_UV] = out_uv
                glove_arrays[Mesh.ARRAY_BONES] = out_b
                glove_arrays[Mesh.ARRAY_WEIGHTS] = out_w
                glove_arrays[Mesh.ARRAY_INDEX] = out_i
                var glove_mesh := ArrayMesh.new()
                var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if per == 8 else 0
                glove_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, glove_arrays, [], {}, flags)
                var material := StandardMaterial3D.new()
                material.albedo_color = colour
                material.roughness = 0.62
                material.rim_enabled = true
                material.rim = 0.25
                glove_mesh.surface_set_material(0, material)
                var glove := MeshInstance3D.new()
                glove.mesh = glove_mesh
                glove.name = "Gloves"
                body.get_parent().add_child(glove)
                glove.skeleton = glove.get_path_to(body.get_node(body.skeleton))
                glove.skin = body.skin
                glove.lod_bias = body.lod_bias
                _gloves.append(glove)
                return

# One player's frame. Keys (all optional):
#   muscle   -0.6 wiry .. 1 powerful (legs, arms, chest, neck)
#   waist    -0.7 tight .. 0.6 soft
#   face_slim, head_small   0..1
#   hair_crop 0..1 how close the hair is cut (0 = the avatar's own style)
#   hair     colour name, (black, dark, brown, chestnut, blond, ginger)
#   shaved   bool, a buzz cut with the scalp showing through
#   stamina  0..1, drives breathing
func set_body(spec: Dictionary) -> void:
        _stamina = clampf(float(spec.get("stamina", 0.72)), 0.0, 1.0)
        var crop := clampf(float(spec.get("hair_crop", 0.0)), 0.0, 1.0)
        if spec.get("shaved", false):
                crop = 1.0
        for mesh: MeshInstance3D in _blend_meshes:
                for key in BODY_SHAPES:
                        var index := mesh.find_blend_shape_by_name(key)
                        if index >= 0:
                                mesh.set_blend_shape_value(index, crop if key == "hair_crop" else float(spec.get(key, 0.0)))
                # Hair cards cannot be half cut: they are either worn or folded away.
                var cards := mesh.find_blend_shape_by_name("hair_cards")
                if cards >= 0:
                        mesh.set_blend_shape_value(cards, 1.0 if crop > 0.55 else 0.0)
        _set_hair(String(spec.get("hair", "")), bool(spec.get("shaved", false)))

# Hair colours as the colour the finished hair should read, from black to ginger. The avatar's hair texture is
# a dark brown (mean 0.112, 0.091, 0.076), so each target is divided by that to get the albedo multiplier.
const HAIR_TARGETS := {
        "black": Color(0.035, 0.032, 0.03), "dark": Color(0.075, 0.055, 0.042), "brown": Color(0.16, 0.10, 0.065),
        "chestnut": Color(0.26, 0.13, 0.07), "blond": Color(0.62, 0.45, 0.22), "ginger": Color(0.45, 0.17, 0.07),
}
const HAIR_TEXTURE_MEAN := Color(0.112, 0.091, 0.076)

func _set_hair(colour: String, shaved: bool) -> void:
        if colour == "" and not shaved:
                return
        var target: Color = HAIR_TARGETS.get(colour, HAIR_TARGETS["black"])
        var mult := Color(target.r / HAIR_TEXTURE_MEAN.r, target.g / HAIR_TEXTURE_MEAN.g, target.b / HAIR_TEXTURE_MEAN.b)
        for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                for i in mesh.mesh.get_surface_count():
                        var material: StandardMaterial3D = mesh.mesh.surface_get_material(i)
                        if material != null and material.resource_name == "avatar_hair":
                                mesh.visible = not shaved
                                _own_material(mesh, i).albedo_color = mult

# Hands, forearms, shoulders, neck and head do not obey the captured pose rigidly: each is
# pulled to it by a damped spring (rotation, in the parent's frame), so quick moves
# overshoot a little and settle, and rhythmic ones trail by a fraction of a cycle.
# Runs on the clip's own pose, before the other layers add to it.
func _soft_joints(dt: float) -> void:
        if dt <= 0.0:
                return
        var snap := not _soft_ready or dt > 0.25
        for i in _soft_bone.size():
                var bone := _soft_bone[i]
                var target := _skel.get_bone_pose_rotation(bone)
                var q: Quaternion = _soft_q[i]
                if q.dot(target) < 0.0:
                        q = Quaternion(-q.x, -q.y, -q.z, -q.w)
                var w: Vector3 = _soft_w[i]
                var off := (target * q.inverse()).normalized()
                if snap or 2.0 * atan2(Vector3(off.x, off.y, off.z).length(), absf(off.w)) > 1.0:
                        # First frame, a cut, or a jump to another clip: no spring, just be there.
                        q = target
                        w = Vector3.ZERO
                else:
                        var k: float = _soft_k[i]
                        var c: float = _soft_c[i]
                        var left := dt
                        while left > 0.0001:
                                var h := minf(left, 1.0 / 90.0)
                                left -= h
                                var err := (target * q.inverse()).normalized()
                                if err.w < 0.0:
                                        err = Quaternion(-err.x, -err.y, -err.z, -err.w)
                                var v := Vector3(err.x, err.y, err.z)
                                var sine := v.length()
                                var e := v * (2.0 * atan2(sine, err.w) / sine) if sine > 0.00001 else v * 2.0
                                w += (e * k - w * c) * h
                                var step := w.length() * h
                                if step > 0.00001:
                                        q = (Quaternion(w.normalized(), step) * q).normalized()
                _soft_q[i] = q
                _soft_w[i] = w
                _skel.set_bone_pose_rotation(bone, q)
        _soft_ready = true

# Fitness on show: the chest rises and falls, shoulders lift with each breath, and the
# rate and depth grow with effort and tiredness (less for the fitter man). A tired
# player hunches slightly, keeps his eyes up, and starts to glisten.
func _vitality(dt: float, s: Dictionary) -> void:
        _tired = lerpf(_tired, clampf(float(s.get("fatigue", 0.0)), 0.0, 1.0), 1.0 - exp(-dt / 4.0))
        var effort := clampf(_tired + clampf(_speed / 8.0, 0.0, 1.0) * 0.5, 0.0, 1.2)
        var rate := 0.27 + 0.35 * effort
        _breath = fposmod(_breath + dt * rate * TAU, TAU)
        var quiet := 1.0 - _act_weight * 0.7
        var amount := (0.008 + 0.02 * effort) * lerpf(1.3, 0.8, _stamina) * quiet
        var wave := sin(_breath)
        _twist(_chest, Vector3(0, 0, 1), amount * wave)
        for i in 2:
                _twist(_clavicles[i], Vector3(1, 0, 0), amount * 0.9 * (wave * 0.5 + 0.5) * (1.0 if i == 0 else -1.0))
        if _tired > 0.02:
                _twist(_spine, Vector3(0, 0, 1), -0.07 * _tired * quiet)
                _twist(_neck, Vector3(0, 0, 1), 0.035 * _tired * quiet)
        if absf(_tired - _sweat) > 0.08:
                _sweat = _tired
                for mesh: MeshInstance3D in find_children("*", "MeshInstance3D", true, false):
                        for i in mesh.mesh.get_surface_count():
                                var own = mesh.get_surface_override_material(i)
                                var base = mesh.mesh.surface_get_material(i)
                                if own != null and base != null and base.resource_name == "head":
                                        own.roughness = lerpf(0.62, 0.44, _sweat)

func _dribble_posture(dt: float, on: bool) -> void:
        _posture = move_toward(_posture, 1.0 if on else 0.0, 3.5 * dt)
        if _posture <= 0.001:
                return
        _twist(_spine, Vector3(0, 0, 1), -0.14 * _posture)
        # Arm motion is owned exclusively by PoseRig; no secondary pose writer is allowed.

# Eyes on the ball, as far as the neck allows.
func _watch(dt: float, on: bool, ball: Vector3) -> void:
        var wanted := Vector2.ZERO
        if on:
                var eye := _skel.get_bone_global_pose(_head).origin
                var to: Vector3 = _skel.global_transform.affine_inverse() * ball - eye
                var yaw := atan2(-to.z, to.x)
                if absf(yaw) < 2.1:
                        wanted = Vector2(clampf(yaw, -0.95, 0.95), clampf(atan2(-to.y, Vector2(to.x, to.z).length()), -0.3, 0.45))
                        _scan_t -= dt
                        if Vector2(to.x, to.z).length() > 6.0 and _scan_t < 0.5:
                                # Quick check over the shoulder at the space and the men around him.
                                wanted = Vector2(_scan_side * 0.7, 0.0)
                                if _scan_t < 0.0:
                                        _scan_t = 2.2 + _rng.randf() * 2.2
                                        _scan_side = -_scan_side
        _look = _look.lerp(wanted, 1.0 - exp(-dt / 0.16))
        var free := 1.0 - (_act_weight if _move_clip == "" else 0.0) * 0.6
        var yaw := _look.x * free
        var down := _look.y * free
        _twist(_neck, Vector3.UP, yaw * 0.4)
        _twist(_head, Vector3.UP, yaw * 0.6)
        var side := Basis(Vector3.UP, yaw) * Vector3(0, 0, 1)
        _twist(_neck, side, -down * 0.4)
        _twist(_head, side, -down * 0.5)

# Puts one boot (0 left, 1 right) on a world-space point.
func step_on(foot: int, target: Vector3, weight: float) -> void:
        if weight <= 0.01:
                return
        var inverse := _skel.global_transform.affine_inverse()
        var goal := inverse * target
        var hip := _skel.get_bone_global_pose(_legs[foot][0]).origin
        var at := _skel.get_bone_global_pose(_legs[foot][2]).origin
        # Out of reach: leave the running leg alone rather than stretching it.
        var unit := inverse.basis.x.length()
        var far := clampf((goal.distance_to(hip) / unit - 0.95) / 0.35, 0.0, 1.0)
        if goal.distance_to(at) / unit > 1.1:
                return
        _two_bone(_legs[foot][0], _legs[foot][1], _legs[foot][2], goal, weight * (1.0 - far))

# Debug tooling (scripts/debug/body_debug.gd): the live skeleton to draw.
func skeleton_node() -> Skeleton3D:
        return _skel

func pelvis_position() -> Vector3:
        return _skel.global_transform * _skel.get_bone_global_pose(_pelvis).origin

# World position between the hands (or in the right hand for a one-armed throw).
func hands_position(right_only: bool = false) -> Vector3:
        var sum := Vector3.ZERO
        var count := 0
        for i in 2:
                if right_only and i == 0:
                        continue
                var wrist: Vector3 = _skel.global_transform * _skel.get_bone_global_pose(_arms[i][2]).origin
                var elbow: Vector3 = _skel.global_transform * _skel.get_bone_global_pose(_arms[i][1]).origin
                sum += wrist + (wrist - elbow).normalized() * 0.1
                count += 1
        return sum / count

# Pulls both hands towards a world-space ball position.
func reach(target: Vector3, weight: float) -> void:
        if weight <= 0.01:
                return
        var inverse := _skel.global_transform.affine_inverse()
        var unit := inverse.basis.x.length()            # skeleton units per metre
        var across := (inverse.basis * global_transform.basis.x).normalized()
        var centre := inverse * target
        for i in 2:
                var upper: int = _arms[i][0]
                var shoulder := _skel.get_bone_global_pose(upper).origin
                var hand_target := centre + across * (0.1 if i == 0 else -0.1) * unit
                hand_target -= (hand_target - shoulder).normalized() * 0.09 * unit
                _two_bone(upper, _arms[i][1], _arms[i][2], hand_target, weight)

func _two_bone(upper: int, fore: int, hand: int, target: Vector3, weight: float) -> void:
        var gu := _skel.get_bone_global_pose(upper)
        var gf := _skel.get_bone_global_pose(fore)
        var gh := _skel.get_bone_global_pose(hand)
        var s := gu.origin
        var e := gf.origin
        var h := gh.origin
        var goal := h.lerp(target, weight)
        var a := e.distance_to(s)
        var b := h.distance_to(e)
        # A limb is never quite straight: a locked elbow or knee looks mechanical.
        var d := clampf(goal.distance_to(s), absf(a - b) + a * 0.02, (a + b) * 0.985)
        var current := (s - e).angle_to(h - e)
        var wanted := acos(clampf((a * a + b * b - d * d) / (2.0 * a * b), -1.0, 1.0))
        var axis := (s - e).cross(h - e)
        if axis.length_squared() < 0.000001:
                axis = gf.basis.z
        var bend := Basis(axis.normalized(), wanted - current)
        var moved := e + bend * (h - e)
        var from := (moved - s).normalized()
        var to := (goal - s).normalized()
        if from.dot(to) < -0.999:
                return
        var swing := Basis(Quaternion(from, to))
        var parent := _skel.get_bone_global_pose(_skel.get_bone_parent(upper))
        var upper_basis := parent.basis.inverse() * (swing * gu.basis)
        var fore_basis := gu.basis.inverse() * (bend * gf.basis)
        _skel.set_bone_pose_rotation(upper, upper_basis.orthonormalized().get_rotation_quaternion())
        _skel.set_bone_pose_rotation(fore, fore_basis.orthonormalized().get_rotation_quaternion())

# ---- procedural body (pose_rig.gd, action_poses.gd, ragdoll_body.gd) -------------------------------------
# Creates the gait component, the full-body pose rig, the per-action pose generators and the ragdoll,
# or refreshes them after the body changed size (a substitute comes on). `tuning` is
# data/match.json > procedural_locomotion. There are no animation clips: the pose is built from rest.
func set_procedural(tuning: Dictionary) -> void:
        if _loco != null:
                _loco.refresh()
                return
        var loco := ProceduralLocomotion.new()
        # This body's own flexibility scales every anatomical joint limit.
        loco.flexibility = flexibility
        for key in tuning:
                if key in loco:
                        loco.set(key, int(tuning[key]) if typeof(loco.get(key)) == TYPE_INT else tuning[key])
        add_child(loco)
        if _skel == null:
                push_error("P90 player contract failed: set_procedural called before the canonical model was loaded.")
                get_tree().quit(1)
                return
        if not loco.setup(_skel, self):
                push_error("P90 locomotion contract failed: canonical P90 skeleton calibration failed.")
                get_tree().quit(1)
                loco.queue_free()
                return
        loco.calibrate_from_rest()
        var rig := PoseRig.new()
        rig.flexibility = flexibility
        if not rig.setup(loco, _skel, self, _rng.randi()):
                push_error("P90 pose contract failed: required bones or rest-pose measurements are invalid.")
                get_tree().quit(1)
                loco.queue_free()
                return
        _loco = loco
        _rig = rig
        _poses = ActionPoses.new(rig)
        _ragdoll = RagdollBody.new()
        _ragdoll.setup(rig, _skel, self)

# True while the body on screen is the procedural one (always, once set up).
func procedural_legs() -> bool:
        return _rig != null

# The CMU clips own the body during plain forward locomotion and strike
# actions (kick_actions in cm_mocap). Everything else — the idle stance,
# sideways/backwards shuffle, celebrations, throw-ins, ball carries, falls,
# keeper work — stays procedural. Ownership flips go through the same
# capture/blend the ragdoll exit uses, so handing the body over dissolves
# over ~0.3 s in both directions instead of popping.
func _cm_decide(dt: float, s: Dictionary, action: String, speed: float, backwards: bool) -> bool:
        if _cm == null:
                return false
        var kick: bool = action in cm_mocap.get("kick_actions", ["pass", "shot", "cross", "punt", "fake_shot"])
        # Hysteresis on the idle threshold so hovering at walking pace does not
        # toggle ownership every other frame.
        var min_speed := float(cm_mocap.get("min_speed", 0.35))
        if _cm_own:
                min_speed *= 0.7
        var own: bool = kick or (action == "" and not bool(s.celebrate) and not bool(s.throw_hold) \
                        and not bool(s.holding) and speed > min_speed and not backwards \
                        and _side < float(cm_mocap.get("max_side", 0.6)))
        if own:
                var was_kicking := _cm.is_kicking()
                if not _cm_own and _ragdoll != null:
                        # Taking over from the rig: dissolve from the pose it just drew.
                        _ragdoll.capture()
                        _fade = 1.0
                elif _cm_own and _cm_kick_prev and not was_kicking:
                        # The kick clip just ended under our feet: dissolve into locomotion.
                        if _ragdoll != null:
                                _ragdoll.capture()
                                _fade = 1.0
                if kick:
                        if int(s.serial) != _cm_kick_serial:
                                _cm_kick_serial = int(s.serial)
                                var kick_meta: Dictionary = _meta.get(action, {})
                                _cm.play_kick(float(kick_meta.get("length", 1.2)), float(kick_meta.get("contact", 0.533)))
                else:
                        _cm.set_speed(speed, _phase)
                _cm_kick_prev = _cm.is_kicking()
                _cm.tick(dt)
                if _fade > 0.0 and _ragdoll != null:
                        _fade = maxf(0.0, _fade - dt / 0.3)
                        _ragdoll.blend(smoothstep(0.0, 1.0, _fade))
        elif _cm_own:
                _cm_kick_prev = false
                _cm.suspend()
                if _ragdoll != null:
                        # Handing the body back: capture the clip pose for the rig's fade.
                        _ragdoll.capture()
                        _fade = 1.0
                        _cm_handoff = true
        _cm_own = own
        return own

# Lightweight life on top of the captured base pose: the mocap clip already
# carries torso lean, arm swing and head motion, so only the additive layers
# run here. The heavy procedural systems (spring body, athletic tone, dribble
# posture, receive reach, keeper stance, silhouette lifts) stay off while the
# capture owns the body — they are tuned for the rig's own poses and would
# fight the clip.
# The CMU runs are a hunched, head-down, curled-spine capture: the trunk bends like a "B" and the clip's
# spine rotations blend softly into each other, which reads as a sponge. A footballer runs with a stiff,
# upright trunk: a straight spine with one controlled forward lean (a few degrees walking, ~12 deg sprinting),
# the head level and the eyes up. So while the clip owns plain forward locomotion the spine chain is pulled
# onto its straight rest pose (keeping only a little of the clip's own twist and sway for the arm-swing
# counter-rotation) and the lean is added back as a single deliberate pitch spread over the chain.
func _cm_upright(action: String) -> void:
        if action != "":
                return
        var k := smoothstep(0.4, 1.6, _speed) * smoothstep(0.5, 0.85, _local.x / maxf(0.01, _speed))
        if k < 0.01:
                return
        var chain := [_waist, _spine, _skel.find_bone("Bip01 Spine2"), _neck, _head]
        var keep := [0.30, 0.30, 0.30, 0.15, 0.10]
        for i in chain.size():
                var bone: int = chain[i]
                if bone < 0:
                        continue
                var rest := _skel.get_bone_rest(bone).basis.get_rotation_quaternion()
                var cur := _skel.get_bone_pose_rotation(bone)
                _skel.set_bone_pose_rotation(bone, rest.slerp(cur, lerpf(1.0, float(keep[i]), k)))
        # The straight spine now inherits whatever the clip does to the pelvis (the run clip pitches it a long
        # way forward), so measure the real trunk axis and drive it to the wanted lean in the body frame.
        var lean := 0.04 + 0.19 * smoothstep(1.2, 7.0, _speed)
        var s2 := _skel.find_bone("Bip01 Spine2")
        var base := _skel.get_bone_global_pose(_waist).origin
        var top := _skel.get_bone_global_pose(_neck).origin
        var axis := top - base
        var pitch := atan2(axis.x, axis.y)                  # +X is forward: positive is leaning forward
        var fix := clampf((lean - pitch) * k, -0.9, 0.9)    # positive = lean less... applied below as extension
        _twist(_waist, Vector3(0, 0, 1), -fix * 0.30)
        _twist(_spine, Vector3(0, 0, 1), -fix * 0.40)
        if s2 >= 0:
                _twist(s2, Vector3(0, 0, 1), -fix * 0.30)
        # Head level with the horizon whatever the trunk does.
        var tilt := atan2((_skel.get_bone_global_pose(_head).origin - _skel.get_bone_global_pose(_neck).origin).x,
                        (_skel.get_bone_global_pose(_head).origin - _skel.get_bone_global_pose(_neck).origin).y)
        _twist(_neck, Vector3(0, 0, 1), clampf(tilt * 0.5, -0.5, 0.5) * k)
        _twist(_head, Vector3(0, 0, 1), clampf(tilt * 0.4, -0.5, 0.5) * k)

func _cm_layers(dt: float, s: Dictionary, action: String) -> void:
        _cm_arms(dt, s, action)
        _cm_upright(action)
        _soft_joints(dt)
        if _head >= 0 and head_scale != 1.0:
                _skel.set_bone_pose_scale(_head, Vector3.ONE * head_scale)
        if detail < 1:
                _vitality(dt, s)
                _cloth(dt)
                _flinch = float(s.get("flinch", 0.0))
                _flinch_pose(s.ball)
        _watch(dt, s.look and (action == "" or action in ["pass", "shot", "cross", "control", "chest", "punt", "fake_shot"]), s.ball)
        _apply_lean()

# One frame of the whole body. Falls are a ragdoll; everything else is a generator's targets run through
# the rig's springs and IK. Leaving a ragdoll cross-fades from its last pose into the get-up.
func _rig_update(dt: float, s: Dictionary, action: String, speed: float) -> void:
        if _rig == null or _poses == null or _ragdoll == null:
                push_error("P90 animation contract failed: the canonical procedural body stack is not initialized.")
                get_tree().quit(1)
                return
        var face: Vector2 = s.face
        _rig.set_frame(face)
        var core = s.get("loco")
        var pose_name := action
        if action == "":
                if bool(s.throw_hold):
                        pose_name = "throw_hold"
                elif bool(s.celebrate) and (speed < 1.5 or int(s.get("celebrate_style", 0)) != 0):
                        pose_name = "cheer"
        if action.begins_with("fall"):
                if not _ragdoll.active or int(s.serial) != _fall_serial:
                        _fall_serial = int(s.serial)
                        var j: Vector2 = s.get("jolt", Vector2.ZERO).limit_length(3.5)
                        var push := Vector3(j.dot(face), 0.0, j.dot(Vector2(-face.y, face.x))) * 0.8
                        # Carry the player's actual approach velocity into the fall. Starting every
                        # ragdoll from zero erased sprint momentum and made collisions look staged.
                        var fall_velocity := Vector3(_local.x, 0.0, _local.y).limit_length(8.5) * 0.72
                        _ragdoll.start(fall_velocity, push, action == "fall")
                _ragdoll.step(dt)
                _ragdoll.apply()
                return
        var fresh := false
        if _ragdoll.active:
                _ragdoll.capture()
                _ragdoll.stop()
                _fade = 1.0
                fresh = true
        if _cm_handoff:
                # The CMU clip just handed the body back: the same spring continuity
                # leaving a ragdoll gets, starting from the captured clip pose.
                _cm_handoff = false
                fresh = true
        # "" is the plain locomotion state (no action): the stance generator owns it and
        # needs no clip timing, so it is the one pose allowed to live outside anim_meta.
        if pose_name != "" and not _meta.has(pose_name):
                push_error("P90 action contract failed: missing timing metadata for action '%s'." % pose_name)
                get_tree().quit(1)
                return
        var info: Dictionary = _meta.get(pose_name, {})
        _poses.alert = _alert
        _poses.keeper = _is_keeper
        var t := float(s.action_time) if action != "" else 0.0
        _poses.generate(s, pose_name, t, float(info.get("length", 1.0)), float(info.get("contact", 0.2)), core, _clock, smoothstep(1.0, 4.0, _speed))
        if fresh:
                _poses.yaw0 = _ragdoll.lying_yaw(action == "getup_back")
                _poses.generate(s, pose_name, t, float(info.get("length", 1.0)), float(info.get("contact", 0.2)), core, _clock, 0.0)
                _rig.snap()
        _rig.solve(dt, s.velocity, face, core, float(s.get("loco_back", 0.0)), detail)
        if _fade > 0.0:
                _fade = maxf(0.0, _fade - dt / 0.3)
                _ragdoll.blend(smoothstep(0.0, 1.0, _fade))


# Cloth: the hem trails the motion and swings with each change of speed or direction, on a damped spring
# (so it overshoots a little and settles), and ripples faster the quicker the player moves.
func _update_cloth(dt: float, velocity: Vector2) -> void:
        if dt <= 0.0 or _cloth_mats.is_empty():
                return
        if _fabric != null and _fabric.is_simulating():
                return
        var v := Vector3(velocity.x, 0.0, -velocity.y)
        var acc := (v - _hem_prev) / dt
        _hem_prev = v
        acc = acc.limit_length(14.0)
        var target := -v * 0.0045
        target.y = 0.003 * minf(v.length(), 6.0)                 # the hem lifts a little at pace
        var left := minf(dt, 0.1)
        while left > 0.0001:
                var h := minf(left, 1.0 / 120.0)
                left -= h
                _hem_v += ((target - _hem) * 70.0 - _hem_v * 5.5 - acc * 0.30) * h
                _hem += _hem_v * h
        _hem = _hem.limit_length(0.02)
        var flutter := 0.15 + smoothstep(0.4, 6.0, v.length()) * 0.85
        for m: ShaderMaterial in _cloth_mats:
                m.set_shader_parameter("cloth_push", _hem)
                m.set_shader_parameter("cloth_flutter", flutter)
                m.set_shader_parameter("cloth_time", _clock)
                m.set_shader_parameter("cloth_phase", _hem_phase)


# Arms for the captured run: swung by the gait against the clip's own legs (see PoseRig.solve_arms_only).
# Kicks keep the clip's arms, which carry the balance of the strike.
func _cm_arms(dt: float, s: Dictionary, action: String) -> void:
        if _rig == null or _skel == null or action != "":
                return
        var core = s.get("loco")
        if core == null or _legs.size() < 2:
                return
        # Antisymmetric stride phase from where the two feet are relative to each other: the pelvis bone
        # sits behind the feet's centre in this skeleton, which biased both arms to the same side.
        var fa := _skel.get_bone_global_pose(_legs[0][2]).origin
        var fb := _skel.get_bone_global_pose(_legs[1][2]).origin
        var reach := clampf((fa.x - fb.x) / 0.62, -1.0, 1.0)
        var n := [reach, -reach]
        var sp := smoothstep(0.2, 4.5, _speed)
        var amount: float = _rig.loco.arm_swing_amount
        var swing_sp := smoothstep(0.2, 3.0, _speed)
        var swing := []
        for j in 2:
                var a: float = -amount * swing_sp * float(n[j])
                swing.append(a * 0.55 if a > 0.0 else a * 1.15)
        _rig.solve_arms_only(dt, s.face, core, swing, lerpf(0.9, 1.6, sp))
