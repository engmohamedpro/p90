#!/usr/bin/env python3
"""Build the gameplay avatar (models/player/player.glb) from models/player/source/avatar.glb.

The source is a photo-real, T-posed male avatar (Mixamo-style 73-bone skeleton, separate body, head, hair, shirt,
shorts and shoes). This script adapts it to what the game expects, nothing more:

 1. Bones are renamed to the game's "Bip01 ..." convention so the procedural motion stack finds them.
 2. Facing: the avatar faces +Z. The motion maths want +X forward / -Z left in skeleton space, so the root bone is
    turned +90 deg about Y and the scene root -90 deg (the same pair the previous avatar used).
 3. Weight and cost: face morph targets, teeth, eye covers and lashes are dropped (nobody sees them from a stadium
    camera, and 22 players x 40k vertices is a lot of skinning).
 4. Football kit: the avatar's own shirt, shorts and shoes become the team kit (shaders/kit.gdshader draws colours,
    stripes, trim). Socks are grown from the shins. Pattern coordinates (TEXCOORD_1) and flags (COLOR_0) are written
    exactly as the shader documents.
 5. Cut-out materials (hair) are MASK, everything else OPAQUE, so nothing shows through anything.
 6. The four retargeted mocap clips are added by tools/mocap/retarget_clips.py (run at the end).

    python3 models/player/tooling/make_player_glb.py
"""
import math
import os
import subprocess
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(REPO, "tools", "mocap"))
from glb_mesh import GlbMesh, append_accessor  # noqa: E402
from kit_tools import smooth_skin_weights  # noqa: E402
from skel_math import read_glb, write_glb  # noqa: E402

SRC = os.path.join(REPO, "models", "player", "source", "avatar.glb")
DST = os.path.join(REPO, "models", "player", "player.glb")

BONES = {
    "Hips": "Bip01 Pelvis", "Spine": "Bip01 Spine", "Spine1": "Bip01 Spine1", "Spine2": "Bip01 Spine2",
    "Neck": "Bip01 Neck", "Head": "Bip01 Head",
}
for _s, _n in (("Left", "L"), ("Right", "R")):
    BONES.update({
        _s + "Shoulder": "Bip01 %s Clavicle" % _n, _s + "Arm": "Bip01 %s UpperArm" % _n,
        _s + "ForeArm": "Bip01 %s Forearm" % _n, _s + "Hand": "Bip01 %s Hand" % _n,
        _s + "UpLeg": "Bip01 %s Thigh" % _n, _s + "Leg": "Bip01 %s Calf" % _n,
        _s + "Foot": "Bip01 %s Foot" % _n, _s + "ToeBase": "Bip01 %s Toe0" % _n,
    })
    for _f, _d in (("Thumb", 0), ("Index", 1), ("Middle", 2), ("Ring", 3), ("Pinky", 4)):
        for _j, _suffix in ((1, ""), (2, "1"), (3, "2")):
            BONES["%sHand%s%d" % (_s, _f, _j)] = "Bip01 %s Finger%d%s" % (_n, _d, _suffix)

DROP_MESHES = ("AvatarTeethLower", "AvatarTeethUpper", "AvatarLeftCornea", "AvatarRightCornea", "AvatarEyelashes")
MATERIAL_NAMES = {          # source material -> the names scripts/player_view.gd looks for
    "outfit_top": "polo_shirt", "outfit_bottom": "jeans_shorts", "outfit_shoes": "shoes02",
    "AvatarBody": "Human.body", "AvatarHead": "avatar_head", "haircut": "avatar_hair",
}
SOCK_TOP_Y = 0.50           # just under the knee ring
SOLE = 0.030


def quat_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz]


def rot_y(deg):
    h = math.radians(deg) / 2.0
    return [0.0, math.sin(h), 0.0, math.cos(h)]


def smooth(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def joint_rest_positions(doc):
    from skel_math import fk_rest
    g, _ = fk_rest(doc["nodes"])
    return {doc["nodes"][i]["name"]: g[i][:3, 3] for i in range(len(doc["nodes"]))}


def kit_attributes(doc, buf):
    """Pattern coordinates and flags for shaders/kit.gdshader; returns the new socks mesh builder."""
    J = joint_rest_positions(doc)
    shirt = GlbMesh(doc, buf, "outfit_top")
    shorts = GlbMesh(doc, buf, "outfit_bottom")
    shoes = GlbMesh(doc, buf, "outfit_shoes")
    body = GlbMesh(doc, buf, "AvatarBody")

    # --- cut: football shorts and shirt hang loose; the avatar's own are close-fitting, which lets the thighs
    # push through the cloth as soon as a knee lifts
    p = shorts.pos
    for sgn in (-1.0, 1.0):
        leg = (np.sign(p[:, 0]) == sgn) & (p[:, 1] < 0.93)
        c = np.array([sgn * 0.105, 0.0])
        r = p[leg][:, [0, 2]] - c
        d = np.maximum(np.linalg.norm(r, axis=1, keepdims=True), 1e-6)
        k = 0.020 + 0.030 * smooth((0.93 - p[leg][:, 1]) / 0.30)
        q = p[leg].copy()
        q[:, [0, 2]] += r / d * k[:, None]
        p[leg] = q
    smooth_skin_weights(shorts, np.ones(len(shorts.pos), bool), iters=10, keep=0.3)
    p = shirt.pos
    torso = (np.abs(p[:, 0]) < 0.24) & (p[:, 1] < 1.36)
    r = p[torso][:, [0, 2]] - np.array([0.0, 0.0])
    d = np.maximum(np.linalg.norm(r, axis=1, keepdims=True), 1e-6)
    q = p[torso].copy()
    q[:, [0, 2]] += r / d * (0.012 + 0.020 * smooth((1.36 - p[torso][:, 1]) / 0.40))[:, None]
    p[torso] = q

    # --- shirt: r = sleeve (outside the shoulder), g = collar (round the neck)
    p = shirt.pos
    shirt.uv2 = np.stack([p[:, 0], p[:, 1]], 1)
    sleeve = smooth((np.abs(p[:, 0]) - 0.20) / 0.10)
    neck = J["Neck"]
    collar = smooth(1.0 - (np.linalg.norm(p[:, [0, 2]] - neck[[0, 2]], axis=1) - 0.075) / 0.03) * smooth((p[:, 1] - 1.44) / 0.04)
    shirt.color = np.stack([sleeve, collar, np.zeros(len(p)), np.ones(len(p))], 1)

    # --- shorts: g = outer-leg panel; pattern y is lifted so the waist sits on the shader's 1.085 line
    p = shorts.pos
    waist_y = float(p[:, 1].max())
    shorts.uv2 = np.stack([p[:, 0], p[:, 1] + (1.085 - waist_y)], 1)
    leg_x = 0.105
    outer = smooth((np.abs(p[:, 0]) - leg_x - 0.02) / 0.11) * smooth((waist_y - 0.03 - p[:, 1]) / 0.08)
    shorts.color = np.stack([np.zeros(len(p)), outer, np.zeros(len(p)), np.ones(len(p))], 1)

    # --- boots: y = height above the sole plate, r = fore/aft position from the ankle; studs are not drawn
    p = shoes.pos
    ankle_z = float(J["LeftFoot"][2])
    shoes.uv2 = np.stack([p[:, 2], p[:, 1] - SOLE], 1)
    shoes.color = np.stack([p[:, 2] - ankle_z, np.zeros(len(p)), np.zeros(len(p)), np.ones(len(p))], 1)

    # --- socks: the shins and calves of the body, grown a few millimetres
    sel = (body.pos[:, 1] < SOCK_TOP_Y + 1e-4) & (body.pos[:, 1] > 0.05) & (np.abs(body.pos[:, 0]) < 0.30)
    tri_keep = sel[body.idx].all(1)
    t = body.idx[tri_keep]
    used = np.unique(t)
    remap = -np.ones(len(body.pos), np.int64)
    remap[used] = np.arange(len(used))
    top_ring = float(body.pos[used, 1].max())
    sp = body.pos[used] + body.nrm[used] * 0.0038
    socks = dict(pos=sp, nrm=body.nrm[used], uv=body.uv[used], joints=body.joints[used], weights=body.weights[used],
                 idx=remap[t])
    socks["uv2"] = np.stack([sp[:, 0], sp[:, 1] + (0.48 - top_ring)], 1)
    socks["color"] = np.zeros((len(sp), 4))
    for m in (shirt, shorts, shoes):
        m.commit(doc, buf)
    return socks


def add_socks(doc, buf, socks):
    body_node = next(n for n in doc["nodes"] if n.get("name") == "AvatarBody")
    body_prim = doc["meshes"][body_node["mesh"]]["primitives"][0]
    body_mat = doc["materials"][body_prim["material"]]
    mat = {"name": "crude_high_socks", "pbrMetallicRoughness": dict(body_mat["pbrMetallicRoughness"])}
    doc["materials"].append(mat)
    attrs = {
        "POSITION": append_accessor(doc, buf, socks["pos"], 5126, "VEC3", 34962, bounds=True),
        "NORMAL": append_accessor(doc, buf, socks["nrm"], 5126, "VEC3", 34962),
        "TEXCOORD_0": append_accessor(doc, buf, socks["uv"], 5126, "VEC2", 34962),
        "TEXCOORD_1": append_accessor(doc, buf, socks["uv2"], 5126, "VEC2", 34962),
        "COLOR_0": append_accessor(doc, buf, socks["color"], 5126, "VEC4", 34962),
        "JOINTS_0": append_accessor(doc, buf, socks["joints"], 5123, "VEC4", 34962),
        "WEIGHTS_0": append_accessor(doc, buf, socks["weights"], 5126, "VEC4", 34962),
    }
    prim = {"attributes": attrs, "indices": append_accessor(doc, buf, socks["idx"].reshape(-1), 5125, "SCALAR", 34963),
            "material": len(doc["materials"]) - 1, "mode": 4}
    doc["meshes"].append({"name": "avatar_socks", "primitives": [prim]})
    doc["nodes"].append({"name": "avatar_socks", "mesh": len(doc["meshes"]) - 1, "skin": body_node["skin"]})
    new_index = len(doc["nodes"]) - 1
    for n in doc["nodes"]:
        if body_node.get("name") and "AvatarBody" in [doc["nodes"][c].get("name") for c in n.get("children", [])]:
            n["children"].append(new_index)
    return new_index


def straighten_toes(doc, buf):
    """The avatar's toe joints sit ~4 cm off the foot's centre line (feet splayed 23 deg), while its shoes point
    dead ahead. The motion code reads boot direction from ankle -> toe, so bring each toe joint onto the foot's
    own line. Bind pose and look do not change: the joint's bind matrix moves with it."""
    from skel_math import fk_rest, quat_to_mat
    nodes = doc["nodes"]
    g, parent = fk_rest(nodes)
    idx = {n.get("name"): i for i, n in enumerate(nodes)}
    skin = doc["skins"][0]
    acc = doc["accessors"][skin["inverseBindMatrices"]]
    view = doc["bufferViews"][acc["bufferView"]]
    off = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    ibm = np.frombuffer(buf, "<f4", count=acc["count"] * 16, offset=off).reshape(acc["count"], 4, 4).copy()   # column-major
    for side in ("Left", "Right"):
        foot, toe, end = idx[side + "Foot"], idx[side + "ToeBase"], idx[side + "Toe_End"]
        fp, tp, ep = g[foot][:3, 3], g[toe][:3, 3], g[end][:3, 3]
        new_t = np.array([fp[0], tp[1], tp[2]])
        d = new_t - tp
        nodes[toe]["translation"] = [float(v) for v in np.linalg.inv(g[foot][:3, :3]) @ (new_t - fp)]
        toe_rot = g[foot][:3, :3] @ quat_to_mat(nodes[toe].get("rotation", [0, 0, 0, 1]))
        nodes[end]["translation"] = [float(v) for v in np.linalg.inv(toe_rot) @ (ep - new_t)]
        j = skin["joints"].index(toe)
        m = ibm[j].T.copy()                      # row-major view of the column-major matrix
        shift = np.eye(4)
        shift[:3, 3] = -d
        ibm[j] = (m @ shift).T
    buf[off:off + ibm.nbytes] = ibm.astype("<f4").tobytes()


def strip_and_fix(doc):
    nodes = doc["nodes"]
    drop = {i for i, n in enumerate(nodes) if n.get("name") in DROP_MESHES}
    for n in nodes:
        if "children" in n:
            n["children"] = [c for c in n["children"] if c not in drop]
    for i in drop:
        nodes[i].pop("mesh", None)
        nodes[i].pop("skin", None)
    for m in doc["meshes"]:                       # face morph targets: no one sees them, all of them cost
        m.pop("weights", None)
        for pr in m["primitives"]:
            pr.pop("targets", None)
            pr.get("extras", {}).pop("targetNames", None)
    for n in nodes:
        n.pop("weights", None)
    node_names = {"outfit_top": "polo_shirt", "outfit_bottom": "shorts", "outfit_shoes": "boots", "haircut": "hair",
                  "AvatarBody": "body", "AvatarHead": "head"}
    for n in nodes:
        n["name"] = node_names.get(n.get("name"), n.get("name"))
    for mat in doc["materials"]:
        name = mat.get("name")
        mat["name"] = MATERIAL_NAMES.get(name, name)
        if name == "haircut":
            mat["alphaMode"], mat["alphaCutoff"] = "MASK", 0.5
        else:
            mat.pop("alphaMode", None)
            mat.pop("alphaCutoff", None)
        mat["doubleSided"] = name in ("haircut", "outfit_top", "outfit_bottom")


def orient_and_rename(doc):
    nodes = doc["nodes"]
    missing = [k for k in BONES if not any(n.get("name") == k for n in nodes)]
    if missing:
        print("FAIL: bones missing:", missing)
        sys.exit(1)
    for n in nodes:
        if n.get("name") in BONES:
            n["name"] = BONES[n["name"]]
    hips = next(n for n in nodes if n.get("name") == "Bip01 Pelvis")
    hips["rotation"] = quat_mul(rot_y(90.0), hips.get("rotation", [0, 0, 0, 1]))
    root = next(n for n in nodes if n.get("name") == "AvatarRoot")
    root["rotation"] = quat_mul(rot_y(-90.0), root.get("rotation", [0, 0, 0, 1]))


def main():
    doc, chunks = read_glb(SRC)
    buf = chunks[1][1]
    straighten_toes(doc, buf)
    socks = kit_attributes(doc, buf)
    add_socks(doc, buf, socks)
    strip_and_fix(doc)
    orient_and_rename(doc)
    doc["buffers"][0]["byteLength"] = len(buf)
    os.makedirs(os.path.dirname(DST), exist_ok=True)
    write_glb(DST, doc, chunks)
    print("WROTE", os.path.relpath(DST, REPO), "(%d bytes)" % os.path.getsize(DST))
    cmu = os.path.join(REPO, "tools", "mocap", "retarget_clips.py")
    if os.path.exists(cmu):
        return subprocess.call([sys.executable, cmu])
    return 0


if __name__ == "__main__":
    sys.exit(main())
