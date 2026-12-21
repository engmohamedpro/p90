# tests/bone_diag.gd — rest-pose geometry of the game avatars, measured by the
# engine itself. Two spaces matter:
#   - SKELETON space (bone global rest): the procedural motion math assumes
#     +X forward, Y up, -Z left here
#   - ROOT space (the instantiated GLB, what sits under PlayerView): the game
#     aims the character with view.rotation.y, which assumes +Z forward here
# Usage: godot --headless --path . --script res://tests/bone_diag.gd
extends SceneTree

const MODELS := ["res://models/P90_Character_Runtime/P90_Character.glb"]


func _measure(path: String) -> bool:
        var ps: PackedScene = load(path)
        if ps == null:
                print("LOAD_FAIL ", path)
                return true
        var node: Node3D = ps.instantiate()
        root.add_child(node)
        var skels: Array = node.find_children("*", "Skeleton3D", true, false)
        if skels.is_empty():
                print("NO_SKELETON ", path)
                node.queue_free()
                return true
        var skel: Skeleton3D = skels[0]
        var id := {}
        for i in skel.get_bone_count():
                id[skel.get_bone_name(i)] = i
        # transform from skeleton space up to (excluding) the instantiated root
        var xf := Transform3D.IDENTITY
        var p: Node3D = skel
        while p != null and p != node:
                xf = p.transform * xf
                p = p.get_parent() as Node3D
        var scale_note := "%.4f" % xf.basis.y.length()
        print("== %s  bones=%d  root_chain_scale=%s" % [path, skel.get_bone_count(), scale_note])
        var keys := ["Bip01 Pelvis", "Bip01 Head", "Bip01 Spine2", "Bip01 L UpperArm", "Bip01 L Hand",
                        "Bip01 L Thigh", "Bip01 L Calf", "Bip01 L Foot", "Bip01 L Toe0", "Bip01 R Toe0"]
        for k in keys:
                if not id.has(k):
                        print("   %-20s MISSING" % k)
                        continue
                var s: Vector3 = skel.get_bone_global_rest(id[k]).origin
                var r: Vector3 = xf * s
                print("   %-20s skel=(%9.4f,%9.4f,%9.4f) root=(%8.4f,%8.4f,%8.4f)" % [k, s.x, s.y, s.z, r.x, r.y, r.z])
        var pel: Vector3 = skel.get_bone_global_rest(id["Bip01 Pelvis"]).origin
        var tl: Vector3 = skel.get_bone_global_rest(id["Bip01 L Toe0"]).origin
        var tr: Vector3 = skel.get_bone_global_rest(id["Bip01 R Toe0"]).origin
        var toes: Vector3 = (tl + tr) * 0.5
        var sface: Vector2 = Vector2(toes.x - pel.x, toes.z - pel.z)
        var rface: Vector2 = Vector2((xf * toes).x - (xf * pel).x, (xf * toes).z - (xf * pel).z)
        print("   SKELETON_FACING vec=(%.4f, %.4f) angle_from_plus_X=%.1f deg" % [
                        sface.x, sface.y, rad_to_deg(atan2(sface.y, sface.x))])
        print("   ROOT_FACING    vec=(%.4f, %.4f) angle_from_plus_Z=%.1f deg" % [
                        rface.x, rface.y, rad_to_deg(atan2(rface.x, rface.y))])
        var ua: Vector3 = skel.get_bone_global_rest(id["Bip01 L UpperArm"]).origin
        var ha: Vector3 = skel.get_bone_global_rest(id["Bip01 L Hand"]).origin
        var arm: Vector3 = ha - ua
        print("   L_ARM skel dir=(%.3f, %.3f, %.3f) angle_from_straight_down=%.1f deg" % [
                        arm.x, arm.y, arm.z, rad_to_deg(acos(clampf(-arm.y / arm.length(), -1.0, 1.0)))])
        node.queue_free()
        return false


func _initialize() -> void:
        var failed := false
        for p in MODELS:
                failed = _measure(p) or failed
        quit(1 if failed else 0)
