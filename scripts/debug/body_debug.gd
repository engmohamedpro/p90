# BodyDebug: the match's body inspector (roadmap item 1 of
# documentation/procedural_football_locomotion.md). F5 turns it on, F6 walks
# through the 22 players and the referee.
#
# For ONE body at a time it draws, in world space:
#   - the live skeleton as coloured lines: gold torso/neck/head, cyan legs,
#     magenta arms, grey anything else (props, nubs)
#   - the gait core's feet: green cross = planted (world-fixed), amber cross =
#     swinging, red ring = the swing's predicted landing spot
#   - a drift line between a planted foot's commanded position and the visible
#     ankle joint (red when further than 3 cm): that line is planted-foot sliding
# and returns a text readout (speed, action timing, foot phase, pelvis heights,
# leg reach, planted drift) for the HUD label.
#
# Debug-only: it rebuilds its line arrays every frame (no allocation promises),
# reads only public state, and runs after render() so it sees final poses.
extends Node3D

const COLOR_TORSO := Color(1.0, 0.85, 0.25, 0.9)
const COLOR_LEG := Color(0.25, 0.9, 1.0, 0.9)
const COLOR_ARM := Color(1.0, 0.4, 0.9, 0.9)
const COLOR_OTHER := Color(0.8, 0.8, 0.8, 0.7)
const COLOR_PLANTED := Color(0.2, 1.0, 0.35, 0.95)
const COLOR_SWING := Color(1.0, 0.72, 0.1, 0.95)
const COLOR_LAND := Color(1.0, 0.2, 0.2, 0.95)
const COLOR_DRIFT_OK := Color(1.0, 1.0, 1.0, 0.45)
const COLOR_DRIFT_BAD := Color(1.0, 0.3, 0.15, 0.95)
const DRIFT_WARN_M := 0.03          # the plan's "planted foot drift under 3 cm"
const ANKLE := ["Bip01 L Foot", "Bip01 R Foot"]
const THIGH := ["Bip01 L Thigh", "Bip01 R Thigh"]

var last_bone_lines := 0
var last_readout := ""

var _mesh := MeshInstance3D.new()
var _array_mesh := ArrayMesh.new()
var _material := StandardMaterial3D.new()

func _ready() -> void:
        _material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
        _material.vertex_color_use_as_albedo = true
        _material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
        _material.no_depth_test = true
        _material.cull_mode = BaseMaterial3D.CULL_DISABLED
        _mesh.mesh = _array_mesh
        add_child(_mesh)

# Draw one body and return the HUD readout. index 0..21 = player, 22 = referee.
# Call after render() so the skeleton poses are this frame's finals.
func update_and_readout(sim, views: Array, index: int) -> String:
        var body = sim.players[index] if index < 22 else sim.referee
        var view = views[index]
        var lines: PackedVector3Array = []
        var cols: PackedColorArray = []

        if view.skeleton_node() != null:
                _draw_skeleton(view, lines, cols)
        last_bone_lines = lines.size() / 2

        var core = null
        if index < sim.feet.cores.size():
                core = sim.feet.cores[index]
        var feet_on: bool = core != null and sim.feet.enabled
        if feet_on:
                _draw_feet(core, view, lines, cols)

        _array_mesh.clear_surfaces()
        if not lines.is_empty():
                var arrays := []
                arrays.resize(Mesh.ARRAY_MAX)
                arrays[Mesh.ARRAY_VERTEX] = lines
                arrays[Mesh.ARRAY_COLOR] = cols
                _array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)

        last_readout = _readout(body, view, core, feet_on, index == 22)
        return last_readout

# ---- skeleton -----------------------------------------------------------------------------

func _draw_skeleton(view, lines: PackedVector3Array, cols: PackedColorArray) -> void:
        var skel: Skeleton3D = view.skeleton_node()
        var xf: Transform3D = skel.global_transform
        for i in skel.get_bone_count():
                var parent := skel.get_bone_parent(i)
                if parent < 0:
                        continue
                var col := _bone_color(skel.get_bone_name(i))
                lines.push_back(xf * skel.get_bone_global_pose(parent).origin)
                lines.push_back(xf * skel.get_bone_global_pose(i).origin)
                cols.push_back(col)
                cols.push_back(col)

func _bone_color(bone: String) -> Color:
        if bone.contains("Thigh") or bone.contains("Calf") or bone.contains("Foot") or bone.contains("Toe"):
                return COLOR_LEG
        if bone.contains("Arm") or bone.contains("Hand") or bone.contains("Finger") or bone.contains("Clavicle"):
                return COLOR_ARM
        if bone.contains("Pelvis") or bone.contains("Spine") or bone.contains("Neck") or bone.contains("Head"):
                return COLOR_TORSO
        return COLOR_OTHER

# ---- gait core feet ------------------------------------------------------------------------

# sim-space (x, z) + sole height -> world space (x, y, -z), as everywhere in main.gd.
func _foot_world(xz: Vector2, h: float) -> Vector3:
        return Vector3(xz.x, h, -xz.y)

# World-space joint of a named bone on this body's skeleton.
func _bone_world(view, bone_name: String) -> Vector3:
        var skel: Skeleton3D = view.skeleton_node()
        var b := skel.find_bone(bone_name)
        if b < 0:
                return view.global_position
        return skel.global_transform * skel.get_bone_global_pose(b).origin

func _draw_feet(core, view, lines: PackedVector3Array, cols: PackedColorArray) -> void:
        for i in 2:
                var planted: bool = core.swinging[i] == 0
                var at := _foot_world(core.foot_xz[i], maxf(0.02, core.foot_h[i]))
                # Foot cross: 22 cm, flat on the grass, pointing where the toes point.
                var c := COLOR_PLANTED if planted else COLOR_SWING
                var fwd := Vector2(cos(core.foot_yaw[i]), sin(core.foot_yaw[i]))
                var side := Vector2(-fwd.y, fwd.x)
                for arm_from in [fwd * 0.11, side * 0.11]:
                        lines.push_back(at + Vector3(arm_from.x, 0.0, -arm_from.y))
                        lines.push_back(at - Vector3(arm_from.x, 0.0, -arm_from.y))
                        cols.push_back(c)
                        cols.push_back(c)
                # Landing ring and travel line for the swing foot.
                if not planted:
                        var land := _foot_world(core.land_xz[i], 0.015)
                        var seg := 10
                        for s in seg:
                                var a0 := TAU * float(s) / float(seg)
                                var a1 := TAU * float(s + 1) / float(seg)
                                lines.push_back(land + Vector3(0.1 * cos(a0), 0.0, 0.1 * sin(a0)))
                                lines.push_back(land + Vector3(0.1 * cos(a1), 0.0, 0.1 * sin(a1)))
                                cols.push_back(COLOR_LAND)
                                cols.push_back(COLOR_LAND)
                        lines.push_back(at)
                        lines.push_back(land + Vector3(0.0, 0.12, 0.0))
                        cols.push_back(COLOR_LAND)
                        cols.push_back(COLOR_LAND)
                # Drift: commanded planted foot vs the visible ankle joint, on the world XZ plane.
                if planted:
                        var ankle := _bone_world(view, ANKLE[i])
                        var drift_len := Vector2(ankle.x - at.x, ankle.z - at.z).length()
                        var col := COLOR_DRIFT_BAD if drift_len > DRIFT_WARN_M else COLOR_DRIFT_OK
                        lines.push_back(at)
                        lines.push_back(ankle)
                        cols.push_back(col)
                        cols.push_back(col)

# ---- text readout --------------------------------------------------------------------------

func _readout(body, view, core, feet_on: bool, is_referee: bool) -> String:
        var who := "REFEREE" if is_referee else ("#%d %s  team %d" % [body.number, body.role, body.team])
        var text := "P90 BODY DEBUG  (F5 on/off, F6 next body)\n"
        text += "%s   v %.2f m/s\n" % [who, body.vel.length()]
        if body.action == "":
                text += "action: locomotion\n"
        else:
                var contact := ("  contact %.2f" % body.act_contact) if body.act_contact > 0.0 else ""
                text += "action: %s  t %.2f / %.2f%s\n" % [body.action, body.act_t, body.act_len, contact]
        if feet_on:
                text += "pelvis: core %.3f m   view %.3f m   standing %.3f m\n" % [
                                core.pelvis_h, view.pelvis_position().y, core.stand_height()]
                for i in 2:
                        var side := "L" if i == 0 else "R"
                        var reach := _leg_reach(view, core, i)
                        if core.swinging[i] == 0:
                                var ankle := _bone_world(view, ANKLE[i])
                                var at := _foot_world(core.foot_xz[i], core.foot_h[i])
                                var drift_m := Vector2(ankle.x - at.x, ankle.z - at.z).length()
                                text += "foot %s: PLANTED %.2fs   yaw %.0f deg   drift %.1f cm   reach %.2f L\n" % [
                                                side, core.since_land[i], rad_to_deg(core.foot_yaw[i]), drift_m * 100.0, reach]
                        else:
                                var land_off: float = (core.land_xz[i] - core.foot_xz[i]).length()
                                text += "foot %s: SWING %.2f / %.2f s   boot %.1f m/s   land %+.2f m   reach %.2f L\n" % [
                                                side, core.swing_t[i], core.swing_T[i], core.foot_vel[i].length(), land_off, reach]
                var ref_foot: int = core.kick_foot if core.kick_foot >= 0 else 0
                text += "airborne: %s   cadence ~%.1f steps/s" % [
                                "yes" if core.airborne else "no", 2.0 / maxf(0.05, core.swing_T[ref_foot])]
        else:
                text += "procedural feet disabled"
        return text

func _leg_reach(view, core, i: int) -> float:
        if core.leg_length <= 0.01 or view.skeleton_node() == null:
                return 0.0
        var thigh := _bone_world(view, THIGH[i])
        var ankle := _bone_world(view, ANKLE[i])
        return thigh.distance_to(ankle) / core.leg_length
