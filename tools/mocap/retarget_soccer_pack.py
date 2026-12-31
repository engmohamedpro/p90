#!/usr/bin/env python3
"""Embed all 25 soccer motion capture clips (from data/mocap/soccer_clips.json) into models/player/player.glb."""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(REPO, "models", "player", "tooling"))
from glb_mesh import append_accessor  # noqa: E402
from skel_math import read_glb, write_glb  # noqa: E402

BASE = os.path.join(REPO, "models", "player", "player.glb")
OUT = BASE
CLIPS = os.path.join(REPO, "data", "mocap", "soccer_clips.json")


def main():
    doc, chunks = read_glb(BASE)
    buf = chunks[1][1]
    nodes = doc["nodes"]
    idx = {n.get("name"): i for i, n in enumerate(nodes)}
    data = json.load(open(CLIPS))
    anims = []
    for name, clip in data.items():
        times = np.array(clip["times"], dtype=np.float32)
        n = len(times)
        if n == 0:
            continue
        t_acc = append_accessor(doc, buf, times, 5126, "SCALAR")
        doc["accessors"][t_acc]["min"], doc["accessors"][t_acc]["max"] = [float(times.min())], [float(times.max())]

        samplers, channels = [], []

        rotations = clip["tracks"].get("rotations", {})
        for bone_name, key_vals in rotations.items():
            if bone_name in idx:
                q = np.array(key_vals, dtype=np.float32)
                for f in range(1, len(q)):
                    if np.dot(q[f], q[f - 1]) < 0:
                        q[f] = -q[f]
                rot_acc = append_accessor(doc, buf, q, 5126, "VEC4")
                samplers.append({"input": t_acc, "output": rot_acc, "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": idx[bone_name], "path": "rotation"}})

        positions = clip["tracks"].get("positions", {})
        for bone_name, key_vals in positions.items():
            if bone_name in idx:
                pos = np.array(key_vals, dtype=np.float32)
                pos_acc = append_accessor(doc, buf, pos, 5126, "VEC3")
                samplers.append({"input": t_acc, "output": pos_acc, "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": idx[bone_name], "path": "translation"}})

        anims.append({"name": name, "channels": channels, "samplers": samplers})

    doc["animations"] = anims
    doc["buffers"][0]["byteLength"] = len(buf)
    write_glb(OUT, doc, chunks)
    print("SUCCESS: Embedded %d clips into %s:" % (len(anims), os.path.relpath(OUT, REPO)))
    for a in anims:
        print("  - %s" % a["name"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
