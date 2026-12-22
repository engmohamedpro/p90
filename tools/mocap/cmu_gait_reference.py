#!/usr/bin/env python3
"""CMU Graphics Lab Motion Capture Database -> P90 locomotion reference data.

Source: BVH conversion of the CMU database by B. Hahne (2010, cgspeed), mirrored at
github.com/una-dinosauria/cmu-mocap. Raw clips live in tools/mocap/source/ (gitignored;
CMU license does not allow redistributing the raw data, only derived use).

What this does
--------------
1. Parses the BVH files (Mixamo-style joint names, Y-up, T-pose as frame 0).
2. Runs forward kinematics, auto-verifying the Euler composition via a motion-jerk test
   (a wrong rotation order explodes the skeleton; the smooth one wins).
3. Extracts gait metrics from real human locomotion: cadence, cycle/swing/stance times,
   duty factor, step/stride length, step width, pelvis height, bob, foot clearance,
   lean, trunk twist, arm/elbow amplitudes; plus gait-cycle curves (hip/knee/ankle,
   toe clearance, arm pitch) resampled to 101 points.
4. Extracts kick metrics from the soccer-kick subjects (peak foot speed, backswing and
   follow-through timing, hip/knee angles at strike).
5. Compares the extracted bands against the game's current locomotion data
   (data/match.json, data/anim_meta.json) and emits a calibration report.

IMPORTANT SCALE CAVEAT
----------------------
The Hahne BVH skeleton is a normalized MotionBuilder rig: the ROTATIONS are the real
captured human motion, but the BONE LENGTHS are stylized (long legs, ~63% of stature vs
~53% in a real human). So every length metric here is normalized by leg length
(hip joint -> ankle joint, "LL"), which is exactly the unit the game's procedural gait
uses. Approximate real-world m/s speeds use a 1.75 m stature assumption per subject and
are only used to classify walk / jog / run.

Timing and angle metrics are exact (rotation data), which is what the game calibrates
against: swing times, cycle times, cadence bands, joint curves.

Run from tools/mocap:
    python3 cmu_gait_reference.py            # parse, extract, calibrate
Outputs:
    ../../data/mocap_ref/gait_library.json
    ../../data/mocap_ref/kick_reference.json
    ../../data/mocap_ref/calibration_report.json
    plus a human-readable summary on stdout.
"""

from __future__ import annotations

import json
import math
import os
import sys
from dataclasses import dataclass, field

HERE = os.path.dirname(os.path.abspath(__file__))
SOURCE = os.path.join(HERE, "source")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
OUT_DIR = os.path.join(REPO, "data", "mocap_ref")

WALK_CLIPS = [
    "02_01", "05_01", "06_01", "07_01", "07_02", "07_03",
    "07_04", "07_12", "08_01", "08_05",
]
RUN_CLIPS = [
    "02_03", "09_01", "09_02", "09_03", "09_04", "09_05",
    "16_35", "16_36", "16_45", "16_46", "35_17",
]
KICK_CLIPS = ["10_01", "10_02", "10_03", "10_05", "10_06", "11_01"]

GAME_LEG_LENGTH = 0.795        # locomotion_core.gd leg_length, hip to ankle, metres
ASSUMED_STATURE = 1.75         # m, per-subject stature assumption for speed scaling
WALK_MAX_SPEED = 2.0           # m/s (scaled) class boundaries
JOG_MAX_SPEED = 3.6
CURVE_SAMPLES = 101


# ---------------------------------------------------------------- BVH parsing ------------

def rot_axis(axis: str, deg: float) -> list:
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    if axis == "X":
        return [[1, 0, 0], [0, c, -s], [0, s, c]]
    if axis == "Y":
        return [[c, 0, s], [0, 1, 0], [-s, 0, c]]
    return [[c, -s, 0], [s, c, 0], [0, 0, 1]]


def mat_mul(a, b) -> list:
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def mat_vec(m, v) -> list:
    return [
        m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2],
        m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2],
        m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2],
    ]


@dataclass
class Joint:
    name: str
    offset: list
    channels: list = field(default_factory=list)
    children: list = field(default_factory=list)
    parent: "Joint | None" = None
    # cached world data per frame
    pos: list = field(default_factory=list)


def parse_bvh(path: str):
    with open(path) as f:
        text = f.read()
    lines = [ln.strip() for ln in text.splitlines()]
    idx = 0

    def peek():
        return lines[idx] if idx < len(lines) else None

    def next_line():
        nonlocal idx
        ln = lines[idx]
        idx += 1
        return ln

    assert next_line() == "HIERARCHY"
    root = None

    def parse_joint(header: str) -> Joint:
        nonlocal idx
        if header == "End Site":
            assert next_line() == "{"
            off = next_line().split()
            assert off[0] == "OFFSET"
            end = Joint(name="End", offset=[float(v) for v in off[1:]])
            assert next_line() == "}"
            return end
        name = header.split()[1]
        joint = Joint(name=name, offset=[0.0, 0.0, 0.0])
        assert next_line() == "{"
        while True:
            ln = next_line()
            if ln == "}":
                break
            if ln.startswith("OFFSET"):
                vals = ln.split()[1:]
                joint.offset = [float(v) for v in vals]
            elif ln.startswith("CHANNELS"):
                toks = ln.split()
                joint.channels = toks[2:]
            elif ln.startswith("JOINT") or ln == "End Site":
                child = parse_joint(ln)
                child.parent = joint
                joint.children.append(child)
        return joint

    while peek() is not None and not peek().startswith("MOTION"):
        ln = next_line()
        if ln.startswith("ROOT"):
            root = parse_joint(ln)
        # stray blank lines skipped
    # motion
    frames = 0
    frame_time = 0.0
    data_rows = []
    in_motion = False
    while idx < len(lines):
        ln = lines[idx]
        idx += 1
        if ln.startswith("Frames:"):
            frames = int(ln.split()[1])
        elif ln.startswith("Frame Time:"):
            frame_time = float(ln.split()[2])
            in_motion = True
        elif in_motion and ln:
            data_rows.append([float(v) for v in ln.split()])
    # ---- end sites: rename generic "End" to parent-named tips AFTER parse
    def rename_ends(j: Joint) -> None:
        for c in j.children:
            if c.name == "End":
                c.name = "End_" + j.name
            rename_ends(c)

    if root is not None:
        rename_ends(root)
    assert root is not None, "no ROOT parsed"
    return root, frames, frame_time, data_rows


def flatten_channels(root: Joint):
    order = []

    def walk(j):
        order.append(j)
        for c in j.children:
            walk(c)

    walk(root)
    return order


def fk_all_frames(root, frames, data_rows, reversed_order: bool):
    """World positions of every joint for every frame."""
    order = flatten_channels(root)
    chan_count = sum(len(j.channels) for j in order)
    per_frame = []
    for fi in range(min(frames, len(data_rows))):
        row = data_rows[fi]
        assert len(row) == chan_count, f"frame {fi}: {len(row)} channels vs {chan_count}"
        col = 0
        world = {}
        world_rot = {}
        root_pos = [0.0, 0.0, 0.0]
        for j in order:
            vals = {}
            for c in j.channels:
                vals[c] = row[col]
                col += 1
            # local rotation
            rot = None
            for c in j.channels:
                ax = c[0]
                if c.endswith("rotation"):
                    m = rot_axis(ax, vals[c])
                    rot = m if rot is None else (mat_mul(m, rot) if not reversed_order else mat_mul(rot, m))
            if j.parent is None:
                p = [vals.get("Xposition", 0.0), vals.get("Yposition", 0.0), vals.get("Zposition", 0.0)]
                root_pos = p
                world[j.name] = p
                world_rot[j.name] = rot
            else:
                pr = world_rot[j.parent.name]
                pp = world[j.parent.name]
                world[j.name] = [pp[k] + mat_vec(pr, j.offset)[k] for k in range(3)]
                world_rot[j.name] = mat_mul(pr, rot) if rot is not None else pr
        per_frame.append(world)
    return per_frame


def joint_positions(path: str):
    """Parse + FK; returns (root_joint, frame_time, per_frame_world_positions)."""
    root, frames, frame_time, rows = parse_bvh(path)
    best = None
    for reversed_order in (False, True):
        try:
            world = fk_all_frames(root, frames, rows, reversed_order)
        except Exception:
            continue
        # jerk score on a few key joints: sum of squared 2nd differences
        keys = ["LeftLeg", "LeftArm", "Head", "LeftFoot"]
        score = 0.0
        n = min(len(world), 300)
        step = max(1, len(world) // 300)
        sample = world[1::step]
        for k in keys:
            if k not in sample[0]:
                continue
            xs = [f[k][0] for f in sample]
            ys = [f[k][1] for f in sample]
            for arr in (xs, ys):
                for i in range(2, len(arr)):
                    d2 = arr[i] - 2 * arr[i - 1] + arr[i - 2]
                    score += d2 * d2
        if best is None or score < best[0]:
            best = (score, world)
    assert best is not None, "FK failed entirely"
    return root, frame_time, best[1]


# ---------------------------------------------------------------- analysis ---------------

DOWN = [0.0, -1.0, 0.0]   # anatomical zero: limbs hang DOWN from the body
UP = [0.0, 1.0, 0.0]

def v_sub(a, b):
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]


def v_len(a):
    return math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])


def pitch_deg(v, fwd, up):
    """Sagittal pitch of vector v vs the vertical axis, forward positive."""
    f = fwd[0] * v[0] + fwd[1] * v[1] + fwd[2] * v[2]
    u = up[0] * v[0] + up[1] * v[1] + up[2] * v[2]
    return math.degrees(math.atan2(f, u))


def angle_between(a, b):
    la, lb = v_len(a), v_len(b)
    if la == 0 or lb == 0:
        return 0.0
    d = max(-1.0, min(1.0, (a[0] * b[0] + a[1] * b[1] + a[2] * b[2]) / (la * lb)))
    return math.degrees(math.acos(d))


def smooth(arr, w=5):
    n = len(arr)
    out = list(arr)
    for i in range(n):
        lo, hi = max(0, i - w), min(n, i + w + 1)
        out[i] = sum(arr[lo:hi]) / (hi - lo)
    return out


def median(vals):
    if not vals:
        return float("nan")
    s = sorted(vals)
    n = len(s)
    return s[n // 2] if n % 2 else 0.5 * (s[n // 2 - 1] + s[n // 2])


def quantile(vals, q):
    if not vals:
        return float("nan")
    s = sorted(vals)
    pos = q * (len(s) - 1)
    lo = int(math.floor(pos))
    hi = min(lo + 1, len(s) - 1)
    return s[lo] + (s[hi] - s[lo]) * (pos - lo)


def mean(vals):
    vals = list(vals)
    return sum(vals) / len(vals) if vals else float("nan")


def resample(arr, n=CURVE_SAMPLES):
    """Linear resample arr to n points; arr values are per-index samples."""
    m = len(arr)
    if m == 0:
        return [0.0] * n
    if m == 1:
        return [arr[0]] * n
    out = []
    for i in range(n):
        p = i * (m - 1) / (n - 1)
        lo = int(math.floor(p))
        hi = min(lo + 1, m - 1)
        out.append(arr[lo] + (arr[hi] - arr[lo]) * (p - lo))
    return out


def analyze_gait(path: str, label: str):
    root, frame_time, frames = joint_positions(path)
    if len(frames) < 60:
        return None
    dt = frame_time

    def need(name):
        for f in frames[:1]:
            if name not in f:
                return False
        return True

    for nm in ("Hips", "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "Spine1", "LeftArm"):
        if not need(nm):
            raise RuntimeError(f"{label}: missing joint {nm}")

    # ---- scale: leg length from T-pose (frame 0, straight legs)
    tpose = frames[0]
    leg_l = v_len(v_sub(tpose["LeftFoot"], tpose["LeftUpLeg"]))
    leg_r = v_len(v_sub(tpose["RightFoot"], tpose["RightUpLeg"]))
    ll = 0.5 * (leg_l + leg_r)
    head_top = tpose.get("End_Head", tpose["Head"])
    stature = max(head_top[1], tpose["Head"][1])  # Y-up
    for f in frames[:3]:
        stature = max(stature, f.get("End_Head", f["Head"])[1])
    scale = ASSUMED_STATURE / stature if stature > 0 else 0.0  # m per BVH unit

    # ---- the Hahne files prepend a synthetic T-pose as frame 0: drop it everywhere
    frames = frames[1:]
    n = len(frames)
    if n < 60:
        return None

    # floor: 2nd percentile of per-frame min feet height
    feet_min = []
    for f in frames:
        h = min(f["LeftFoot"][1], f["LeftToeBase"][1], f["RightFoot"][1], f["RightToeBase"][1])
        feet_min.append(h)
    floor_y = quantile(feet_min, 0.02)

    # ---- heading (smoothed horizontal velocity), per frame
    hips = [(f["Hips"][0], f["Hips"][2]) for f in frames]
    heading = [[1.0, 0.0]] * n
    hvec = [[0.0, 0.0]] * n
    for i in range(1, n - 1):
        vx = (hips[i + 1][0] - hips[i - 1][0]) / (2 * dt)
        vz = (hips[i + 1][1] - hips[i - 1][1]) / (2 * dt)
        hvec[i] = [vx, vz]
    hvec[0], hvec[n - 1] = hvec[1], hvec[n - 2]
    hsm = [smooth([hvec[i][0] for i in range(n)], 12), smooth([hvec[i][1] for i in range(n)], 12)]
    for i in range(n):
        m = math.hypot(hsm[0][i], hsm[1][i])
        heading[i] = [hsm[0][i] / m, hsm[1][i] / m] if m > 1e-6 else heading[i - 1]

    def fwd_of(i):
        return [heading[i][0], 0.0, heading[i][1]]

    # forward speed: median over middle 70%, in m/s (scaled) and LL/s
    speeds = []
    for i in range(int(n * 0.15), int(n * 0.85)):
        vx = (hips[i + 1][0] - hips[i - 1][0]) / (2 * dt)
        vz = (hips[i + 1][1] - hips[i - 1][1]) / (2 * dt)
        speeds.append(math.hypot(vx, vz))
    unit_speed = median(speeds)                     # BVH units/s
    speed_ms = unit_speed * scale                   # approx m/s (stature 1.75 assumption)
    speed_ll = unit_speed / ll

    # ---- contact detection per foot (hysteresis on lowest foot point).
    # Per-FOOT adaptive contact level: each foot's own 5th-percentile low is its
    # contact height (bone centre + sole). Global floors drift with root-height
    # drift in long CMU takes, which under-detects steps; per-foot percentiles do not.
    def foot_low(f, side):
        return min(f[side + "Foot"][1], f[side + "ToeBase"][1])

    contact = {"Left": [False] * n, "Right": [False] * n}
    for side in ("Left", "Right"):
        lows = [foot_low(f, side) for f in frames]
        own_floor = quantile(lows, 0.05)
        down_thr, up_thr = own_floor + 0.05 * ll, own_floor + 0.10 * ll

        # Swing gating also needs speed: slow walkers shuffle with the toe barely
        # clearing the floor, so height alone never releases the stance. A planted
        # foot moves ~0 horizontally; a swinging foot moves at 2-4x body speed.
        def fh_speed(i, s=side):
            a = frames[max(0, i - 2)][s + "Foot"]
            b = frames[min(n - 1, i + 2)][s + "Foot"]
            return math.hypot((b[0] - a[0]) / (4 * dt), (b[2] - a[2]) / (4 * dt))

        spd_lo, spd_hi = 0.9 * ll, 1.6 * ll   # BVH units/s
        state = False
        for i in range(n):
            if not state and lows[i] < down_thr and fh_speed(i) < spd_lo:
                state = True
            elif state and (lows[i] > up_thr or fh_speed(i) > spd_hi):
                state = False
            contact[side][i] = state

    def onsets(side):
        out = []
        for i in range(1, n):
            if contact[side][i] and not contact[side][i - 1]:
                # heel-to-toe roll-over can flicker the gate: merge sub-0.2s re-contacts
                if out and (i - out[-1]) * dt < 0.2:
                    continue
                out.append(i)
        return out

    on_l, on_r = onsets("Left"), onsets("Right")
    min_stance = int(0.1 / dt)
    events = []
    for side, ons in (("Left", on_l), ("Right", on_r)):
        for o in ons:
            e = next((k for k in range(o, n) if not contact[side][k]), n - 1)
            if e - o >= min_stance:
                events.append((o, e, side))
    events.sort()
    # we need at least one full cycle on one foot (2 onsets) and >= 3 events overall
    n_cycles = max(len(on_l) - 1, len(on_r) - 1)
    if len(events) < 3 or n_cycles < 1:
        return None

    # cycle stats per foot
    stats = {}
    for side in ("Left", "Right"):
        ev = [e for e in events if e[2] == side]
        cycles = [b[0] - a[0] for a, b in zip(ev, ev[1:])]
        stances = [e[1] - e[0] for e in ev]
        stats[side] = {"cycles": cycles, "stances": stances, "events": ev}
    all_cycles = stats["Left"]["cycles"] + stats["Right"]["cycles"]
    all_stances = stats["Left"]["stances"] + stats["Right"]["stances"]
    cycle_t = median(all_cycles) * dt
    stance_t = median(all_stances) * dt
    swing_t = cycle_t - stance_t
    duty = stance_t / cycle_t if cycle_t else float("nan")
    cadence_sps = len(events) / (n * dt)             # steps per second, both feet
    cadence_spm = cadence_sps * 60.0

    # step length / stride (LL): distance along heading between consecutive onsets
    def along(i0, i1):
        d = [hips[i1][0] - hips[i0][0], hips[i1][1] - hips[i0][1]]
        return (d[0] * heading[i0][0] + d[1] * heading[i0][1]) / ll

    def lateral(i, side):
        h = heading[i]
        lat = [h[1], -h[0]]  # right vector
        p = frames[i][side + "Foot"]
        rel = [p[0] - hips[i][0], p[2] - hips[i][1]]
        return (rel[0] * lat[0] + rel[1] * lat[1]) / ll

    steps, strides, widths = [], [], []
    all_events = stats["Left"]["events"] + stats["Right"]["events"]
    all_events.sort()
    for a, b in zip(all_events, all_events[1:]):
        if a[2] != b[2]:
            steps.append(along(a[0], b[0]))
    for side in ("Left", "Right"):
        ev = stats[side]["events"]
        for a, b in zip(ev, ev[1:]):
            strides.append(along(a[0], b[0]))
    for e in all_events:
        mid = (e[0] + e[1]) // 2
        widths.append(abs(lateral(mid, "Left") - lateral(mid, "Right")))
    step_len = median([s for s in steps if 0.05 < s < 2.5]) or float("nan")
    stride_len = median([s for s in strides if 0.1 < s < 5.0]) or float("nan")
    step_width = median(widths)

    # ---- pelvis / torso scalars
    hip_h = [f["Hips"][1] - floor_y for f in frames]
    hip_sm = smooth(hip_h, 10)
    pelvis_h_ll = mean(hip_sm[int(n * 0.15):int(n * 0.85)]) / ll
    bob_ll = (max(hip_sm) - min(hip_sm)) / ll

    lean, twist, pyaw, arm_pp, arm_l, arm_r, elbow_f = [], [], [], [], [], [], []
    for i in range(n):
        f = frames[i]
        fwd = fwd_of(i)
        hd = v_sub(f["Head"], f["Hips"])
        lean.append(pitch_deg(hd, fwd, [0, 1, 0]))
        hip_line = v_sub(f["LeftUpLeg"], f["RightUpLeg"])
        sh_line = v_sub(f["LeftArm"], f["RightArm"])
        yaw_h = math.atan2(hip_line[0] * fwd[2] - hip_line[2] * fwd[0],
                           hip_line[0] * fwd[0] + hip_line[2] * fwd[2])
        yaw_s = math.atan2(sh_line[0] * fwd[2] - sh_line[2] * fwd[0],
                           sh_line[0] * fwd[0] + sh_line[2] * fwd[2])
        twist.append(math.degrees(yaw_s - yaw_h))
        pyaw.append(math.degrees(yaw_h))
        arm_l.append(pitch_deg(v_sub(f["LeftForeArm"], f["LeftArm"]), fwd, DOWN))
        arm_r.append(pitch_deg(v_sub(f["RightForeArm"], f["RightArm"]), fwd, DOWN))
        upper = v_sub(f["LeftForeArm"], f["LeftArm"])
        fore = v_sub(f["LeftHand"], f["LeftForeArm"])
        elbow_f.append(angle_between(upper, fore))

    mid = slice(int(n * 0.15), int(n * 0.85))
    lean_med = median(lean[mid.start:mid.stop])
    twist_pp = max(twist[mid.start:mid.stop]) - min(twist[mid.start:mid.stop])
    pyaw_pp = max(pyaw[mid.start:mid.stop]) - min(pyaw[mid.start:mid.stop])
    arm_pp_deg = 0.5 * (
        (max(arm_l[mid.start:mid.stop]) - min(arm_l[mid.start:mid.stop])) +
        (max(arm_r[mid.start:mid.stop]) - min(arm_r[mid.start:mid.stop])))
    elbow_med = median(elbow_f[mid.start:mid.stop])
    elbow_min = min(elbow_f[mid.start:mid.stop])
    elbow_max = max(elbow_f[mid.start:mid.stop])

    # ---- toe clearance (swing maxima)
    clears = []
    for side in ("Left", "Right"):
        for a, b in zip(stats[side]["events"], stats[side]["events"][1:]):
            h0, h1 = a[1], b[0]           # swing window: end of stance -> next onset
            if h1 - h0 < 3:
                continue
            peak = max(frames[k][side + "ToeBase"][1] - floor_y for k in range(h0, h1))
            clears.append(peak / ll)
    clearance_ll = median(clears)

    # ---- gait curves (per striking leg, aligned to its own onset)
    curves = {k: [] for k in ("hip_flexion", "knee_flexion", "ankle_pitch", "toe_height", "arm_pitch")}
    for side in ("Left", "Right"):
        other = "Right" if side == "Left" else "Left"
        for a, b in zip(stats[side]["events"], stats[side]["events"][1:]):
            i0, i1 = a[0], b[0]
            if i1 - i0 < 10:
                continue
            hip, knee, ank, toe, arm = [], [], [], [], []
            for i in range(i0, i1):
                f = frames[i]
                fwd = fwd_of(i)
                hip.append(pitch_deg(v_sub(f[side + "Leg"], f[side + "UpLeg"]), fwd, DOWN))
                knee.append(angle_between(v_sub(f[side + "Leg"], f[side + "UpLeg"]),
                                          v_sub(f[side + "Foot"], f[side + "Leg"])))
                # foot pitch: 0 = flat, + = plantarflexion (toes down), - = dorsiflexion
                ank.append(pitch_deg(v_sub(f[side + "ToeBase"], f[side + "Foot"]), fwd, UP) - 90.0)
                toe.append((f[side + "ToeBase"][1] - floor_y) / ll)
                arm.append(pitch_deg(v_sub(f[other + "ForeArm"], f[other + "Arm"]), fwd, DOWN))
            curves["hip_flexion"].append(resample(hip))
            curves["knee_flexion"].append(resample(knee))
            curves["ankle_pitch"].append(resample(ank))
            curves["toe_height"].append(resample(toe))
            curves["arm_pitch"].append(resample(arm))
    curve_mean = {k: [round(mean([c[i] for c in v]), 2) for i in range(CURVE_SAMPLES)]
                  for k, v in curves.items() if v}

    cls = "walk" if speed_ms < WALK_MAX_SPEED else ("jog" if speed_ms < JOG_MAX_SPEED else "run")
    return {
        "label": label,
        "class": cls,
        "frames": n,
        "n_events": len(events),
        "frame_time": round(dt, 6),
        "leg_length_units": round(ll, 3),
        "stature_units": round(stature, 3),
        "speed_ms_approx": round(speed_ms, 3),
        "speed_leg_lengths_per_s": round(speed_ll, 3),
        "cadence_steps_per_min": round(cadence_spm, 1),
        "cadence_steps_per_s": round(cadence_sps, 3),
        "cycle_time_s": round(cycle_t, 4),
        "stance_time_s": round(stance_t, 4),
        "swing_time_s": round(swing_t, 4),
        "duty_factor": round(duty, 3),
        "step_length_ll": round(step_len, 3) if step_len == step_len else None,
        "stride_length_ll": round(stride_len, 3) if stride_len == stride_len else None,
        "step_width_ll": round(step_width, 3),
        "pelvis_height_ll": round(pelvis_h_ll, 3),
        "bob_ll": round(bob_ll, 4),
        "toe_clearance_ll": round(clearance_ll, 3),
        "trunk_lean_deg": round(lean_med, 1),
        "trunk_twist_pp_deg": round(twist_pp, 1),
        "pelvis_yaw_pp_deg": round(pyaw_pp, 1),
        "arm_pitch_pp_deg": round(arm_pp_deg, 1),
        "elbow_flexion_deg_min_med_max": [round(elbow_min, 1), round(elbow_med, 1), round(elbow_max, 1)],
        "curves_mean": curve_mean,
    }


def analyze_kick(path: str, label: str):
    root, frame_time, frames = joint_positions(path)
    if len(frames) < 60:
        return None
    dt = frame_time
    tpose = frames[0]
    ll = 0.5 * (v_len(v_sub(tpose["LeftFoot"], tpose["LeftUpLeg"])) +
                v_len(v_sub(tpose["RightFoot"], tpose["RightUpLeg"])))
    head_top = max(tpose.get("End_Head", tpose["Head"])[1], tpose["Head"][1])
    for f in frames[:3]:
        head_top = max(head_top, f.get("End_Head", f["Head"])[1])
    scale = ASSUMED_STATURE / head_top

    # ---- the Hahne files prepend a synthetic T-pose as frame 0: drop it
    frames = frames[1:]
    n = len(frames)
    if n < 60:
        return None
    # ---- heading (smoothed horizontal velocity), per frame
    hips = [(f["Hips"][0], f["Hips"][2]) for f in frames]
    heading = [[1.0, 0.0]] * n
    hsm = [smooth([(hips[i + 1][0] - hips[i - 1][0]) / (2 * dt) if 0 < i < n - 1 else 0.0 for i in range(n)], 12),
           smooth([(hips[i + 1][1] - hips[i - 1][1]) / (2 * dt) if 0 < i < n - 1 else 0.0 for i in range(n)], 12)]
    for i in range(n):
        m = math.hypot(hsm[0][i], hsm[1][i])
        heading[i] = [hsm[0][i] / m, hsm[1][i] / m] if m > 1e-6 else heading[i - 1]

    def foot_speed(i, side):
        a, b = frames[max(0, i - 1)][side + "Foot"], frames[min(n - 1, i + 1)][side + "Foot"]
        return v_len([ (b[k] - a[k]) / (2 * dt) for k in range(3) ])

    spd = {s: smooth([foot_speed(i, s) for i in range(n)], 4) for s in ("Left", "Right")}
    kicks = []
    for side in ("Left", "Right"):
        i = 10
        while i < n - 10:
            v = spd[side][i]
            if v > 1.2 and v == max(spd[side][max(0, i - 25):min(n, i + 25)]) and v > 6.0 / scale:
                # local max above threshold (6 m/s scaled -> units: 6/scale m per unit? use m/s scaled)
                lo = i
                while lo > 1 and spd[side][lo] > 0.35 * v:
                    lo -= 1
                hi = i
                while hi < n - 2 and spd[side][hi] > 0.35 * v:
                    hi += 1
                kicks.append((i, lo, hi, side, v))
                i = hi
            i += 1
    kicks.sort(key=lambda k: -k[4])
    kicks = kicks[:8]
    out = []
    for peak_i, lo, hi, side, v in sorted(kicks, key=lambda k: k[0]):
        f = frames[peak_i]
        fwd = [heading[peak_i][0], 0.0, heading[peak_i][1]]
        hip_flex = pitch_deg(v_sub(f[side + "Leg"], f[side + "UpLeg"]), fwd, DOWN)
        knee_flex = angle_between(v_sub(f[side + "Leg"], f[side + "UpLeg"]),
                                  v_sub(f[side + "Foot"], f[side + "Leg"]))
        pre = range(max(0, peak_i - int(0.35 / dt)), peak_i)
        knee_wind = max(angle_between(v_sub(frames[k][side + "Leg"], frames[k][side + "UpLeg"]),
                                      v_sub(frames[k][side + "Foot"], frames[k][side + "Leg"])) for k in pre) if pre else knee_flex
        # the MOST-EXTENDED knee close to the peak-speed frame is the best proxy
        # for ball contact: wide windows catch approach strides instead.
        kf = lambda k: angle_between(v_sub(frames[k][side + "Leg"], frames[k][side + "UpLeg"]),
                                     v_sub(frames[k][side + "Foot"], frames[k][side + "Leg"]))
        w_lo = max(lo, peak_i - int(0.20 / dt))
        w_hi = min(hi, peak_i + int(0.10 / dt))
        ext_i = min(range(w_lo, max(w_lo + 1, w_hi)), key=kf)
        ext_fwd = [heading[ext_i][0], 0.0, heading[ext_i][1]]
        approach = median([math.hypot(hsm[0][k], hsm[1][k]) for k in range(max(0, lo - int(0.5 / dt)), lo)]) * scale
        out.append({
            "frame": peak_i,
            "foot": "left" if side == "Left" else "right",
            "peak_foot_speed_ms": round(v * scale, 2),
            "peak_foot_speed_ll_per_s": round(v / ll, 2),
            "backswing_s": round((peak_i - lo) * dt, 3),
            "follow_through_s": round((hi - peak_i) * dt, 3),
            "hip_flexion_at_peak_speed_deg": round(hip_flex, 1),
            "knee_flexion_at_peak_speed_deg": round(knee_flex, 1),
            "knee_flexion_windup_max_deg": round(knee_wind, 1),
            "knee_most_extended_deg": round(kf(ext_i), 1),
            "hip_at_most_extended_deg": round(pitch_deg(v_sub(frames[ext_i][side + "Leg"], frames[ext_i][side + "UpLeg"]), ext_fwd, DOWN), 1),
            "speed_at_most_extended_ms": round(spd[side][ext_i] * scale, 2),
            "approach_speed_ms": round(approach, 2),
        })
    return {"label": label, "kicks": out} if out else {"label": label, "kicks": []}


# ---------------------------------------------------------------- aggregation ------------

def agg_class(clips: list, cls: str) -> dict:
    sel = [c for c in clips if c and c["class"] == cls]
    if not sel:
        return {}
    keys = ["cadence_steps_per_min", "cadence_steps_per_s", "cycle_time_s", "stance_time_s",
            "swing_time_s", "duty_factor", "step_length_ll", "stride_length_ll", "step_width_ll",
            "pelvis_height_ll", "bob_ll", "toe_clearance_ll", "trunk_lean_deg", "trunk_twist_pp_deg",
            "pelvis_yaw_pp_deg", "arm_pitch_pp_deg", "speed_ms_approx", "speed_leg_lengths_per_s"]
    out = {"clips": [c["label"] for c in sel], "n_clips": len(sel)}
    for k in keys:
        vals = [c[k] for c in sel if c.get(k) is not None]
        if vals:
            out[k] = {"median": round(median(vals), 4), "min": round(min(vals), 4),
                      "max": round(max(vals), 4)}
    # mean curves
    for name in ("hip_flexion", "knee_flexion", "ankle_pitch", "toe_height", "arm_pitch"):
        got = [c["curves_mean"][name] for c in sel if name in c["curves_mean"]]
        if got:
            out["curves_" + name] = [round(mean(g[i] for g in got), 2) for i in range(CURVE_SAMPLES)]
    e_min = [c["elbow_flexion_deg_min_med_max"][1] for c in sel]
    out["elbow_flexion_med_deg"] = round(median(e_min), 1) if e_min else None
    return out


def load_game_data():
    with open(os.path.join(REPO, "data", "match.json")) as f:
        match = json.load(f)
    with open(os.path.join(REPO, "data", "anim_meta.json")) as f:
        anim = json.load(f)
    return match, anim


def build_calibration(gait_lib: dict, match: dict, anim: dict) -> dict:
    pl = match["procedural_locomotion"]
    loco = match["locomotion"]
    ll = GAME_LEG_LENGTH

    def band(v, tol):
        return [round(v - tol, 4), round(v + tol, 4)]

    rows = []

    def add(metric, game_val, game_src, cmu_val, cmu_src, ok_low, ok_high, note=""):
        rows.append({
            "metric": metric, "game": game_val, "game_source": game_src,
            "cmu": cmu_val, "cmu_source": cmu_src,
            "band": [round(ok_low, 4), round(ok_high, 4)],
            "verdict": "in_band" if ok_low <= game_val <= ok_high else "out_of_band",
            "note": note,
        })

    for cls, speed_key in (("walk", "walk"), ("jog", "jog"), ("run", "sprint")):
        g = gait_lib.get(cls, {})
        if not g:
            continue
        cy = g["cycle_time_s"]["median"]
        sw = g["swing_time_s"]["median"]
        clip_speed = g["speed_ms_approx"]["median"]
        anim_key = {"walk": "walk", "jog": "jog", "run": "sprint"}[cls]
        add(f"{cls}.cycle_time_s", anim[anim_key]["length"], f"anim_meta.{anim_key}.length",
            cy, f"CMU {cls} median (n={g['n_clips']})", band(cy, 0.25)[0], band(cy, 0.25)[1],
            "cycle length of the locomotion state vs measured human gait cycle at matched speed")
        if cls == "walk":
            add("walk.swing_time_s", pl["swing_time_slow"], "match.procedural_locomotion.swing_time_slow",
                sw, "CMU walk median", band(sw, 0.12)[0], band(sw, 0.12)[1])
        else:
            add(f"{cls}.swing_time_s", pl["swing_time_fast"], "match.procedural_locomotion.swing_time_fast",
                sw, f"CMU {cls} median", band(sw, 0.12)[0], band(sw, 0.12)[1])
        add(f"{cls}.speed_ms", loco[speed_key]["speed"], f"match.locomotion.{speed_key}.speed",
            clip_speed, f"CMU {cls} clip median (scaled, stature {ASSUMED_STATURE} m)",
            clip_speed - 1.2, clip_speed + 1.2, "informational: game speed choice vs CMU clip speeds")
        add(f"{cls}.step_length_ll", pl["stance_base"] + pl["stance_per_speed"] * loco[speed_key]["speed"]
            if False else min(pl["stance_base"] + pl["stance_per_speed"] * loco[speed_key]["speed"], 1.25),
            "match stance_base+stance_per_speed*speed (clamped 1.25)",
            g["step_length_ll"]["median"], f"CMU {cls} median",
            g["step_length_ll"]["min"] - 0.15, g["step_length_ll"]["max"] + 0.15)
        if cls == "run":
            sole = {k: g["toe_clearance_ll"][k] - 0.03 for k in ("median", "min", "max")}
            add("run.foot_clearance_sole_ll", pl["lift_fast"] / ll, "match.lift_fast / leg_length",
                sole["median"], "CMU run toe bone clearance - 0.03 LL sole offset",
                sole["min"] - 0.06, sole["max"] + 0.06,
                "game lift = max sole height of the swinging foot")
            add("run.bob_ll", pl["bob_max"] / ll, "match.bob_max / leg_length",
                g["bob_ll"]["median"], "CMU run median",
                g["bob_ll"]["min"] - 0.04, g["bob_ll"]["max"] + 0.04)
            add("run.arm_pitch_pp_rad", pl["arm_swing_amount"], "match.arm_swing_amount",
                math.radians(g["arm_pitch_pp_deg"]["median"] / 2), "CMU run arm pitch peak-to-peak / 2",
                math.radians(g["arm_pitch_pp_deg"]["min"] / 2) - 0.15, math.radians(g["arm_pitch_pp_deg"]["max"] / 2) + 0.15,
                "game value is rad amplitude of the arm swing (half of peak-to-peak)")
            add("run.elbow_flexion_rad", pl["elbow_run"], "match.elbow_run",
                math.radians(g["elbow_flexion_med_deg"] or 90.0), "CMU run elbow flexion median",
                math.radians(60), math.radians(120))
            add("run.pelvis_yaw_pp_rad", pl["twist_amount"], "match.twist_amount",
                math.radians(g["pelvis_yaw_pp_deg"]["median"] / 2), "CMU run pelvis yaw pp / 2",
                math.radians(g["pelvis_yaw_pp_deg"]["min"] / 2) - 0.08, math.radians(g["pelvis_yaw_pp_deg"]["max"] / 2) + 0.08,
                "game value is rad amplitude (half of peak-to-peak)")
    # walk clearance + lean
    w = gait_lib.get("walk", {})
    if w:
        sole_w = {k: w["toe_clearance_ll"][k] - 0.03 for k in ("median", "min", "max")}
        add("walk.foot_clearance_sole_ll", pl["lift_slow"] / ll, "match.lift_slow / leg_length",
            sole_w["median"], "CMU walk toe bone clearance - 0.03 LL sole offset",
            sole_w["min"] - 0.03, sole_w["max"] + 0.03,
            "game lift = max sole height of the swinging foot; raised 0.04 -> 0.07 m in this pass to match CMU")
    return {"generated": "2026-12-22", "rows": rows}


def emit_gait_blend(gait_lib: dict, sprint_ms: float) -> dict:
    """Compact runtime file for the in-game CMU curve blend (scripts/gait_reference.gd).

    Only what the runtime consumes: four human-baseline channels anchored at the
    measured walk/jog/run speeds, plus the game's sprint speed (for the arm-swing
    design ramp above the last measured anchor). Regenerate after re-running the
    extractor or whenever locomotion.sprint.speed changes in match.json:
        python3 cmu_gait_reference.py --blend-only
    """
    classes = []
    for cls in ("walk", "jog", "run"):
        d = gait_lib[cls]
        classes.append({
            "label": cls,
            "speed_ms": d["speed_ms_approx"]["median"],
            "pelvis_yaw_pp_deg": d["pelvis_yaw_pp_deg"]["median"],
            "arm_pitch_pp_deg": d["arm_pitch_pp_deg"]["median"],
            "elbow_flexion_deg": d["elbow_flexion_med_deg"],
            "trunk_lean_deg": d["trunk_lean_deg"]["median"],
        })
    out = {
        "meta": {
            "source": "derived from gait_library.json (CMU Graphics Lab Motion Capture Database)",
            "generated_by": "tools/mocap/cmu_gait_reference.py --blend-only",
            "sprint_speed_ms": round(sprint_ms, 3),
            "channels": {
                "pelvis_yaw_pp_deg": "pelvis yaw peak-to-peak over the gait cycle, deg",
                "arm_pitch_pp_deg": "forearm sagittal pitch peak-to-peak (opposite-arm drive), deg",
                "elbow_flexion_deg": "median elbow flexion, deg",
                "trunk_lean_deg": "median trunk (hips->head) pitch, forward positive, deg",
            },
        },
        "classes": classes,
    }
    with open(os.path.join(OUT_DIR, "gait_blend.json"), "w") as f:
        json.dump(out, f, indent=1)
    return out


def main():
    if "--blend-only" in sys.argv:
        # Regenerate gait_blend.json from the committed gait_library.json (no BVH
        # sources needed): the game-side contract is data-derived end to end.
        with open(os.path.join(OUT_DIR, "gait_library.json")) as f:
            committed = json.load(f)
        gait_lib = {c: committed[c] for c in ("walk", "jog", "run")}
        match, _ = load_game_data()
        out = emit_gait_blend(gait_lib, match["locomotion"]["sprint"]["speed"])
        print("wrote gait_blend.json from the committed gait_library.json:")
        for c in out["classes"]:
            print(f"  {c['label']:5s} speed {c['speed_ms']:.2f} m/s  pelvis_pp {c['pelvis_yaw_pp_deg']:5.1f} deg  "
                  f"arm_pp {c['arm_pitch_pp_deg']:5.1f} deg  elbow {c['elbow_flexion_deg']:5.1f} deg  "
                  f"lean {c['trunk_lean_deg']:5.1f} deg")
        print(f"  sprint_speed_ms {out['meta']['sprint_speed_ms']}")
        return
    os.makedirs(OUT_DIR, exist_ok=True)
    gait_clips = []
    for label in WALK_CLIPS + RUN_CLIPS:
        p = os.path.join(SOURCE, label)
        if not os.path.exists(p):
            print(f"!! missing {label}")
            continue
        try:
            r = analyze_gait(p, label)
            if r:
                gait_clips.append(r)
                print(f"{label:6s} {r['class']:5s} speed~{r['speed_ms_approx']:.2f} m/s "
                      f"cadence {r['cadence_steps_per_min']:5.1f}/min cycle {r['cycle_time_s']:.3f}s "
                      f"swing {r['swing_time_s']:.3f}s duty {r['duty_factor']:.2f} "
                      f"step {r['step_length_ll']}LL clr {r['toe_clearance_ll']}LL")
        except Exception as e:
            print(f"!! {label}: {e}")
    lib = {c: agg_class(gait_clips, c) for c in ("walk", "jog", "run")}
    gait_out = {
        "meta": {
            "source": "CMU Graphics Lab Motion Capture Database (BVH conversion by B. Hahne, 2010, cgspeed; mirror github.com/una-dinosauria/cmu-mocap)",
            "credit": "The data used in this project was obtained from mocap.cs.cmu.edu. The database was created with funding from NSF EIA-0196217.",
            "license": "Free for research and commercial use; raw data may not be redistributed. Only derived metrics live in this repo.",
            "scale_note": "Hahne BVH skeleton is a normalized MotionBuilder rig: rotations are real human motion, bone lengths are stylized. All lengths normalized by leg length (hip->ankle). Approx m/s speeds assume 1.75 m stature.",
            "clips": {c["label"]: c for c in gait_clips},
        },
        "walk": lib["walk"], "jog": lib["jog"], "run": lib["run"],
    }
    with open(os.path.join(OUT_DIR, "gait_library.json"), "w") as f:
        json.dump(gait_out, f, indent=1)
    print(f"\nwrote gait_library.json  walk={len(lib['walk'].get('clips', []))} "
          f"jog={len(lib['jog'].get('clips', []))} run={len(lib['run'].get('clips', []))} clips")

    # kicks
    kicks_out = {"meta": dict(gait_out["meta"]), "clips": []}
    for label in KICK_CLIPS:
        p = os.path.join(SOURCE, label)
        if not os.path.exists(p):
            continue
        try:
            r = analyze_kick(p, label)
            if r:
                kicks_out["clips"].append(r)
                for k in r["kicks"]:
                    print(f"{label}: {k['foot']} foot {k['peak_foot_speed_ms']:.1f} m/s "
                          f"backswing {k['backswing_s']:.2f}s knee_ext {k['knee_most_extended_deg']:.0f}deg "
                          f"(speed there {k['speed_at_most_extended_ms']:.1f} m/s, hip {k['hip_at_most_extended_deg']:.0f}deg)")
        except Exception as e:
            print(f"!! {label}: {e}")
    all_kicks = [k for c in kicks_out["clips"] for k in c["kicks"]]
    if all_kicks:
        kicks_out["summary"] = {
            "n_kicks": len(all_kicks),
            "peak_foot_speed_ms": {"median": round(median([k["peak_foot_speed_ms"] for k in all_kicks]), 2),
                                    "min": min(k["peak_foot_speed_ms"] for k in all_kicks),
                                    "max": max(k["peak_foot_speed_ms"] for k in all_kicks)},
            "backswing_s": {"median": round(median([k["backswing_s"] for k in all_kicks]), 3)},
            "follow_through_s": {"median": round(median([k["follow_through_s"] for k in all_kicks]), 3)},
            "knee_most_extended_deg": {"median": round(median([k["knee_most_extended_deg"] for k in all_kicks]), 1)},
            "speed_at_most_extended_ms": {"median": round(median([k["speed_at_most_extended_ms"] for k in all_kicks]), 2)},
            "hip_at_most_extended_deg": {"median": round(median([k["hip_at_most_extended_deg"] for k in all_kicks]), 1)},
            "knee_windup_max_deg": {"median": round(median([k["knee_flexion_windup_max_deg"] for k in all_kicks]), 1)},
        }
        print(f"kick summary: {kicks_out['summary']}")
    with open(os.path.join(OUT_DIR, "kick_reference.json"), "w") as f:
        json.dump(kicks_out, f, indent=1)

    # calibration vs game data
    match, anim = load_game_data()
    cal = build_calibration(lib, match, anim)
    with open(os.path.join(OUT_DIR, "calibration_report.json"), "w") as f:
        json.dump(cal, f, indent=1)
    emit_gait_blend(lib, match["locomotion"]["sprint"]["speed"])
    print("\n=== calibration (game vs CMU) ===")
    for r in cal["rows"]:
        mark = "OK " if r["verdict"] == "in_band" else "!! "
        cmu = r["cmu"]
        print(f"{mark}{r['metric']:28s} game={r['game']!s:8.8} cmu={cmu!s:8.8} band={r['band']}")
    print("\nDONE")


if __name__ == "__main__":
    main()
