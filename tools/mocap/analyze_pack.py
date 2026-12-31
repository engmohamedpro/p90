#!/usr/bin/env python3
"""Timeline of a pack take: heading, pelvis travel relative to heading, ankle heights. Used to pick segments for clip_plan.json.
    python3 tools/mocap/analyze_pack.py soc_dribble_jog [step_seconds]"""
import json, os, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
from skel_math import read_glb, fk_rest, quat_to_mat, _order

def joints(name, pack):
    doc, _ = read_glb(os.path.join(REPO, "models", "player", "player.glb"))
    nodes = doc["nodes"]; idx = {n.get("name"): i for i, n in enumerate(nodes)}
    rest_g, parent = fk_rest(nodes); order = _order(nodes, parent)
    c = pack[name]; n = len(c["times"]); scale = rest_g[idx["Bip01 Pelvis"]][1, 3] / c["pelvis_rest_height"]
    want = ["Bip01 Pelvis", "Bip01 L Foot", "Bip01 R Foot", "Bip01 L Hand", "Bip01 R Hand", "Bip01 Head", "Bip01 L Toe0", "Bip01 R Toe0"]
    out = {w: np.zeros((n, 3)) for w in want}; fwd = np.zeros((n, 3))
    for f in range(n):
        g = {}
        for i in order:
            nd = nodes[i]; nm = nd.get("name"); loc = np.eye(4)
            loc[:3, :3] = quat_to_mat(nd.get("rotation", [0, 0, 0, 1])); loc[:3, 3] = nd.get("translation", [0, 0, 0])
            if nm == "Bip01 Pelvis":
                loc[:3, 3] = loc[:3, 3] + np.linalg.inv(g[parent[i]][:3, :3]) @ (np.array(c["pelvis_offset"][f]) * scale) if i in parent else loc[:3, 3]
            if nm in c["bones"]:
                wm = quat_to_mat(c["bones"][nm][f]) @ rest_g[i][:3, :3]
                pg = g[parent[i]][:3, :3] if i in parent else np.eye(3)
                loc[:3, :3] = pg.T @ wm
            g[i] = (g[parent[i]] @ loc) if i in parent else loc
            if nm in out: out[nm][f] = g[i][:3, 3]
            if nm == "Bip01 Pelvis": fwd[f] = g[i][:3, :3] @ np.array([0, 0, 1.0])
    return out, fwd

if __name__ == "__main__":
    pack = json.load(open(os.path.join(REPO, "data", "mocap", "soccer_pack_clips.json")))["clips"]
    name = sys.argv[1]; step = float(sys.argv[2]) if len(sys.argv) > 2 else 0.5
    j, fwd = joints(name, pack); t = np.array(pack[name]["times"]); fps = 30
    head = np.degrees(np.unwrap(np.arctan2(fwd[:, 0], fwd[:, 2])))
    p = j["Bip01 Pelvis"]; v = np.gradient(p, 1 / fps, axis=0); v[:, 1] = 0
    k = 9; sm = lambda a: np.convolve(np.pad(a, (k, k), mode="edge"), np.ones(2 * k + 1) / (2 * k + 1), "valid")
    vx, vz = sm(v[:, 0]), sm(v[:, 2]); spd = np.hypot(vx, vz); hr = np.gradient(sm(head), 1 / fps)
    trav = np.degrees(np.arctan2(vx, vz)) - sm(head)
    trav = (trav + 180) % 360 - 180
    print("  t    spd  headdeg head°/s  travel-vs-heading  pelvisY  footLy footRy")
    for i in range(0, len(t), max(1, int(step * fps))):
        print(f"{t[i]:5.2f} {spd[i]:5.2f} {sm(head)[i]:7.0f} {hr[i]:7.0f} {trav[i]:8.0f} {p[i,1]:9.3f} {j['Bip01 L Foot'][i,1]:7.3f} {j['Bip01 R Foot'][i,1]:7.3f}")
