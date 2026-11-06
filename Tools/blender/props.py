"""木・岩・茂み・雲の塔などの小物と, その色見本(アトラス)画像.

## 色の付け方
小物はすべて 1 枚の小さな色見本画像(8×8 マス)を共有する. 各頂点の UV で
「どのマスか」と「マスの中の上下(暗い〜明るい)」を選ぶ. 葉のかたまりは
下ほど暗いところを指すので, 根元に影がたまったような柔らかい陰影になる.
1 枚の画像を共有するので, 区画内の小物を 1 つのメッシュ(= 1 回の描画)に
まとめられる.

## ふわっとした葉
葉のかたまりの法線は「木の中心から外向き」にそろえる. 球をいくつも重ねても
継ぎ目の陰影が出ず, 一つの丸いかたまりとして光が当たる(アニメ調の木の定番).
"""

from __future__ import annotations

import math

import bpy  # noqa: F401
import numpy as np

import common
import geo
from geo import Part

ATLAS_CELLS = 8

# (名前, sRGB の色). 並び順がマスの番号になる.
SWATCHES = [
    ("trunk", (0.52, 0.38, 0.28)),
    ("sakura", (0.97, 0.70, 0.80)),
    ("sakura_light", (1.0, 0.84, 0.90)),
    ("leaf", (0.36, 0.62, 0.24)),
    ("leaf_light", (0.52, 0.75, 0.30)),
    ("pine", (0.18, 0.40, 0.26)),
    ("pine_snow", (0.86, 0.90, 0.95)),
    ("palm", (0.34, 0.62, 0.26)),
    ("palm_trunk", (0.62, 0.50, 0.36)),
    ("acacia", (0.48, 0.52, 0.22)),
    ("acacia_gold", (0.78, 0.60, 0.24)),
    ("bush", (0.30, 0.55, 0.22)),
    ("rock", (0.58, 0.58, 0.60)),
    ("rock_sand", (0.74, 0.64, 0.52)),
    ("rock_dark", (0.40, 0.40, 0.44)),
    ("cloud", (1.0, 1.0, 1.0)),
    ("trunk_dark", (0.30, 0.22, 0.18)),
]
SWATCH_INDEX = {name: i for i, (name, _) in enumerate(SWATCHES)}


def build_atlas(path: str, size: int = 256) -> None:
    """色見本画像. 1 マスの中は下(暗い)→上(明るい)のなめらかな変化."""
    cell = size // ATLAS_CELLS
    img = np.zeros((size, size, 3))
    noise = common.fbm(size, size, (16, 16), 3, 5)
    for i, (_name, color) in enumerate(SWATCHES):
        cx, cy = i % ATLAS_CELLS, i // ATLAS_CELLS
        c = np.array(color)
        # 画像の行 0 が一番上. マスの下端 = 暗い, 上端 = 明るい.
        f = np.linspace(1.0, 0.0, cell)[:, None]
        dark = c * 0.6 if _name != "cloud" else np.array((0.72, 0.78, 0.90))
        light = np.minimum(c * 1.08, 1.0)
        block = dark[None, None, :] * (1 - f[..., None]) + light[None, None, :] * f[..., None]
        block = np.broadcast_to(block, (cell, cell, 3)).copy()
        y0 = (ATLAS_CELLS - 1 - cy) * cell  # UV の v は下が 0 なので, 下の段から詰める
        block *= (0.96 + noise[y0:y0 + cell, cx * cell:(cx + 1) * cell, None] * 0.08)
        img[y0:y0 + cell, cx * cell:(cx + 1) * cell] = block
    common.write_png(path, img)


def swatch_uv(name: str, shade: np.ndarray) -> np.ndarray:
    """マスの番号と明るさ(0 = 暗い, 1 = 明るい)から UV を作る."""
    i = SWATCH_INDEX[name]
    cx, cy = i % ATLAS_CELLS, i // ATLAS_CELLS
    inset = 0.12
    u = (cx + 0.5) / ATLAS_CELLS * np.ones_like(shade)
    v = (cy + inset + (1 - 2 * inset) * np.clip(shade, 0, 1)) / ATLAS_CELLS
    return np.stack([u, v], 1)


# ---------------------------------------------------------------------------
# 部品
# ---------------------------------------------------------------------------


def blob_cluster(rng, centers, radii, swatch: str, center_of_mass, noise_amp=0.10,
                 subdiv: int = 2, squash=1.0) -> Part:
    """葉のかたまり. 球を重ね, 法線を木の中心から外向きにする."""
    parts = []
    base_v, base_t = geo.icosphere(subdiv)
    com = np.asarray(center_of_mass, float)
    all_y = []
    for c, r in zip(centers, radii):
        v = base_v * r
        v[:, 1] *= squash
        v *= (1 + (rng.random((len(v), 1)) - 0.5) * noise_amp)
        v = v + np.asarray(c, float)
        all_y.append(v[:, 1])
        parts.append(Part(v, base_t.copy(), np.zeros_like(v), np.zeros((len(v), 2))))
    merged = geo.merge(parts)
    out = geo.normalize(merged.v - com)
    # 外向き法線と, 実際の面の向きを少し混ぜる(のっぺりしすぎないように).
    real = geo.vertex_normals(merged.v, merged.t)
    merged.n = geo.normalize(out * 0.75 + real * 0.25)
    y = merged.v[:, 1]
    lo, hi = y.min(), y.max()
    shade = (y - lo) / max(hi - lo, 1e-6) * 0.85 + 0.15
    merged.uv = swatch_uv(swatch, shade)
    return merged


def trunk(height: float, r0: float, r1: float, swatch: str = "trunk", bend=(0.0, 0.0), segments=7) -> Part:
    v, t = geo.cylinder(segments, 4, r0, r1, height)
    f = v[:, 1] / height
    v[:, 0] += bend[0] * f * f
    v[:, 2] += bend[1] * f * f
    n = geo.vertex_normals(v, t)
    uv = swatch_uv(swatch, 0.25 + f * 0.5)
    return Part(v, t, n, uv)


def tree_sakura(rng) -> Part:
    h = 4.2
    parts = [trunk(h, 0.38, 0.2, bend=(rng.normal() * 0.4, rng.normal() * 0.4))]
    # 枝: 幹の上から 3 本, 斜め上へ.
    for k in range(3):
        ang = k * 2.1 + rng.random()
        br = trunk(2.6, 0.16, 0.07, swatch="trunk")
        m = geo.rot_y(ang) @ geo.rot_z(math.radians(48))
        parts.append(geo.transformed(br, m, (0, h * 0.82, 0)))
    centers, radii = [], []
    for k in range(5):
        ang = k / 5 * 2 * math.pi + rng.random() * 0.6
        rad = 1.7 + rng.random() * 1.1
        centers.append((math.cos(ang) * rad, h + 1.0 + rng.random() * 1.4, math.sin(ang) * rad))
        radii.append(1.9 + rng.random() * 0.7)
    centers.append((0, h + 2.4, 0))
    radii.append(2.5)
    swatch = "sakura" if rng.random() < 0.6 else "sakura_light"
    parts.append(blob_cluster(rng, centers, radii, swatch, (0, h + 1.6, 0)))
    return geo.merge(parts)


def tree_round(rng) -> Part:
    h = 3.0
    parts = [trunk(h, 0.3, 0.18)]
    centers = [(0, h + 1.8, 0)]
    radii = [2.4]
    for k in range(3):
        ang = k * 2.1 + rng.random()
        centers.append((math.cos(ang) * 1.4, h + 1.2 + rng.random() * 1.6, math.sin(ang) * 1.4))
        radii.append(1.5 + rng.random() * 0.6)
    swatch = "leaf" if rng.random() < 0.5 else "leaf_light"
    parts.append(blob_cluster(rng, centers, radii, swatch, (0, h + 1.8, 0)))
    return geo.merge(parts)


def tree_pine(rng, snowy: bool = False) -> Part:
    h = 1.6
    parts = [trunk(h + 1.0, 0.28, 0.14, swatch="trunk_dark")]
    tiers = 4
    for k in range(tiers):
        f = k / tiers
        r = 2.6 * (1 - f * 0.7)
        y0 = h + k * 1.9
        v, t = geo.cylinder(9, 2, r, 0.05, 3.2, cap_top=True)
        v[:, 0] += (rng.random(len(v)) - 0.5) * 0.25
        v[:, 2] += (rng.random(len(v)) - 0.5) * 0.25
        v[:, 1] += y0
        # 円すいの下面(内側)も見えるように, 下の縁を少し内側に巻く.
        n = geo.vertex_normals(v, t)
        n = geo.normalize(n + np.array([0, 0.6, 0]))
        shade = np.clip((v[:, 1] - y0) / 3.2, 0, 1) * 0.7 + 0.15
        sw = "pine_snow" if (snowy and k >= 1) else "pine"
        uv = swatch_uv(sw, shade if sw == "pine" else shade * 0.6 + 0.4)
        parts.append(Part(v, t, n, uv))
    return geo.merge(parts)


def tree_palm(rng) -> Part:
    h = 7.5
    bend = (rng.normal() * 1.2, rng.normal() * 1.2)
    parts = [trunk(h, 0.32, 0.2, swatch="palm_trunk", bend=bend, segments=7)]
    top = np.array([bend[0], h, bend[1]])
    fronds = 8
    for k in range(fronds):
        ang = k / fronds * 2 * math.pi + rng.random() * 0.3
        segs = 7
        length = 4.2 + rng.random() * 1.0
        pts = []
        for i in range(segs + 1):
            f = i / segs
            d = f * length
            droop = -1.6 * f * f - 0.2 * f
            pts.append((d, 0.4 * f + droop, 0.0))
        verts, uvs = [], []
        for i, (x, y, z) in enumerate(pts):
            f = i / segs
            w = 0.75 * math.sin(math.pi * min(f * 1.15, 1.0)) + 0.05
            verts.append((x, y, -w))
            verts.append((x, y + w * 0.25, 0.0))  # 中央を少し持ち上げて V 字に
            verts.append((x, y, w))
            uvs += [0.35, 0.9, 0.35]
        verts = np.array(verts)
        tris = []
        for i in range(segs):
            a = i * 3
            tris += [(a, a + 3, a + 1), (a + 1, a + 3, a + 4), (a + 1, a + 4, a + 2), (a + 2, a + 4, a + 5)]
        tris = np.array(tris)
        # 裏からも見えるように, 裏向きの面も足す.
        tris = np.concatenate([tris, tris[:, ::-1]])
        v = verts @ geo.rot_y(ang).T + top
        n = geo.normalize(np.tile([0.0, 1.0, 0.0], (len(v), 1)) + geo.vertex_normals(v, tris[: len(tris) // 2]) * 0.3)
        uv = swatch_uv("palm", np.array(uvs))
        parts.append(Part(v, tris, n, uv))
    return geo.merge(parts)


def tree_acacia(rng) -> Part:
    h = 4.5
    parts = [trunk(h, 0.32, 0.2, bend=(rng.normal() * 0.8, rng.normal() * 0.8))]
    for k in range(2):
        ang = k * math.pi + rng.random()
        br = trunk(2.4, 0.15, 0.08)
        parts.append(geo.transformed(br, geo.rot_y(ang) @ geo.rot_z(math.radians(50)), (0, h * 0.7, 0)))
    centers, radii = [], []
    for k in range(4):
        ang = k / 4 * 2 * math.pi + rng.random() * 0.4
        rad = 2.2 + rng.random() * 1.0
        centers.append((math.cos(ang) * rad, h + 1.2 + rng.random() * 0.4, math.sin(ang) * rad))
        radii.append(1.9 + rng.random() * 0.5)
    centers.append((0, h + 1.5, 0))
    radii.append(2.4)
    swatch = "acacia" if rng.random() < 0.5 else "acacia_gold"
    parts.append(blob_cluster(rng, centers, radii, swatch, (0, h + 0.8, 0), squash=0.45))
    return geo.merge(parts)


def bush(rng) -> Part:
    centers, radii = [], []
    for k in range(3):
        ang = k * 2.1 + rng.random()
        centers.append((math.cos(ang) * 0.7, 0.5 + rng.random() * 0.3, math.sin(ang) * 0.7))
        radii.append(0.8 + rng.random() * 0.4)
    return blob_cluster(rng, centers, radii, "bush", (0, 0.2, 0), squash=0.8, subdiv=1)


def rock(rng, swatch: str) -> Part:
    v, t = geo.icosphere(1)
    v = v * np.array([1.4 + rng.random() * 0.6, 0.8 + rng.random() * 0.5, 1.2 + rng.random() * 0.5])
    v *= (1 + (rng.random((len(v), 1)) - 0.5) * 0.35)
    v[:, 1] += 0.35
    v = v @ geo.rot_y(rng.random() * 6.28).T
    # 岩はゴツゴツ見えるように, 頂点を共有しない(面ごとの法線)にする.
    tv = v[t.ravel()]
    tt = np.arange(len(tv)).reshape(-1, 3)
    fn = np.cross(tv[tt[:, 1]] - tv[tt[:, 0]], tv[tt[:, 2]] - tv[tt[:, 0]])
    n = np.repeat(geo.normalize(fn), 3, axis=0)
    shade = np.clip((tv[:, 1] + 0.5) / 2.2, 0, 1) * 0.7 + 0.2
    return Part(tv, tt, n, swatch_uv(swatch, shade))


def cloud_tower(rng) -> Part:
    """雲の上コースの「雲の塔」(入道雲).

    球を段に積むと雪だるまに見えるので, 「底が平らで, 上ほど細くなる丸屋根」の
    形の中に大小の球をばらまく. 外側(表面近く)ほど小さな球を多くすると,
    カリフラワーのようなもこもこした頭になる.
    """
    height = 50.0
    base_r = 13.0
    centers, radii = [], []
    attempts = 0
    while len(centers) < 34 and attempts < 2000:
        attempts += 1
        y = rng.random() ** 0.8 * height
        allowed = base_r * max(0.0, 1 - (y / height) ** 1.7) ** 0.5 * (0.9 + rng.random() * 0.25)
        if allowed < 2.5:
            continue
        ang = rng.random() * 2 * math.pi
        rad = allowed * math.sqrt(rng.random()) * 0.75
        r = allowed * (0.35 + rng.random() * 0.3)
        cy = max(y, r * 0.55)                      # 底は平らに(地面より下へ出さない)
        centers.append((math.cos(ang) * rad, cy, math.sin(ang) * rad))
        radii.append(r)
    # 頭の小さなもこもこ.
    for k in range(10):
        ang = rng.random() * 2 * math.pi
        y = height * (0.55 + rng.random() * 0.4)
        allowed = base_r * max(0.0, 1 - (y / height) ** 1.7) ** 0.5
        centers.append((math.cos(ang) * allowed * 0.8, y, math.sin(ang) * allowed * 0.8))
        radii.append(max(allowed * 0.45, 2.5))
    part = blob_cluster(rng, centers, radii, "cloud", (0, height * 0.35, 0), noise_amp=0.06, subdiv=2, squash=0.92)
    # 外向きの法線を弱めにして, もこもこの陰影を残す.
    real = geo.vertex_normals(part.v, part.t)
    out = geo.normalize(part.v - np.array([0, height * 0.35, 0]))
    part.n = geo.normalize(out * 0.4 + real * 0.6)
    return part


def make_prop(name: str, rng, snowy: bool = False) -> Part:
    if name == "TreeSakura":
        return tree_sakura(rng)
    if name == "TreeRound":
        return tree_round(rng)
    if name == "TreePine":
        return tree_pine(rng, snowy)
    if name == "TreePalm":
        return tree_palm(rng)
    if name == "TreeAcacia":
        return tree_acacia(rng)
    if name == "Bush":
        return bush(rng)
    if name == "RockA":
        return rock(rng, "rock")
    if name == "RockB":
        return rock(rng, "rock_sand")
    if name == "CloudTower":
        return cloud_tower(rng)
    raise KeyError(name)


# 影を地面に焼き込むときの大きさ(葉のかたまりの半径の目安)と, 間隔の目安.
PROP_INFO = {
    "TreeSakura": dict(shadow=4.0, spacing=11.0, height=8.0),
    "TreeRound": dict(shadow=3.0, spacing=9.0, height=6.5),
    "TreePine": dict(shadow=2.6, spacing=7.0, height=9.0),
    "TreePalm": dict(shadow=3.0, spacing=12.0, height=8.0),
    "TreeAcacia": dict(shadow=4.0, spacing=16.0, height=6.5),
    "Bush": dict(shadow=1.2, spacing=6.0, height=1.4),
    "RockA": dict(shadow=1.6, spacing=14.0, height=1.5),
    "RockB": dict(shadow=1.6, spacing=14.0, height=1.5),
    "CloudTower": dict(shadow=0.0, spacing=120.0, height=55.0),
}
