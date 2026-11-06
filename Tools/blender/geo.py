"""numpy でメッシュを組み立てる小さな道具箱.

木や岩を何百本も並べて 1 つのメッシュにまとめるとき, Blender の bmesh で
1 本ずつ作ると遅い. そこで形を numpy の配列(頂点・三角形・UV・法線)で持ち,
最後に一度だけ Blender のメッシュにする.

この中の座標はすべてゲーム(RealityKit)と同じ「Y が上, 前が -Z」.
Blender に渡すときに (x, y, z) → (x, -z, y) と並べ替える.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

import bpy  # noqa: F401
import numpy as np


@dataclass
class Part:
    """1 つの部品. 頂点ごとに位置・法線・UV を持つ(三角形は頂点番号の 3 つ組)."""

    v: np.ndarray   # (n, 3)
    t: np.ndarray   # (m, 3) int
    n: np.ndarray   # (n, 3)
    uv: np.ndarray  # (n, 2)

    def copy(self) -> "Part":
        return Part(self.v.copy(), self.t.copy(), self.n.copy(), self.uv.copy())


def merge(parts: list[Part]) -> Part:
    vs, ts, ns, uvs = [], [], [], []
    offset = 0
    for p in parts:
        vs.append(p.v)
        ts.append(p.t + offset)
        ns.append(p.n)
        uvs.append(p.uv)
        offset += len(p.v)
    if not parts:
        return Part(np.zeros((0, 3)), np.zeros((0, 3), int), np.zeros((0, 3)), np.zeros((0, 2)))
    return Part(np.concatenate(vs), np.concatenate(ts), np.concatenate(ns), np.concatenate(uvs))


def normalize(a: np.ndarray) -> np.ndarray:
    length = np.linalg.norm(a, axis=-1, keepdims=True)
    return a / np.maximum(length, 1e-9)


def vertex_normals(v: np.ndarray, t: np.ndarray) -> np.ndarray:
    """面の向きを頂点ごとに平均した, なめらかな法線."""
    a, b, c = v[t[:, 0]], v[t[:, 1]], v[t[:, 2]]
    fn = np.cross(b - a, c - a)
    n = np.zeros_like(v)
    for k in range(3):
        np.add.at(n, t[:, k], fn)
    return normalize(n)


# ---------------------------------------------------------------------------
# 基本の形
# ---------------------------------------------------------------------------


def icosphere(subdiv: int = 1) -> tuple[np.ndarray, np.ndarray]:
    """正二十面体を分割した球(半径 1). 木の葉のかたまりや岩の元."""
    p = (1 + math.sqrt(5)) / 2
    verts = [(-1, p, 0), (1, p, 0), (-1, -p, 0), (1, -p, 0), (0, -1, p), (0, 1, p),
             (0, -1, -p), (0, 1, -p), (p, 0, -1), (p, 0, 1), (-p, 0, -1), (-p, 0, 1)]
    faces = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4),
             (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8),
             (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    verts = [np.array(v, float) / np.linalg.norm(v) for v in verts]
    for _ in range(subdiv):
        cache = {}
        new_faces = []

        def mid(i, j):
            key = (min(i, j), max(i, j))
            if key not in cache:
                m = verts[i] + verts[j]
                verts.append(m / np.linalg.norm(m))
                cache[key] = len(verts) - 1
            return cache[key]

        for a, b, c in faces:
            ab, bc, ca = mid(a, b), mid(b, c), mid(c, a)
            new_faces += [(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)]
        faces = new_faces
    return np.array(verts), np.array(faces, int)


def cylinder(segments: int, rings: int, r0: float, r1: float, height: float,
             cap_top: bool = False) -> tuple[np.ndarray, np.ndarray]:
    """下が半径 r0, 上が r1 の筒(幹・円すい). 底は開いたまま(地面に埋まるので)."""
    verts = []
    for j in range(rings + 1):
        f = j / rings
        r = r0 + (r1 - r0) * f
        for i in range(segments):
            a = 2 * math.pi * i / segments
            verts.append((math.cos(a) * r, f * height, math.sin(a) * r))
    faces = []
    for j in range(rings):
        for i in range(segments):
            a = j * segments + i
            b = j * segments + (i + 1) % segments
            c = a + segments
            d = b + segments
            faces += [(a, c, b), (b, c, d)]
    if cap_top:
        top = len(verts)
        verts.append((0.0, height, 0.0))
        base = rings * segments
        for i in range(segments):
            faces.append((base + i, top, base + (i + 1) % segments))
    return np.array(verts, float), np.array(faces, int)


def grid(nx: int, nz: int) -> np.ndarray:
    """nx × nz 個の頂点を並べた格子の三角形(頂点番号は z が行, x が列)."""
    idx = np.arange(nx * nz).reshape(nz, nx)
    a = idx[:-1, :-1].ravel()
    b = idx[:-1, 1:].ravel()
    c = idx[1:, :-1].ravel()
    d = idx[1:, 1:].ravel()
    # 上から見て反時計回り(+Y 向きの法線)になる順番.
    return np.concatenate([np.stack([a, c, b], 1), np.stack([b, c, d], 1)])


# ---------------------------------------------------------------------------
# 変形
# ---------------------------------------------------------------------------


def rot_y(angle: float) -> np.ndarray:
    c, s = math.cos(angle), math.sin(angle)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rot_x(angle: float) -> np.ndarray:
    c, s = math.cos(angle), math.sin(angle)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def rot_z(angle: float) -> np.ndarray:
    c, s = math.cos(angle), math.sin(angle)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def transformed(p: Part, matrix: np.ndarray, offset, scale=1.0) -> Part:
    """回転(3×3)・拡大・平行移動した部品を返す. 法線は回転だけ受ける."""
    s = np.broadcast_to(np.asarray(scale, float), (3,))
    v = (p.v * s) @ matrix.T + np.asarray(offset, float)
    n = normalize((p.n / s) @ matrix.T)
    return Part(v, p.t.copy(), n, p.uv.copy())


# ---------------------------------------------------------------------------
# Blender へ
# ---------------------------------------------------------------------------


def to_blender_mesh(name: str, part: Part, materials: list | None = None,
                    material_index: np.ndarray | None = None) -> bpy.types.Object:
    """Part を Blender のオブジェクトにする(ゲーム座標 → Blender 座標に並べ替え)."""
    v = np.stack([part.v[:, 0], -part.v[:, 2], part.v[:, 1]], 1)
    n = np.stack([part.n[:, 0], -part.n[:, 2], part.n[:, 1]], 1)
    me = bpy.data.meshes.new(name)
    me.vertices.add(len(v))
    me.vertices.foreach_set("co", v.astype(np.float32).ravel())
    tri = part.t.astype(np.int32)
    me.loops.add(len(tri) * 3)
    me.loops.foreach_set("vertex_index", tri.ravel())
    me.polygons.add(len(tri))
    me.polygons.foreach_set("loop_start", np.arange(0, len(tri) * 3, 3, dtype=np.int32))
    if material_index is not None:
        me.polygons.foreach_set("material_index", material_index.astype(np.int32))
    me.update(calc_edges=True)
    me.validate(clean_customdata=False)
    uv_layer = me.uv_layers.new(name="UVMap")
    uv_layer.data.foreach_set("uv", part.uv[tri.ravel()].astype(np.float32).ravel())
    me.shade_smooth()
    me.normals_split_custom_set_from_vertices([tuple(x) for x in n.astype(float)])
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    for m in materials or []:
        me.materials.append(m)
    return obj
