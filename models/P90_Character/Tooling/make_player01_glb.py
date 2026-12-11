#!/usr/bin/env python3
"""Build models/player_01.glb (the gameplay avatar) from the P90_Character LOD1 GLB.

NOTE: LOD1 is used on purpose. The exported LOD0 body skin mesh is corrupt
(it ends at y=1.667 m, so the top of the head is missing and the face floats
below the hair, with holes at neck, chest and hips); HQ and LOD1 are intact.

Runs on plain Python 3 (no Blender): the P90_Character GLBs are already built
and validated; this step only adapts the gameplay copy to the game's avatar
contract. Three changes, nothing else:

1. Bone rename: MPFB 'game_engine' names -> the game's Bip01 convention, so the
   whole procedural motion stack (player_view, pose_rig, ragdoll_body,
   procedural_locomotion) finds its bones. Finger naming follows the legacy
   Finger{d} / Finger{d}1 / Finger{d}2 pattern.
2. Root bone +90 deg about Y: the raw export faces +Z; the motion math assumes
   +X forward with -Z left in SKELETON space (a -90 deg turn would mirror the
   body instead).
3. Scene root -90 deg about Y: the game aims characters with
   view.rotation.y = atan2(face.x, -face.y), which assumes +Z forward in the
   GLB root (view) space. player_02's own root carries exactly this rotation.

A fourth change fixes the material alpha modes (the Blender export marks every
material BLEND, which Godot draws unsorted and without depth writes, so skin,
jersey, shorts, socks and boots show through each other and flicker/cut):
solid surfaces become OPAQUE, cut-out cards (hair, eyebrows, lashes, eyes) MASK.
A fifth change reshapes the skin-tight kit into loose football shorts and shirt.

Geometry, weights, UVs and bind matrices are untouched. Facing and
heights are verified engine-side by tests/bone_diag.gd and
tests/player01_integration.gd (Godot 4.7 headless).

Usage, from the repository root:
    python3 models/P90_Character/Tooling/make_player01_glb.py
"""
import json
import math
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
SRC = os.path.join(REPO, "models", "P90_Character", "P90_Player_01_LOD1.glb")
DST = os.path.join(REPO, "models", "player_01.glb")

RENAME = {
    "pelvis": "Bip01 Pelvis",
    "spine_01": "Bip01 Spine",
    "spine_02": "Bip01 Spine1",
    "spine_03": "Bip01 Spine2",
    "neck_01": "Bip01 Neck",
    "head": "Bip01 Head",
    "clavicle_l": "Bip01 L Clavicle",
    "clavicle_r": "Bip01 R Clavicle",
    "upperarm_l": "Bip01 L UpperArm",
    "upperarm_r": "Bip01 R UpperArm",
    "lowerarm_l": "Bip01 L Forearm",
    "lowerarm_r": "Bip01 R Forearm",
    "hand_l": "Bip01 L Hand",
    "hand_r": "Bip01 R Hand",
    "thigh_l": "Bip01 L Thigh",
    "thigh_r": "Bip01 R Thigh",
    "calf_l": "Bip01 L Calf",
    "calf_r": "Bip01 R Calf",
    "foot_l": "Bip01 L Foot",
    "foot_r": "Bip01 R Foot",
    "ball_l": "Bip01 L Toe0",
    "ball_r": "Bip01 R Toe0",
}
_FINGERS = {"thumb": "0", "index": "1", "middle": "2", "ring": "3", "pinky": "4"}
# old rig: Finger{d}, Finger{d}1, Finger{d}2 — the second digit is the joint index
for _side in ("l", "r"):
    for _name, _num in _FINGERS.items():
        for _seg, _joint in (("01", ""), ("02", "1"), ("03", "2")):
            RENAME["%s_%s_%s" % (_name, _seg, _side)] = "Bip01 %s Finger%s%s" % (
                _side.upper(), _num, _joint)


def read_glb(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"glTF":
        raise ValueError("not a GLB")
    chunks = []
    pos = 12
    while pos < len(data):
        clen = struct.unpack("<I", data[pos:pos + 4])[0]
        ctype = data[pos + 4:pos + 8]
        chunks.append([ctype, bytearray(data[pos + 8:pos + 8 + clen])])
        pos += 8 + clen + (4 - clen % 4) % 4
    return json.loads(chunks[0][1].decode("utf-8")), chunks


def write_glb(path, doc, chunks):
    jdata = json.dumps(doc, separators=(",", ":")).encode("utf-8")
    jdata += b" " * ((4 - len(jdata) % 4) % 4)
    out = bytearray()
    out += b"glTF" + struct.pack("<II", 2, 0)
    out += struct.pack("<I", len(jdata)) + b"JSON" + jdata
    for ctype, cdata in chunks[1:]:
        out += struct.pack("<I", len(cdata)) + ctype + cdata + b"\x00" * ((4 - len(cdata) % 4) % 4)
    struct.pack_into("<I", out, 8, len(out))
    with open(path, "wb") as f:
        f.write(out)


def quat_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return [
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ]


def rot_y(deg: float):
    half = math.radians(deg) / 2.0
    return [0.0, math.sin(half), 0.0, math.cos(half)]


# material name -> (alphaMode, alphaCutoff). Anything not listed is OPAQUE.
CUTOUT = {
    "Human.eyebrow001": ("MASK", 0.35),
    "Human.eyelashes01": ("MASK", 0.35),
    "Human.short01": ("MASK", 0.5),        # hair
    "Human.low-poly": ("MASK", 0.5),       # eyes
}


def fix_materials(doc):
    for mat in doc.get("materials", []):
        mode, cutoff = CUTOUT.get(mat.get("name"), ("OPAQUE", None))
        if mode == "OPAQUE":
            mat.pop("alphaMode", None)      # glTF default
            mat.pop("alphaCutoff", None)
        else:
            mat["alphaMode"] = mode
            mat["alphaCutoff"] = cutoff
        print("  material %-34s -> %s" % (mat.get("name"), mode))


def _smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def _positions(doc, chunks, node_name_part, attribute="POSITION"):
    """Yield (accessor, float32 view of `attribute` data) for matching mesh nodes."""
    import numpy as np
    buf = chunks[1][1]
    for node in doc["nodes"]:
        if "mesh" not in node or node_name_part not in node.get("name", ""):
            continue
        for prim in doc["meshes"][node["mesh"]]["primitives"]:
            acc = doc["accessors"][prim["attributes"][attribute]]
            view = doc["bufferViews"][acc["bufferView"]]
            if view.get("byteStride") not in (None, 12):
                raise ValueError("interleaved POSITION not supported")
            off = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
            arr = np.frombuffer(buf, dtype="<f4", count=acc["count"] * 3, offset=off).reshape(-1, 3)
            yield acc, arr  # arr is a writable view into the chunk (bytearray)


def loosen_kit(doc, chunks):
    """Turn the skin-tight MPFB kit into loose pro football shorts and shirt.

    Pure vertex reshaping in bind pose (skin weights/UVs untouched, so rigging is
    unchanged): shorts lengthen to just above the knee and flare; the shirt gets
    longer (covers the waistband) and boxier. Tunables are in metres.
    """
    import numpy as np
    SHORTS_TOP, SHORTS_HEM_OLD, SHORTS_HEM_NEW = 1.02, 0.878, 0.64
    k = (SHORTS_TOP - SHORTS_HEM_NEW) / (SHORTS_TOP - SHORTS_HEM_OLD)
    LEG_X, LEG_Z, FLARE, EASE = 0.095, 0.02, 0.60, 0.14
    for acc, v in _positions(doc, chunks, "shorts"):
        x, y, z = v[:, 0].copy(), v[:, 1].copy(), v[:, 2].copy()
        for i in range(len(v)):
            t = max(0.0, (SHORTS_TOP - y[i]) / (SHORTS_TOP - SHORTS_HEM_OLD))
            # 0 only at the crotch seam itself; hem vertices always count as "on the leg"
            side = _smooth(abs(x[i]) / 0.012)
            if y[i] < SHORTS_TOP:
                cx = math.copysign(LEG_X, x[i]) if x[i] else 0.0
                rel = x[i] - cx
                outer = (rel * cx) > 0.0                   # side of the leg facing away from the midline
                flare = FLARE if outer else 0.25 * FLARE   # inner edge flares less so the legs never cross
                f = 1.0 + (EASE + flare * _smooth(t)) * side
                x[i] = cx + rel * f
                zf = (EASE + 0.8 * FLARE * _smooth(t)) if z[i] > LEG_Z else (0.03 + 0.5 * FLARE * _smooth(t))   # roomy front, snug rear
                z[i] = LEG_Z + (z[i] - LEG_Z) * (1.0 + zf * side)
                y[i] = SHORTS_TOP - (SHORTS_TOP - y[i]) * (1.0 + (k - 1.0) * side)
            else:  # waistband: a touch of ease so it clears the hips
                x[i] *= 1.07
        v[:, 0], v[:, 1], v[:, 2] = x, y, z
        acc["min"], acc["max"] = [float(a) for a in v.min(0)], [float(a) for a in v.max(0)]

    SHIRT_TOP, SHIRT_HEM_OLD, SHIRT_HEM_NEW = 1.38, 1.048, 0.90
    ks = (SHIRT_TOP - SHIRT_HEM_NEW) / (SHIRT_TOP - SHIRT_HEM_OLD)
    for acc, v in _positions(doc, chunks, "polo_shirt"):
        for i in range(len(v)):
            torso = 1.0 - _smooth((abs(v[i, 0]) - 0.20) / 0.06)   # sleeves (|x|>0.26) untouched
            if torso <= 0.0:
                continue
            y = v[i, 1]
            t = max(0.0, (SHIRT_TOP - y) / (SHIRT_TOP - SHIRT_HEM_OLD))
            chest = _smooth((1.50 - y) / 0.20)                       # gentle boxiness over the chest
            f = 1.0 + torso * (0.05 * chest + 0.24 * _smooth(t))
            v[i, 0] *= f
            v[i, 2] = 0.03 + (v[i, 2] - 0.03) * (f + (0.14 if v[i, 2] > 0.03 else 0.30) * torso * _smooth(t))   # extra depth at the hem so the shorts never poke through
            if y < SHIRT_TOP:
                v[i, 1] = SHIRT_TOP - (SHIRT_TOP - y) * (1.0 + (ks - 1.0) * torso)
        acc["min"], acc["max"] = [float(a) for a in v.min(0)], [float(a) for a in v.max(0)]

    # Socks: grow a few millimetres along the normals around the ankle so the boot collar stays inside.
    for (acc, v), (_, n) in zip(_positions(doc, chunks, "socks"), _positions(doc, chunks, "socks", "NORMAL")):
        for i in range(len(v)):
            g = 1.0 - _smooth((v[i, 1] - 0.10) / 0.22)          # full at the ankle, gone by the calf
            v[i] += n[i] * (0.006 * g)
        acc["min"], acc["max"] = [float(a) for a in v.min(0)], [float(a) for a in v.max(0)]
    print("  kit loosened: football shorts (to above knee) + loose shirt + sock clearance")


def main():
    doc, chunks = read_glb(SRC)
    fix_materials(doc)
    loosen_kit(doc, chunks)
    nodes = doc["nodes"]
    renamed = {}
    for node in nodes:
        nm = node.get("name")
        if nm in RENAME:
            node["name"] = RENAME[nm]
            renamed[nm] = node["name"]
    missing = set(RENAME) - set(renamed)
    if missing:
        print("FAIL: bones missing from GLB:", sorted(missing))
        return 1
    seen = {}
    for node in nodes:
        seen[node.get("name", "")] = seen.get(node.get("name", ""), 0) + 1
    dupes = {k: v for k, v in seen.items() if v > 1}
    if dupes:
        print("FAIL: duplicate node names after rename:", dupes)
        return 1

    # 1. Root bone +90 deg (skeleton space: +Z forward -> +X forward, left stays -Z)
    root_idx = None
    for i, node in enumerate(nodes):
        if node.get("name") == "Root":
            root_idx = i
            break
    if root_idx is None:
        print("FAIL: no Root bone to rotate")
        return 1
    nodes[root_idx]["rotation"] = quat_mul(rot_y(90.0), nodes[root_idx].get("rotation", [0, 0, 0, 1]))

    # 2. scene root -90 deg (view space: skeleton +X forward -> +Z forward)
    child_of = set()
    for node in nodes:
        for c in node.get("children", []):
            child_of.add(c)
    roots = [i for i, n in enumerate(nodes) if i not in child_of]
    if len(roots) != 1:
        print("FAIL: expected one root node, found", [nodes[r].get("name") for r in roots])
        return 1
    nodes[roots[0]]["rotation"] = quat_mul(rot_y(-90.0), nodes[roots[0]].get("rotation", [0, 0, 0, 1]))

    write_glb(DST, doc, chunks)
    print("WROTE", os.path.relpath(DST, REPO))
    print("  bones renamed: %d (+Root +90 deg, scene root -90 deg)" % len(renamed))
    print("  next: godot --headless --import, then tests/bone_diag.gd + tests/player01_integration.gd")
    return 0


if __name__ == "__main__":
    sys.exit(main())
