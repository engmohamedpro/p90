#!/usr/bin/env python3
"""Shared library for the CMU -> P90 BVH retarget bake.

Quaternion / matrix math, GLB reading and writing, the P90 target skeleton
model, BVH forward kinematics (with the Euler-order jerk test) and the
retarget math (world-rotation transfer + bind delta + swing correction).

Used by cmu_retarget.py; see documentation/cm_mocap_bake_2026-12-22.md.
"""
from __future__ import annotations

import json
import math
import struct
import sys

import numpy as np

# Reuse the proven BVH parser from the earlier calibration pass.
sys.path.insert(0, __file__.rsplit("/", 1)[0])
from cmu_gait_reference import parse_bvh, flatten_channels  # noqa: E402


# ------------------------------------------------------------------ math ---------------

def quat_to_mat(q: np.ndarray) -> np.ndarray:
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w)
    x, y, z, w = x / n, y / n, z / n, w / n
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ])


def mat_to_quat(m: np.ndarray) -> np.ndarray:
    t = m[0, 0] + m[1, 1] + m[2, 2]
    if t > 0:
        s = math.sqrt(t + 1.0) * 2
        w = 0.25 * s
        x = (m[2, 1] - m[1, 2]) / s
        y = (m[0, 2] - m[2, 0]) / s
        z = (m[1, 0] - m[0, 1]) / s
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = math.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        w = (m[2, 1] - m[1, 2]) / s
        x = 0.25 * s
        y = (m[0, 1] + m[1, 0]) / s
        z = (m[0, 2] + m[2, 0]) / s
    elif m[1, 1] > m[2, 2]:
        s = math.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        w = (m[0, 2] - m[2, 0]) / s
        x = (m[0, 1] + m[1, 0]) / s
        y = 0.25 * s
        z = (m[1, 2] + m[2, 1]) / s
    else:
        s = math.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
        w = (m[1, 0] - m[0, 1]) / s
        x = (m[0, 2] + m[2, 0]) / s
        y = (m[1, 2] + m[2, 1]) / s
        z = 0.25 * s
    q = np.array([x, y, z, w])
    return q / np.linalg.norm(q)


def quat_mul(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    """Hamilton product, q = (x, y, z, w)."""
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    ])


def quat_rotate(q: np.ndarray, v) -> np.ndarray:
    v = np.asarray(v, dtype=float)
    return quat_to_mat(q) @ v


def swing_between(v_from: np.ndarray, v_to: np.ndarray) -> np.ndarray:
    """Quaternion rotating unit vector v_from onto v_to (shortest arc)."""
    v_from = v_from / np.linalg.norm(v_from)
    v_to = v_to / np.linalg.norm(v_to)
    d = float(np.dot(v_from, v_to))
    if d > 1.0 - 1e-12:
        return np.array([0.0, 0.0, 0.0, 1.0])
    if d < -1.0 + 1e-12:
        # opposite: any axis perpendicular to v_from
        axis = np.array([1.0, 0.0, 0.0])
        if abs(v_from[0]) > 0.9:
            axis = np.array([0.0, 1.0, 0.0])
        axis = axis - v_from * np.dot(axis, v_from)
        axis /= np.linalg.norm(axis)
        return np.array([axis[0], axis[1], axis[2], 0.0])
    c = np.cross(v_from, v_to)
    q = np.array([c[0], c[1], c[2], 1.0 + d])
    return q / np.linalg.norm(q)


def mat_inv(m: np.ndarray) -> np.ndarray:
    return m.T


# ------------------------------------------------------------------ GLB IO -------------

def load_glb(path: str):
    with open(path, "rb") as f:
        data = f.read()
    assert data[:4] == b"glTF", "not a GLB"
    json_len = struct.unpack_from("<I", data, 12)[0]
    assert data[16:20] == b"JSON"
    g = json.loads(data[20:20 + json_len])
    # BIN chunk header sits at 20+json_len (length+type); DATA starts 8 bytes
    # after the JSON chunk starts, i.e. at 28+json_len
    bin_len = struct.unpack_from("<I", data, 20 + json_len)[0]
    bin_start = 28 + json_len
    bin_data = bytearray(data[bin_start:bin_start + bin_len])
    return g, bin_data


def save_glb(path: str, g: dict, bin_data: bytearray) -> None:
    g["buffers"][0]["byteLength"] = len(bin_data)
    js = json.dumps(g, separators=(",", ":")).encode()
    js += b" " * ((4 - len(js) % 4) % 4)
    bin_data = bytes(bin_data)
    bin_padded = bin_data + b"\x00" * ((4 - len(bin_data) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(bin_padded)
    with open(path, "wb") as f:
        f.write(b"glTF" + struct.pack("<II", 2, total))
        f.write(struct.pack("<I", len(js)) + b"JSON" + js)
        f.write(struct.pack("<I", len(bin_padded)) + b"BIN\x00" + bin_padded)


# ---------------------------------------------------------- P90 target skeleton -------

class TargetSkeleton:
    """Node-graph skeleton model of the P90 character GLB (rest TRS only)."""

    MAPPED = [
        # target node name, CMU BVH joint name
        ("Bip01 Pelvis", "Hips"),
        ("Bip01 Spine", "LowerBack"),
        ("Bip01 Spine1", "Spine"),
        ("Bip01 Spine2", "Spine1"),
        ("Bip01 Neck", "Neck"),
        ("Bip01 Head", "Head"),
        ("Bip01 L Clavicle", "LeftShoulder"),
        ("Bip01 L UpperArm", "LeftArm"),
        ("Bip01 L Forearm", "LeftForeArm"),
        ("Bip01 L Hand", "LeftHand"),
        ("Bip01 L Thigh", "LeftUpLeg"),
        ("Bip01 L Calf", "LeftLeg"),
        ("Bip01 L Foot", "LeftFoot"),
        ("Bip01 L Toe0", "LeftToeBase"),
        ("Bip01 R Clavicle", "RightShoulder"),
        ("Bip01 R UpperArm", "RightArm"),
        ("Bip01 R Forearm", "RightForeArm"),
        ("Bip01 R Hand", "RightHand"),
        ("Bip01 R Thigh", "RightUpLeg"),
        ("Bip01 R Calf", "RightLeg"),
        ("Bip01 R Foot", "RightFoot"),
        ("Bip01 R Toe0", "RightToeBase"),
    ]

    # continuation child per animated joint: whose local offset defines the
    # bone direction (used by the swing correction)
    CHILD = {
        "Bip01 Pelvis": "Bip01 Spine",
        "Bip01 Spine": "Bip01 Spine1",
        "Bip01 Spine1": "Bip01 Spine2",
        "Bip01 Spine2": "Bip01 Neck",
        "Bip01 Neck": "Bip01 Head",
        "Bip01 L Clavicle": "Bip01 L UpperArm",
        "Bip01 L UpperArm": "Bip01 L Forearm",
        "Bip01 L Forearm": "Bip01 L Hand",
        "Bip01 L Thigh": "Bip01 L Calf",
        "Bip01 L Calf": "Bip01 L Foot",
        "Bip01 L Foot": "Bip01 L Toe0",
        "Bip01 R Clavicle": "Bip01 R UpperArm",
        "Bip01 R UpperArm": "Bip01 R Forearm",
        "Bip01 R Forearm": "Bip01 R Hand",
        "Bip01 R Thigh": "Bip01 R Calf",
        "Bip01 R Calf": "Bip01 R Foot",
        "Bip01 R Foot": "Bip01 R Toe0",
    }

    # joints that get the swing (exact bone direction) correction; end
    # effectors and clavicles keep pure bind-delta transfer instead
    SWING = {
        "Bip01 Pelvis", "Bip01 Spine", "Bip01 Spine1", "Bip01 Spine2", "Bip01 Neck",
        "Bip01 L UpperArm", "Bip01 L Forearm",
        "Bip01 R UpperArm", "Bip01 R Forearm",
        "Bip01 L Thigh", "Bip01 L Calf", "Bip01 L Foot",
        "Bip01 R Thigh", "Bip01 R Calf", "Bip01 R Foot",
    }

    # source anchor joint for the bone direction of each swing joint
    # (first non-zero-offset descendant in the source rig)
    SRC_ANCHOR = {
        "Bip01 Pelvis": "Spine",
        "Bip01 Spine": "Spine1",
        "Bip01 Spine1": "Spine1",   # from Spine(s): pos(Spine1)-pos(Spine)
        "Bip01 Spine2": "Neck1",    # Neck(s) is a zero-offset helper
        "Bip01 Neck": "Head",
        "Bip01 L UpperArm": "LeftForeArm",
        "Bip01 L Forearm": "LeftHand",
        "Bip01 R UpperArm": "RightForeArm",
        "Bip01 R Forearm": "RightHand",
        "Bip01 L Thigh": "LeftLeg",
        "Bip01 L Calf": "LeftFoot",
        "Bip01 L Foot": "LeftToeBase",
        "Bip01 R Thigh": "RightLeg",
        "Bip01 R Calf": "RightFoot",
        "Bip01 R Foot": "RightToeBase",
    }

    def __init__(self, glb_json: dict):
        g = glb_json
        self.g = g
        self.nodes = g["nodes"]
        self.idx_by_name = {n.get("name"): i for i, n in enumerate(g["nodes"])}
        # parents + children
        self.parent: dict[int, int] = {}
        self.children: dict[int, list] = {}
        for i, n in enumerate(g["nodes"]):
            for c in n.get("children", []):
                self.parent[c] = i
                self.children.setdefault(i, []).append(c)
        # rest local TRS
        self.rest_t, self.rest_r = {}, {}
        for i, n in enumerate(g["nodes"]):
            self.rest_t[i] = np.array(n.get("translation", [0, 0, 0]), dtype=float)
            q = np.array(n.get("rotation", [0, 0, 0, 1]), dtype=float)
            self.rest_r[i] = q / np.linalg.norm(q)
        # rest world transforms
        self.w_rest_pos: dict[int, np.ndarray] = {}
        self.w_rest_rot: dict[int, np.ndarray] = {}
        for i in range(len(g["nodes"])):
            self._fk_rest(i)
        # bone local directions for swing joints
        self.bone_dir: dict[str, np.ndarray] = {}
        for name, child in self.CHILD.items():
            t = self.rest_t[self.idx_by_name[child]]
            n = np.linalg.norm(t)
            assert n > 1e-9, f"zero-length child offset for {name}"
            self.bone_dir[name] = t / n
        # mapped node indices
        self.tgt_idx = {t: self.idx_by_name[t] for t, _ in self.MAPPED}
        self.src_of = {t: s for t, s in self.MAPPED}

    def _fk_rest(self, i: int):
        if i in self.w_rest_pos:
            return
        p = self.parent.get(i)
        if p is None:
            self.w_rest_pos[i] = self.rest_t[i].copy()
            self.w_rest_rot[i] = self.rest_r[i].copy()
            return
        self._fk_rest(p)
        pp, pr = self.w_rest_pos[p], self.w_rest_rot[p]
        self.w_rest_pos[i] = pp + quat_rotate(pr, self.rest_t[i])
        self.w_rest_rot[i] = quat_mul(pr, self.rest_r[i])

    def rest_basis(self):
        """(left, forward, up) world unit vectors at rest, pose-invariant."""
        pelvis = self.idx_by_name["Bip01 Pelvis"]
        head = self.idx_by_name["Bip01 Head"]
        ank_l = self.idx_by_name["Bip01 L Foot"]
        ank_r = self.idx_by_name["Bip01 R Foot"]
        toe_l = self.idx_by_name["Bip01 L Toe0"]
        toe_r = self.idx_by_name["Bip01 R Toe0"]
        up = self.w_rest_pos[head] - self.w_rest_pos[pelvis]
        fwd = (self.w_rest_pos[toe_l] + self.w_rest_pos[toe_r]) / 2 \
            - (self.w_rest_pos[ank_l] + self.w_rest_pos[ank_r]) / 2
        up /= np.linalg.norm(up)
        fwd -= up * np.dot(up, fwd)          # project to horizontal
        fwd /= np.linalg.norm(fwd)
        left = np.cross(up, fwd)
        return left, fwd, up

    def leg_length(self) -> float:
        hip = self.w_rest_pos[self.idx_by_name["Bip01 L Thigh"]]
        ankle = self.w_rest_pos[self.idx_by_name["Bip01 L Foot"]]
        return float(np.linalg.norm(ankle - hip))

    def ground_y(self) -> float:
        """Lowest rest foot/toe world Y (the character's ground plane)."""
        ys = [self.w_rest_pos[self.idx_by_name[n]][1]
              for n in ("Bip01 L Foot", "Bip01 R Foot", "Bip01 L Toe0", "Bip01 R Toe0")]
        return float(min(ys))

    def fk_pose(self, local_rot: dict, pelvis_world_pos: np.ndarray):
        """FK with animated LOCAL quats (target joint name -> local rotation
        relative to its glTF parent node) plus an explicit pelvis world
        position. MAPPED order is topologically valid (parents first)."""
        pos, rot = {}, {}
        pel = "Bip01 Pelvis"
        for name in [pel] + [t for t in self.tgt_idx if t != pel]:
            i = self.tgt_idx[name]
            p = self.parent.get(i)
            if name == pel:
                pos[i] = np.asarray(pelvis_world_pos, dtype=float)
            else:
                pos[i] = pos[p] + quat_rotate(rot[p], self.rest_t[i])
            if p is None:
                pr = np.array([0.0, 0.0, 0.0, 1.0])
            elif p in self.tgt_idx.values():
                pr = rot[p]
            else:
                pr = self.w_rest_rot[p]
            rot[i] = quat_mul(pr, local_rot[name])
        return pos, rot


# ------------------------------------------------------------ BVH source ------------

class BvhClip:
    """Parsed BVH + per-frame world rotations/positions, jerk-verified."""

    def __init__(self, path: str):
        self.root, self.frames, self.frame_time, self.rows = parse_bvh(path)
        self.order = flatten_channels(self.root)
        self.chan_count = sum(len(j.channels) for j in self.order)
        best = None
        for rev in (False, True):
            try:
                fk = self._fk(rev)
            except AssertionError:
                continue
            score = self._jerk(fk)
            if best is None or score < best[0]:
                best = (score, fk, rev)
        assert best is not None, f"FK failed for {path}"
        self.fk = best[1]                 # list of {name: (R 3x3, p vec3)}
        self.reversed_order = best[2]

    def _local_rot(self, joint, row, col, rev):
        m = np.eye(3)
        for k, c in enumerate(joint.channels):
            if c.endswith("rotation"):
                vals = row[col + k]
                ax = c[0]
                a = math.radians(vals)
                ca, sa = math.cos(a), math.sin(a)
                if ax == "X":
                    rm = np.array([[1, 0, 0], [0, ca, -sa], [0, sa, ca]])
                elif ax == "Y":
                    rm = np.array([[ca, 0, sa], [0, 1, 0], [-sa, 0, ca]])
                else:
                    rm = np.array([[ca, -sa, 0], [sa, ca, 0], [0, 0, 1]])
                m = rm @ m if not rev else m @ rm
        return m

    def _fk(self, rev):
        out = []
        for fi in range(len(self.rows)):
            row = self.rows[fi]
            assert len(row) == self.chan_count
            col = 0
            wrot, wpos = {}, {}
            for j in self.order:
                nch = len(j.channels)
                r = self._local_rot(j, row, col, rev)
                col += nch
                if j.parent is None:
                    # root: positions from the named position channels
                    vals = {c: v for c, v in zip(j.channels, row[col - nch:col])}
                    p = np.array([vals.get("Xposition", 0.0),
                                  vals.get("Yposition", 0.0),
                                  vals.get("Zposition", 0.0)])
                    wpos[j.name] = p
                    wrot[j.name] = r
                else:
                    pr, pp = wrot[j.parent.name], wpos[j.parent.name]
                    wpos[j.name] = pp + pr @ np.array(j.offset)
                    wrot[j.name] = pr @ r if r is not None else pr
            out.append({"rot": wrot, "pos": wpos})
        return out

    @staticmethod
    def _jerk(fk):
        score = 0.0
        keys = ["LeftLeg", "LeftArm", "Head", "LeftFoot"]
        step = max(1, len(fk) // 300)
        sample = fk[1::step]
        for k in keys:
            if k not in sample[0]["pos"]:
                continue
            xs = [f["pos"][k][0] for f in sample]
            ys = [f["pos"][k][1] for f in sample]
            for arr in (xs, ys):
                for i in range(2, len(arr)):
                    d2 = arr[i] - 2 * arr[i - 1] + arr[i - 2]
                    score += d2 * d2
        return score

    def rest_pose(self):
        """Offset-only rest (identity rotations): the BVH bind pose."""
        wpos = {}
        for j in self.order:
            if j.parent is None:
                wpos[j.name] = np.array(j.offset, dtype=float)
            else:
                wpos[j.name] = wpos[j.parent.name] + np.array(j.offset, dtype=float)
        return wpos

    def leg_length(self) -> float:
        p = self.rest_pose()
        return float(np.linalg.norm(p["LeftFoot"] - p["LeftUpLeg"]))
