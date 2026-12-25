#!/usr/bin/env python3
"""Count body-skin vertices that end up outside a garment (skin poking through cloth) under walking-range poses.

    python3 tools/audit/poke.py [glb]
"""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import skin_stress as ss
from glb_mesh import read_accessor


def skin(doc, buf, node, w):
    n = node
    prim = doc["meshes"][n["mesh"]]["primitives"][0]
    a = prim["attributes"]
    pos = read_accessor(doc, buf, a["POSITION"]).astype(float)
    jn = read_accessor(doc, buf, a["JOINTS_0"]).astype(int)
    wt = read_accessor(doc, buf, a["WEIGHTS_0"]).astype(float)
    idx = read_accessor(doc, buf, prim["indices"]).astype(int).reshape(-1, 3)
    sk = doc["skins"][n["skin"]]
    ibm = read_accessor(doc, buf, sk["inverseBindMatrices"]).astype(float).reshape(-1, 4, 4).transpose(0, 2, 1)
    mats = np.stack([w[sk["joints"][k]] @ ibm[k] for k in range(len(sk["joints"]))])
    ph = np.concatenate([pos, np.ones((len(pos), 1))], 1)
    out = np.zeros_like(pos)
    for k in range(4):
        out += wt[:, k:k + 1] * np.einsum("nij,nj->ni", mats[jn[:, k]], ph)[:, :3]
    nrm = np.zeros_like(out)
    f = np.cross(out[idx[:, 1]] - out[idx[:, 0]], out[idx[:, 2]] - out[idx[:, 0]])
    for c in range(3):
        np.add.at(nrm, idx[:, c], f)
    nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-9)
    return pos, out, nrm


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else ss.DEFAULT
    doc, buf, parent, local = ss.load(path)
    nodes = doc["nodes"]
    by = {n.get("name"): i for i, n in enumerate(nodes)}
    node = lambda part: next(n for n in nodes if part in n.get("name", "") and "mesh" in n)
    garments = {"shorts": "cortu_jeans_shorts", "shirt": "polo_shirt"}
    body_n = node("Human_export")
    # name, {bone: (axis, angle)}
    poses = {
        "rest": {},
        "stride fwd 40": {"Bip01 L Thigh": ((0, 0, 1), -0.7), "Bip01 R Thigh": ((0, 0, 1), 0.35)},
        "stride back 40": {"Bip01 L Thigh": ((0, 0, 1), 0.35), "Bip01 R Thigh": ((0, 0, 1), -0.7)},
        "knee drive 80": {"Bip01 L Thigh": ((0, 0, 1), -1.4), "Bip01 L Calf": ((0, 0, 1), 1.6)},
        "knee drive 80 R": {"Bip01 R Thigh": ((0, 0, 1), -1.4), "Bip01 R Calf": ((0, 0, 1), 1.6)},
        "abduct 25": {"Bip01 L Thigh": ((1, 0, 0), 0.45), "Bip01 R Thigh": ((1, 0, 0), -0.45)},
        "arms down hang": {"Bip01 L UpperArm": ((1, 0, 0), 0.0)},
        "arm fwd 60": {"Bip01 L UpperArm": ((0, 0, 1), -1.0), "Bip01 R UpperArm": ((0, 0, 1), 1.0)},
        "trunk fwd 30": {"Bip01 Spine": ((0, 0, 1), -0.3), "Bip01 Spine1": ((0, 0, 1), -0.25)},
    }
    REST = {}
    def pokes(w, gname, part):
        bpos, bout, _ = skin(doc, buf, body_n, w)
        gpos, gout, gn = skin(doc, buf, node(part), w)
        sel = np.flatnonzero((bpos[:, 1] > (0.85 if gname == "shorts" else 1.05)) & (bpos[:, 1] < (1.10 if gname == "shorts" else 1.45)))
        out = {}
        for v in sel:
            d = np.linalg.norm(gout - bout[v], axis=1)
            j = int(np.argmin(d))
            sd = float(np.dot(bout[v] - gout[j], gn[j]))
            if d[j] < 0.06:
                out[int(v)] = sd
        return out
    w0 = ss.world(parent, local, {})
    base = {g: pokes(w0, g, part) for g, part in garments.items()}
    for pname, spec in poses.items():
        worst = {}
        for sgn in (1, -1):
            pp = {by[b]: ss.axis_angle(ax, sgn * ang) for b, (ax, ang) in spec.items()}
            w = ss.world(parent, local, pp)
            for g, part in garments.items():
                cur = pokes(w, g, part)
                # a vertex pokes when it moved from inside the cloth (rest sd<=0.002) to outside by >4 mm
                newp = [(v, sd - base[g].get(v, 0.0)) for v, sd in cur.items() if sd > 0.004 and sd - base[g].get(v, 0.0) > 0.004]
                n, dp = len(newp), max([x[1] for x in newp], default=0.0)
                if g not in worst or n > worst[g][0]:
                    worst[g] = (n, dp)
        print(f"{pname:18s} " + "  ".join(f"{g}: {n:4d} new pokes (max {d*100:.1f} cm)" for g, (n, d) in worst.items()))
    return
    for pname, spec in poses.items():
        pose = {by[b]: ss.axis_angle(ax, ang) for b, (ax, ang) in spec.items()}
        # try both rotation signs per bone family is not needed: report whichever of +/- is worse
        res = []
        for sgn in (1, -1):
            pp = {by[b]: ss.axis_angle(ax, sgn * ang) for b, (ax, ang) in spec.items()}
            w = ss.world(parent, local, pp)
            bpos, bout, _ = skin(doc, buf, body_n, w)
            row = []
            for gname, part in garments.items():
                gpos, gout, gn = skin(doc, buf, node(part), w)
                n_poke = 0
                deep = 0.0
                rest_set = REST.setdefault((gname, 'set'), None)
                # only body verts that were under the garment at rest
                sel = np.flatnonzero((bpos[:, 1] > (0.85 if gname == "shorts" else 1.05)) &
                                     (bpos[:, 1] < (1.10 if gname == "shorts" else 1.45)))
                for v in sel:
                    d = np.linalg.norm(gout - bout[v], axis=1)
                    j = int(np.argmin(d))
                    # need the garment to have been outside the skin at rest
                    rest_gap = float(np.dot(bpos[v] - gpos[j], np.array([0, 0, 0])))  # placeholder
                    sd = float(np.dot(bout[v] - gout[j], gn[j]))
                    if sd > 0.002 and d[j] < 0.05:
                        n_poke += 1
                        deep = max(deep, sd)
                row.append((gname, n_poke, deep))
            res.append(row)
        worst = {g: max(((r[i][1], r[i][2]) for r in res)) for i, g in enumerate(garments)}
        print(f"{pname:18s} " + "  ".join(f"{g}: {n:4d} pokes (max {d*100:.1f} cm)" for g, (n, d) in worst.items()))


if __name__ == "__main__":
    main()
