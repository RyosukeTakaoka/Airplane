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
    ("jungle", (0.16, 0.46, 0.20)),
    ("jungle_light", (0.30, 0.60, 0.22)),
    ("lime_rock", (0.90, 0.86, 0.76)),
    ("log", (0.50, 0.36, 0.25)),
    ("moss", (0.36, 0.52, 0.22)),
    ("lantern", (1.0, 0.70, 0.32)),
    ("lantern_frame", (0.36, 0.24, 0.16)),
    ("flower_pink", (0.96, 0.64, 0.82)),
    ("night_leaf", (0.20, 0.52, 0.30)),
    ("stone_purple", (0.64, 0.56, 0.80)),
    ("stone_purple_dark", (0.44, 0.39, 0.60)),
    ("ice", (0.82, 0.92, 0.99)),
    ("ice_deep", (0.56, 0.74, 0.94)),
    ("ice_violet", (0.74, 0.70, 0.92)),
    ("snow", (0.93, 0.96, 1.0)),
    ("grass_tuft", (0.46, 0.70, 0.28)),
    ("savanna_rock", (0.66, 0.52, 0.40)),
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


def tree_jungle(rng) -> Part:
    """熱帯の木: 高い幹の上に, 平たい葉のかたまりを 2〜3 段."""
    h = 8.5 + rng.random() * 2.5
    bend = (rng.normal() * 0.8, rng.normal() * 0.8)
    parts = [trunk(h, 0.42, 0.24, swatch="trunk", bend=bend, segments=8)]
    top = np.array([bend[0], h, bend[1]])
    for tier in range(3):
        y = h - tier * 2.6
        if tier > 0 and rng.random() < 0.35:
            continue
        centers, radii = [], []
        n = 5 - tier
        spread = 2.8 - tier * 0.5
        for k in range(n):
            ang = k / n * 2 * math.pi + rng.random() * 0.6
            centers.append((top[0] * (y / h) + math.cos(ang) * spread, y + 0.6 + rng.random() * 0.5,
                            top[2] * (y / h) + math.sin(ang) * spread))
            radii.append(1.8 + rng.random() * 0.6 - tier * 0.25)
        centers.append((top[0] * (y / h), y + 1.2, top[2] * (y / h)))
        radii.append(2.2 - tier * 0.3)
        sw = "jungle" if (tier + int(rng.random() * 2)) % 2 == 0 else "jungle_light"
        parts.append(blob_cluster(rng, centers, radii, sw, (top[0], y + 0.8, top[2]), squash=0.42))
    return geo.merge(parts)


def tree_flower(rng) -> Part:
    """花の咲く丸い木(夜の森): 緑のかたまりに, 桃色の小さな花のかたまりが点々と."""
    h = 3.2
    parts = [trunk(h, 0.3, 0.18)]
    centers = [(0, h + 1.9, 0)]
    radii = [2.5]
    for k in range(4):
        ang = k * 1.7 + rng.random()
        centers.append((math.cos(ang) * 1.5, h + 1.1 + rng.random() * 1.8, math.sin(ang) * 1.5))
        radii.append(1.5 + rng.random() * 0.5)
    parts.append(blob_cluster(rng, centers, radii, "night_leaf", (0, h + 1.9, 0)))
    flowers = []
    for k in range(9):
        ang = rng.random() * 2 * math.pi
        el = (rng.random() - 0.2) * 1.2
        c = np.array(centers[0]) + np.array([math.cos(ang) * math.cos(el), math.sin(el) * 0.9, math.sin(ang) * math.cos(el)]) * 2.55
        flowers.append(blob_cluster(rng, [tuple(c)], [0.32 + rng.random() * 0.12], "flower_pink", tuple(c), subdiv=1))
    return geo.merge(parts + flowers)


def capped_cylinder(segments: int, rings: int, r0: float, r1: float, height: float):
    """両はしにふたのある筒(横に寝かせても穴が見えない)."""
    v, t = geo.cylinder(segments, rings, r0, r1, height, cap_top=True)
    bottom = len(v)
    v = np.concatenate([v, [[0.0, 0.0, 0.0]]])
    faces = [(i, bottom, (i + 1) % segments)[::-1] for i in range(segments)]
    return v, np.concatenate([t, np.array(faces, int)])


def log_prop(rng) -> Part:
    """倒れた木(川の上にかかる). 長さ 1 m の円柱を横に寝かせる. 置くときに x の大きさで長さを決める.
    太さは 1 m(半径 0.5). 苔が上に少し."""
    v, t = capped_cylinder(10, 6, 0.5, 0.5, 1.0)
    v[:, 1] -= 0.5
    v = v @ geo.rot_z(math.radians(90)).T          # y 軸 → x 軸の向きへ寝かせる
    v[:, 1] += (rng.random(len(v)) - 0.5) * 0.04
    n = geo.vertex_normals(v, t)
    shade = np.clip(0.35 + v[:, 1] * 0.6, 0, 1)
    uv = swatch_uv("log", shade)
    bark = Part(v, t, n, uv)
    # 上に苔のかたまり(長さ方向に並ぶ).
    moss = []
    for k in range(5):
        x = -0.4 + k * 0.2 + (rng.random() - 0.5) * 0.08
        moss.append(blob_cluster(rng, [(x, 0.42, (rng.random() - 0.5) * 0.3)], [0.16 + rng.random() * 0.06],
                                 "moss", (x, 0.3, 0), subdiv=1, squash=0.5))
    return geo.merge([bark] + moss)


def lantern_ground(rng) -> Part:
    """地面に置く灯り(紙の四角い灯籠). 光る材質で描く(アプリでは別のメッシュにまとめる)."""
    w = 0.55 + rng.random() * 0.15
    hgt = 0.8 + rng.random() * 0.2
    v = np.array([[x, y, z] for y in (0, hgt) for x in (-w / 2, w / 2) for z in (-w / 2, w / 2)], float)
    faces = [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1), (2, 3, 7), (2, 7, 6),
             (0, 2, 6), (0, 6, 4), (1, 5, 7), (1, 7, 3)]
    t = np.array(faces)
    tv = v[t.ravel()]
    tt = np.arange(len(tv)).reshape(-1, 3)
    fn = np.cross(tv[tt[:, 1]] - tv[tt[:, 0]], tv[tt[:, 2]] - tv[tt[:, 0]])
    n = np.repeat(geo.normalize(fn), 3, axis=0)
    body = Part(tv, tt, n, swatch_uv("lantern", np.clip(tv[:, 1] / hgt * 0.6 + 0.4, 0, 1)))
    return body


def stone_arch(rng) -> Part:
    """紫の石のアーチ(2 本の柱と, 上に渡した石). 柱の間は 7 m, 高さ 9 m.
    柱の中心は x = ±4.6, 上の石は y = 9.0〜11.2. 当たり判定は build_courses.py で同じ数字を使う."""
    parts = []
    for side in (-1, 1):
        pv, pt = geo.cylinder(6, 3, 1.25, 1.05, 9.4)
        pv = pv * np.array([1.0, 1.0, 0.85])
        pv[:, 0] += side * 4.6 + (rng.random(len(pv)) - 0.5) * 0.25
        pv[:, 2] += (rng.random(len(pv)) - 0.5) * 0.25
        parts.append(_faceted(pv, pt, "stone_purple", 9.4))
    lv, lt = capped_cylinder(6, 2, 1.1, 1.1, 12.5)
    lv = lv * np.array([1.0, 1.0, 0.8])
    lv[:, 1] -= 6.25
    lv = lv @ geo.rot_z(math.radians(90)).T
    lv[:, 1] += 10.1 + (rng.random(len(lv)) - 0.5) * 0.3
    parts.append(_faceted(lv, lt, "stone_purple", 11.5, base=8.5))
    return geo.merge(parts)


def stone_float(rng) -> Part:
    """空に浮かぶ平たい紫の石. 半径の目安 2.2 m(当たり判定は球 2.0 m)."""
    v, t = geo.icosphere(1)
    v = v * np.array([2.6 + rng.random() * 0.6, 0.9 + rng.random() * 0.3, 1.9 + rng.random() * 0.4])
    v *= (1 + (rng.random((len(v), 1)) - 0.5) * 0.3)
    v = v @ geo.rot_y(rng.random() * 6.28).T
    return _faceted(v, t, "stone_purple", 1.2, base=-1.2)


def _faceted(v, t, swatch, top, base=0.0) -> Part:
    tv = v[t.ravel()]
    tt = np.arange(len(tv)).reshape(-1, 3)
    fn = np.cross(tv[tt[:, 1]] - tv[tt[:, 0]], tv[tt[:, 2]] - tv[tt[:, 0]])
    n = np.repeat(geo.normalize(fn), 3, axis=0)
    shade = np.clip((tv[:, 1] - base) / max(top - base, 1e-3), 0, 1) * 0.65 + 0.25
    return Part(tv, tt, n, swatch_uv(swatch, shade))


def ice_crystal(rng) -> Part:
    """氷の結晶のかたまり: とがった六角柱が何本か, 斜めに突き出す."""
    parts = []
    for k in range(4 + int(rng.random() * 3)):
        hgt = 2.0 + rng.random() * 3.5
        r = 0.35 + rng.random() * 0.3
        v, t = geo.cylinder(6, 2, r, 0.02, hgt)
        tilt = geo.rot_z((rng.random() - 0.5) * 0.9) @ geo.rot_x((rng.random() - 0.5) * 0.9)
        v = v @ tilt.T + np.array([(rng.random() - 0.5) * 1.2, -0.2, (rng.random() - 0.5) * 1.2])
        parts.append(_faceted(v, t, "ice" if k % 2 == 0 else "ice_violet", hgt))
    return geo.merge(parts)


def ice_spike(rng) -> Part:
    """谷の中に立つ氷の柱(障害物). 半径 2.2 m・高さ 26 m の目安. 当たり判定は円柱 2.0 m."""
    v, t = geo.cylinder(7, 5, 2.3, 0.4, 26.0)
    v[:, 0] += (rng.random(len(v)) - 0.5) * 0.5
    v[:, 2] += (rng.random(len(v)) - 0.5) * 0.5
    return _faceted(v, t, "ice_deep", 26.0)


def ice_block(rng) -> Part:
    """雪の丘の, 四角い氷のかたまり."""
    w, d, hgt = 2.4 + rng.random(), 1.8 + rng.random(), 1.1 + rng.random() * 0.6
    v = np.array([[x, y, z] for y in (0, hgt) for x in (-w / 2, w / 2) for z in (-d / 2, d / 2)], float)
    v[4:] *= np.array([0.92, 1, 0.92])
    faces = [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1), (2, 3, 7), (2, 7, 6),
             (0, 2, 6), (0, 6, 4), (1, 5, 7), (1, 7, 3)]
    part = _faceted(v, np.array(faces), "ice", hgt)
    return geo.transformed(part, geo.rot_y(rng.random() * 6.28), (0, -0.1, 0))


def log_pile(rng) -> Part:
    """積んだ丸太(雪の丘)."""
    parts = []
    for row, count in enumerate((3, 2, 1)):
        for k in range(count):
            lg = log_prop(rng)
            lg = geo.transformed(lg, np.eye(3), (0, 0, 0))
            lg.v = lg.v * np.array([2.6, 0.55, 0.55]) + np.array([0, 0.28 + row * 0.48, (k - (count - 1) / 2) * 0.56])
            parts.append(lg)
    return geo.merge(parts)


def rock_lime(rng) -> Part:
    """白っぽい石灰岩(熱帯の川). 縦に長い."""
    p = rock(rng, "lime_rock")
    p.v = p.v * np.array([1.0, 1.6, 1.0])
    return p


def grass_tuft(rng) -> Part:
    """草のかたまり(浮き石の草原・サバンナ). とがった細い葉を束ねる."""
    parts = []
    for k in range(9):
        ang = rng.random() * 2 * math.pi
        hgt = 0.8 + rng.random() * 0.8
        lean = (rng.random() - 0.5) * 0.5
        base = np.array([math.cos(ang) * 0.25, 0, math.sin(ang) * 0.25])
        tip = base + np.array([math.cos(ang) * lean, hgt, math.sin(ang) * lean])
        side = np.array([-math.sin(ang), 0, math.cos(ang)]) * 0.08
        v = np.array([base - side, base + side, tip])
        t = np.array([(0, 1, 2), (0, 2, 1)])
        n = np.tile([0.0, 1.0, 0.0], (3, 1))
        parts.append(Part(v, t, n, swatch_uv("grass_tuft", np.array([0.2, 0.2, 1.0]))))
    return geo.merge(parts)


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
    extra = {"TreeJungle": tree_jungle, "TreeFlower": tree_flower, "Log": log_prop, "LanternGround": lantern_ground,
             "StoneArch": stone_arch, "StoneFloat": stone_float, "IceCrystal": ice_crystal, "IceSpike": ice_spike,
             "IceBlock": ice_block, "LogPile": log_pile, "RockLime": rock_lime, "GrassTuft": grass_tuft}
    if name in extra:
        return extra[name](rng)
    if name == "RockSavanna":
        return rock(rng, "savanna_rock")
    if name == "RockPurple":
        return rock(rng, "stone_purple")
    if name == "RockIce":
        return rock(rng, "ice_violet")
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
    "TreeJungle": dict(shadow=4.2, spacing=10.0, height=11.0),
    "TreeFlower": dict(shadow=3.0, spacing=9.0, height=6.5),
    "Log": dict(shadow=0.0, spacing=999.0, height=1.0),
    "LanternGround": dict(shadow=0.0, spacing=26.0, height=1.0),
    "StoneArch": dict(shadow=0.0, spacing=999.0, height=11.0),
    "StoneFloat": dict(shadow=0.0, spacing=999.0, height=2.0),
    "IceCrystal": dict(shadow=1.0, spacing=13.0, height=4.0),
    "IceSpike": dict(shadow=0.0, spacing=999.0, height=26.0),
    "IceBlock": dict(shadow=1.4, spacing=22.0, height=1.5),
    "LogPile": dict(shadow=1.6, spacing=40.0, height=1.6),
    "RockLime": dict(shadow=1.6, spacing=14.0, height=2.2),
    "GrassTuft": dict(shadow=0.4, spacing=4.5, height=1.2),
    "RockSavanna": dict(shadow=1.6, spacing=18.0, height=1.5),
    "RockPurple": dict(shadow=1.6, spacing=16.0, height=1.5),
    "RockIce": dict(shadow=1.6, spacing=16.0, height=1.5),
}

# 置き場所を地形が決める小物(ランダムには置かない). build_courses.py が障害物と一緒に置く.
PLACED_PROPS = {"Log", "StoneArch", "StoneFloat", "IceSpike"}
# 光る小物(アプリでは光る材質で描く).
GLOW_PROPS = {"LanternGround"}
