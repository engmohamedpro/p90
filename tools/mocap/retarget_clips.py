#!/usr/bin/env python3
"""Lay the soccer mocap clips (data/mocap/soccer_clips.json) onto models/player/player.glb.

Each bone's captured rotation away from its rest pose (skeleton space) is applied to the new skeleton's own rest
pose, then converted to that bone's local rotation. The pelvis path is scaled by the ratio of hip heights.

Writes the clips into models/player/player.glb (the model carries them; the match plays them when data/match.json > cm_mocap.enabled).
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(REPO, "models", "player", "tooling"))
from skel_math import read_glb, write_glb, fk_rest, parents_of, quat_to_mat, mat_to_quat, _order  # noqa: E402
from glb_mesh import append_accessor  # noqa: E402

BASE = os.path.join(REPO, "models", "player", "player.glb")
OUT = BASE   # the clips live in the one gameplay model
SOCCER_CLIPS = os.path.join(REPO, "data", "mocap", "soccer_clips.json")
CMU_CLIPS = os.path.join(REPO, "data", "mocap", "cmu_clips.json")


def main():
    doc, chunks = read_glb(BASE)
    buf = chunks[1][1]
    nodes = doc["nodes"]
    idx = {n.get("name"): i for i, n in enumerate(nodes)}
    rest_g, parent = fk_rest(nodes)
    order = _order(nodes, parent)

    clips_file = SOCCER_CLIPS if os.path.exists(SOCCER_CLIPS) else CMU_CLIPS
    data = json.load(open(clips_file))
    pel = idx["Bip01 Pelvis"]
    anims = []

    clips_dict = data.get("clips", data)
    for name, clip in clips_dict.items():
        times = np.array(clip["times"], dtype=np.float32)
        n = len(times)
        if n == 0:
            continue
        bones = {b: np.array(q) for b, q in clip["bones"].items() if len(q) > 0 and b in idx}
        rest_h = float(clip.get("pelvis_rest_height", 0.933657))
        scale = rest_g[pel][1, 3] / max(rest_h, 0.01)
        out_rot = {b: np.zeros((n, 4)) for b in bones}
        out_pos = np.zeros((n, 3))
        r_align = quat_to_mat([0.0, np.sin(np.radians(45.0)), 0.0, np.cos(np.radians(45.0))])
        for f in range(n):
            g = {}
            for i in order:
                node = nodes[i]
                nm = node.get("name")
                loc = np.eye(4)
                loc[:3, :3] = quat_to_mat(node.get("rotation", [0, 0, 0, 1]))
                loc[:3, 3] = node.get("translation", [0, 0, 0])
                if i == pel:
                    loc[:3, 3] = node.get("translation", [0, 0, 0])
                    out_pos[f] = loc[:3, 3]
                if nm in bones:
                    delta_src = quat_to_mat(bones[nm][f])
                    delta_dst = r_align @ delta_src @ r_align.T
                    want = delta_dst @ rest_g[i][:3, :3]
                    pg = g[parent[i]][:3, :3] if i in parent else np.eye(3)
                    loc[:3, :3] = pg.T @ want
                    out_rot[nm][f] = mat_to_quat(loc[:3, :3])
                g[i] = (g[parent[i]] @ loc) if i in parent else loc

        samplers, channels = [], []
        t_acc = append_accessor(doc, buf, times, 5126, "SCALAR")
        doc["accessors"][t_acc]["min"], doc["accessors"][t_acc]["max"] = [float(times.min())], [float(times.max())]
        for nm, q in out_rot.items():
            for f in range(1, n):                     # keep neighbouring quaternions in the same hemisphere
                if np.dot(q[f], q[f - 1]) < 0:
                    q[f] = -q[f]
            samplers.append({"input": t_acc, "output": append_accessor(doc, buf, q, 5126, "VEC4"), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": idx[nm], "path": "rotation"}})
        samplers.append({"input": t_acc, "output": append_accessor(doc, buf, out_pos, 5126, "VEC3"), "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": pel, "path": "translation"}})
        anims.append({"name": name, "channels": channels, "samplers": samplers})

    doc["animations"] = anims
    doc["buffers"][0]["byteLength"] = len(buf)
    write_glb(OUT, doc, chunks)
    print("WROTE", os.path.relpath(OUT, REPO), [a["name"] for a in anims])
    return 0


if __name__ == "__main__":
    sys.exit(main())
