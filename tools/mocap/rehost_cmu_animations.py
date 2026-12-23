#!/usr/bin/env python3
"""Move the baked CMU animations onto a rebuilt P90_Character.glb.

cmu_retarget.py bakes cm_walk / cm_jog / cm_run / cm_kick into a copy of P90_Character.glb, which needs the
raw BVH sources (not in the repo). When only the *mesh* changes (football_kit.py, make_player01_glb.py), the
skeleton is identical, so the animation accessors can be lifted out of the existing CMU glb and attached to the
freshly built base without re-baking:

    python3 models/P90_Character/Tooling/make_player01_glb.py
    python3 tools/mocap/rehost_cmu_animations.py

Reads  models/P90_Character_Runtime/P90_Character_CMU.glb  (animations)  and  .../P90_Character.glb  (new mesh),
writes models/P90_Character_Runtime/P90_Character_CMU.glb.  Refuses to run if the node lists differ.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(REPO, "models", "P90_Character", "Tooling"))
import make_player01_glb as mk  # noqa: E402
from glb_mesh import read_accessor, append_accessor  # noqa: E402

RUNTIME = os.path.join(REPO, "models", "P90_Character_Runtime")
CMU = os.path.join(RUNTIME, "P90_Character_CMU.glb")
BASE = os.path.join(RUNTIME, "P90_Character.glb")


def main():
    old, old_chunks = mk.read_glb(CMU)
    new, new_chunks = mk.read_glb(BASE)
    if [n.get("name") for n in old["nodes"]] != [n.get("name") for n in new["nodes"]]:
        print("FAIL: skeleton differs between the CMU glb and the rebuilt base; re-bake with cmu_retarget.py")
        return 1
    old_buf, new_buf = old_chunks[1][1], new_chunks[1][1]
    remap = {}

    def lift(index):
        if index in remap:
            return remap[index]
        acc = old["accessors"][index]
        arr = read_accessor(old, old_buf, index)
        if acc["type"] == "SCALAR":
            arr = arr.reshape(-1)
        remap[index] = append_accessor(new, new_buf, arr, acc["componentType"], acc["type"])
        if acc["type"] == "SCALAR":
            new["accessors"][remap[index]]["min"] = [float(arr.min())]
            new["accessors"][remap[index]]["max"] = [float(arr.max())]
        return remap[index]

    anims = []
    for a in old["animations"]:
        samplers = [{"input": lift(s["input"]), "output": lift(s["output"]), "interpolation": s.get("interpolation", "LINEAR")}
                    for s in a["samplers"]]
        anims.append({"name": a["name"], "channels": a["channels"], "samplers": samplers})
    new["animations"] = anims
    new["buffers"][0]["byteLength"] = len(new_buf)
    mk.write_glb(CMU, new, new_chunks)
    print("WROTE", os.path.relpath(CMU, REPO), "with", [a["name"] for a in anims])
    return 0


if __name__ == "__main__":
    sys.exit(main())
