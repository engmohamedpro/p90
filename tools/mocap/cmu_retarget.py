#!/usr/bin/env python3
"""Bake real CMU motion-capture clips onto the P90 character as glTF animations.

Pipeline (see documentation/cm_mocap_bake_2026-12-22.md):
  BVH (CMU database, Hahne conversion, mirrored at github.com/una-dinosauria/cmu-mocap)
    -> jerk-verified FK
    -> world-rotation retarget onto the Bip01 rig
       (bind-delta transfer: the BVH bind pose has identity local rotations,
        so target world = target rest world x source animated world;
        swing correction then forces exact bone directions)
    -> in-place root (linear horizontal drift removed, bob kept, grounded)
    -> 30 Hz glTF animation tracks inside a copy of P90_Character.glb
    -> numeric verification (round-trip + segment directions + gait stats)

Outputs:
  models/P90_Character_Runtime/P90_Character_CMU.glb   (cm_walk/cm_jog/cm_run/cm_kick)
  data/mocap_ref/retarget_report.json                  (verification numbers)

Raw BVH sources live gitignored in tools/mocap/source/. CMU's terms
allow inclusion in commercial products but prohibit reselling the dataset
directly, including in converted form; see licenses/CMU_MOCAP.md.
Run from anywhere:  python3 tools/mocap/cmu_retarget.py
"""
from __future__ import annotations

import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from retarget_lib import (BvhClip, TargetSkeleton, load_glb, save_glb,
                          mat_to_quat, quat_mul, quat_rotate, swing_between)

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE, "source")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
TARGET_GLB = os.path.join(REPO, "models", "P90_Character_Runtime", "P90_Character.glb")
OUT_GLB = os.path.join(REPO, "models", "P90_Character_Runtime", "P90_Character_CMU.glb")
REPORT = os.path.join(REPO, "data", "mocap_ref", "retarget_report.json")

FPS = 30.0
# human stature assumption shared with cmu_gait_reference.py (1.75 m subject,
# hip->ankle = 0.53 * stature): used to compare clip speeds with the library
LL_HUMAN = 0.53 * 1.75

# per-class target speeds in LL/s (library class medians, m/s -> LL/s)
CLASS_TARGET_LL_S = {
    "walk": 1.27 / LL_HUMAN,
    "jog": 2.79 / LL_HUMAN,
    "run": 4.26 / LL_HUMAN,
}
# locomotion candidates per class; the tool picks the one whose speed is
# closest to the class median among clips with a solid cycle detection
CANDIDATES = {
    "cm_walk": ["007/07_01", "007/07_02", "007/07_04"],
    "cm_jog": ["008/08_01", "007/07_12", "016/16_35", "016/16_36"],
    "cm_run": ["009/09_01", "009/09_05", "016/16_45", "035/35_17"],
}
KICK_CLIP = "010/10_01"
# cycle autocorrelation quality required to trust a clip's window
MIN_CYCLE_R = 0.6


def quat_conj(q):
    return np.array([-q[0], -q[1], -q[2], q[3]])


def bvh_path(clip: str) -> str:
    return os.path.join(SOURCE, clip + ".bvh")


def source_basis(clip: BvhClip):
    """Rest (offset-only) basis: left/forward/up of the source character."""
    p = clip.rest_pose()
    up = p["Head"] - p["Hips"]
    fwd = (p["LeftToeBase"] + p["RightToeBase"]) / 2 \
        - (p["LeftFoot"] + p["RightFoot"]) / 2
    up = up / np.linalg.norm(up)
    fwd = fwd - up * np.dot(up, fwd)
    fwd = fwd / np.linalg.norm(fwd)
    left = np.cross(up, fwd)
    return left, fwd, up


def alignment_quat(src_basis3, tgt_basis3):
    """Quaternion mapping source-world axes onto target-world axes."""
    ls, fs, us = src_basis3
    lt, ft, ut = tgt_basis3
    B_s = np.column_stack([ls, fs, us])
    B_t = np.column_stack([lt, ft, ut])
    return mat_to_quat(B_t @ B_s.T)


def find_cycle_window(clip: BvhClip):
    """(start, end, period_frames, cycles) of steady gait cycles, from the
    autocorrelation of the left-ankle height signal."""
    ft = clip.frame_time
    n = len(clip.fk)
    sig = np.array([clip.fk[k]["pos"]["LeftFoot"][1] - clip.fk[k]["pos"]["Hips"][1]
                    for k in range(n)])
    s = sig - sig.mean()
    lo, hi = int(0.45 / ft), int(2.2 / ft)
    best_lag, best_r = lo, -2.0
    for lag in range(lo, min(hi, n // 2)):
        a, b = s[:n - lag], s[lag:]
        denom = math.sqrt(float(np.dot(a, a) * np.dot(b, b)))
        if denom < 1e-9:
            continue
        r = float(np.dot(a, b)) / denom
        if r > best_r:
            best_lag, best_r = lag, r
    period = best_lag
    # start at a planted-left-foot frame (local signal minimum) around 30%
    lo_i, hi_i = int(0.15 * n), int(0.45 * n)
    start = lo_i + int(np.argmin(sig[lo_i:hi_i]))
    cycles = max(1, (n - 1 - start) // period)
    end = start + cycles * period
    return start, end, period, cycles, best_r


def refine_loop_end(clip: BvhClip, start: int, end: int, period: int):
    """Nudge the end frame within +/-20% of a period so the hip-relative
    pose at the end matches the pose at the start (loop-seam optimization;
    more reliable than trusting a weak autocorrelation period)."""
    keys = ["LeftLeg", "RightLeg", "LeftFoot", "RightFoot", "LeftArm",
            "RightArm", "LeftForeArm", "RightForeArm", "Head"]
    lo = max(start + period // 2, end - period // 5)
    hi = min(len(clip.fk) - 1, end + period // 5)

    def pose_rel(fi):
        H = clip.fk[fi]["pos"]["Hips"]
        return {k: clip.fk[fi]["pos"][k] - H for k in keys}

    p0 = pose_rel(start)
    best_d, best_e = None, end
    for e in range(lo, hi + 1):
        pe = pose_rel(e)
        d = sum(float(np.dot(pe[k] - p0[k], pe[k] - p0[k])) for k in keys)
        if best_d is None or d < best_d:
            best_d, best_e = d, e
    return best_e


def find_kick_window(clip: BvhClip):
    """Right-foot speed peak window: [peak-0.5s, peak+0.7s]. The clip edges
    are skipped when locating the peak (mocap first/last frames glitch)."""
    ft = clip.frame_time
    n = len(clip.fk)
    toe = np.array([clip.fk[k]["pos"]["RightToeBase"] for k in range(n)])
    speed = np.linalg.norm(np.diff(toe, axis=0), axis=1) / ft
    edge = max(8, int(0.1 / ft))
    core = speed[edge:n - 1 - edge]
    pk = 1 + edge + int(np.argmax(core))
    peak_ll_s = float(speed.max()) / clip.leg_length()
    a = max(0, pk - int(0.5 / ft))
    b = min(n - 1, pk + int(0.7 / ft))
    return a, b, peak_ll_s


def retarget_frames(sk: TargetSkeleton, clip: BvhClip, win, Aq, s):
    """Per-frame retarget over the window. Returns (local_rots, pelvis_Q)."""
    start, end = win[0], win[1]
    # bind-delta: BVH bind pose has identity local rotations, so the source
    # world rotation of every joint at bind is I => target world =
    # target-rest-world x source-animated-world.
    rest_w = {t: sk.w_rest_rot[i] for t, i in sk.tgt_idx.items()}
    pelvis_rest = sk.w_rest_pos[sk.tgt_idx["Bip01 Pelvis"]]
    root_node = sk.parent[sk.tgt_idx["Bip01 Pelvis"]]
    root_rot, root_pos = sk.w_rest_rot[root_node], sk.w_rest_pos[root_node]

    # in-place source hip path (linear horizontal drift removed)
    hip = np.array([clip.fk[k]["pos"]["Hips"] for k in range(start, end + 1)])
    rel = hip - hip[0]
    net = hip[-1] - hip[0]
    m = len(hip)
    drift = np.outer(np.arange(m) / max(1, m - 1), np.array([net[0], 0.0, net[2]]))
    rel_ip = rel - drift
    Q = [pelvis_rest + quat_rotate(Aq, s * rel_ip[k]) for k in range(m)]

    local_rots = []
    for k in range(start, end + 1):
        Ws = clip.fk[k]["rot"]
        Ps = clip.fk[k]["pos"]
        W_anim = {}                      # final world quats, MAPPED order
        for tname, sname in TargetSkeleton.MAPPED:
            W = quat_mul(rest_w[tname], mat_to_quat(Ws[sname]))
            if tname in TargetSkeleton.SWING:
                v0 = quat_rotate(W, sk.bone_dir[tname])
                d_src = Ps[TargetSkeleton.SRC_ANCHOR[tname]] - Ps[sk.src_of[tname]]
                v1 = quat_rotate(Aq, d_src)
                W = quat_mul(swing_between(v0, v1), W)
            W_anim[tname] = W
        loc = {}
        for tname in W_anim:
            if tname == "Bip01 Pelvis":
                loc[tname] = quat_mul(quat_conj(root_rot), W_anim[tname])
            else:
                # parent joint name (mapped chains are closed)
                pnode = sk.parent[sk.tgt_idx[tname]]
                pname = sk.nodes[pnode].get("name")
                loc[tname] = quat_mul(quat_conj(W_anim[pname]), W_anim[tname])
        local_rots.append(loc)
    return local_rots, Q


def ground_clamp(sk: TargetSkeleton, local_rots, Q):
    """Shift the pelvis so the animation's lowest foot lands on the rest
    ground plane. Returns shifted Q and the shift applied."""
    min_y = 1e9
    feet = ["Bip01 L Foot", "Bip01 R Foot", "Bip01 L Toe0", "Bip01 R Toe0"]
    idxs = [sk.tgt_idx[n] for n in feet]
    for k in range(len(Q)):
        pos, _ = sk.fk_pose(local_rots[k], Q[k])
        for i in idxs:
            min_y = min(min_y, pos[i][1])
    shift = sk.ground_y() - min_y
    if abs(shift) < 1e-4:
        return Q, 0.0
    return [q + np.array([0.0, shift, 0.0]) for q in Q], float(shift)


def make_local_trans(sk: TargetSkeleton, Q):
    """Pelvis node local translations for the given world positions."""
    pel = sk.tgt_idx["Bip01 Pelvis"]
    root = sk.parent[pel]
    return [quat_rotate(quat_conj(sk.w_rest_rot[root]), q - sk.w_rest_pos[root])
            for q in Q]


# ------------------------------------------------------------------ glTF bake ---------

def build_animation(g, bin_data, name, times, rot_tracks, trans_track):
    """Append accessors/bufferViews for one animation; returns glTF anim dict.
    rot_tracks: list of (node_idx, np.array (n,4)); trans_track: (node_idx, (n,3))."""
    def add_accessor(arr: np.ndarray, atype: str):
        raw = arr.astype(np.float32).tobytes()
        off = len(bin_data)
        assert off % 4 == 0
        bin_data.extend(raw)
        if len(bin_data) % 4:
            bin_data.extend(b"\x00" * (4 - len(bin_data) % 4))
        bv = len(g["bufferViews"])
        g["bufferViews"].append({"buffer": 0, "byteOffset": off, "byteLength": len(raw)})
        acc = {"bufferView": bv, "componentType": 5126,
               "count": arr.shape[0], "type": atype}
        if atype == "SCALAR":
            acc["min"] = [float(arr.min())]
            acc["max"] = [float(arr.max())]
        g["accessors"].append(acc)
        return len(g["accessors"]) - 1

    anim = {"name": name, "channels": [], "samplers": []}
    t_acc = add_accessor(np.asarray(times, dtype=float), "SCALAR")
    for node_idx, arr in rot_tracks:
        out = add_accessor(arr, "VEC4")
        anim["samplers"].append({"input": t_acc, "output": out,
                                 "interpolation": "LINEAR"})
        anim["channels"].append({"sampler": len(anim["samplers"]) - 1,
                                 "target": {"node": node_idx, "path": "rotation"}})
    if trans_track is not None:
        node_idx, arr = trans_track
        out = add_accessor(arr, "VEC3")
        anim["samplers"].append({"input": t_acc, "output": out,
                                 "interpolation": "LINEAR"})
        anim["channels"].append({"sampler": len(anim["samplers"]) - 1,
                                 "target": {"node": node_idx, "path": "translation"}})
    return anim


# ----------------------------------------------------------------- verification -------

SEGMENTS = [
    ("pelvis->neck", "Bip01 Pelvis", "Bip01 Neck", "Hips", "Neck1"),
    ("thigh L", "Bip01 L Thigh", "Bip01 L Calf", "LeftUpLeg", "LeftLeg"),
    ("thigh R", "Bip01 R Thigh", "Bip01 R Calf", "RightUpLeg", "RightLeg"),
    ("shank L", "Bip01 L Calf", "Bip01 L Foot", "LeftLeg", "LeftFoot"),
    ("shank R", "Bip01 R Calf", "Bip01 R Foot", "RightLeg", "RightFoot"),
    ("foot L", "Bip01 L Foot", "Bip01 L Toe0", "LeftFoot", "LeftToeBase"),
    ("foot R", "Bip01 R Foot", "Bip01 R Toe0", "RightFoot", "RightToeBase"),
    ("upper arm L", "Bip01 L UpperArm", "Bip01 L Forearm", "LeftArm", "LeftForeArm"),
    ("upper arm R", "Bip01 R UpperArm", "Bip01 R Forearm", "RightArm", "RightForeArm"),
    ("forearm L", "Bip01 L Forearm", "Bip01 L Hand", "LeftForeArm", "LeftHand"),
    ("forearm R", "Bip01 R Forearm", "Bip01 R Hand", "RightForeArm", "RightHand"),
]


def source_speed(clip: BvhClip, win, s: float):
    """Horizontal hip speed over the window, in game m/s (measured on the
    source motion BEFORE in-place drift removal)."""
    P = np.array([clip.fk[k]["pos"]["Hips"] for k in range(win[0], win[1] + 1)])
    d = np.linalg.norm(np.diff(P[:, [0, 2]], axis=0), axis=1).sum()
    dur = (win[1] - win[0]) * clip.frame_time
    return float(d * s / dur), float(d / dur / clip.leg_length())


def verify(sk, clip, win, local_rots, Q, Aq, s, speed_stats):
    """Segment-direction error (deg) target-vs-aligned-source, plus stats.
    Limb segments are swing-corrected (must be ~0); the pelvis->neck
    aggregate is structural (4 target spine/neck bones vs 3 source bones)
    and carries its own, looser numbers."""
    start, end = win[0], win[1]
    per_seg = {name: [] for name, *_ in SEGMENTS}
    bob = [q[1] for q in Q]
    pelv = [sk.fk_pose(local_rots[k], Q[k])[0] for k in range(len(Q))]
    for k, fi in enumerate(range(start, end + 1)):
        Ps = clip.fk[fi]["pos"]
        for name, ta, tb, sa, sb in SEGMENTS:
            ia, ib = sk.tgt_idx[ta], sk.tgt_idx[tb]
            d_t = pelv[k][ib] - pelv[k][ia]
            d_s = quat_rotate(Aq, Ps[sb] - Ps[sa])
            d_t = d_t / np.linalg.norm(d_t)
            d_s = d_s / np.linalg.norm(d_s)
            per_seg[name].append(math.degrees(math.acos(
                max(-1.0, min(1.0, float(np.dot(d_t, d_s)))))))
    feet_idx = [sk.tgt_idx[n] for n in
                ("Bip01 L Foot", "Bip01 R Foot", "Bip01 L Toe0", "Bip01 R Toe0")]
    min_foot_y = min(min(pelv[k][i][1] for i in feet_idx) for k in range(len(Q)))
    limb = [v for n, v in per_seg.items() if n != "pelvis->neck"]
    torso = per_seg["pelvis->neck"]
    return {
        "segment_error_deg": {
            n: {"mean": float(np.mean(v)), "max": float(np.max(v))}
            for n, v in per_seg.items()},
        "segment_error_max_deg": float(max(np.max(v) for v in per_seg.values())),
        "segment_error_mean_deg": float(np.mean([np.mean(v) for v in per_seg.values()])),
        "limb_error_max_deg": float(max(np.max(v) for v in limb)),
        "torso_error_mean_deg": float(np.mean(torso)),
        "torso_error_max_deg": float(np.max(torso)),
        "pelvis_bob_m": float(max(bob) - min(bob)),
        "pelvis_y_mean_m": float(np.mean(bob)),
        "speed_game_ms": speed_stats[0],
        "speed_source_ll_s": speed_stats[1],
        "min_foot_y_m": float(min_foot_y),
    }


def roundtrip_check(out_glb_json, bin_data, name, sk, local_rots, Q, stride):
    """Re-read the written GLB and FK-compare against the in-memory retarget
    at the sampled frames."""
    anim = next(a for a in out_glb_json["animations"] if a["name"] == name)
    rots, trans = {}, None
    for ch in anim["channels"]:
        smp = anim["samplers"][ch["sampler"]]
        out_acc, t_acc = smp["output"], smp["input"]
        def read(acc_idx):
            acc = out_glb_json["accessors"][acc_idx]
            bv = out_glb_json["bufferViews"][acc["bufferView"]]
            off, ln = bv["byteOffset"], bv["byteLength"]
            n = acc["count"]
            ctype = acc["type"]
            width = {"SCALAR": 1, "VEC3": 3, "VEC4": 4}[ctype]
            return np.frombuffer(bytes(bin_data[off:off + ln]),
                                 dtype=np.float32).reshape(n, width)
        node = ch["target"]["node"]
        if ch["target"]["path"] == "rotation":
            rots[node] = read(out_acc)
        else:
            trans = read(out_acc)
    by_name = {n.get("name"): i for i, n in enumerate(out_glb_json["nodes"])}
    max_pos = 0.0
    for k in range(len(local_rots[::stride])):
        ref_k = min(k * stride, len(local_rots) - 1)
        pelvis_node = by_name["Bip01 Pelvis"]
        # pelvis local translation from track
        root = sk.parent[pelvis_node]
        q = trans[k].astype(float)
        qpos = sk.w_rest_pos[root] + quat_rotate(sk.w_rest_rot[root], q)
        lr = {nm: rots[by_name[nm]][k].astype(float) for nm in sk.tgt_idx}
        pos, _ = sk.fk_pose(lr, qpos)
        ref_pos, _ = sk.fk_pose(local_rots[ref_k], Q[ref_k])
        for i in ref_pos:
            max_pos = max(max_pos, float(np.linalg.norm(pos[i] - ref_pos[i])))
    return max_pos


# ------------------------------------------------------------------------ main --------

def select_clip(cls_name: str, anim_name: str):
    """Pick the candidate whose windowed speed is closest to the class
    median, preferring clips whose cycle autocorrelation is trustworthy."""
    target = CLASS_TARGET_LL_S[cls_name]
    scored = []
    for cand in CANDIDATES[anim_name]:
        if not os.path.exists(bvh_path(cand)):
            print(f"  {anim_name} candidate {cand}: MISSING (skipped)")
            continue
        c = BvhClip(bvh_path(cand))
        w = find_cycle_window(c)
        spd = source_speed(c, (w[0], w[1]), 1.0)[1]
        scored.append((cand, c, w, spd))
        print(f"  {anim_name} candidate {cand}: {spd:.2f} LL/s "
              f"(target {target:.2f}), cycle {w[2] * c.frame_time:.3f} s r={w[4]:.2f}")
    assert scored, f"no candidates found for {anim_name}"
    good = [s for s in scored if s[2][4] >= MIN_CYCLE_R]
    pool = good if good else scored
    pick = min(pool, key=lambda s: abs(s[3] - target))
    note = "" if good else " (fallback: no candidate reached the cycle-quality bar)"
    print(f"  -> {anim_name}: {pick[0]} at {pick[3]:.2f} LL/s, "
          f"r={pick[2][4]:.2f}{note}")
    return pick


def main():
    print("== P90 CMU retarget bake ==")
    g, bin_data = load_glb(TARGET_GLB)
    sk = TargetSkeleton(g)
    s_ll_t = sk.leg_length()
    print(f"target leg length {s_ll_t:.4f} m, ground y {sk.ground_y():.4f}")
    tgt_basis = sk.rest_basis()

    chosen = {}
    for cls, anim in (("walk", "cm_walk"), ("jog", "cm_jog"), ("run", "cm_run")):
        chosen[anim] = select_clip(cls, anim)
    kick_clip = BvhClip(bvh_path(KICK_CLIP))
    chosen["cm_kick"] = (KICK_CLIP, kick_clip, None, None)

    out = {}
    for name, (src, clip, cyc, _spd) in chosen.items():
        print(f"-- {name} <- {src} ({clip.frames} frames @ "
              f"{1.0 / clip.frame_time:.0f} Hz, "
              f"euler {'rev' if clip.reversed_order else 'fwd'})")
        if name == "cm_kick":
            win = find_kick_window(clip)[:2]
            period = None
        else:
            win = cyc[:2]
            period = cyc[2]
            print(f"   cycle: {period * clip.frame_time:.3f} s x {cyc[3]} cycles "
                  f"(r={cyc[4]:.2f})")
            end_ref = refine_loop_end(clip, win[0], win[1], period)
            if end_ref != win[1]:
                print(f"   loop end refined {win[1]} -> {end_ref} for seam match")
                win = (win[0], end_ref)
        Aq = alignment_quat(source_basis(clip), tgt_basis)
        s = s_ll_t / clip.leg_length()
        spd_stats = source_speed(clip, win, s)
        local_rots, Q = retarget_frames(sk, clip, win, Aq, s)
        Q, shift = ground_clamp(sk, local_rots, Q)
        stats = verify(sk, clip, win, local_rots, Q, Aq, s, spd_stats)
        stats["ground_shift_m"] = shift
        if period is not None:
            stats["cycle_s"] = period * clip.frame_time
        # downsample to FPS
        stride = max(1, round(1.0 / (FPS * clip.frame_time)))
        names = [t for t, _ in TargetSkeleton.MAPPED]
        rot_tracks = []
        for nm in names:
            lst = [lr[nm] for lr in local_rots][::stride]
            rot_tracks.append((sk.tgt_idx[nm], np.array(lst)))
        for _, arr in rot_tracks:
            for k in range(1, len(arr)):
                if float(np.dot(arr[k - 1], arr[k])) < 0:
                    arr[k] = -arr[k]
        trans = np.array(make_local_trans(sk, Q)[::stride])
        n = len(trans)
        times = np.arange(n) / FPS
        assert n == rot_tracks[0][1].shape[0]
        out[name] = (rot_tracks, (sk.tgt_idx["Bip01 Pelvis"], trans),
                     times, win, local_rots, Q, stats, clip, stride)
        print(f"   baked {n} frames @ {FPS:.0f} Hz, ground shift {shift * 100:.1f} cm, "
              f"speed {stats['speed_game_ms']:.2f} m/s (game scale), "
              f"bob {stats['pelvis_bob_m'] * 100:.1f} cm")

    # build the GLB
    g2, bin2 = load_glb(TARGET_GLB)
    report = {"generated": "2026-12-22", "fps": FPS,
              "target_leg_length_m": s_ll_t, "clips": {}}
    for name, (rot_tracks, trans_track, times, win, local_rots, Q, stats, clip, stride) in out.items():
        anim = build_animation(g2, bin2, name, times, rot_tracks, trans_track)
        g2.setdefault("animations", []).append(anim)
        rt = roundtrip_check(g2, bin2, name, sk, local_rots, Q, stride)
        stats["roundtrip_max_pos_err_m"] = rt
        entry = {"source": chosen[name][0], "window": list(win[:2]),
                 "frames": int(times.shape[0])}
        entry.update(stats)
        report["clips"][name] = entry
        print(f"   {name}: roundtrip err {rt * 1000:.3f} mm, "
              f"limbs max {stats['limb_error_max_deg']:.3f} deg, "
              f"torso {stats['torso_error_mean_deg']:.2f}/{stats['torso_error_max_deg']:.2f} deg")

    save_glb(OUT_GLB, g2, bin2)
    with open(REPORT, "w") as f:
        json.dump(report, f, indent=1)
    print(f"saved {OUT_GLB} ({os.path.getsize(OUT_GLB)} bytes)")
    print(f"saved {REPORT}")

    # gates: limbs are exact by construction (swing); the torso aggregate is
    # a 4-vs-3-bone structural approximation and gets its own looser band
    bad = []
    for name, (_, _, _, _, _, _, stats, _, _) in out.items():
        if stats["limb_error_max_deg"] > 0.5:
            bad.append(f"{name}: limb segment error max "
                       f"{stats['limb_error_max_deg']:.3f} deg (swing broken)")
        if stats["torso_error_mean_deg"] > 7.0 or stats["torso_error_max_deg"] > 9.0:
            bad.append(f"{name}: torso aggregate {stats['torso_error_mean_deg']:.2f}/"
                       f"{stats['torso_error_max_deg']:.2f} deg")
        if stats["roundtrip_max_pos_err_m"] > 1e-4:
            bad.append(f"{name}: roundtrip {stats['roundtrip_max_pos_err_m'] * 1000:.2f} mm")
        if abs(stats["min_foot_y_m"] - sk.ground_y()) > 0.01:
            bad.append(f"{name}: foot not grounded ({stats['min_foot_y_m']:.3f})")
    if bad:
        print("VERIFY-FAIL:")
        for b in bad:
            print("  " + b)
        sys.exit(1)
    print("VERIFY-PASS")


if __name__ == "__main__":
    main()
