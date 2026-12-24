#!/usr/bin/env python3
"""Pose-stress audit of the runtime player GLB.

Skins every mesh with plain linear-blend skinning under a set of single-joint poses taken to football
extremes (hip flex, knee flex, shoulder raise, elbow flex, spine bend/twist, neck turn ...) and reports where
triangles stretch, squash or invert.  Prints the worst offenders per mesh and per pose so weight and kit
problems can be fixed at the source instead of papered over in the game.

    python3 tools/audit/skin_stress.py [glb] [--top N]
"""
import os
import sys

import numpy as np

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(REPO, "models", "P90_Character", "Tooling"))
import make_player01_glb as mk  # noqa: E402
from glb_mesh import read_accessor  # noqa: E402

DEFAULT = os.path.join(REPO, "models", "P90_Character_Runtime", "P90_Character.glb")


def quat_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def axis_angle(axis, ang):
    a = np.asarray(axis, float)
    a = a / np.linalg.norm(a)
    s = np.sin(ang / 2)
    return quat_mat([a[0] * s, a[1] * s, a[2] * s, np.cos(ang / 2)])


def load(path):
    doc, chunks = mk.read_glb(path)
    buf = chunks[1][1]
    nodes = doc["nodes"]
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
    local = []
    for n in nodes:
        m = np.eye(4)
        if "matrix" in n:
            m = np.array(n["matrix"]).reshape(4, 4).T
        else:
            if "rotation" in n:
                m[:3, :3] = quat_mat(n["rotation"])
            if "scale" in n:
                m[:3, :3] = m[:3, :3] @ np.diag(n["scale"])
            if "translation" in n:
                m[:3, 3] = n["translation"]
        local.append(m)
    return doc, buf, parent, local


def world(parent, local, pose):
    out = {}

    def get(i):
        if i in out:
            return out[i]
        m = local[i]
        if i in pose:
            r = np.eye(4)
            r[:3, :3] = pose[i]
            m = m @ r          # pose rotation applied in the joint's own frame
        out[i] = (get(parent[i]) @ m) if i in parent else m
        return out[i]

    for i in range(len(local)):
        get(i)
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    top = 12
    if "--top" in sys.argv:
        top = int(sys.argv[sys.argv.index("--top") + 1])
        args = [a for a in args if a != str(top)]
    path = args[0] if args else DEFAULT
    doc, buf, parent, local = load(path)
    nodes = doc["nodes"]
    byname = {n.get("name"): i for i, n in enumerate(nodes)}

    def J(part):
        return byname["Bip01 " + part]

    # name, joint, rotation (axis in the joint's own frame, radians). Axes are guessed per bone family, so each
    # joint is posed about all three axes and the worst is kept.
    tests = {
        "L thigh": ("L Thigh", 1.6), "R thigh": ("R Thigh", 1.6),
        "L calf": ("L Calf", 2.3), "R calf": ("R Calf", 2.3),
        "L upper arm": ("L UpperArm", 1.6), "R upper arm": ("R UpperArm", 1.6),
        "L forearm": ("L Forearm", 2.2), "R forearm": ("R Forearm", 2.2),
        "L clavicle": ("L Clavicle", 0.5), "R clavicle": ("R Clavicle", 0.5),
        "spine": ("Spine", 0.6), "spine1": ("Spine1", 0.6), "spine2": ("Spine2", 0.5),
        "neck": ("Neck", 0.7), "head": ("Head", 0.7),
        "L foot": ("L Foot", 0.7), "R foot": ("R Foot", 0.7),
        "pelvis": ("Pelvis", 0.5),
    }
    # gather skinned mesh nodes
    meshes = []
    for ni, n in enumerate(nodes):
        if "mesh" not in n or "skin" not in n:
            continue
        for prim in doc["meshes"][n["mesh"]]["primitives"]:
            a = prim["attributes"]
            pos = read_accessor(doc, buf, a["POSITION"]).astype(float)
            jn = read_accessor(doc, buf, a["JOINTS_0"]).astype(int)
            wt = read_accessor(doc, buf, a["WEIGHTS_0"]).astype(float)
            idx = read_accessor(doc, buf, prim["indices"]).astype(int).reshape(-1, 3)
            skin = doc["skins"][n["skin"]]
            ibm = read_accessor(doc, buf, skin["inverseBindMatrices"]).astype(float).reshape(-1, 4, 4).transpose(0, 2, 1)
            mat = doc["materials"][prim["material"]]["name"] if "material" in prim else "?"
            meshes.append((n.get("name", "?"), mat, pos, jn, wt, idx, skin["joints"], ibm))
    print("skinned meshes:", [(m[0], m[1], len(m[2])) for m in meshes])

    # weight sanity per mesh
    for name, mat, pos, jn, wt, idx, joints, ibm in meshes:
        s = wt.sum(1)
        bad = (np.abs(s - 1) > 0.02).sum()
        # influences on bones far from the vertex (>0.35 m) are the classic 'sponge' / long-stretch bug
        bind = {}
        far = 0
        for v in range(len(pos)):
            for k in range(4):
                if wt[v, k] > 0.05:
                    j = joints[jn[v, k]]
                    inv = ibm[jn[v, k]]
                    local_p = (inv @ np.append(pos[v], 1))[:3]
                    if np.linalg.norm(local_p) > 0.55:
                        far += 1
        print(f"  [{name}/{mat}] weight sums off by >2%: {bad}; influences from a joint >0.55 away: {far}")

    base_world = world(parent, local, {})
    results = []
    for label, (bone, ang) in tests.items():
        j = J(bone)
        for ax in ((1, 0, 0), (0, 1, 0), (0, 0, 1)):
            for sign in (1, -1):
                pose = {j: axis_angle(ax, sign * ang)}
                w = world(parent, local, pose)
                for name, mat, pos, jn, wt, idx, joints, ibm in meshes:
                    mats = np.stack([w[joints[k]] @ ibm[k] for k in range(len(joints))])
                    ph = np.concatenate([pos, np.ones((len(pos), 1))], 1)
                    out = np.zeros_like(pos)
                    for k in range(4):
                        m = mats[jn[:, k]]
                        out += wt[:, k:k + 1] * np.einsum("nij,nj->ni", m, ph)[:, :3]
                    # triangle area ratio and edge stretch vs rest
                    def area(p):
                        a = p[idx[:, 1]] - p[idx[:, 0]]
                        b = p[idx[:, 2]] - p[idx[:, 0]]
                        return np.linalg.norm(np.cross(a, b), axis=1) / 2

                    a0, a1 = area(pos), area(out)
                    ok = a0 > 1e-8
                    ratio = np.where(ok, a1 / np.maximum(a0, 1e-12), 1.0)
                    e0 = np.linalg.norm(pos[idx[:, 1]] - pos[idx[:, 0]], axis=1)
                    e1 = np.linalg.norm(out[idx[:, 1]] - out[idx[:, 0]], axis=1)
                    es = np.where(e0 > 1e-6, e1 / np.maximum(e0, 1e-9), 1.0)
                    results.append((label, ax, sign, name, mat, ratio, es, idx, pos))
    # report: per (mesh, pose) worst
    rows = []
    for label, ax, sign, name, mat, ratio, es, idx, pos in results:
        stretch = float(np.percentile(es, 99.7))
        squash = float(np.percentile(ratio, 0.3))
        center = pos[idx[np.argmax(es)]].mean(0)
        rows.append((stretch, squash, label, ax, sign, mat, center))
    rows.sort(key=lambda r: -r[0])
    seen = set()
    print("\nWORST STRETCH (p99.7 edge length ratio) per pose, worst first:")
    n = 0
    for stretch, squash, label, ax, sign, mat, c in rows:
        key = (label, mat)
        if key in seen:
            continue
        seen.add(key)
        print(f"  x{stretch:5.2f} squash{squash:5.2f}  {label:12s} ax={ax} {sign:+d}  {mat:24s} near y={c[1]:.2f} x={c[0]:+.2f} z={c[2]:+.2f}")
        n += 1
        if n >= top * 3:
            break


if __name__ == "__main__":
    main()
