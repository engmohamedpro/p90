"""Helpers for the kit meshes (numpy only)."""
import numpy as np


def smooth_skin_weights(mesh, mask, iters=8, keep=0.4):
    """Laplacian-smooth the skin weights of the masked vertices over the position-welded mesh (UV seams
    duplicate vertices, so weld first) and keep the top four influences."""
    n_j = len(mesh.joint_names)
    dense = np.zeros((len(mesh.pos), n_j), np.float32)
    for c in range(4):
        np.add.at(dense, (np.arange(len(mesh.pos)), mesh.joints[:, c]), mesh.weights[:, c])
    key = {}
    for i, p in enumerate(np.round(mesh.pos, 4)):
        key.setdefault(tuple(p), []).append(i)
    group = np.zeros(len(mesh.pos), np.int64)
    for gi, members in enumerate(key.values()):
        group[members] = gi
    nb = [set() for _ in range(len(key))]
    for tri in mesh.idx:
        for a in range(3):
            ga, gb = group[tri[a]], group[tri[(a + 1) % 3]]
            if ga != gb:
                nb[ga].add(gb)
                nb[gb].add(ga)
    gw = np.zeros((len(key), n_j), np.float32)
    for gi, members in enumerate(key.values()):
        gw[gi] = dense[members].mean(0)
    movable = np.zeros(len(key), bool)
    movable[group[np.flatnonzero(mask)]] = True
    for _ in range(iters):
        new = gw.copy()
        for gi in np.flatnonzero(movable):
            if nb[gi]:
                new[gi] = keep * gw[gi] + (1.0 - keep) * gw[list(nb[gi])].mean(0)
        gw = new
    for v in np.flatnonzero(mask):
        row = gw[group[v]]
        top = np.argsort(-row)[:4]
        w = row[top]
        mesh.joints[v] = top
        mesh.weights[v] = w / max(float(w.sum()), 1e-6)
