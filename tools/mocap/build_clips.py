#!/usr/bin/env python3
"""Cut the Mocap_Pack_05_Soccer takes into game clips and write them into models/player/player.glb.

    python3 tools/mocap/build_clips.py            # data/mocap/clip_plan.json -> player.glb animations
    python3 tools/mocap/build_clips.py --raw      # every whole take as raw_<name>, for inspection

Input is data/mocap/soccer_pack_clips.json (tools/mocap/dump_soccer_pack.gd): per bone, the rotation away from that
bone's own rest orientation in skeleton space. Laying that on this rig's rest pose is the retarget
(want_global = delta * rest_global, local = parent_global^-1 * want_global); both rigs are T-posed facing +Z.

A plan entry (see data/mocap/clip_plan.json):
  src, t0, t1       the part of the take to use, seconds
  heading           "fixed": the pelvis heading at t0 becomes +Z for the whole clip
                    "follow": the heading is removed every frame (straight-line loops)
  travel            keep horizontal pelvis travel in the clip (default false: the match moves the body)
  loop              cross-fade the last frames into the first so it repeats
  speed             ground speed (m/s) of the captured motion, written as metadata for the clip player
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(REPO, "models", "player", "tooling"))
from skel_math import read_glb, write_glb, fk_rest, quat_to_mat, mat_to_quat, _order  # noqa: E402
from glb_mesh import append_accessor  # noqa: E402

BASE = os.path.join(REPO, "models", "player", "player.glb")
PACK = os.path.join(REPO, "data", "mocap", "soccer_pack_clips.json")
CMU = os.path.join(REPO, "data", "mocap", "cmu_clips.json")
ARMS = ("Clavicle", "UpperArm", "Forearm", "Hand", "Finger")
PLAN = os.path.join(REPO, "data", "mocap", "clip_plan.json")
META = os.path.join(REPO, "data", "mocap", "clip_meta.json")
FPS = 30.0


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
                     aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz])


def yaw_quat(a):
    return np.array([0, np.sin(a / 2), 0, np.cos(a / 2)])


def pelvis_heading(bones, f):
    """Heading (rotation about +Y, 0 = facing +Z) of the pelvis at frame f, from its forward axis."""
    m = quat_to_mat(bones["Bip01 Pelvis"][f])
    fwd = m @ np.array([0, 0, 1.0])
    return float(np.arctan2(fwd[0], fwd[2]))


def slerp(a, b, w):
    d = float(np.dot(a, b))
    if d < 0:
        b, d = -b, -d
    if d > 0.9995:
        r = a + (b - a) * w
        return r / np.linalg.norm(r)
    th = np.arccos(d)
    return (np.sin((1 - w) * th) * a + np.sin(w * th) * b) / np.sin(th)


def rx_quat(a):
    return np.array([np.sin(a / 2), 0, 0, np.cos(a / 2)])


def set_pitch(bones, targets, rest_rot):
    """Shift each listed bone so its mean forward pitch (degrees, up axis tipping toward +Z; the T-pose standing
    values are pelvis 0, spine 1/-8/-7, neck and head -7) equals the target. The cycle's own swing is kept."""
    for name, target in targets.items():
        key = "Bip01 " + name
        if key not in bones:
            continue
        ps = []
        for q in bones[key]:
            up = quat_to_mat(q) @ rest_rot[key] @ np.array([0, 1.0, 0])
            ps.append(np.arctan2(up[2], up[1]))
        d = np.radians(target) - float(np.mean(ps))
        r = rx_quat(d)
        for f in range(len(bones[key])):
            bones[key][f] = qmul(r, bones[key][f])


def qconj(q):
    return np.array([-q[0], -q[1], -q[2], q[3]])


def mean_quat(qs):
    ref = qs[0]
    acc = sum(q if np.dot(q, ref) >= 0 else -q for q in qs)
    return acc / np.linalg.norm(acc)


def qpow(q, k):
    if q[3] < 0:
        q = -q
    ang = 2 * np.arccos(np.clip(q[3], -1, 1))
    sn = np.linalg.norm(q[:3])
    if sn < 1e-9:
        return np.array([0, 0, 0, 1.0])
    ax = q[:3] / sn
    return np.concatenate([ax * np.sin(ang * k / 2), [np.cos(ang * k / 2)]])


def scale_swing(bones, factors):
    """Exaggerate (or damp) each listed bone's motion around its own mean pose: swing' = mean * (mean^-1 * q)^k.
    Keys match by suffix (\"Thigh\" covers both thighs)."""
    for b in bones:
        for suf, k in factors.items():
            if b.endswith(suf):
                m = mean_quat(bones[b])
                for f in range(len(bones[b])):
                    bones[b][f] = qmul(m, qpow(qmul(qconj(m), bones[b][f]), k))


def cut(clip, p, rest_rot=None):
    """Resample a take to the plan entry: heading removal, horizontal travel, loop closing."""
    t = np.array(clip["times"])
    i0 = int(np.searchsorted(t, p.get("t0", 0.0)))
    i1 = int(np.searchsorted(t, p.get("t1", t[-1] + 1e-6)))
    i1 = max(i1, i0 + 2)
    n = i1 - i0
    bones = {k: np.array(v)[i0:i1].copy() for k, v in clip["bones"].items()}
    off = np.array(clip["pelvis_offset"])[i0:i1].copy()
    # heading
    if p.get("heading", "fixed") == "none":
        head = np.zeros(n)
    elif p.get("heading", "fixed") == "follow":
        raw = np.unwrap([pelvis_heading(bones, f) for f in range(n)])
        k = 7                                              # gait sways the hips; the heading is the smoothed line
        pad = np.pad(raw, (k, k), mode="edge")
        head = np.convolve(pad, np.ones(2 * k + 1) / (2 * k + 1), "valid")
    else:
        head = np.full(n, pelvis_heading(bones, 0))
    for f in range(n):
        inv = yaw_quat(-head[f])
        for b in bones:
            bones[b][f] = qmul(inv, bones[b][f])
        c, s = np.cos(-head[f]), np.sin(-head[f])
        x, z = off[f, 0], off[f, 2]
        off[f, 0], off[f, 2] = c * x + s * z, -s * x + c * z
    off -= off[0] * np.array([1, 0, 1])                    # start at the origin
    travel = off[-1, [0, 2]] - off[0, [0, 2]]
    dur = (n - 1) / FPS
    speed = float(np.linalg.norm(travel) / dur) if dur > 0 else 0.0
    # frame-0 vertical is the clip's own starting height; keep the absolute value relative to rest
    if not p.get("travel", False):
        off[:, 0] = 0.0
        off[:, 2] = 0.0
    if p.get("swing"):
        scale_swing(bones, p["swing"])
    if p.get("pitch") and rest_rot is not None:
        set_pitch(bones, p["pitch"], rest_rot)
    if p.get("skip_arms"):
        bones = {b: q for b, q in bones.items() if not any(a in b for a in ARMS)}
    if p.get("loop"):
        m = max(3, int(round(n * 0.12)))
        w = np.linspace(0, 1, m)
        # the tail eases onto the first frame, so the clip repeats without a pop
        off[-m:, 1] = off[-m:, 1] * (1 - w) + off[0, 1] * w
        for b in bones:
            q = bones[b]
            for j in range(m):
                q[n - m + j] = slerp(q[n - m + j], q[0], w[j])
    return {"times": (np.arange(n) / FPS), "bones": bones, "off": off, "speed": speed, "heading": head}


def mirrored(c):
    """The same motion on the other side of the body (left and right swapped, mirrored across the sagittal plane)."""
    def swap(n):
        return n.replace(" L ", " \0 ").replace(" R ", " L ").replace(" \0 ", " R ")
    out = dict(c)
    out["bones"] = {swap(b): q * np.array([1, -1, -1, 1]) for b, q in c["bones"].items()}
    out["off"] = c["off"] * np.array([-1, 1, 1])
    return out


def retarget(doc, buf, cuts):
    nodes = doc["nodes"]
    idx = {n.get("name"): i for i, n in enumerate(nodes)}
    rest_g, parent = fk_rest(nodes)
    order = _order(nodes, parent)
    pel = idx["Bip01 Pelvis"]
    anims = []
    for name, c in cuts.items():
        n = len(c["times"])
        bones = {b: q for b, q in c["bones"].items() if b in idx}
        scale = rest_g[pel][1, 3] / c["pelvis_rest_height"]
        out_rot = {b: np.zeros((n, 4)) for b in bones}
        out_pos = np.zeros((n, 3))
        for f in range(n):
            g = {}
            for i in order:
                node = nodes[i]
                nm = node.get("name")
                loc = np.eye(4)
                loc[:3, :3] = quat_to_mat(node.get("rotation", [0, 0, 0, 1]))
                loc[:3, 3] = node.get("translation", [0, 0, 0])
                if i == pel:
                    o = c["off"][f] * scale
                    if i in parent:
                        loc[:3, 3] = loc[:3, 3] + np.linalg.inv(g[parent[i]][:3, :3]) @ o
                    else:
                        loc[:3, 3] = loc[:3, 3] + o
                    out_pos[f] = loc[:3, 3]
                if nm in bones:
                    want = quat_to_mat(bones[nm][f]) @ rest_g[i][:3, :3]
                    pg = g[parent[i]][:3, :3] if i in parent else np.eye(3)
                    loc[:3, :3] = pg.T @ want
                    out_rot[nm][f] = mat_to_quat(loc[:3, :3])
                g[i] = (g[parent[i]] @ loc) if i in parent else loc
        times = np.asarray(c["times"], dtype=np.float32)
        samplers, channels = [], []
        t_acc = append_accessor(doc, buf, times, 5126, "SCALAR")
        doc["accessors"][t_acc]["min"], doc["accessors"][t_acc]["max"] = [float(times.min())], [float(times.max())]
        for nm, q in out_rot.items():
            for f in range(1, n):
                if np.dot(q[f], q[f - 1]) < 0:
                    q[f] = -q[f]
            samplers.append({"input": t_acc, "output": append_accessor(doc, buf, q.astype(np.float32), 5126, "VEC4"), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": idx[nm], "path": "rotation"}})
        samplers.append({"input": t_acc, "output": append_accessor(doc, buf, out_pos.astype(np.float32), 5126, "VEC3"), "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": pel, "path": "translation"}})
        anims.append({"name": name, "channels": channels, "samplers": samplers})
    return anims


def main():
    raw = "--raw" in sys.argv
    pack = json.load(open(PACK))["clips"]
    cmu = json.load(open(CMU))["clips"]
    if raw:
        plan = {f"raw_{k}": {"src": k, "heading": "fixed"} for k in pack}
    else:
        plan = json.load(open(PLAN))
    rdoc, _ = read_glb(BASE)
    rg, _rp = fk_rest(rdoc["nodes"])
    ridx = {n.get("name"): i for i, n in enumerate(rdoc["nodes"])}
    rest_rot = {k: rg[i][:3, :3] for k, i in ridx.items() if k and k.startswith("Bip01")}
    cuts, meta = {}, {}
    for name, p in plan.items():
        if name.startswith("_"):
            continue
        take = (cmu if p.get("source") == "cmu" else pack)[p["src"]]
        c = cut(take, p, rest_rot)
        c["pelvis_rest_height"] = take["pelvis_rest_height"]
        cuts[name] = c
        meta[name] = {"length": float(c["times"][-1]), "loop": bool(p.get("loop", False)), "speed": round(c["speed"], 3),
                      "contact": float(p.get("contact", 0.0)), "src": p["src"], "next": p.get("next", ""), "foot": p.get("foot", "")}
        if p.get("mirror"):
            cuts[name + "_m"] = dict(mirrored(c), pelvis_rest_height=c["pelvis_rest_height"])
            meta[name + "_m"] = dict(meta[name], foot={"R": "L", "L": "R"}.get(p.get("foot", ""), ""))
    doc, chunks = read_glb(BASE)
    buf = chunks[1][1]
    doc["animations"] = retarget(doc, buf, cuts)
    doc["buffers"][0]["byteLength"] = len(buf)
    write_glb(BASE, doc, chunks)
    if not raw:
        json.dump(meta, open(META, "w"), indent=1)
    print("WROTE", len(cuts), "clips into", os.path.relpath(BASE, REPO))
    return 0


if __name__ == "__main__":
    sys.exit(main())
