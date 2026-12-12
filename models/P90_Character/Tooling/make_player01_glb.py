#!/usr/bin/env python3
"""Build models/P90_Character_Runtime/P90_Character.glb (the gameplay avatar) from the P90_Character LOD1 GLB.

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
A fifth change (football_kit.py) rebuilds the kit as football kit: loose shorts and shirt,
football boots with studs, and body-space pattern coordinates (TEXCOORD_1) for the kit shader.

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

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import football_kit  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
SRC = os.path.join(REPO, "models", "P90_Character", "P90_Player_01_LOD1.glb")
DST = os.path.join(REPO, "models", "P90_Character_Runtime", "P90_Character.glb")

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


def main():
    doc, chunks = read_glb(SRC)
    fix_materials(doc)
    football_kit.build(doc, chunks[1][1])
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

    os.makedirs(os.path.dirname(DST), exist_ok=True)
    write_glb(DST, doc, chunks)
    print("WROTE", os.path.relpath(DST, REPO))
    print("  bones renamed: %d (+Root +90 deg, scene root -90 deg)" % len(renamed))
    print("  next: godot --headless --import, then tests/bone_diag.gd + tests/player01_integration.gd")
    return 0


if __name__ == "__main__":
    sys.exit(main())
