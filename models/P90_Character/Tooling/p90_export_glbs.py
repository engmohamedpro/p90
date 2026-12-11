# ============================================================================
# P90 Character Pipeline - Stage 2: Export GLB (HQ + LOD0 + LOD1)
# Run: blender --background download/P90_Character/P90_Player_01.blend \
#              --python p90_export_glbs.py
# ============================================================================
import bpy, sys, os, json, importlib

OUT_DIR = "/home/z/my-project/download/P90_Character"
DOC_DIR = os.path.join(OUT_DIR, "Documentation")

def mpfb_module(subpath):
    candidates = ["bl_ext.user_default.mpfb", "mpfb"]
    for base in candidates:
        try:
            return importlib.import_module(base + "." + subpath)
        except Exception:
            pass
    for amod in list(sys.modules):
        if amod.endswith("mpfb." + subpath):
            return sys.modules[amod]
    raise RuntimeError("Could not import mpfb." + subpath)

ObjectService = mpfb_module("services.objectservice").ObjectService
ExportService = mpfb_module("services.exportservice").ExportService

REPORT = {"stage": "export"}

# clean stale outputs
for f in ("P90_Player_01.glb", "P90_Player_01_LOD0.glb", "P90_Player_01_LOD1.glb"):
    p = os.path.join(OUT_DIR, f)
    if os.path.exists(p):
        os.remove(p)

def find_obj(*kws):
    for kw in kws:
        for o in bpy.data.objects:
            if o.type == "MESH" and kw in o.name.lower():
                return o
    return None

basemesh = find_obj("human")
if basemesh is None:
    raise RuntimeError("basemesh not found")

armature = None
for o in bpy.data.objects:
    if o.type == "ARMATURE":
        armature = o
        break
REPORT["armature"] = armature.name if armature else None

# --------------------------------------------------------------------------
# Bake a clean export copy (helpers removed, masks baked)
export_root = ExportService.create_character_copy(basemesh, name_suffix="_export")
export_basemesh = ObjectService.find_object_of_type_amongst_nearest_relatives(
    export_root, "Basemesh")
ExportService.bake_modifiers_remove_helpers(
    export_basemesh,
    bake_masks=True,
    bake_subdiv=True,
    remove_helpers=True,
    also_proxy=True)
bpy.context.view_layer.update()
REPORT["export_basemesh"] = export_basemesh.name

def list_children_recursive(parent, out=None):
    if out is None:
        out = []
    for c in parent.children:
        out.append(c)
        list_children_recursive(c, out)
    return out

export_objs = list_children_recursive(export_root) + [export_root]
export_objs = [o for o in export_objs if o.type in ("MESH", "ARMATURE")]

def tri_count(obj):
    dg = bpy.context.evaluated_depsgraph_get()
    eo = obj.evaluated_get(dg)
    me = eo.to_mesh()
    t = sum(len(p.vertices) - 2 for p in me.polygons)
    eo.to_mesh_clear()
    return t

def total_tris(objs):
    return sum(tri_count(o) for o in objs if o.type == "MESH")

# --------------------------------------------------------------------------
def bake_shape_keys(obj):
    """Replace mesh data with the evaluated mesh (shape keys baked, vgroups
    and UVs preserved), so modifiers can be applied afterwards."""
    if obj.data.shape_keys is None:
        return False
    dg = bpy.context.evaluated_depsgraph_get()
    eo = obj.evaluated_get(dg)
    new_me = bpy.data.meshes.new_from_object(
        eo, preserve_all_data_layers=True, depsgraph=dg)
    old = obj.data
    obj.data = new_me
    # keep modifiers except subdivision/mask (they are baked now)
    for mod in list(obj.modifiers):
        if mod.type in ("SUBSURF", "MULTIRES", "MASK"):
            obj.modifiers.remove(mod)
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return True

def apply_modifier(obj, mod):
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    try:
        bpy.ops.object.modifier_apply(modifier=mod.name)
    finally:
        obj.select_set(False)

def select_export_set(root):
    bpy.ops.object.select_all(action="DESELECT")
    objs = list_children_recursive(root) + [root]
    for o in objs:
        if o.type == "ARMATURE":
            o.select_set(True)
        elif o.type == "MESH":
            has_material = any(s.material for s in o.material_slots)
            if has_material or o.vertex_groups:
                o.select_set(True)
    bpy.context.view_layer.objects.active = root

def export_glb(root, path, image_format="AUTO"):
    select_export_set(root)
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_skins=True,
        export_animations=False,
        export_morph=False,
        export_materials="EXPORT",
        export_image_format=image_format,
        export_texcoords=True,
        export_normals=True,
        export_def_bones=False,
    )
    return os.path.getsize(path)

def downscale_images(objs, factor=0.5):
    """Halve texture resolution on all materials of the given objects."""
    seen = set()
    for o in objs:
        if o.type != "MESH":
            continue
        for slot in o.material_slots:
            if slot.material is None or slot.material.node_tree is None:
                continue
            for n in slot.material.node_tree.nodes:
                if n.type == "TEX_IMAGE" and n.image and n.image.name not in seen:
                    seen.add(n.image.name)
                    img = n.image
                    try:
                        if img.size[0] > 512 and img.size[1] > 512:
                            img.scale(int(img.size[0] * factor),
                                      int(img.size[1] * factor))
                    except Exception:
                        pass
    return len(seen)

def purge_junk():
    """Remove stray meshes with no real material and no vertex groups
    (e.g. the icosphere marker MPFB leaves behind during export prep)."""
    removed = []
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            continue
        has_material = any(s.material for s in o.material_slots)
        if not has_material and not o.vertex_groups:
            removed.append(o.name)
            bpy.data.objects.remove(o, do_unlink=True)
    return removed

# --------------------------------------------------------------------------
# Copy B FIRST: HQ presentation model (full-res textures, subsurf body)
rootB = ExportService.create_character_copy(basemesh, name_suffix="_export_hq")
basemeshB = ObjectService.find_object_of_type_amongst_nearest_relatives(rootB, "Basemesh")
ExportService.bake_modifiers_remove_helpers(
    basemeshB, bake_masks=True, bake_subdiv=True, remove_helpers=True,
    also_proxy=True)
REPORT["hq_junk_removed"] = purge_junk()
bpy.context.view_layer.update()
objsB = [o for o in (list_children_recursive(rootB) + [rootB])
         if o.type in ("MESH", "ARMATURE")]

REPORT["hq_body_shapekeys_baked"] = bake_shape_keys(basemeshB)
sub = basemeshB.modifiers.new("P90Subsurf", "SUBSURF")
sub.levels = 1
sub.render_levels = 1
apply_modifier(basemeshB, sub)
HQ = os.path.join(OUT_DIR, "P90_Player_01.glb")
REPORT["hq_tris"] = total_tris(objsB)
REPORT["hq_bytes"] = export_glb(rootB, HQ, image_format="AUTO")

# --------------------------------------------------------------------------
# Copy A: gameplay LODs (textures halved, JPEG)
rootA = ExportService.create_character_copy(basemesh, name_suffix="_export")
basemeshA = ObjectService.find_object_of_type_amongst_nearest_relatives(rootA, "Basemesh")
ExportService.bake_modifiers_remove_helpers(
    basemeshA, bake_masks=True, bake_subdiv=True, remove_helpers=True,
    also_proxy=True)
REPORT["lod_junk_removed"] = purge_junk()
bpy.context.view_layer.update()
objsA = [o for o in (list_children_recursive(rootA) + [rootA])
         if o.type in ("MESH", "ARMATURE")]

# Variant LOD0 (gameplay): as-is, textures halved + JPEG
LOD0 = os.path.join(OUT_DIR, "P90_Player_01_LOD0.glb")
REPORT["lod0_tris"] = total_tris(objsA)
REPORT["lod0_textures"] = downscale_images(objsA, 0.5)
REPORT["lod0_bytes"] = export_glb(rootA, LOD0, image_format="JPEG")

# Variant LOD1 (distance): decimate to 45%, same halved textures
for o in objsA:
    if o.type != "MESH":
        continue
    bake_shape_keys(o)
    dec = o.modifiers.new("P90Decimate", "DECIMATE")
    dec.ratio = 0.45
    dec.use_collapse_triangulate = True
    apply_modifier(o, dec)
LOD1 = os.path.join(OUT_DIR, "P90_Player_01_LOD1.glb")
REPORT["lod1_tris"] = total_tris(objsA)
REPORT["lod1_bytes"] = export_glb(rootA, LOD1, image_format="JPEG")

with open(os.path.join(DOC_DIR, "export_report.json"), "w") as f:
    json.dump(REPORT, f, indent=2)
print("P90_EXPORT_REPORT_START")
print(json.dumps(REPORT, indent=2))
print("P90_EXPORT_REPORT_END")
