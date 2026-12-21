extends SceneTree
## Integration test: the P90_Character avatar (models/player_01.glb) driven
## through the game's own PlayerView pipeline as both an outfield player and keeper.
##
## Run: godot --headless --path . --script res://tests/player01_integration.gd
## Exit 0 on pass. Last line: PLAYER01-INTEGRATION-PASS / PLAYER01-INTEGRATION-FAIL.
##
## What it proves:
##   - the bone-name and facing contract holds (Bip01 names, skeleton +X
##     forward, view +Z forward), so the whole procedural motion stack sets up
##     (ProceduralLocomotion, PoseRig, ActionPoses, RagdollBody)
##   - the body moves with sane numbers through idle / walk / jog / sprint /
##     a sideways shuffle / pass / shot / header / a fall (ragdoll) / the
##     get-up / a celebration: pelvis height, feet near the ground, facing
##     forward, swinging legs, no NaN anywhere
##   - the P90 kit is not overridden by the team-kit texture pass
##   - keeper and outfield setup both work on the single canonical model

const PlayerView := preload("res://scripts/player_view.gd")

const DT := 1.0 / 60.0
const REFERENCE_HEIGHT := 1.82

var _fails := 0
var _view = null
var _skel: Skeleton3D
var _pelvis := -1
var _spine1 := -1
var _toe_l := -1
var _toe_r := -1
var _foot_l := -1
var _hand_l := -1
var _hand_r := -1
var _world := Vector3.ZERO
var _started := false


func _process(_delta: float) -> bool:
        if _started:
                return false
        _started = true
        _run()
        return false


func _fail(msg: String) -> void:
        _fails += 1
        print("  FAIL[%s]: %s" % [_avatar_name, msg])


var _avatar_name := "?"


func _run() -> void:
        var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/match.json"))
        var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/anim_meta.json"))
        var kit: Texture2D = load("res://textures/home_1.png")

        _run_avatar("01", cfg, meta, kit, true)
        _run_avatar("01", cfg, meta, kit, false)

        if _fails == 0:
                print("PLAYER01-INTEGRATION-PASS")
                quit(0)
        else:
                print("PLAYER01-INTEGRATION-FAIL (%d)" % _fails)
                quit(1)


func _run_avatar(avatar: String, cfg: Dictionary, meta: Dictionary, kit: Texture2D, keeper: bool) -> void:
        _avatar_name = "%s%s" % [avatar, " keeper" if keeper else " outfield"]
        print("---- P90_Character / %s ----" % ("keeper" if keeper else "outfield"))
        var view := PlayerView.new()
        root.add_child(view)
        view.setup(avatar, kit, cfg.locomotion, meta, keeper, 0.123)
        var native: float = float(cfg.anthropometry.avatar_height_m[avatar])
        var tall: float = REFERENCE_HEIGHT / native
        view.scale = Vector3(tall, tall, tall)
        view.head_scale = 0.95
        view.set_procedural(cfg.get("procedural_locomotion", {}))
        if not view.procedural_legs():
                _fail("procedural rig did not set up (a bone lookup failed)")
                return
        _view = view
        _world = Vector3.ZERO
        _grab_bones(view)
        print("  bones=%d leg=%.3f m ankle=%.3f m stand_h=%.3f m scale=%.3f" % [
                        _skel.get_bone_count(), view._loco.leg_metres, view._loco.ankle_metres,
                        view._loco.leg_metres + view._loco.ankle_metres, tall])
        if absf(view._loco.ankle_metres - 0.067 * tall) > 0.03:
                _fail("ankle height %.3f m is not the ~7 cm ankle of this rig (unit bug?)" % view._loco.ankle_metres)
        _check_kit_intact(view)
        view.set_detail(1)
        view.set_detail(0)
        view.set_lite(true)
        view.set_lite(false)

        _phase("idle", 1.2, Vector2.ZERO, Vector2(1, 0), "", 0, [0.80, 1.10], true)
        _phase("walk", 2.5, Vector2(1.2, 0), Vector2(1, 0), "", 0, [0.74, 1.08], true)
        _phase("jog", 2.5, Vector2(3.5, 0), Vector2(1, 0), "", 0, [0.74, 1.08], true)
        _phase("sprint", 2.0, Vector2(6.5, 0), Vector2(1, 0), "", 0, [0.70, 1.08], true)
        # Regression: sprint and turning must visibly drive the presentation root lean.
        if absf(view._lean.rotation.x) < 0.04:
                _fail("sprint body lean is missing or too small")
        for turn_tick in 30:
                var face := Vector2.from_angle(float(turn_tick + 1) / 30.0 * 0.8)
                view.advance(DT, _state(Vector2(6.5, 0.0), face, "", 0, float(turn_tick) * DT, false))
        if absf(view._lean.rotation.z) < 0.02:
                _fail("turning body bank is missing or too small")
        _phase("shuffle", 1.6, Vector2(0, -3.0), Vector2(1, 0), "", 0, [0.70, 1.08], true)
        _phase("pass", 0.9, Vector2(1.0, 0), Vector2(1, 0), "pass", 1, [0.68, 1.10], true)
        _phase("shot", 1.2, Vector2(1.0, 0), Vector2(1, 0), "shot", 2, [0.68, 1.10], true)
        _phase("header", 1.0, Vector2(0.5, 0), Vector2(1, 0), "header", 3, [0.65, 1.35], true)
        _phase("fall", 1.3, Vector2(2.0, 0), Vector2(1, 0), "fall", 4, [0.02, 1.05], false)
        _phase("getup", 2.4, Vector2.ZERO, Vector2(1, 0), "getup", 5, [0.02, 1.10], false)
        _phase("cheer", 1.5, Vector2.ZERO, Vector2(1, 0), "cheer", 6, [0.80, 1.15], true)
        view.queue_free()


func _grab_bones(view) -> void:
        _skel = view.find_children("*", "Skeleton3D", true, false)[0]
        _pelvis = _skel.find_bone("Bip01 Pelvis")
        _spine1 = _skel.find_bone("Bip01 Spine1")
        _toe_l = _skel.find_bone("Bip01 L Toe0")
        _toe_r = _skel.find_bone("Bip01 R Toe0")
        _foot_l = _skel.find_bone("Bip01 L Foot")
        _hand_l = _skel.find_bone("Bip01 L Hand")
        _hand_r = _skel.find_bone("Bip01 R Hand")


func _check_kit_intact(view) -> void:
        var meshes: Array = view.find_children("*", "MeshInstance3D", true, false)
        if meshes.size() < 8:
                _fail("expected 9 meshes on avatar 01, found %d" % meshes.size())
        var jersey: MeshInstance3D = null
        for m: MeshInstance3D in meshes:
                if m.name.to_lower().contains("polo_shirt"):
                        jersey = m
        if jersey == null:
                _fail("jersey mesh not found by name")
                return
        for i in jersey.mesh.get_surface_count():
                if jersey.get_surface_override_material(i) != null:
                        _fail("jersey mesh has an override material (the P90 kit must stay)")
        for m: MeshInstance3D in meshes:
                for i in m.mesh.get_surface_count():
                        var mat: StandardMaterial3D = m.mesh.surface_get_material(i)
                        if mat != null and mat.resource_name.begins_with("body") and m.get_surface_override_material(i) != null:
                                _fail("team-kit texture overrode material %s" % mat.resource_name)


func _state(vel: Vector2, face: Vector2, action: String, serial: int, t: float, celebrate: bool) -> Dictionary:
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
                "ball": _world + Vector3(5.0, 0.11, 1.0),
        }


func _phase(name: String, seconds: float, vel: Vector2, face: Vector2,
                action: String, serial: int, pelvis_band: Array, check_facing: bool) -> void:
        var t := 0.0
        var pelvis_min := 9.0
        var pelvis_max := 0.0
        var foot_max := 0.0
        var foot_min := 9.0
        var swing := -9.0
        var swing_back := 9.0
        # facing: averaged ahead-ness of the forward foot (metres) and its side offset
        var ahead_acc := 0.0
        var lateral_acc := 0.0
        var hand_l_start := Vector3.ZERO
        var hand_r_start := Vector3.ZERO
        var hand_l_range := 0.0
        var hand_r_range := 0.0
        var pelvis_yaw_min := 9.0
        var pelvis_yaw_max := -9.0
        var chest_yaw_min := 9.0
        var chest_yaw_max := -9.0
        var samples := 0
        var to_world := Vector3(face.x, 0.0, -face.y)
        var side_world := Vector3(to_world.z, 0.0, -to_world.x)
        while t < seconds:
                _world += Vector3(vel.x, 0.0, -vel.y) * DT
                _view.position = _world
                _view.rotation.y = atan2(face.x, -face.y)
                _view.advance(DT, _state(vel, face, action, serial, t, name == "cheer"))
                t += DT
                if fmod(t, 0.2) < DT:
                        var xf: Transform3D = _skel.global_transform
                        var pel: Vector3 = xf * _skel.get_bone_global_pose(_pelvis).origin
                        var tl: Vector3 = xf * _skel.get_bone_global_pose(_toe_l).origin
                        var tr: Vector3 = xf * _skel.get_bone_global_pose(_toe_r).origin
                        var fl: Vector3 = xf * _skel.get_bone_global_pose(_foot_l).origin
                        var hl: Vector3 = _skel.get_bone_global_pose(_hand_l).origin
                        var hr: Vector3 = _skel.get_bone_global_pose(_hand_r).origin
                        var pelvis_yaw: float = _skel.get_bone_pose_rotation(_pelvis).get_euler().y
                        var chest_yaw: float = _skel.get_bone_pose_rotation(_spine1).get_euler().y
                        pelvis_yaw_min = minf(pelvis_yaw_min, pelvis_yaw)
                        pelvis_yaw_max = maxf(pelvis_yaw_max, pelvis_yaw)
                        chest_yaw_min = minf(chest_yaw_min, chest_yaw)
                        chest_yaw_max = maxf(chest_yaw_max, chest_yaw)
                        if samples == 0:
                                hand_l_start = hl
                                hand_r_start = hr
                        else:
                                hand_l_range = maxf(hand_l_range, hl.distance_to(hand_l_start))
                                hand_r_range = maxf(hand_r_range, hr.distance_to(hand_r_start))
                        for v in [pel, tl, tr, fl, hl, hr]:
                                if not (is_finite(v.x) and is_finite(v.y) and is_finite(v.z)):
                                        _fail("NaN in %s at t=%.2f" % [name, t])
                                        return
                        pelvis_min = minf(pelvis_min, pel.y)
                        pelvis_max = maxf(pelvis_max, pel.y)
                        foot_min = minf(foot_min, fl.y)
                        foot_max = maxf(foot_max, fl.y)
                        # the forward foot of the two
                        var al: float = (tl - pel).dot(to_world)
                        var ar: float = (tr - pel).dot(to_world)
                        var fwd_foot: Vector3 = tl if al >= ar else tr
                        ahead_acc += maxf(al, ar)
                        lateral_acc += absf((fwd_foot - pel).dot(side_world))
                        samples += 1
                        var along_l: float = (tl - pel).dot(to_world)
                        swing = maxf(swing, along_l)
                        swing_back = minf(swing_back, along_l)
        var move_name := name in ["jog", "sprint"]
        print("  %-8s pelvis=[%.3f, %.3f] foot=[%.3f, %.3f] swing=%.2f m fwd_foot=%.3f m side=%.3f m hands=[%.3f, %.3f] m" % [
                        name, pelvis_min, pelvis_max, foot_min, foot_max, swing - swing_back,
                        ahead_acc / maxi(1, samples), lateral_acc / maxi(1, samples), hand_l_range, hand_r_range])
        print("           upper-body yaw range: pelvis=%.3f rad chest=%.3f rad" % [
                        pelvis_yaw_max - pelvis_yaw_min, chest_yaw_max - chest_yaw_min])
        if name in ["walk", "jog", "sprint"] and (hand_l_range < 0.025 or hand_r_range < 0.025):
                _fail("%s: shoulder-led arm swing is missing (hand ranges L=%.3f m R=%.3f m)" % [name, hand_l_range, hand_r_range])
        if name in ["walk", "jog"] and (pelvis_yaw_max - pelvis_yaw_min < 0.035 or chest_yaw_max - chest_yaw_min < 0.035):
                _fail("%s: pelvis/chest counter-rotation is missing (pelvis=%.3f rad chest=%.3f rad)" % [
                        name, pelvis_yaw_max - pelvis_yaw_min, chest_yaw_max - chest_yaw_min])
        if name == "shot" and (hand_l_range < 0.05 or hand_r_range < 0.05):
                _fail("shot: whole-body arm counterbalance is missing (hand ranges L=%.3f m R=%.3f m)" % [hand_l_range, hand_r_range])
        if pelvis_min < pelvis_band[0] or pelvis_max > pelvis_band[1]:
                _fail("%s: pelvis height [%.3f, %.3f] outside %s" % [name, pelvis_min, pelvis_max, str(pelvis_band)])
        if foot_min < -0.15 or foot_max > 0.55:
                _fail("%s: left foot height [%.3f, %.3f] outside [-0.15, 0.55] (sinking or floating)" % [name, foot_min, foot_max])
        if check_facing:
                # A character rotated 90 deg away from its motion puts the forward foot
                # ~0 m ahead and ~0.5+ m to the side; kicks legitimately spread the feet
                # sideways (the legacy avatar reaches 0.38 m in pass/shot), so the side
                # band is wide on purpose.
                var mean_ahead: float = ahead_acc / maxi(1, samples)
                var mean_side: float = lateral_acc / maxi(1, samples)
                if mean_ahead < 0.04 or mean_side > 0.45:
                        _fail("%s: forward foot %.3f m ahead / %.3f m to the side — character not facing its motion" % [
                                        name, mean_ahead, mean_side])
        if move_name and (swing - swing_back) < 0.12:
                _fail("%s: legs are not swinging (stride %.3f m)" % [name, swing - swing_back])
        if name == "fall" and pelvis_max > 0.95:
                _fail("fall: body never went down (pelvis max %.3f)" % pelvis_max)
        if name == "getup" and pelvis_max < 0.75:
                _fail("getup: body never came back up (pelvis max %.3f)" % pelvis_max)
