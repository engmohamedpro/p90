# ============================================================================
# P90 Character Pipeline - Stage 1: Generate footballer + kit + rig
# Run: blender --background --python p90_build_character.py
# Produces: download/P90_Character/P90_Player_01.blend
# ============================================================================
import bpy, sys, os, json, math, importlib

OUT_DIR = "/home/z/my-project/download/P90_Character"
TEX_DIR = os.path.join(OUT_DIR, "Textures")
DOC_DIR = os.path.join(OUT_DIR, "Documentation")
BLEND   = os.path.join(OUT_DIR, "P90_Player_01.blend")
for d in (OUT_DIR, TEX_DIR, DOC_DIR):
    os.makedirs(d, exist_ok=True)

REPORT = {"stage": "build"}

# ---------------------------------------------------------------- mpfb import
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

HumanService    = mpfb_module("services.humanservice").HumanService
TargetService   = mpfb_module("services.targetservice").TargetService
LocationService = mpfb_module("services.locationservice").LocationService
AssetService    = mpfb_module("services.assetservice").AssetService
HumanObjectProperties = mpfb_module("entities.objectproperties").HumanObjectProperties

# ---------------------------------------------------------------- fresh scene
bpy.ops.wm.read_factory_settings(use_empty=True)

# ---------------------------------------------------------------- 1. base human
basemesh = HumanService.create_human()
REPORT["basemesh_name"] = basemesh.name

def mesh_height(obj):
    """Height from the evaluated mesh (shape keys applied)."""
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    eo = obj.evaluated_get(dg)
    me = eo.to_mesh()
    zs = [v.co.z for v in me.vertices]
    eo.to_mesh_clear()
    return max(zs) - min(zs)

# ---------------------------------------------------------------- 2. macros
MACROS = {
    "african": 0.25, "asian": 0.0, "caucasian": 0.75,
    "gender": 1.0, "age": 0.30, "muscle": 0.80,
    "weight": 0.35, "proportions": 0.72, "height": 0.5,
}
for k, v in MACROS.items():
    HumanObjectProperties.set_value(k, v, entity_reference=basemesh)
TargetService.reapply_macro_details(basemesh)

# height calibration -> ~1.86 m, iterative proportional adjustment
TARGET_H = 1.86
hval = 0.5
try:
    HumanObjectProperties.set_value("height", hval, entity_reference=basemesh)
    TargetService.reapply_macro_details(basemesh)
    for i in range(8):
        h = mesh_height(basemesh)
        if abs(h - TARGET_H) < 0.008:
            break
        hval = max(0.0, min(1.0, hval * (TARGET_H / h)))
        HumanObjectProperties.set_value("height", hval, entity_reference=basemesh)
        TargetService.reapply_macro_details(basemesh)
    REPORT["height_iterations"] = i + 1
    REPORT["height_value"] = round(hval, 4)
    REPORT["height_calibrated"] = True
except Exception as e:
    REPORT["height_calib_error"] = str(e)
REPORT["height_m"] = round(mesh_height(basemesh), 4)

# ---------------------------------------------------------------- 3. fine targets
troot = LocationService.get_mpfb_data("targets")
FINE = [
    ("torso/measure-shoulder-dist-incr.target.gz", 0.55),
    ("torso/measure-waist-circ-decr.target.gz",    0.35),
    ("torso/measure-hips-circ-decr.target.gz",      0.30),
    ("torso/torso-muscle-dorsi-incr.target.gz",     0.35),
    ("torso/torso-muscle-pectoral-incr.target.gz",  0.25),
]
applied = []
for rel, w in FINE:
    p = os.path.join(troot, rel)
    if not os.path.exists(p):
        REPORT.setdefault("missing_targets", []).append(rel)
        continue
    TargetService.load_target(basemesh, p, weight=w)
    applied.append(rel)
REPORT["fine_targets_applied"] = applied

# ---------------------------------------------------------------- 4. skin
skin_path = AssetService.find_asset_absolute_path("young_caucasian_male2.mhmat",
                                                  asset_subdir="skins")
if skin_path is None:
    raise RuntimeError("skin not found")
HumanService.set_character_skin(skin_path, basemesh, skin_type="GAMEENGINE")
REPORT["skin"] = skin_path

# ---------------------------------------------------------------- 5. rig
rig = HumanService.add_builtin_rig(basemesh, "game_engine")
REPORT["rig"] = rig.name if rig else None

# ---------------------------------------------------------------- 6. assets
ASSETS = [
    ("eyes",      "low-poly.mhclo",                  "Eyes"),
    ("eyebrows",  "eyebrow001.mhclo",                "Eyebrows"),
    ("eyelashes", "eyelashes01.mhclo",               "Eyelashes"),
    ("hair",      "short01.mhclo",                   "Hair"),
    ("clothes",   "namuhekam_male_polo_shirt.mhclo", "Clothes"),
    ("clothes",   "cortu_jeans_shorts.mhclo",        "Clothes"),
    ("clothes",   "joepal_crude_high_socks.mhclo",   "Clothes"),
    ("clothes",   "shoes02.mhclo",                   "Clothes"),
]
added = []
for sub, fn, atype in ASSETS:
    p = AssetService.find_asset_absolute_path(fn, asset_subdir=sub)
    if p is None:
        REPORT.setdefault("missing_assets", []).append(fn)
        continue
    obj = HumanService.add_mhclo_asset(p, basemesh, asset_type=atype,
                                       material_type="GAMEENGINE")
    added.append(fn)
REPORT["assets_added"] = added
bpy.context.view_layer.update()

# ---------------------------------------------------------------- 7. helpers
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import bmesh

CHARCOAL = np.array([38, 40, 46], dtype=np.float32)     # charcoal-black
GOLD     = np.array([198, 158, 82],  dtype=np.float32)  # champagne gold

def find_obj(*kws):
    for kw in kws:
        for o in bpy.data.objects:
            if o.type == "MESH" and kw in o.name.lower():
                return o
    return None

shirt_obj  = find_obj("polo", "shirt")
shorts_obj = find_obj("jeans_shorts", "shorts")
socks_obj  = find_obj("high_socks", "socks")
shoes_obj  = find_obj("shoes")
eyes_obj   = find_obj("low-poly", "eyes")

def find_front_sign(bm, eyes_o):
    """+1.0 if character faces +Y in world space, else -1.0."""
    if eyes_o is None:
        return -1.0
    dg = bpy.context.evaluated_depsgraph_get()
    eo = eyes_o.evaluated_get(dg)
    me = eo.to_mesh()
    mw = eyes_o.matrix_world
    eye_y = sum((mw @ v.co).y for v in me.vertices) / len(me.vertices)
    eo.to_mesh_clear()
    zs = [v.co.z for v in bm.data.vertices]
    zmax = max(zs)
    head = [v.co.y for v in bm.data.vertices if v.co.z > zmax - 0.25]
    head_y = sum(head) / len(head)
    return 1.0 if (eye_y - head_y) > 0 else -1.0

FRONT = find_front_sign(basemesh, eyes_obj)
REPORT["front_axis_y"] = FRONT

# ---------------------------------------------------------------- 8. shorten shirt
# The polo shirt is too long for a football jersey: cut it so the shorts show.
def mesh_extents(obj):
    dg = bpy.context.evaluated_depsgraph_get()
    eo = obj.evaluated_get(dg)
    me = eo.to_mesh()
    zs = [v.co.z for v in me.vertices]
    eo.to_mesh_clear()
    return min(zs), max(zs)

if shirt_obj and shorts_obj:
    shorts_top = mesh_extents(shorts_obj)[1]
    cut_z = shorts_top - 0.05
    # bake current state into a plain mesh, then delete low faces
    dg = bpy.context.evaluated_depsgraph_get()
    eo = shirt_obj.evaluated_get(dg)
    new_me = bpy.data.meshes.new_from_object(eo, preserve_all_data_layers=True,
                                             depsgraph=dg)
    shirt_obj.data = new_me
    for mod in list(shirt_obj.modifiers):
        if mod.type in ("SUBSURF", "MULTIRES"):
            shirt_obj.modifiers.remove(mod)
    bpy.context.view_layer.update()
    bm = bmesh.new()
    bm.from_mesh(shirt_obj.data)
    mw = shirt_obj.matrix_world
    low_faces = [f for f in bm.faces if (mw @ f.calc_center_median()).z < cut_z]
    if low_faces:
        bmesh.ops.delete(bm, geom=low_faces, context="FACES")
        REPORT["shirt_faces_removed"] = len(low_faces)
    bm.to_mesh(shirt_obj.data)
    bm.free()
    REPORT["shirt_cut_z"] = round(cut_z, 3)

# ---------------------------------------------------------------- 9. kit paint
def object_image_node(obj):
    mat = obj.material_slots[0].material if obj.material_slots else None
    if mat is None or mat.node_tree is None:
        return None, None
    for n in mat.node_tree.nodes:
        if n.type == "TEX_IMAGE" and n.image:
            return n, n.image
    return None, None

def eval_mesh(obj):
    """
    Returns (wpos np(n,3), uv_loops list, tris list, poly_vert_sets list)
    tris: (va, vb, vc, (uva), (uvb), (uvc)) with loop-accurate UVs.
    poly_vert_sets: unique vertex indices per polygon (for region rules).
    """
    dg = bpy.context.evaluated_depsgraph_get()
    eo = obj.evaluated_get(dg)
    me = eo.to_mesh()
    mw = obj.matrix_world
    wpos = np.empty((len(me.vertices), 3), dtype=np.float32)
    for i, v in enumerate(me.vertices):
        wpos[i] = mw @ v.co
    uvl = me.uv_layers.active
    tris = []
    poly_sets = []
    for poly in me.polygons:
        l0, n = poly.loop_start, poly.loop_total
        poly_sets.append({me.loops[l0 + j].vertex_index for j in range(n)})
        for k in range(1, n - 1):
            la, lb, lc = l0, l0 + k, l0 + k + 1
            va, vb, vc = (me.loops[la].vertex_index, me.loops[lb].vertex_index,
                          me.loops[lc].vertex_index)
            uva = tuple(uvl.data[la].uv)
            uvb = tuple(uvl.data[lb].uv)
            uvc = tuple(uvl.data[lc].uv)
            tris.append((va, vb, vc, uva, uvb, uvc))
    eo.to_mesh_clear()
    return wpos, tris, poly_sets

def rasterize_gold_mask(obj, rule_fn, size):
    """Boolean (size,size) mask painted via loop-accurate UV triangles."""
    wpos, tris, _ = eval_mesh(obj)
    is_gold = np.array([rule_fn(wpos[i]) is not None for i in range(len(wpos))])
    mask = np.zeros((size, size), dtype=bool)
    for (va, vb, vc, uva, uvb, uvc) in tris:
        if not (is_gold[va] or is_gold[vb] or is_gold[vc]):
            continue
        P = np.array([[uva[0], uvb[0], uvc[0]],
                      [1.0 - uva[1], 1.0 - uvb[1], 1.0 - uvc[1]]]) * (size - 1)
        minx = max(int(math.floor(P[0].min())), 0)
        maxx = min(int(math.ceil(P[0].max())), size - 1)
        miny = max(int(math.floor(P[1].min())), 0)
        maxy = min(int(math.ceil(P[1].max())), size - 1)
        if minx > maxx or miny > maxy:
            continue
        xs = np.arange(minx, maxx + 1)
        ys = np.arange(miny, maxy + 1)
        gx, gy = np.meshgrid(xs, ys)
        A = np.array([[P[0, 1] - P[0, 0], P[0, 2] - P[0, 0]],
                      [P[1, 1] - P[1, 0], P[1, 2] - P[1, 0]]])
        det = A[0, 0] * A[1, 1] - A[0, 1] * A[1, 0]
        if abs(det) < 1e-9:
            continue
        b0 = gx - P[0, 0]
        b1 = gy - P[1, 0]
        l1 = (A[1, 1] * b0 - A[0, 1] * b1) / det
        l2 = (-A[1, 0] * b0 + A[0, 0] * b1) / det
        l0 = 1.0 - l1 - l2
        inside = (l0 >= -0.02) & (l1 >= -0.02) & (l2 >= -0.02)
        if inside.any():
            mask[miny:maxy + 1, minx:maxx + 1] |= inside
    return mask

def luminance_shade(src_img, strength=0.85, base=0.55):
    rgb = np.asarray(src_img.convert("RGB"), dtype=np.float32)
    lum = 0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]
    ref = max(lum.mean(), 8.0)
    return base + strength * np.clip(lum / ref, 0, 1.6)

def paint_clothes(obj, out_name, gold_rule, size=2048, blur_px=5,
                  shade_strength=0.85):
    if obj is None:
        REPORT.setdefault("paint_missing", []).append(out_name)
        return None
    node, img = object_image_node(obj)
    if node is None:
        REPORT.setdefault("paint_no_texture", []).append(out_name)
        return None
    src = None
    if img.filepath:
        p = bpy.path.abspath(img.filepath)
        if os.path.exists(p):
            src = Image.open(p).convert("RGB")
    if src is None:
        src = Image.new("RGB", (size, size), (175, 175, 175))
    src = src.resize((size, size))
    shade = luminance_shade(src, strength=shade_strength)[..., None]
    base = np.clip(CHARCOAL[None, None, :] * shade, 0, 255)
    gold_full = np.clip(GOLD[None, None, :] * shade, 0, 255)
    hard = rasterize_gold_mask(obj, gold_rule, size)
    m = Image.fromarray((hard * 255).astype(np.uint8))
    m = m.filter(ImageFilter.GaussianBlur(blur_px))
    alpha = (np.asarray(m, dtype=np.float32) / 255.0 >= 0.5)
    alpha = alpha[..., None].astype(np.float32)
    out = (1.0 - alpha) * base + alpha * gold_full
    out_path = os.path.join(TEX_DIR, out_name)
    Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).save(out_path)
    new_img = bpy.data.images.load(out_path)
    new_img.name = out_name.replace(".png", "")
    node.image = new_img
    REPORT.setdefault("painted", []).append(out_name)
    return out_path

def region_uv_fit(obj, rule_fn):
    """UV bbox of matched tris + affine (u,v)->(x,z) coefficients."""
    wpos, tris, poly_sets = eval_mesh(obj)
    us, vs, rows = [], [], []
    for (va, vb, vc, uva, uvb, uvc) in tris:
        cent = wpos[[va, vb, vc]].mean(axis=0)
        if rule_fn(cent):
            us.extend([uva[0], uvb[0], uvc[0]])
            vs.extend([uva[1], uvb[1], uvc[1]])
            for k, uv in enumerate((uva, uvb, uvc)):
                rows.append((uv[0], uv[1], cent[0], cent[2]))  # u, v, x, z
    if not us:
        return None
    u0 = float(np.percentile(us, 20)); u1 = float(np.percentile(us, 80))
    v0 = float(np.percentile(vs, 20)); v1 = float(np.percentile(vs, 80))
    A = np.array([[r[0], r[1], 1.0] for r in rows])
    xcol = np.array([r[2] for r in rows])
    zcol = np.array([r[3] for r in rows])
    try:
        cz, *_ = np.linalg.lstsq(A, zcol, rcond=None)   # z = a*u + b*v + c
        cx, *_ = np.linalg.lstsq(A, xcol, rcond=None)   # x = d*u + e*v + f
    except Exception:
        return None
    return u0, v0, u1, v1, float(cz[0]), float(cz[1]), float(cx[0]), float(cx[1])

def stamp_text(tex_path, obj, text, rule_fn, fill=(232, 197, 125), scale=0.8,
                is_back=False):
    img = Image.open(tex_path).convert("RGB")
    W, H = img.size
    fit = region_uv_fit(obj, rule_fn)
    if fit is None:
        REPORT.setdefault("stamp_failed", []).append(text)
        return False
    u0, v0, u1, v1, a_z, b_z, d_x, e_x = fit
    du0, du1 = int(u0 * W), int(u1 * W)
    dv0, dv1 = int((1.0 - v1) * H), int((1.0 - v0) * H)
    dw, dh = max(du1 - du0, 4), max(dv1 - dv0, 4)
    px_h = 200
    font = None
    for fp in ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
               "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf"):
        if os.path.exists(fp):
            font = ImageFont.truetype(fp, px_h)
            break
    if font is None:
        font = ImageFont.load_default()
    tmp = Image.new("RGBA", (px_h * 4, px_h * 4), (0, 0, 0, 0))
    d = ImageDraw.Draw(tmp)
    tb = d.textbbox((0, 0), text, font=font)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    d.text((px_h * 2 - tw // 2 - tb[0], px_h * 2 - th // 2 - tb[1]), text,
           font=font, fill=fill + (255,))
    tmp = tmp.crop((px_h, px_h, px_h * 3, px_h * 3))
    # ---- general orientation: affine (u,v)->(x,z) from the mesh itself
    M = np.array([[d_x, e_x],   # u,v -> x
                  [a_z, b_z]])  # u,v -> z
    try:
        Minv = np.linalg.inv(M)
    except Exception:
        REPORT.setdefault("stamp_failed", []).append(text + " (singular fit)")
        return False
    right_w = np.array([-1.0, 0.0]) if is_back else np.array([1.0, 0.0])
    up_w = np.array([0.0, 1.0])
    r_uv = Minv @ right_w
    u_uv = Minv @ up_w
    # to image pixel directions (x_img = u, y_img = -v)
    r_img = np.array([r_uv[0], -r_uv[1]])
    d_img = np.array([-u_uv[0], u_uv[1]])   # text-down = -text-up
    rn = np.linalg.norm(r_img)
    dn = np.linalg.norm(d_img)
    if rn < 1e-9 or dn < 1e-9:
        REPORT.setdefault("stamp_failed", []).append(text + " (degenerate dirs)")
        return False
    r_img /= rn
    d_img /= dn
    REPORT.setdefault("stamp_orient", {})[text] = {
        "M": [[round(d_x, 4), round(e_x, 4)], [round(a_z, 4), round(b_z, 4)]],
        "is_back": is_back}
    s = min(dw * scale / tmp.width, dh * scale / tmp.height)
    nw, nh = max(int(tmp.width * s), 4), max(int(tmp.height * s), 4)
    tmp = tmp.resize((nw, nh))
    # rotate/mirror text into island orientation via affine transform
    A_mat = np.array([[r_img[0], d_img[0]],
                      [r_img[1], d_img[1]]])
    try:
        Ainv = np.linalg.inv(A_mat)
    except Exception:
        Ainv = np.eye(2)
    c0 = nw / 2 - Ainv[0, 0] * nw / 2 - Ainv[0, 1] * nh / 2
    f0 = nh / 2 - Ainv[1, 0] * nw / 2 - Ainv[1, 1] * nh / 2
    tmp = tmp.transform((nw, nh), Image.AFFINE,
                        (Ainv[0, 0], Ainv[0, 1], c0,
                         Ainv[1, 0], Ainv[1, 1], f0),
                        resample=Image.BICUBIC)
    px, tpx = img.load(), tmp.load()
    cx0 = du0 + (dw - tmp.width) // 2
    cy0 = dv0 + (dh - tmp.height) // 2
    for yy in range(tmp.height):
        for xx in range(tmp.width):
            r, g, b, a = tpx[xx, yy]
            if a > 120:
                X, Y = cx0 + xx, cy0 + yy
                if 0 <= X < W and 0 <= Y < H:
                    px[X, Y] = (r, g, b)
    img.save(tex_path)
    return True

def extents(obj):
    wpos, _, _ = eval_mesh(obj)
    return {"xmax": float(np.abs(wpos[:, 0]).max()),
            "zmin": float(wpos[:, 2].min()),
            "zmax": float(wpos[:, 2].max())}

# --- jersey: gold collar ring, sleeve cuffs, side stripes
if shirt_obj:
    ext = extents(shirt_obj)
    XM, ZT, ZB = ext["xmax"], ext["zmax"], ext["zmin"]
    REPORT["shirt_extents"] = {k: round(v, 3) for k, v in ext.items()}

    def shirt_gold(p):
        x, y, z = p
        ax = abs(x)
        if z > ZT - 0.03 and ax < 0.085:           # collar ring (near neck)
            return GOLD
        if ax > XM - 0.025:                         # sleeve cuff band only
            return GOLD
        return None
    paint_clothes(shirt_obj, "P90_Jersey_Diffuse.png", shirt_gold)

# --- shorts: gold side stripes + hem
if shorts_obj:
    ext = extents(shorts_obj)
    XM, ZB = ext["xmax"], ext["zmin"]
    REPORT["shorts_extents"] = {k: round(v, 3) for k, v in ext.items()}

    def shorts_gold(p):
        x, y, z = p
        if abs(x) > 0.92 * XM:              # slim side stripes
            return GOLD
        if z < ZB + 0.018:                  # hem band
            return GOLD
        return None
    paint_clothes(shorts_obj, "P90_Shorts_Diffuse.png", shorts_gold)

# --- socks: gold top band
if socks_obj:
    ext = extents(socks_obj)
    ZT = ext["zmax"]
    REPORT["socks_extents"] = {k: round(v, 3) for k, v in ext.items()}

    def socks_gold(p):
        x, y, z = p
        if z > ZT - 0.032:
            return GOLD
        return None
    paint_clothes(socks_obj, "P90_Socks_Diffuse.png", socks_gold, blur_px=10)

# --- boots: darker charcoal, thin gold sole
if shoes_obj:
    ext = extents(shoes_obj)
    ZB = ext["zmin"]
    REPORT["shoes_extents"] = {k: round(v, 3) for k, v in ext.items()}

    def shoes_gold(p):
        x, y, z = p
        if z < ZB + 0.014:
            return GOLD
        return None
    paint_clothes(shoes_obj, "P90_Boots_Diffuse.png", shoes_gold,
                  shade_strength=0.65)

# --- back number + chest crest
if shirt_obj:
    jersey = os.path.join(TEX_DIR, "P90_Jersey_Diffuse.png")
    if os.path.exists(jersey):
        se = extents(shirt_obj)
        ZT_S, ZB_S = se["zmax"], se["zmin"]
        span = ZT_S - ZB_S
        ok_back = stamp_text(jersey, shirt_obj, "90",
                             lambda c: (c[1] * FRONT < -0.02)
                                       and (ZB_S + 0.42 * span) < c[2] < (ZB_S + 0.82 * span)
                                       and abs(c[0]) < 0.10,
                             scale=0.85, is_back=True)
        REPORT["stamps"] = {"back_90": ok_back, "front_crest": "skipped_by_design"}
        for im in bpy.data.images:
            try:
                if os.path.abspath(bpy.path.abspath(im.filepath)) == os.path.abspath(jersey):
                    im.reload()
            except Exception:
                pass

# ---------------------------------------------------------------- 10. smooth + stats
for ob in bpy.data.objects:
    if ob.type == "MESH":
        for p in ob.data.polygons:
            p.use_smooth = True

stats = []
for ob in bpy.context.scene.objects:
    if ob.type == "MESH":
        dg = bpy.context.evaluated_depsgraph_get()
        eo = ob.evaluated_get(dg)
        me = eo.to_mesh()
        tris = sum(len(p.vertices) - 2 for p in me.polygons)
        stats.append({"name": ob.name, "verts": len(me.vertices), "tris": tris})
        eo.to_mesh_clear()
REPORT["scene_mesh_stats"] = stats

armatures = [o for o in bpy.context.scene.objects if o.type == "ARMATURE"]
if armatures:
    REPORT["bone_count"] = len(armatures[0].data.bones)
    REPORT["bone_names_sample"] = [b.name for b in armatures[0].data.bones[:12]]

bpy.ops.wm.save_as_mainfile(filepath=BLEND)
REPORT["blend"] = BLEND

with open(os.path.join(DOC_DIR, "build_report.json"), "w") as f:
    json.dump(REPORT, f, indent=2)
print("P90_BUILD_REPORT_START")
print(json.dumps(REPORT, indent=2))
print("P90_BUILD_REPORT_END")
