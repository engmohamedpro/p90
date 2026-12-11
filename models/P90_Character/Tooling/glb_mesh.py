"""Tiny numpy toolkit to edit skinned meshes inside a GLB without Blender.

    mesh = GlbMesh(doc, bin_buffer, "shoes")      # first mesh node whose name contains "shoes"
    mesh.pos[:, 1] *= 0.9                         # edit numpy arrays ...
    mesh.commit(doc, bin_buffer)                  # ... and write them back

New data is appended to the BIN chunk (old accessors stay as harmless orphans), so
vertex and triangle counts may change freely. All arrays are copies: editing them never
touches the buffer until commit().
"""
import numpy as np

_DT = {5126: "<f4", 5123: "<u2", 5125: "<u4", 5121: "u1", 5120: "i1", 5122: "<i2"}
_N = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read_accessor(doc, buf, index):
    acc = doc["accessors"][index]
    view = doc["bufferViews"][acc["bufferView"]]
    dt = np.dtype(_DT[acc["componentType"]])
    n = _N[acc["type"]]
    off = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = view.get("byteStride") or n * dt.itemsize
    raw = np.frombuffer(buf, dtype=np.uint8, count=acc["count"] * stride, offset=off)
    out = raw.reshape(acc["count"], stride)[:, : n * dt.itemsize].copy().view(dt).reshape(acc["count"], n)
    return out


def append_accessor(doc, buf, arr, component, kind, target=None, bounds=False):
    data = np.ascontiguousarray(np.asarray(arr).astype(_DT[component])).tobytes()
    buf.extend(b"\x00" * ((-len(buf)) % 4))
    view = {"buffer": 0, "byteOffset": len(buf), "byteLength": len(data)}
    if target:
        view["target"] = target
    buf.extend(data)
    doc["bufferViews"].append(view)
    acc = {"bufferView": len(doc["bufferViews"]) - 1, "componentType": component, "count": len(arr), "type": kind}
    if bounds:
        acc["min"] = [float(v) for v in np.asarray(arr).min(0)]
        acc["max"] = [float(v) for v in np.asarray(arr).max(0)]
    doc["accessors"].append(acc)
    return len(doc["accessors"]) - 1


class GlbMesh:
    def __init__(self, doc, buf, name_part):
        self.node = next(n for n in doc["nodes"] if "mesh" in n and name_part in n.get("name", ""))
        self.prim = doc["meshes"][self.node["mesh"]]["primitives"][0]
        a = self.prim["attributes"]
        self.pos = read_accessor(doc, buf, a["POSITION"]).astype(np.float32)
        self.nrm = read_accessor(doc, buf, a["NORMAL"]).astype(np.float32)
        self.uv = read_accessor(doc, buf, a["TEXCOORD_0"]).astype(np.float32)
        self.joints = read_accessor(doc, buf, a["JOINTS_0"]).astype(np.int64)
        self.weights = read_accessor(doc, buf, a["WEIGHTS_0"]).astype(np.float32)
        self.idx = read_accessor(doc, buf, self.prim["indices"]).astype(np.int64).reshape(-1, 3)
        self.uv2 = None      # (N,2) pattern coordinates
        self.color = None    # (N,4) per-vertex garment flags
        self.skin_joints = doc["skins"][self.node["skin"]]["joints"]
        self.joint_names = [doc["nodes"][j]["name"] for j in self.skin_joints]

    def joint_weight(self, names):
        """Per-vertex total weight on the joints whose (original) name is in `names`."""
        slots = {i for i, n in enumerate(self.joint_names) if n in names}
        mask = np.isin(self.joints, list(slots))
        return (self.weights * mask).sum(1)

    def drop_triangles(self, keep):
        self.idx = self.idx[keep]
        used = np.unique(self.idx)
        remap = -np.ones(len(self.pos), dtype=np.int64)
        remap[used] = np.arange(len(used))
        for name in ("pos", "nrm", "uv", "joints", "weights", "uv2", "color"):
            arr = getattr(self, name)
            if arr is not None:
                setattr(self, name, arr[used])
        self.idx = remap[self.idx]

    def append(self, pos, nrm, uv, joints, weights, tris, uv2=None, color=None):
        base = len(self.pos)
        self.pos = np.vstack([self.pos, pos]).astype(np.float32)
        self.nrm = np.vstack([self.nrm, nrm]).astype(np.float32)
        self.uv = np.vstack([self.uv, uv]).astype(np.float32)
        self.joints = np.vstack([self.joints, joints])
        self.weights = np.vstack([self.weights, weights]).astype(np.float32)
        if self.uv2 is not None:
            self.uv2 = np.vstack([self.uv2, uv2 if uv2 is not None else np.zeros((len(pos), 2))]).astype(np.float32)
        if self.color is not None:
            self.color = np.vstack([self.color, color if color is not None else np.zeros((len(pos), 4))]).astype(np.float32)
        self.idx = np.vstack([self.idx, np.asarray(tris) + base])

    def commit(self, doc, buf):
        a = self.prim["attributes"]
        w = self.weights / np.maximum(self.weights.sum(1, keepdims=True), 1e-6)
        a["POSITION"] = append_accessor(doc, buf, self.pos, 5126, "VEC3", 34962, bounds=True)
        a["NORMAL"] = append_accessor(doc, buf, self.nrm, 5126, "VEC3", 34962)
        a["TEXCOORD_0"] = append_accessor(doc, buf, self.uv, 5126, "VEC2", 34962)
        a["JOINTS_0"] = append_accessor(doc, buf, self.joints, 5123, "VEC4", 34962)
        a["WEIGHTS_0"] = append_accessor(doc, buf, w, 5126, "VEC4", 34962)
        if self.uv2 is not None:
            a["TEXCOORD_1"] = append_accessor(doc, buf, self.uv2, 5126, "VEC2", 34962)
        if self.color is not None:
            a["COLOR_0"] = append_accessor(doc, buf, self.color, 5126, "VEC4", 34962)
        self.prim["indices"] = append_accessor(doc, buf, self.idx.reshape(-1), 5125, "SCALAR", 34963)


def joint_positions(doc, buf):
    """Bind-pose world position of every joint of skin 0, keyed by (original) node name."""
    skin = doc["skins"][0]
    ibm = read_accessor(doc, buf, skin["inverseBindMatrices"])
    out = {}
    for i, joint in enumerate(skin["joints"]):
        m = ibm[i].reshape(4, 4).T          # glTF matrices are column-major
        out[doc["nodes"][joint]["name"]] = np.linalg.inv(m)[:3, 3]
    return out
