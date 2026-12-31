"""Small GLB / skeleton helpers shared by the mocap tools (numpy only)."""
import json
import struct

import numpy as np

_COMP = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read_glb(path):
    data = open(path, "rb").read()
    chunks, pos = [], 12
    while pos < len(data):
        clen = struct.unpack("<I", data[pos:pos + 4])[0]
        chunks.append([data[pos + 4:pos + 8], bytearray(data[pos + 8:pos + 8 + clen])])
        pos += 8 + clen + (4 - clen % 4) % 4
    return json.loads(chunks[0][1].decode()), chunks


def write_glb(path, doc, chunks):
    j = json.dumps(doc, separators=(",", ":")).encode()
    j += b" " * ((4 - len(j) % 4) % 4)
    out = bytearray(b"glTF" + struct.pack("<II", 2, 0))
    out += struct.pack("<I", len(j)) + b"JSON" + j
    for ctype, cdata in chunks[1:]:
        out += struct.pack("<I", len(cdata)) + ctype + cdata + b"\x00" * ((4 - len(cdata) % 4) % 4)
    struct.pack_into("<I", out, 8, len(out))
    open(path, "wb").write(out)


def read_accessor(doc, buf, index):
    a = doc["accessors"][index]
    bv = doc["bufferViews"][a["bufferView"]]
    n, comp = a["count"], _NCOMP[a["type"]]
    dt = np.dtype(_COMP[a["componentType"]])
    stride = bv.get("byteStride")
    off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    if stride and stride != dt.itemsize * comp:
        raw = np.frombuffer(buf, np.uint8, count=n * stride, offset=off).reshape(n, stride)[:, :dt.itemsize * comp]
        arr = np.ascontiguousarray(raw).view(dt).reshape(n, comp)
    else:
        arr = np.frombuffer(buf, dt, count=n * comp, offset=off).reshape(n, comp)
    return arr.astype(np.float64) if dt == np.float32 else arr


def quat_to_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def mat_to_quat(m):
    t = m[0, 0] + m[1, 1] + m[2, 2]
    if t > 0:
        s = np.sqrt(t + 1.0) * 2
        q = [(m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s, 0.25 * s]
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = np.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        q = [0.25 * s, (m[0, 1] + m[1, 0]) / s, (m[0, 2] + m[2, 0]) / s, (m[2, 1] - m[1, 2]) / s]
    elif m[1, 1] > m[2, 2]:
        s = np.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        q = [(m[0, 1] + m[1, 0]) / s, 0.25 * s, (m[1, 2] + m[2, 1]) / s, (m[0, 2] - m[2, 0]) / s]
    else:
        s = np.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
        q = [(m[0, 2] + m[2, 0]) / s, (m[1, 2] + m[2, 1]) / s, 0.25 * s, (m[1, 0] - m[0, 1]) / s]
    q = np.array(q)
    q /= np.linalg.norm(q)
    return q if q[3] >= 0 else -q


def local_matrix(node, rot=None, pos=None):
    m = np.eye(4)
    m[:3, :3] = quat_to_mat(rot if rot is not None else node.get("rotation", [0, 0, 0, 1]))
    sc = node.get("scale")
    if sc:
        m[:3, :3] = m[:3, :3] @ np.diag(sc)
    m[:3, 3] = pos if pos is not None else node.get("translation", [0, 0, 0])
    return m


def parents_of(nodes):
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
    return parent


def _order(nodes, parent):
    seen, order = set(), []

    def visit(i):
        if i in seen:
            return
        if i in parent:
            visit(parent[i])
        seen.add(i)
        order.append(i)
    for i in range(len(nodes)):
        visit(i)
    return order


def fk_pose(nodes, parent, rots, poss):
    g = {}
    for i in _order(nodes, parent):
        m = local_matrix(nodes[i], rots.get(i), poss.get(i))
        g[i] = (g[parent[i]] @ m) if i in parent else m
    return g


def fk_rest(nodes):
    parent = parents_of(nodes)
    return fk_pose(nodes, parent, {}, {}), parent
