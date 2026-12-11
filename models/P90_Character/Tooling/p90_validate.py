# ============================================================================
# P90 Character Pipeline - Stage 3: Validation
# Run: blender --background --python p90_validate.py
# Reimports all GLBs, checks meshes/skins/materials, renders pose tests.
# ============================================================================
import bpy, sys, os, json, math

OUT_DIR = "/home/z/my-project/download/P90_Character"
PREV_DIR = os.path.join(OUT_DIR, "Previews")
DOC_DIR = os.path.join(OUT_DIR, "Documentation")

GLBS = {
    "HQ":   os.path.join(OUT_DIR, "P90_Player_01.glb"),
    "LOD0": os.path.join(OUT_DIR, "P90_Player_01_LOD0.glb"),
    "LOD1": os.path.join(OUT_DIR, "P90_Player_01_LOD1.glb"),
}

REPORT = {"stage": "validation", "files": {}}

def fresh_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)

def analyze_glb(path, tag):
    fresh_scene()
    r = {"path": path, "exists": os.path.exists(path)}
    if not r["exists"]:
        REPORT["files"][tag] = r
        return None
    r["bytes"] = os.path.getsize(path)
    try:
        bpy.ops.import_scene.gltf(filepath=path)
    except Exception as e:
        r["import_error"] = str(e)
        REPORT["files"][tag] = r
        return None
    meshes, armatures = [], []
    for ob in bpy.data.objects:
        if ob.type == "MESH":
            # Blender's glTF importer adds an "Icosphere" custom bone-shape
            # object (no materials, no vgroups). It is NOT part of the GLB.
            if not ob.material_slots and not ob.vertex_groups:
                r.setdefault("importer_artifacts_skipped", []).append(ob.name)
                continue
            me = ob.data
            tris = sum(len(p.vertices) - 2 for p in me.polygons)
            has_uv = len(me.uv_layers) > 0
            arm_mods = [m.type for m in ob.modifiers if m.type == "ARMATURE"]
            vgroups = len(ob.vertex_groups)
            mats = []
            for slot in ob.material_slots:
                if slot.material:
                    mats.append(slot.material.name)
            meshes.append({
                "name": ob.name, "verts": len(me.vertices), "tris": tris,
                "uv_layers": len(me.uv_layers), "armature_modifier": bool(arm_mods),
                "vertex_groups": vgroups, "materials": mats,
            })
        elif ob.type == "ARMATURE":
            bones = ob.data.bones
            names = [b.name for b in bones]
            parents = {b.name: (b.parent.name if b.parent else None) for b in bones}
            armatures.append({
                "name": ob.name, "bone_count": len(names),
                "root_bones": [n for n, p in parents.items() if p is None],
                "hierarchy_sample": [
                    (b.name, b.parent.name if b.parent else None)
                    for b in list(bones)[:8]],
                "has_spine": any("spine" in n.lower() for n in names),
                "has_hands": any("hand" in n.lower() for n in names),
                "has_legs": any("thigh" in n.lower() or "calf" in n.lower()
                                for n in names),
                "has_feet": any("foot" in n.lower() or "ball" in n.lower()
                                for n in names),
                "has_head_neck": any(("head" in n.lower() or "neck" in n.lower())
                                     for n in names),
            })
    images = [{"name": im.name, "size": list(im.size), "px_megapixels":
               round(im.size[0] * im.size[1] / 1e6, 2)}
              for im in bpy.data.images if im.size[0] > 1]
    total_tris = sum(m["tris"] for m in meshes)
    r.update({
        "meshes": meshes,
        "armatures": armatures,
        "images": images,
        "total_tris": total_tris,
        "total_verts": sum(m["verts"] for m in meshes),
        "checks": {
            "meshes_have_uv": all(m["uv_layers"] >= 1 for m in meshes),
            "meshes_have_materials": all(len(m["materials"]) >= 1 for m in meshes),
            "meshes_have_armature_modifier": all(
                m["armature_modifier"] for m in meshes if m["vertex_groups"] > 0),
            "single_armature": len(armatures) == 1,
            "skeleton_complete": bool(
                armatures and armatures[0]["has_spine"] and
                armatures[0]["has_hands"] and armatures[0]["has_legs"] and
                armatures[0]["has_feet"] and armatures[0]["has_head_neck"]),
            "textures_loaded": len(images) > 0,
        },
    })
    REPORT["files"][tag] = r
    return r

for tag, path in GLBS.items():
    analyze_glb(path, tag)

# --------------------------------------------------------------------------
# pose deformation test on the HQ model
fresh_scene()
bpy.ops.import_scene.gltf(filepath=GLBS["HQ"])

def get_armature():
    for o in bpy.data.objects:
        if o.type == "ARMATURE":
            return o
    return None

arm = get_armature()
pose_results = {}
if arm:
    pb_names = [pb.name for pb in arm.pose.bones]
    REPORT["pose_test_bones_available"] = pb_names[:15]
    # find leg/arm bones by pattern
    def find_bone(*pats):
        for pb in arm.pose.bones:
            for pat in pats:
                if pat in pb.name.lower():
                    return pb
        return None

    thigh = find_bone("thigh_l", "thigh.left", "upperleg_l")
    calf = find_bone("calf_l", "lowerleg_l", "shin")
    uparm = find_bone("upperarm_l", "upper_arm_l")
    lowarm = find_bone("lowerarm_l", "forearm_l")
    spine = find_bone("spine_01", "spine")

    def rot(pb, axis, deg):
        if pb is None:
            return False
        pb.rotation_mode = "XYZ"
        e = list(pb.rotation_euler)
        e["xyz".index(axis.lower())] = math.radians(deg)
        pb.rotation_euler = e
        return True

    pose_results["thigh_x_50"] = rot(thigh, "X", 50)
    pose_results["calf_x_minus_65"] = rot(calf, "X", -65)
    pose_results["upperarm_z_45"] = rot(uparm, "Z", 45)
    pose_results["lowerarm_y_minus_60"] = rot(lowarm, "Y", -60)
    pose_results["spine_z_25"] = rot(spine, "Z", 25)
    REPORT["pose_applied"] = pose_results

# camera + lights + render two views of the posed character
scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 48
scene.cycles.use_denoising = True
scene.cycles.thread_count = 2
scene.render.resolution_x = 512
scene.render.resolution_y = 1024
scene.render.image_settings.file_format = "PNG"
world = bpy.data.worlds.new("P90W")
scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
if bg:
    bg.inputs[0].default_value = (0.06, 0.065, 0.08, 1.0)

sun = bpy.data.lights.new("Sun", "SUN")
sun.energy = 3.0
so = bpy.data.objects.new("Sun", sun)
so.rotation_euler = (math.radians(35), 0, math.radians(20))
scene.collection.objects.link(so)

cam_data = bpy.data.cameras.new("Cam")
cam = bpy.data.objects.new("Cam", cam_data)
scene.collection.objects.link(cam)
cam_data.lens = 55
scene.camera = cam

zs = []
for o in bpy.data.objects:
    if o.type == "MESH":
        dg = bpy.context.evaluated_depsgraph_get()
        eo = o.evaluated_get(dg)
        me = eo.to_mesh()
        zs.extend(v.co.z for v in me.vertices)
        eo.to_mesh_clear()
zmin, zmax = min(zs), max(zs)
center_z = (zmin + zmax) / 2
height = zmax - zmin

import mathutils
for name, az in (("pose_front", 0), ("pose_side", 90)):
    dist = height * 1.8
    cam.location = (math.sin(math.radians(az)) * dist,
                    -math.cos(math.radians(az)) * dist,
                    center_z + height * 0.05)
    direction = mathutils.Vector((0, 0, center_z)) - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    out = os.path.join(PREV_DIR, f"preview_{name}.png")
    scene.render.filepath = out
    bpy.ops.render.render(write_still=True)
    REPORT.setdefault("pose_renders", []).append(out)

# unposed turnaround renders from the imported GLB (HQ)
if arm:
    for pb in arm.pose.bones:
        pb.rotation_euler = (0, 0, 0)
for name, az in (("front", 0), ("back", 180), ("left", 270)):
    dist = height * 1.7
    cam.location = (math.sin(math.radians(az)) * dist,
                    -math.cos(math.radians(az)) * dist,
                    center_z + height * 0.03)
    direction = mathutils.Vector((0, 0, center_z)) - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    out = os.path.join(PREV_DIR, f"glb_preview_{name}.png")
    scene.render.filepath = out
    bpy.ops.render.render(write_still=True)
    REPORT.setdefault("turnaround_renders", []).append(out)

with open(os.path.join(DOC_DIR, "validation_report.json"), "w") as f:
    json.dump(REPORT, f, indent=2)
print("P90_VALIDATION_REPORT_START")
print(json.dumps(REPORT, indent=2, default=str))
print("P90_VALIDATION_REPORT_END")
