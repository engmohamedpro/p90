"""Turns the skin-tight MPFB kit into football kit geometry (no Blender needed).

 * shorts  - loose, flared, to just above the knee, built around the real leg axes so the
             two legs never cross; per-vertex "outer side" flag for side panels
 * shirt   - longer, boxier; per-vertex sleeve / collar flags
 * socks   - a few mm of clearance so the boot collar stays inside
 * boots   - low-cut football boots: collar removed, sleeker toe box, a stud pattern

Every kit mesh also gets TEXCOORD_1 = (x, y) in bind pose, so shaders/kit.gdshader can draw
stripes, hoops, panels and trim in *body* space (the UV islands are rotated and cut, useless
for that). COLOR_0 carries per-vertex garment flags (see each function).
Studs are flagged with TEXCOORD_1.y = STUD_FLAG.
"""
import numpy as np

from glb_mesh import GlbMesh, joint_positions

STUD_FLAG = -9.0


def smooth(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def boundary_vertices(m):
    """Boolean per vertex: lies on an open edge of the cloth (neck hole, hems, sleeve ends).
    Vertices split by UV seams are welded by position first, so seams do not count."""
    key = np.round(m.pos * 1000).astype(np.int64)
    weld = {}
    ids = np.array([weld.setdefault(tuple(k), len(weld)) for k in key])
    count = {}
    for a, b, c in m.idx:
        for u, v in ((a, b), (b, c), (c, a)):
            e = tuple(sorted((ids[u], ids[v])))
            count[e] = count.get(e, 0) + 1
    open_ids = {i for (u, v), n in count.items() if n == 1 for i in (u, v)}
    return np.array([i in open_ids for i in ids])


def _axis(J, y, side):
    """Point on the leg axis (thigh joint -> knee) at height y, for the leg on `side` (+1 = left, +x)."""
    t_, c_ = J["thigh_l"], J["calf_l"]
    t = np.clip((t_[1] - y) / (t_[1] - c_[1]), 0.0, 1.3)
    return side * (t_[0] + (c_[0] - t_[0]) * t), t_[2] + (c_[2] - t_[2]) * t


def _vertex_normals(pos, idx):
    n = np.zeros_like(pos)
    fn = np.cross(pos[idx[:, 1]] - pos[idx[:, 0]], pos[idx[:, 2]] - pos[idx[:, 0]])
    for k in range(3):
        np.add.at(n, idx[:, k], fn)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)


def _welded_normals(pos, idx):
    """Smooth normals that agree across UV seams (vertices at the same place share one normal)."""
    key = np.round(pos.astype(np.float64) * 1e4).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    inv = inv.reshape(-1)
    acc = np.zeros((inv.max() + 1, 3))
    fn = np.cross(pos[idx[:, 1]] - pos[idx[:, 0]], pos[idx[:, 2]] - pos[idx[:, 0]])
    for k in range(3):
        np.add.at(acc, inv[idx[:, k]], fn)
    n = acc[inv]
    return (n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)).astype(np.float32)


def shorts(m, J):
    """Loose football shorts, generated from scratch (the authored mesh has no inseam, so it
    cannot be stretched into legs). One 16-sided hip tube splits at the crotch into two leg tubes
    that flare to a hem just above the knee. Skin weights are analytic: pelvis -> thigh."""
    N = 16
    Y_TOP, Y_C = 1.125, 0.90
    hem = float(J["calf_l"][1]) + 0.14
    axis_hem = float(_axis(J, hem, 1.0)[0])
    phi = np.arange(N) * (2 * np.pi / N)
    names = m.joint_names
    slot = {n: names.index(n) for n in ("pelvis", "thigh_l", "thigh_r", "spine_01")}
    pos, nrm, col, jnt, wgt = [], [], [], [], []
    tris = []

    FRONT_BACK = 0.3

    def weights(x, y, z, leg):
        # One weight field over space, independent of which tube a vertex belongs to: the hip tube's bottom
        # ring and the leg tubes' top rings are the same line in space, and giving them different weights
        # (hard left/right thigh on one, a blend on the other) tore the crotch open when a thigh lifted
        # (audited at 10x edge stretch). Pelvis above, thigh below, left/right by x with a soft centre line.
        wt = float(smooth((1.00 - y) / 0.12))
        wt *= 1.0 - FRONT_BACK * min(1.0, abs(z - 0.035) / 0.12)
        wsp = 0.6 * float(smooth((y - 0.98) / 0.14))
        side = float(smooth(0.5 + 0.5 * np.clip(x / 0.07, -1, 1)))
        wl, wr = wt * side, wt * (1 - side)
        w = [1.0 - wt - wsp, wl, wr, wsp]
        j = [slot["pelvis"], slot["thigh_l"], slot["thigh_r"], slot["spine_01"]]
        return j, w

    def add(p, outer, leg):
        pos.append(p)
        col.append((0.0, float(np.clip(outer, -1, 1)), 0.0, 1.0))
        j, w = weights(p[0], p[1], p[2], leg)
        jnt.append(j)
        wgt.append(w)
        return len(pos) - 1

    # hip tube: 6 rings of N points, the last one at the crotch
    hip_rings = []
    for k in range(6):
        u = k / 5.0
        y = Y_TOP + (Y_C - Y_TOP) * u
        hx = 0.180 + (0.205 - 0.180) * float(smooth(u))
        hz = 0.122 + (0.134 - 0.122) * float(smooth(u))
        ring = [add(np.array([hx * np.cos(f), y, 0.035 + hz * np.sin(f)]), np.cos(f), 0) for f in phi]
        hip_rings.append(ring)
    for k in range(5):
        for j in range(N):
            a, b = hip_rings[k][j], hip_rings[k][(j + 1) % N]
            c, d = hip_rings[k + 1][j], hip_rings[k + 1][(j + 1) % N]
            tris += [(a, c, b), (b, c, d)]

    # two leg tubes. The top ring is a "D": the hip tube's outer half arc plus a straight inner wall on x = 0,
    # which relaxes into a round flared ellipse by the hem.
    L = 9
    hx, hz = 0.215, 0.140
    for side in (1.0, -1.0):
        leg = int(side)
        rings = []
        for k in range(L):
            u = k / (L - 1)
            y = Y_C + (hem - Y_C) * u
            b = float(smooth(u))
            cx = side * (0.5 * hx + (axis_hem - 0.5 * hx) * b)
            a = 0.5 * hx + (0.108 - 0.5 * hx) * b
            rz = hz + (0.098 - hz) * b
            zc = 0.035 + (0.022 - 0.035) * b
            ring = []
            for i, t in enumerate(phi):
                if np.cos(t) >= -1e-9:
                    dx, dz = hx * np.cos(t), 0.035 + hz * np.sin(t)          # hip arc
                else:
                    dx, dz = 0.0, 0.035 + hz * np.sin(t)                     # straight inner wall
                dx *= side
                ex, ez = cx + a * np.cos(t) * side, zc + rz * np.sin(t)
                px = dx + (ex - dx) * b
                pz = dz + (ez - dz) * b
                py = y
                if k == L - 1:
                    py = hem + 0.03 * max(np.cos(t), 0.0) ** 2               # side vents
                outer = np.cos(t) if np.cos(t) >= 0 else np.cos(t) * 0.5
                if k == 0 and np.cos(t) >= -1e-9:
                    ring.append(hip_rings[5][i if side > 0 else (i + N // 2) % N] if False else None)
                    continue
                ring.append(add(np.array([px, py, pz]), outer, leg))
            rings.append(ring)
        # the arc half of the top ring is shared with the hip tube's last ring
        for i, t in enumerate(phi):
            if rings[0][i] is None:
                j = i if side > 0 else (N // 2 - i) % N                       # angle on the hip ring for this side
                rings[0][i] = hip_rings[5][j]
        for k in range(L - 1):
            for j in range(N):
                a_, b_ = rings[k][j], rings[k][(j + 1) % N]
                c_, d_ = rings[k + 1][j], rings[k + 1][(j + 1) % N]
                tris += [(a_, c_, b_), (b_, c_, d_)] if side > 0 else [(a_, b_, c_), (b_, d_, c_)]

    pos = np.array(pos, dtype=np.float32)
    idx = np.array(tris, dtype=np.int64)
    m.pos = pos
    m.idx = idx
    m.nrm = _vertex_normals(pos, idx).astype(np.float32)
    m.uv = np.tile(np.array([[0.5, 0.5]], dtype=np.float32), (len(pos), 1))
    m.joints = np.array(jnt, dtype=np.int64)
    m.weights = np.array(wgt, dtype=np.float32)
    m.uv2 = pos[:, :2].copy()
    m.color = np.array(col, dtype=np.float32)


def shirt(m, J):
    TOP, OLD, NEW = 1.38, 1.048, 0.90
    ks = (TOP - NEW) / (TOP - OLD)
    arm = m.joint_weight({"upperarm_l", "upperarm_r", "lowerarm_l", "lowerarm_r", "hand_l", "hand_r"})
    arm = arm + 0.5 * m.joint_weight({"clavicle_l", "clavicle_r"})
    sleeve = np.clip(arm * 1.3, 0.0, 1.0)
    pos = m.pos.copy()
    edge = boundary_vertices(m)
    hem = edge & (m.pos[:, 1] < 1.15) & (np.abs(m.pos[:, 0]) < 0.26)
    neck = edge & (m.pos[:, 1] > 1.48) & (np.abs(m.pos[:, 0]) < 0.13)
    for i in range(len(pos)):
        torso = 1.0 - sleeve[i]
        if torso <= 0.0:
            continue
        x, y, z = pos[i]
        t = max(0.0, (TOP - y) / (TOP - OLD))
        chest = float(smooth((1.50 - y) / 0.20))
        f = 1.0 + torso * (0.05 * chest + 0.12 * float(smooth(t)))
        zf = f + (0.15 - 0.08 * float(smooth((z - 0.0) / 0.06))) * torso * float(smooth(t))   # continuous front/back blend: no seam tear
        pos[i, 0] = x * f
        pos[i, 2] = 0.03 + (z - 0.03) * zf
        if y < TOP:
            pos[i, 1] = TOP - (TOP - y) * (1.0 + (ks - 1.0) * torso)
        if hem[i]:                                           # one clean hem, slightly curved up at the sides
            pos[i, 1] = NEW + 0.008 * float(smooth(abs(pos[i, 0]) / 0.24))
    # keep every torso vertex outside the shorts' hip ellipse (plus a margin), whatever the original mesh did
    for i in range(len(pos)):
        if sleeve[i] > 0.5 or pos[i, 1] > 1.15 or pos[i, 1] < 0.88:
            continue
        u = float(smooth((1.125 - pos[i, 1]) / 0.225))
        hx, hz = 0.180 + 0.025 * u + 0.014, 0.122 + 0.012 * u + 0.016
        dx, dz = pos[i, 0], pos[i, 2] - 0.035
        r = float(np.sqrt((dx / hx) ** 2 + (dz / hz) ** 2))
        if 1e-6 < r < 1.0:
            pos[i, 0], pos[i, 2] = dx / r, 0.035 + dz / r
    m.pos = pos.astype(np.float32)
    # the loose hem hangs from the hips: below the ribs the shirt follows the pelvis, not the twisting spine,
    # so the shorts cannot poke through it when the shoulders counter-rotate in a run
    names = list(m.joint_names)
    pel = names.index("pelvis")
    spine_slots = {names.index(n) for n in names if n.startswith("spine")}
    for i in range(len(pos)):
        wp = float(smooth((1.16 - m.pos[i, 1]) / 0.22)) * (1.0 - sleeve[i]) * 0.9
        if wp <= 0.0:
            continue
        j, w = m.joints[i].copy(), m.weights[i].copy()
        moved = 0.0
        for k in range(4):
            if int(j[k]) in spine_slots:
                moved += float(w[k]) * wp
                w[k] *= 1.0 - wp
        if moved <= 0.0:
            continue
        if pel in [int(q) for q in j]:
            w[[int(q) for q in j].index(pel)] += moved
        else:
            k = int(np.argmin(w))
            j[k], w[k] = pel, w[k] + moved
        m.joints[i], m.weights[i] = j, w / max(float(w.sum()), 1e-6)
    m.nrm = _welded_normals(m.pos, m.idx)
    m.uv2 = m.pos[:, :2].copy()
    m.color = np.zeros((len(pos), 4), dtype=np.float32)
    m.color[:, 0] = sleeve
    m.color[:, 1] = neck.astype(np.float32)
    m.color[:, 3] = 1.0


def socks(m, J):
    # the baked sock has a foot section that would wrap the boot: cut it at the ankle
    corner_y = m.pos[m.idx][:, :, 1]
    m.drop_triangles(~(corner_y.max(1) < 0.095))
    g = smooth((m.pos[:, 1] - 0.09) / 0.07)                   # a few mm of clearance, so the sock covers the boot's cut rim
    m.pos = (m.pos + m.nrm * (0.005 * g)[:, None]).astype(np.float32)
    m.uv2 = m.pos[:, :2].copy()


# (z fraction along the sole, x fraction across it): 6 forefoot studs + 4 heel studs
STUD_LAYOUT = [(0.90, -0.40), (0.90, 0.40), (0.72, -0.55), (0.72, 0.55), (0.54, -0.55), (0.54, 0.55),
               (0.16, -0.42), (0.16, 0.42), (0.30, -0.52), (0.30, 0.52)]


def boots(m, J):
    # 1. cut the high sneaker collar away: a football boot ends below the ankle bone, the sock covers the rest
    corner_y = m.pos[m.idx][:, :, 1]
    m.drop_triangles(~(corner_y.min(1) > 0.135))
    pos = m.pos.copy()
    sole_y = float(pos[:, 1].min())
    for s in (1.0, -1.0):
        sel = pos[:, 0] * s > 0
        xc = float(pos[sel, 0].mean())
        toe = smooth((pos[sel, 2] - 0.04) / 0.16)
        pos[sel, 1] = sole_y + (pos[sel, 1] - sole_y) * (1.0 - 0.28 * toe)         # lower, sleeker toe box
        pos[sel, 0] = xc + (pos[sel, 0] - xc) * (0.93 - 0.10 * toe)                # narrower, tapered
    m.pos = pos.astype(np.float32)
    m.uv2 = m.pos[:, :2].copy()
    m.color = np.zeros((len(pos), 4), dtype=np.float32)
    m.color[:, 0] = m.pos[:, 2]                              # r = z (length along the boot) for toe/heel zoning
    m.color[:, 3] = 1.0

    # 2. studs, welded into the same mesh (one draw call), skinned like the nearest sole vertex
    new_p, new_n, new_uv, new_j, new_w, new_t, new_u2 = [], [], [], [], [], [], []
    base = 0
    sides = 8
    for s in (1.0, -1.0):
        sel = np.where(m.pos[:, 0] * s > 0)[0]
        z0, z1 = float(m.pos[sel, 2].min()), float(m.pos[sel, 2].max())
        bottom = sel[m.pos[sel, 1] < sole_y + 0.008]
        for zf, xf in STUD_LAYOUT:
            z = z0 + (z1 - z0) * zf
            near = bottom[np.abs(m.pos[bottom, 2] - z) < 0.014]
            if len(near) < 2:
                continue
            xs = m.pos[near, 0] * s
            cx, half = float(xs.mean()), float(xs.max() - xs.min()) * 0.5
            x = (cx + xf * half * 0.9) * s
            y = float(m.pos[near, 1].min())
            r0, r1, h = 0.0068, 0.0042, 0.0125
            ring_top = [(x + r0 * np.cos(a), y + 0.003, z + r0 * np.sin(a)) for a in np.linspace(0, 2 * np.pi, sides, endpoint=False)]
            ring_bot = [(x + r1 * np.cos(a), y - h, z + r1 * np.sin(a)) for a in np.linspace(0, 2 * np.pi, sides, endpoint=False)]
            tip = (x, y - h, z)
            verts = ring_top + ring_bot + [tip]
            owner = int(near[np.argmin(np.linalg.norm(m.pos[near] - np.array([x, y, z]), axis=1))])
            for v in verts:
                new_p.append(v)
                a = np.arctan2(v[2] - z, v[0] - x)
                new_n.append((np.cos(a) * 0.9, -0.3, np.sin(a) * 0.9))
                new_uv.append(m.uv[owner])
                new_j.append(m.joints[owner])
                new_w.append(m.weights[owner])
                new_u2.append((v[0], STUD_FLAG))
            for a in range(sides):
                b = (a + 1) % sides
                t0, t1, b0, b1 = base + a, base + b, base + sides + a, base + sides + b
                new_t += [(t0, b0, t1), (t1, b0, b1), (b0, base + 2 * sides, b1)]
            base += 2 * sides + 1
    m.append(np.array(new_p), np.array(new_n), np.array(new_uv), np.array(new_j), np.array(new_w), new_t,
             uv2=np.array(new_u2), color=np.zeros((len(new_p), 4)))


SMOOTH_ITERS = 30
CLEARANCE = 0.012
SHORTS_OWN = 0.0   # shorts take the body's skin weights outright (audited: tools/audit/poke.py)
BODY_SMOOTH = 8


def transfer_body_weights(garment, body, mask, k=10, iters=None, keep_own=0.0, clearance=None):
    """Re-skin the masked garment vertices from the nearest body-skin vertices.

    The stock shirt jumps from 91% upper arm to 71% spine across a few millimetres at the armhole, so lifting an
    arm stretched those triangles up to 9x (the armpit tears and the shoulder 'sponges'). The body's own skin
    weights are smooth there, so the cloth borrows them: inverse-distance blend of the k nearest body vertices,
    top four influences kept."""
    names = list(dict.fromkeys(garment.joint_names + body.joint_names))
    col = {n: i for i, n in enumerate(names)}

    def dense(mesh):
        d = np.zeros((len(mesh.pos), len(names)), np.float32)
        remap = np.array([col[n] for n in mesh.joint_names])
        for c in range(4):
            np.add.at(d, (np.arange(len(mesh.pos)), remap[mesh.joints[:, c]]), mesh.weights[:, c])
        return d, remap

    bd, _ = dense(body)
    gd, _ = dense(garment)
    src = np.flatnonzero(mask)
    for v in src:
        dist = np.linalg.norm(body.pos - garment.pos[v], axis=1)
        near = np.argpartition(dist, k)[:k]
        # Cloth that moves exactly like the skin must also sit off it: the stock shirt touches or dips into
        # the chest, which the old (different) weights hid. Keep it at least CLEARANCE outside the skin.
        nn = near[np.argmin(dist[near])]
        gap = float(np.dot(garment.pos[v] - body.pos[nn], body.nrm[nn]))
        cl = CLEARANCE if clearance is None else clearance
        if gap < cl:
            garment.pos[v] = garment.pos[v] + body.nrm[nn] * (cl - gap)
        w = 1.0 / (dist[near] + 0.004)
        gd[v] = (1.0 - keep_own) * (bd[near] * w[:, None]).sum(0) / w.sum() + keep_own * gd[v]
    # Laplacian smoothing over the welded mesh so no neighbouring pair keeps a hard weight step.
    key = {}
    for i, p in enumerate(np.round(garment.pos, 4)):
        key.setdefault(tuple(p), []).append(i)
    group = np.zeros(len(garment.pos), np.int64)
    for gi, members in enumerate(key.values()):
        group[members] = gi
    nb = [set() for _ in range(len(key))]
    for tri in garment.idx:
        for a in range(3):
            ga, gb = group[tri[a]], group[tri[(a + 1) % 3]]
            if ga != gb:
                nb[ga].add(gb)
                nb[gb].add(ga)
    gw = np.zeros((len(key), gd.shape[1]), np.float32)
    for gi, members in enumerate(key.values()):
        gw[gi] = gd[members].mean(0)
    movable = np.zeros(len(key), bool)
    movable[group[src]] = True
    for _ in range(SMOOTH_ITERS if iters is None else iters):
        new = gw.copy()
        for gi in np.flatnonzero(movable):
            if nb[gi]:
                new[gi] = 0.4 * gw[gi] + 0.6 * gw[list(nb[gi])].mean(0)
        gw = new
    gd[src] = gw[group[src]]
    own = {n: i for i, n in enumerate(garment.joint_names)}
    for v in src:
        top = np.argsort(-gd[v])[:4]
        w = gd[v][top]
        w = w / w.sum()
        # keep only joints the garment's own skin knows about
        slots = [own[names[t]] if names[t] in own else 0 for t in top]
        garment.joints[v] = slots
        garment.weights[v] = w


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


def _bump(v, lo, hi, soft=0.05):
    """1 between lo and hi, easing to 0 over `soft` outside."""
    return np.clip((v - (lo - soft)) / soft, 0, 1) * np.clip(((hi + soft) - v) / soft, 0, 1)


def athletic(pos):
    """The stock body is a slim, narrow-shouldered everyman. Give every skinned mesh the same professional
    footballer build in the bind pose (joints stay where they are, so no animation or IK changes): broader
    shoulders and chest, a little more chest depth, fuller thighs and calves, a sturdier neck.  The same
    deformation is applied to the body and to all garments so the cloth keeps its clearance."""
    p = pos.astype(np.float64).copy()
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    sgn = np.sign(x)
    ax = np.abs(x)
    # shoulders / upper chest: widen, strongest at the shoulder line, arms ride out with the shoulder
    sh = _bump(y, 1.34, 1.46, 0.10)
    x_new = x + sgn * 0.022 * sh * np.clip(ax / 0.18, 0.0, 1.0)
    # chest depth
    ch = _bump(y, 1.18, 1.42, 0.10) * (ax < 0.26)
    z_new = z + 0.03 * ch * np.clip((z - 0.0) / 0.12, -0.3, 1.0)
    # neck girth
    nk = _bump(y, 1.50, 1.58, 0.04) * (ax < 0.09)
    x_new = x_new * (1.0 + 0.08 * nk)
    z_new = z_new + 0.0
    # thighs: radial scale about the leg axis
    cx = 0.095 * sgn
    th = _bump(y, 0.58, 0.88, 0.10) * (ax < 0.26)
    x_new = cx + (x_new - cx) * (1.0 + 0.07 * th)
    z_new = 0.02 + (z_new - 0.02) * (1.0 + 0.07 * th)
    # calves
    cv = _bump(y, 0.22, 0.46, 0.08) * (ax < 0.20)
    x_new = cx + (x_new - cx) * (1.0 + 0.06 * cv)
    z_new = 0.0 + (z_new - 0.0) * (1.0 + 0.06 * cv)
    p[:, 0], p[:, 2] = x_new, z_new
    return p.astype(np.float32)


def fix_boot_weights(shoes, lo=0.075, span=0.07):
    """The stock shoe skin keeps ~26% calf weight on the sole and 56% at ankle height, so the whole boot
    (studs included) bends with the shin whenever the foot flexes.  Below the ankle the boot belongs to the
    foot and toe only; the calf takes over smoothly up the collar."""
    names = shoes.joint_names
    for v in range(len(shoes.pos)):
        y = float(shoes.pos[v, 1])
        target = float(smooth((y - lo) / span))
        w = {}
        for c in range(4):
            if shoes.weights[v, c] > 1e-5:
                n = names[shoes.joints[v, c]]
                w[n] = w.get(n, 0.0) + float(shoes.weights[v, c])
        calf = sum(x for n, x in w.items() if n.startswith("calf"))
        rest = {n: x for n, x in w.items() if not n.startswith("calf")}
        calf_name = next((n for n in w if n.startswith("calf")), None)
        if calf_name is None:
            continue
        side = calf_name[-2:]                       # "_l" or "_r"
        if not rest:
            rest = {n: 1.0 for n in names if n == "foot" + side}
        tot = sum(rest.values())
        out = {n: x / tot * (1.0 - target) for n, x in rest.items()}
        out[calf_name] = target
        top = sorted(out.items(), key=lambda kv: -kv[1])[:4]
        t = sum(x for _, x in top)
        for c in range(4):
            if c < len(top):
                shoes.joints[v, c] = names.index(top[c][0])
                shoes.weights[v, c] = top[c][1] / t
            else:
                shoes.weights[v, c] = 0.0


def build(doc, buf):
    """Reshape the four kit meshes in place inside `doc`/`buf`. Call before renaming bones."""
    J = joint_positions(doc, buf)
    parts = {name: GlbMesh(doc, buf, name) for name in ("shorts", "polo_shirt", "socks", "shoes")}
    shorts(parts["shorts"], J)
    shirt(parts["polo_shirt"], J)
    body = GlbMesh(doc, buf, "Human_export")
    parts["body"] = body
    by, bx = body.pos[:, 1], np.abs(body.pos[:, 0])
    shoulder = (by > 1.30) & (by < 1.52) & (bx > 0.10) & (bx < 0.30)
    hip = (by > 0.82) & (by < 1.08) & (bx < 0.30)
    smooth_skin_weights(body, shoulder | hip, iters=BODY_SMOOTH)
    sh = parts["polo_shirt"]
    for v in np.flatnonzero(sh.pos[:, 1] > 1.05):
        d = np.linalg.norm(body.pos - sh.pos[v], axis=1)
        nn = int(np.argmin(d))
        gap = float(np.dot(sh.pos[v] - body.pos[nn], body.nrm[nn]))
        need = CLEARANCE + 0.012 * float((abs(sh.pos[v, 0]) > 0.14 and sh.pos[v, 1] > 1.2) or sh.pos[v, 1] > 1.42)
        if gap < need:
            sh.pos[v] = sh.pos[v] + body.nrm[nn] * (need - gap)
    # The shorts are skinned like the skin they cover: any weights of their own let the thighs push through them as soon as a leg moves.
    sg = parts["shorts"]
    transfer_body_weights(sg, body, np.ones(len(sg.pos), bool), k=6, iters=12, keep_own=SHORTS_OWN, clearance=0.03)
    transfer_body_weights(sh, body, ((np.abs(sh.pos[:, 0]) > 0.15) & (sh.pos[:, 1] > 1.20)) | (sh.pos[:, 1] > 1.47))
    socks(parts["socks"], J)
    boots(parts["shoes"], J)
    fix_boot_weights(parts["shoes"])
    for key in ("body", "shorts", "polo_shirt", "socks"):
        parts[key].pos = athletic(parts[key].pos)
    for mesh in parts.values():
        mesh.commit(doc, buf)
    doc["buffers"][0]["byteLength"] = len(buf)
    studs = int((parts["shoes"].uv2[:, 1] < STUD_FLAG + 1).sum()) // 17
    print("  kit geometry: loose shorts, longer shirt, sock clearance, football boots with %d studs" % studs)
