#!/usr/bin/env python3
"""Pull the baked CMU clips out of a rigged GLB into a rig-independent JSON file.

The BVH sources are not in the repo, so the four clips (cm_walk, cm_jog, cm_run, cm_kick) only exist baked into a
GLB, as local rotations in that skeleton's own bone axes. This tool converts them to what every skeleton agrees on:
for each animated bone, the rotation *away from its rest pose* in skeleton space (+X forward, +Y up), plus the pelvis
path. retarget_clips.py then lays those deltas onto any humanoid whose bones carry the Bip01 names.

    python3 tools/mocap/extract_cmu_clips.py <rigged.glb> data/mocap/cmu_clips.json
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE))
from skel_math import read_glb, read_accessor, fk_rest, fk_pose, quat_to_mat, mat_to_quat  # noqa: E402


def main(src, dst):
    doc, chunks = read_glb(src)
    buf = chunks[1][1]
    nodes = doc["nodes"]
    names = [n.get("name", "") for n in nodes]
    rest_g, parent = fk_rest(nodes)
    out = {"source": os.path.basename(src), "clips": {}}
    for anim in doc["animations"]:
        rot, pos, times = {}, {}, None
        for ch in anim["channels"]:
            s = anim["samplers"][ch["sampler"]]
            t = read_accessor(doc, buf, s["input"]).reshape(-1)
            v = read_accessor(doc, buf, s["output"])
            times = t if times is None else times
            (rot if ch["target"]["path"] == "rotation" else pos)[ch["target"]["node"]] = v
        n = len(times)
        locals_rot = {i: q for i, q in rot.items()}
        deltas = {nm: [] for nm in (names[i] for i in rot)}
        pelvis_path = []
        pelvis = next(i for i in pos)
        for f in range(n):
            g = fk_pose(nodes, parent, {i: q[f] for i, q in rot.items()}, {i: p[f] for i, p in pos.items()})
            for i in rot:
                d = g[i][:3, :3] @ rest_g[i][:3, :3].T
                deltas[names[i]].append([float(x) for x in mat_to_quat(d)])
            pelvis_path.append([float(x) for x in (g[pelvis][:3, 3] - rest_g[pelvis][:3, 3])])
        out["clips"][anim["name"]] = {
            "times": [float(x) for x in times],
            "pelvis_name": names[pelvis],
            "pelvis_rest_height": float(rest_g[pelvis][1, 3]),
            "pelvis_offset": pelvis_path,
            "bones": deltas,
        }
        print(anim["name"], n, "frames", len(deltas), "bones")
    with open(dst, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    print("WROTE", dst, os.path.getsize(dst), "bytes")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
