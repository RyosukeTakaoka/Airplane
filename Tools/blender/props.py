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

ATLAS_CELLS = 16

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
    # 関学の校舎(スパニッシュ・ミッション・スタイル)と, まわりの家.
    ("wall_cream", (0.88, 0.84, 0.77)),
    ("wall_base", (0.77, 0.71, 0.63)),
    ("roof_tile", (0.64, 0.25, 0.20)),
    ("roof_tile_dark", (0.46, 0.17, 0.14)),
    ("window", (0.20, 0.22, 0.27)),
    ("door", (0.42, 0.28, 0.20)),
    ("clock_face", (0.98, 0.97, 0.92)),
    ("clock_hand", (0.16, 0.15, 0.14)),
    ("house_white", (0.95, 0.95, 0.93)),
    ("house_beige", (0.90, 0.83, 0.70)),
    ("house_gray", (0.80, 0.80, 0.78)),
    ("roof_gray", (0.38, 0.40, 0.44)),
    ("roof_brown", (0.46, 0.32, 0.24)),
    ("roof_blue", (0.34, 0.42, 0.54)),
    ("house_pink", (0.92, 0.76, 0.76)),
    ("house_blue", (0.78, 0.84, 0.90)),
    ("meta", (0.62, 0.66, 0.30)),
    ("meta_light", (0.76, 0.74, 0.36)),
    # スタートの教室.
    ("floor_wood", (0.64, 0.48, 0.32)),
    ("ceiling", (0.96, 0.96, 0.94)),
    ("classroom_wall", (0.92, 0.90, 0.86)),
    ("blackboard", (0.18, 0.32, 0.26)),
    ("curtain", (0.88, 0.80, 0.64)),
    ("desk_top", (0.82, 0.68, 0.48)),
    ("steel", (0.56, 0.58, 0.62)),
    # アルプスの山小屋(マッターホルン).
    ("chalet_wood", (0.44, 0.29, 0.19)),
    ("stone_white", (0.90, 0.89, 0.86)),
    ("roof_slate", (0.42, 0.42, 0.45)),
    # パリ.
    ("roof_zinc", (0.54, 0.59, 0.65)),
    ("iron", (0.46, 0.37, 0.29)),
    # 模様のあるマス(窓のガラス: わく・さん・空のうつりこみ). build_atlas で絵を描く.
    ("tex_window", (0.20, 0.22, 0.27)),
    ("stone_paris_b", (0.86, 0.81, 0.71)),
    ("stone_paris_c", (0.91, 0.88, 0.80)),
    ("downpipe", (0.48, 0.46, 0.44)),
    ("vermilion", (0.82, 0.25, 0.16)),
    ("roof_copper", (0.30, 0.33, 0.32)),
    ("gg_orange", (0.78, 0.25, 0.14)),
    ("asphalt", (0.30, 0.30, 0.32)),
    ("canyon_red", (0.72, 0.38, 0.24)),
    ("canyon_cream", (0.86, 0.74, 0.58)),
    ("canyon_dark", (0.52, 0.28, 0.20)),
]
TEXTURED = {"tex_window"}
SWATCH_INDEX = {name: i for i, (name, _) in enumerate(SWATCHES)}


def _paint_window(cell: int) -> np.ndarray:
    """窓の絵(下が画像の下). 明るいわく, 十字のさん, 上ほど空がうつる濃い青のガラス, ななめの光."""
    yy, xx = np.mgrid[0:cell, 0:cell] / (cell - 1)
    top = 1.0 - yy                                     # 1 = 窓の上
    frame = np.array((0.93, 0.92, 0.89))
    glass = np.array((0.15, 0.18, 0.23))[None, None, :] * (1 - top[..., None] * 0.2) \
        + np.array((0.42, 0.52, 0.66))[None, None, :] * (top[..., None] ** 1.6) * 0.75
    streak = np.exp(-((xx - top * 0.8 - 0.05) / 0.07) ** 2) * 0.22
    glass = glass + streak[..., None]
    b = 0.09
    is_frame = (xx < b) | (xx > 1 - b) | (yy < b) | (yy > 1 - b) | (np.abs(xx - 0.5) < 0.035) \
        | (np.abs(top - 0.62) < 0.03)
    img = np.where(is_frame[..., None], frame[None, None, :], glass)
    # わくの内がわの影.
    inner = ((xx > b) & (xx < b + 0.04)) | ((yy > b) & (yy < b + 0.04))
    img = np.where((inner & ~is_frame)[..., None], img * 0.6, img)
    return np.clip(img, 0, 1)


def build_atlas(path: str, size: int = 1024) -> None:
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
        if _name in TEXTURED:
            block = _paint_window(cell)
        img[y0:y0 + cell, cx * cell:(cx + 1) * cell] = block
    common.write_png(path, img)


def tex_uv(name: str, inset: float = 0.04):
    """模様のあるマスの UV のはし (u0, v0, u1, v1). 左下が (u0, v0)."""
    i = SWATCH_INDEX[name]
    cx, cy = i % ATLAS_CELLS, i // ATLAS_CELLS
    return ((cx + inset) / ATLAS_CELLS, (cy + inset) / ATLAS_CELLS,
            (cx + 1 - inset) / ATLAS_CELLS, (cy + 1 - inset) / ATLAS_CELLS)


def _tex_quad(p0, p1, p2, p3, name, normal) -> Part:
    """模様のマスを, 4 点の板いっぱいに貼る(p0 = 左下, p1 = 右下, p2 = 右上, p3 = 左上)."""
    u0, v0, u1, v1 = tex_uv(name)
    v = np.array([p0, p1, p2, p3], float)
    uv = np.array([(u0, v0), (u1, v0), (u1, v1), (u0, v1)])
    t = np.array([(0, 1, 2), (0, 2, 3)])
    fn = np.cross(v[1] - v[0], v[2] - v[0])
    if np.dot(fn, np.asarray(normal, float)) < 0:
        t = t[:, ::-1]
    n = geo.normalize(np.asarray(normal, float)[None, :].repeat(6, 0).astype(float))
    return Part(v[t.ravel()], np.arange(6).reshape(2, 3), n, uv[t.ravel()])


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


# ---------------------------------------------------------------------------
# 建物(関学の校舎・時計台・家). 箱と屋根と窓を組み合わせる.
# 形の大きさ(m)は campus.py の HALL_LONG / HALL_SHORT / CLOCK と同じ(当たり判定の箱もそこから作る).
# ---------------------------------------------------------------------------


def _shaded(v, t, swatch, y0, y1, lo=0.3, hi=0.9, center=None) -> Part:
    """三角形ごとに頂点を分けた, 角のある形. 高さで明るさを変える.
    center を渡すと, 面がその点の外を向くように巻き順をそろえる(裏の面は描かれないので)."""
    v = np.asarray(v, float)
    t = np.asarray(t, int)
    tv = v[t.ravel()]
    tt = np.arange(len(tv)).reshape(-1, 3)
    fn = np.cross(tv[tt[:, 1]] - tv[tt[:, 0]], tv[tt[:, 2]] - tv[tt[:, 0]])
    if center is not None:
        mid = (tv[tt[:, 0]] + tv[tt[:, 1]] + tv[tt[:, 2]]) / 3
        flip = np.sum(fn * (mid - np.asarray(center, float)), axis=1) < 0
        tt[flip] = tt[flip][:, ::-1]
        fn[flip] = -fn[flip]
    n = np.repeat(geo.normalize(fn), 3, axis=0)
    shade = lo + (hi - lo) * np.clip((tv[:, 1] - y0) / max(y1 - y0, 1e-3), 0, 1)
    return Part(tv, tt, n, swatch_uv(swatch, shade))


def _box(x0, x1, y0, y1, z0, z1, swatch, lo=0.3, hi=0.9) -> Part:
    v = [(x, y, z) for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)]
    t = [(0, 1, 3), (0, 3, 2), (4, 6, 7), (4, 7, 5), (0, 4, 5), (0, 5, 1),
         (2, 3, 7), (2, 7, 6), (0, 2, 6), (0, 6, 4), (1, 5, 7), (1, 7, 3)]
    c = ((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
    return _shaded(v, t, swatch, y0, y1, lo, hi, center=c)


def _quad(p0, p1, p2, p3, swatch, normal, shade=0.5) -> Part:
    """4 つの点の板(normal の向きに表). 窓・扉・時計の針."""
    v = np.array([p0, p1, p2, p3], float)
    t = np.array([(0, 1, 2), (0, 2, 3)])
    part = _shaded(v, t, swatch, 0, 1, shade, shade, center=v.mean(0) - np.asarray(normal, float))
    return part


def _window(cx, cy, w, h, z, side, swatch="window", arch=False) -> Part:
    """壁(z = 一定の面)に貼る窓. side = +1 なら +z を向く. arch なら上が半円."""
    zz = z + side * 0.05
    if swatch == "window":
        # 窓: わくとガラスの絵を貼り, 下に石の窓台をつける.
        parts = [_tex_quad((cx - w / 2, cy - h / 2, zz), (cx + w / 2, cy - h / 2, zz), (cx + w / 2, cy + h / 2, zz),
                           (cx - w / 2, cy + h / 2, zz), "tex_window", (0, 0, side))]
        if h > 0.8 and not arch:
            ys = cy - h / 2 - 0.02
            zo = zz + side * 0.2
            parts.append(_quad((cx - w / 2 - 0.15, ys, zz), (cx + w / 2 + 0.15, ys, zz), (cx + w / 2 + 0.15, ys, zo),
                               (cx - w / 2 - 0.15, ys, zo), "wall_base", (0, 1, 0), 0.85))
            parts.append(_quad((cx - w / 2 - 0.15, ys - 0.14, zo), (cx + w / 2 + 0.15, ys - 0.14, zo),
                               (cx + w / 2 + 0.15, ys, zo), (cx - w / 2 - 0.15, ys, zo), "wall_base", (0, 0, side), 0.6))
    else:
        parts = [_quad((cx - w / 2, cy - h / 2, zz), (cx + w / 2, cy - h / 2, zz), (cx + w / 2, cy + h / 2, zz),
                       (cx - w / 2, cy + h / 2, zz), swatch, (0, 0, side), 0.45)]
    if arch:
        seg = 6
        top = cy + h / 2
        pts = [(cx + math.cos(math.pi * k / seg) * w / 2, top + math.sin(math.pi * k / seg) * w / 2, zz)
               for k in range(seg + 1)]
        v = np.array([(cx, top, zz)] + pts, float)
        t = np.array([(0, k + 1, k + 2) for k in range(seg)])
        parts.append(_shaded(v, t, swatch, 0, 1, 0.45, 0.45, center=(cx, top, zz - side)))
    return geo.merge(parts)


def _window_x(cz, cy, w, h, x, side, swatch="window", arch=False) -> Part:
    """壁(x = 一定の面)に貼る窓. _window を 90° 回したもの."""
    p = _window(0.0, cy, w, h, 0.0, 1, swatch, arch)
    m = geo.rot_y(math.pi / 2 if side > 0 else -math.pi / 2)
    return geo.transformed(p, m, (x, 0, cz))


def _hip_roof(W, D, eave, ridge, over, swatch="roof_tile") -> Part:
    """寄せ棟の屋根(瓦). 横 x が長い. 軒の裏(下向きの面)も付ける."""
    hx, hz = W / 2 + over, D / 2 + over
    rx = max(W / 2 - D / 2, 0.0)
    v = [(-hx, eave, hz), (hx, eave, hz), (hx, eave, -hz), (-hx, eave, -hz), (-rx, ridge, 0), (rx, ridge, 0)]
    t = [(0, 1, 5), (0, 5, 4), (2, 3, 4), (2, 4, 5), (1, 2, 5), (3, 0, 4)]
    roof = _shaded(v, t, swatch, eave, ridge, 0.35, 0.95, center=(0, eave - 3.0, 0))
    soffit = _shaded([(-hx, eave, hz), (hx, eave, hz), (hx, eave, -hz), (-hx, eave, -hz)], [(0, 1, 2), (0, 2, 3)],
                     "wall_base", eave - 1, eave, 0.3, 0.3, center=(0, eave + 1.0, 0))
    cap = _box(-rx - 0.2, rx + 0.2, ridge - 0.15, ridge + 0.25, -0.3, 0.3, "roof_tile_dark", 0.5, 0.7)
    return geo.merge([roof, soffit, cap] + _tile_strips(hx, rx, hz, eave, ridge))


def _tile_rows(hx, hz, eave, ridge, inset_fn=None, step=1.15):
    """瓦の段: 屋根の長い 2 面に, 軒と平行な細い線を何本も(瓦が重なった段)."""
    out = []
    for side in (-1, 1):
        for f in np.arange(step / max(hz, 1e-3), 0.97, step / max(hz, 1e-3)):
            y = eave + (ridge - eave) * f + 0.035
            z = side * hz * (1 - f)
            half = hx if inset_fn is None else inset_fn(f)
            dz = side * 0.10
            out.append(_quad((-half, y, z + dz), (half, y, z + dz), (half, y + 0.07, z - dz), (-half, y + 0.07, z - dz),
                             "roof_tile_dark", (0, hz, side * (ridge - eave)), 0.6))
    return out


def _tile_strips(hx, rx, hz, eave, ridge, gap=0.95):
    """瓦の列: 屋根の長い 2 面に, 軒から棟へ細い濃い線を並べる(スペイン瓦のみぞ)."""
    out = _tile_rows(hx, hz, eave, ridge, inset_fn=lambda f: rx + (hx - rx) * (1 - f))
    w = 0.2
    for side in (-1, 1):
        for x in np.arange(-hx + gap / 2, hx, gap):
            # 寄せ棟では, 棟に近いところほど面がせまい(三角の面には線を引かない).
            if abs(x) > rx + (hx - rx) * 0.15:
                continue
            a = (x - w / 2, eave + 0.04, side * hz)
            b = (x + w / 2, eave + 0.04, side * hz)
            c = (x + w / 2, ridge + 0.03, 0.0)
            d = (x - w / 2, ridge + 0.03, 0.0)
            out.append(_quad(a, b, c, d, "roof_tile_dark", (0, hz, side * (ridge - eave)), 0.55))
    return out


def _gable_roof(W, D, eave, ridge, over, swatch, wall) -> Part:
    """切り妻の屋根(横 x にそって棟). 妻(三角の壁)は wall の色."""
    hx, hz = W / 2 + over, D / 2 + over
    v = [(-hx, eave, hz), (hx, eave, hz), (hx, ridge, 0), (-hx, ridge, 0), (-hx, eave, -hz), (hx, eave, -hz)]
    t = [(0, 1, 2), (0, 2, 3), (5, 4, 3), (5, 3, 2)]
    roof = _shaded(v, t, swatch, eave, ridge, 0.35, 0.95, center=(0, eave - 3.0, 0))
    gv = [(-W / 2, eave, D / 2), (-W / 2, eave, -D / 2), (-W / 2, ridge - 0.3, 0),
          (W / 2, eave, D / 2), (W / 2, eave, -D / 2), (W / 2, ridge - 0.3, 0)]
    gables = geo.merge([_shaded(gv[:3], [(0, 1, 2)], wall, eave, ridge, 0.7, 0.9, center=(1.0, eave + 0.5, 0)),
                        _shaded(gv[3:], [(0, 1, 2)], wall, eave, ridge, 0.7, 0.9, center=(-1.0, eave + 0.5, 0))])
    soffit = _shaded([(-hx, eave, hz), (hx, eave, hz), (hx, eave, -hz), (-hx, eave, -hz)], [(0, 1, 2), (0, 2, 3)],
                     wall, eave - 1, eave, 0.3, 0.3, center=(0, eave + 1.0, 0))
    return geo.merge([roof, gables, soffit])


def _hall_body(rng, W, D, eave, ridge, floors=3, portico_at=0.0, spacing=3.8, big_entrance=False,
               roof="hip") -> list:
    """校舎の本体: 台・壁・軒の帯・瓦屋根・窓(1 階はアーチ)・入口のポーチ.
    floors 階建て. roof = "hip"(寄せ棟) / "gable"(切り妻. 妻は, ミッション風の曲線の壁)."""
    parts = [
        _box(-W / 2 - 0.3, W / 2 + 0.3, -1.5, 1.0, -D / 2 - 0.3, D / 2 + 0.3, "wall_base", 0.4, 0.7),
        _box(-W / 2, W / 2, 1.0, eave, -D / 2, D / 2, "wall_cream", 0.5, 0.95),
        _box(-W / 2 - 0.25, W / 2 + 0.25, eave - 0.55, eave, -D / 2 - 0.25, D / 2 + 0.25, "wall_base", 0.6, 0.8),
    ]
    if roof == "hip":
        parts.append(_hip_roof(W, D, eave, ridge, 0.9))
    else:
        parts.append(_gable_roof(W, D, eave, ridge, 0.6, "roof_tile", "wall_cream"))
        parts += _tile_strips_gable(W / 2 + 0.6, D / 2 + 0.6, eave, ridge)
        for side in (-1, 1):
            parts.append(_mission_gable(D, eave, ridge, side * W / 2, side))
    fh = (eave - 1.6) / floors                       # 1 階ぶんの高さ
    # 1 階の上の帯と, 雨どい(たての管). ドローンの映像の校舎のように.
    parts.append(_box(-W / 2 - 0.1, W / 2 + 0.1, 1.0 + fh - 0.15, 1.0 + fh + 0.1, -D / 2 - 0.1, D / 2 + 0.1,
                      "wall_base", 0.55, 0.75))
    for x in np.arange(-W / 2 + 1.2, W / 2, 13.0):
        for side in (-1, 1):
            zz = side * (D / 2 + 0.12)
            parts.append(_box(float(x) - 0.09, float(x) + 0.09, 0.0, eave - 0.3, zz - 0.09, zz + 0.09, "downpipe",
                              0.4, 0.7))
    n = int((W - 6.0) // spacing)
    xs = (np.arange(n) - (n - 1) / 2) * spacing
    door_w = 7.5 if big_entrance else 5.0
    for f in range(floors):
        cy = 1.0 + fh * (f + 0.5)
        h = fh * 0.55
        arch = f == 0
        for x in xs:
            for side in (-1, 1):
                if side > 0 and abs(x - portico_at) < door_w and arch:
                    continue
                parts.append(_window(float(x), cy, 1.5, h, side * D / 2, side, arch=arch))
        if roof == "hip":
            for side in (-1, 1):
                for z in (-D / 4, D / 4):
                    parts.append(_window_x(z, cy, 1.4, h, side * W / 2, side, arch=arch))
    # 入口のポーチ(正面 = +z): アーチの入口と, 小さな切り妻の屋根.
    pw = 4.2 if big_entrance else 3.2
    ph = 6.2 if big_entrance else 5.4
    cx = portico_at
    parts.append(_box(cx - pw, cx + pw, -1.0, ph, D / 2 - 0.2, D / 2 + 2.4, "wall_cream", 0.5, 0.95))
    parts.append(_window(cx, ph * 0.42, pw * 0.9, ph * 0.5, D / 2 + 2.4, 1, swatch="door", arch=True))
    pr = _gable_roof(pw * 2, 2.6, ph, ph + 1.6, 0.4, "roof_tile", "wall_cream")
    pr = geo.transformed(pr, geo.rot_y(math.pi / 2), (cx, 0, D / 2 + 1.1))
    parts.append(pr)
    return parts


def _tile_strips_gable(hx, hz, eave, ridge, gap=0.95):
    out = _tile_rows(hx, hz, eave, ridge)
    w = 0.2
    for side in (-1, 1):
        for x in np.arange(-hx + gap / 2, hx, gap):
            a = (x - w / 2, eave + 0.04, side * hz)
            b = (x + w / 2, eave + 0.04, side * hz)
            c = (x + w / 2, ridge + 0.03, 0.0)
            d = (x - w / 2, ridge + 0.03, 0.0)
            out.append(_quad(a, b, c, d, "roof_tile_dark", (0, hz, side * (ridge - eave)), 0.55))
    return out


def _mission_gable(D, eave, ridge, x, side) -> Part:
    """ミッション風の妻壁: 屋根より少し高く立ち上がる, 曲線のふちの壁. まん中に飾りの紋と, アーチの窓 3 つ.
    x = 一定の面(建物のはし)に, 外(side)を向けて置く."""
    seg = 18
    top = ridge + 2.2
    # 輪かく: 両はしは軒の高さ → S 字にふくらみ → まん中で一番高い(少し平ら).
    zs = np.linspace(-D / 2 - 0.4, D / 2 + 0.4, seg + 1)
    u = np.abs(zs) / (D / 2 + 0.4)
    prof = eave + 0.3 + (top - eave - 0.3) * (1 - u ** 2.2) + 0.9 * np.sin(u * math.pi) ** 2
    prof = np.where(u < 0.18, top, prof)
    xx = x + side * 0.35
    pts_top = [(xx, float(y), float(z)) for y, z in zip(prof, zs)]
    pts_bot = [(xx, eave - 0.6, float(z)) for z in zs]
    v = np.array(pts_bot + pts_top, float)
    t = []
    n = seg + 1
    for k in range(seg):
        t += [(k, k + 1, n + k + 1), (k, n + k + 1, n + k)]
    front = _shaded(v, t, "wall_cream", eave, top, 0.75, 0.98, center=(xx - side, eave + 2, 0))
    vb = v.copy()
    vb[:, 0] -= side * 0.3          # 裏の面は少し内がわに(同じ所に重ねると, ちらつく)
    back = _shaded(vb, t, "wall_cream", eave, top, 0.6, 0.8, center=(xx + side, eave + 2, 0))
    # 上のふち(笠石).
    cap = []
    for k in range(seg):
        a, b = pts_top[k], pts_top[k + 1]
        cap.append(_quad((a[0] - 0.3, a[1] + 0.25, a[2]), (b[0] - 0.3, b[1] + 0.25, b[2]),
                         (b[0] + 0.3, b[1] + 0.25, b[2]), (a[0] + 0.3, a[1] + 0.25, a[2]), "wall_base", (0, 1, 0), 0.8))
    deco = []
    # 紋(四つ葉): 小さな円を 4 つ.
    cy = eave + (top - eave) * 0.58
    for dy, dz in ((0.45, 0), (-0.45, 0), (0, 0.45), (0, -0.45)):
        ring = [(math.cos(2 * math.pi * k / 10) * 0.55, math.sin(2 * math.pi * k / 10) * 0.55) for k in range(10)]
        vv = np.array([(0, 0)] + ring)
        verts = np.array([(xx + side * 0.06, cy + dy + q[1], dz + q[0]) for q in vv], float)
        tt = np.array([(0, k + 1, (k + 1) % 10 + 1) for k in range(10)])
        deco.append(_shaded(verts, tt, "wall_base", 0, 1, 0.55, 0.55, center=(xx - side, cy, 0)))
    # 妻の下の, アーチの窓 3 つ(バルコニーの窓).
    for dz in (-1.6, 0.0, 1.6):
        w = _window(0.0, eave - 2.6, 1.0, 1.8, 0.0, 1, arch=True)
        m = geo.rot_y(math.pi / 2 if side > 0 else -math.pi / 2)
        deco.append(geo.transformed(w, m, (x, 0, dz)))
    deco.append(_box(x + (0.0 if side > 0 else -1.2), x + (1.2 if side > 0 else 0.0), eave - 4.0, eave - 3.7,
                     -2.6, 2.6, "wall_base", 0.5, 0.7))
    return geo.merge([front, back] + cap + deco)


def campus_hall(rng, kind: str) -> Part:
    """関学の校舎. 正面(入口)は +z.
    "long": 横 100・奥行 14・3 階(軒 12.6・棟 16.2)・寄せ棟(中央芝生のまわり).
    "short": 横 60・奥行 15・4 階(軒 15.6・棟 19.4)・切り妻 + ミッション風の妻壁(高等部)."""
    if kind == "long":
        W, D, eave, ridge, floors, roof = 100.0, 14.0, 12.6, 16.2, 3, "hip"
    elif kind == "low":
        W, D, eave, ridge, floors, roof = 60.0, 14.0, 7.4, 10.2, 2, "hip"
    else:
        W, D, eave, ridge, floors, roof = 60.0, 15.0, 15.6, 19.4, 4, "gable"
    at = float(rng.choice([0.0, -W / 4, W / 4]))
    parts = _hall_body(rng, W, D, eave, ridge, floors=floors, portico_at=at, spacing=3.4 + rng.random() * 0.5,
                       roof=roof)
    if kind == "long" and rng.random() < 0.5:
        # 屋根の上の小さな塔(鐘の塔).
        bx = float(rng.choice([-W / 3, W / 3]))
        parts.append(_box(bx - 1.4, bx + 1.4, ridge - 1.0, ridge + 3.2, -1.4, 1.4, "wall_cream", 0.6, 0.95))
        parts.append(_window(bx, ridge + 1.6, 1.0, 1.4, 1.4, 1, arch=True))
        parts.append(geo.transformed(_hip_roof(2.8, 2.8, ridge + 3.2, ridge + 4.6, 0.35), np.eye(3), (bx, 0, 0)))
    return geo.merge(parts)


def _inner_quad(p0, p1, p2, p3, swatch, normal, shade=0.6) -> Part:
    return _quad(p0, p1, p2, p3, swatch, normal, shade)


def classroom_wing(rng) -> Part:
    """スタートの教室がある校舎(高等部・4 階建て). 横 50・奥行 15・軒 15.6・棟 19.4. 正面は +z.
    3 階に教室(横 ±6.3・床 8.0・天井 12.6). 正面の壁に大きな窓(横 ±2.8・床から 0.6〜3.9)があき, そこから外へ.
    当たり判定は campus.py の boxes() と同じ数字."""
    W, D, eave, ridge = 50.0, 15.0, 15.6, 19.4
    fl, ce, hx = 8.0, 12.6, 6.3
    wx, wy0, wy1 = 2.8, fl + 0.6, fl + 3.9
    zf = D / 2
    parts = [
        _box(-W / 2 - 0.3, W / 2 + 0.3, -1.5, 1.0, -D / 2 - 0.3, D / 2 + 0.3, "wall_base", 0.4, 0.7),
        _box(-W / 2 - 0.25, W / 2 + 0.25, eave - 0.55, eave, -D / 2 - 0.25, D / 2 + 0.25, "wall_base", 0.6, 0.8),
        _gable_roof(W, D, eave, ridge, 0.6, "roof_tile", "wall_cream"),
    ]
    parts += _tile_strips_gable(W / 2 + 0.6, D / 2 + 0.6, eave, ridge)
    for side in (-1, 1):
        parts.append(_mission_gable(D, eave, ridge, side * W / 2, side))
    # 外の壁: 裏・左右は箱の面. 正面は窓の穴をあけて 4 枚.
    body = _box(-W / 2, W / 2, 1.0, eave, -D / 2, D / 2, "wall_cream", 0.5, 0.95)
    keep = np.ones(len(body.t) // 1, bool)
    tri_z = body.v[body.t].mean(axis=1)[:, 2]
    keep = tri_z < zf - 0.01
    parts.append(Part(body.v, body.t[keep], body.n, body.uv))
    n_out = (0, 0, 1)
    for a, b in (((-W / 2, 1.0), (-wx, eave)), ((wx, 1.0), (W / 2, eave)), ((-wx, 1.0), (wx, wy0)),
                 ((-wx, wy1), (wx, eave))):
        parts.append(_quad((a[0], a[1], zf), (b[0], a[1], zf), (b[0], b[1], zf), (a[0], b[1], zf), "wall_cream",
                           n_out, 0.85))
    # 外の窓(4 階ぶん). 教室のところはあけておく.
    fh = (eave - 1.6) / 4
    for f in range(4):
        cy = 1.0 + fh * (f + 0.5)
        for x in np.arange(-W / 2 + 3.0, W / 2 - 2.0, 3.4):
            if abs(x) < hx + 0.8 and abs(cy - (fl + 2.2)) < 2.5:
                continue
            parts.append(_window(float(x), cy, 1.5, fh * 0.55, zf, 1, arch=f == 0))
            parts.append(_window(float(x), cy, 1.5, fh * 0.55, -D / 2, -1, arch=f == 0))
    # 教室の中(内向きの面).
    zi = zf - 0.3                                   # 正面の壁の内がわ
    zb = -D / 2 + 0.3
    parts.append(_inner_quad((-hx, fl, zb), (hx, fl, zb), (hx, fl, zi), (-hx, fl, zi), "floor_wood", (0, 1, 0), 0.55))
    parts.append(_inner_quad((-hx, ce, zb), (hx, ce, zb), (hx, ce, zi), (-hx, ce, zi), "ceiling", (0, -1, 0), 0.8))
    for sx in (-1, 1):
        x = sx * hx
        parts.append(_inner_quad((x, fl, zb), (x, ce, zb), (x, ce, zi), (x, fl, zi), "classroom_wall", (-sx, 0, 0), 0.8))
        parts.append(_inner_quad((x - sx * 0.02, fl, zb), (x - sx * 0.02, fl + 1.0, zb), (x - sx * 0.02, fl + 1.0, zi),
                                 (x - sx * 0.02, fl, zi), "wall_base", (-sx, 0, 0), 0.75))
    parts.append(_inner_quad((-hx, fl, zb), (hx, fl, zb), (hx, ce, zb), (-hx, ce, zb), "classroom_wall", (0, 0, 1), 0.8))
    parts.append(_inner_quad((-3.6, fl + 1.0, zb + 0.03), (3.6, fl + 1.0, zb + 0.03), (3.6, fl + 2.4, zb + 0.03),
                             (-3.6, fl + 2.4, zb + 0.03), "blackboard", (0, 0, 1), 0.55))
    # 正面の壁の内がわ(窓のまわり)と, 窓のあつみ(黒いわく).
    for a, b in (((-hx, fl), (-wx, ce)), ((wx, fl), (hx, ce)), ((-wx, fl), (wx, wy0)), ((-wx, wy1), (wx, ce))):
        parts.append(_inner_quad((a[0], a[1], zi), (b[0], a[1], zi), (b[0], b[1], zi), (a[0], b[1], zi),
                                 "classroom_wall", (0, 0, -1), 0.8))
    parts.append(_inner_quad((-hx, fl, zi - 0.02), (-wx - 0.4, fl, zi - 0.02), (-wx - 0.4, fl + 1.0, zi - 0.02),
                             (-hx, fl + 1.0, zi - 0.02), "wall_base", (0, 0, -1), 0.75))
    parts.append(_inner_quad((wx + 0.4, fl, zi - 0.02), (hx, fl, zi - 0.02), (hx, fl + 1.0, zi - 0.02),
                             (wx + 0.4, fl + 1.0, zi - 0.02), "wall_base", (0, 0, -1), 0.75))
    fw = 0.2
    for a, b in (((-wx - fw, wy0 - fw), (-wx, wy1 + fw)), ((wx, wy0 - fw), (wx + fw, wy1 + fw)),
                 ((-wx, wy0 - fw), (wx, wy0)), ((-wx, wy1), (wx, wy1 + fw))):
        parts.append(_box(a[0], b[0], a[1], b[1], zi - 0.08, zf + 0.04, "clock_hand", 0.4, 0.5))
    # カーテン(窓の左右, ひだのある布).
    for sx in (-1, 1):
        for k in range(6):
            x0 = sx * (wx + 0.25 + k * 0.26)
            dz = 0.1 if k % 2 == 0 else 0.0
            parts.append(_box(min(x0, x0 + sx * 0.27), max(x0, x0 + sx * 0.27), fl + 0.25, ce - 0.15,
                              zi - 0.35 - dz, zi - 0.2 - dz, "curtain", 0.55, 0.95))
    # 机と椅子(前に 2 列, うしろに 2 列).
    for cz in (2.4, 4.6, -1.6, -3.9, -5.6):
        for cx in (-4.6, -1.6, 1.6, 4.6):
            if abs(cz) < 3.0 and abs(cx) < 2.0:
                continue                            # じゅうたんのいるところは空ける
            top = fl + 0.72
            parts.append(_box(cx - 0.33, cx + 0.33, top - 0.04, top, cz - 0.25, cz + 0.25, "desk_top", 0.6, 0.9))
            for lx in (-0.29, 0.29):
                for lz in (-0.21, 0.21):
                    parts.append(_box(cx + lx - 0.02, cx + lx + 0.02, fl, top - 0.04, cz + lz - 0.02, cz + lz + 0.02,
                                      "steel", 0.4, 0.6))
            sz = cz - 0.55
            parts.append(_box(cx - 0.21, cx + 0.21, fl + 0.42, fl + 0.46, sz - 0.2, sz + 0.2, "desk_top", 0.6, 0.85))
            parts.append(_box(cx - 0.21, cx + 0.21, fl + 0.46, fl + 0.85, sz - 0.22, sz - 0.18, "desk_top", 0.6, 0.85))
            for lx in (-0.18, 0.18):
                parts.append(_box(cx + lx - 0.02, cx + lx + 0.02, fl, fl + 0.42, sz - 0.02, sz + 0.02, "steel", 0.4, 0.6))
    return geo.merge(parts)


def chalet(rng) -> Part:
    """アルプスの山小屋(ツェルマット): 白い石の 1 階, 黒っぽい木の 2・3 階, 軒の深い屋根, ベランダと花."""
    W, D = 9.0 + rng.random() * 3.0, 8.0 + rng.random() * 1.5
    e = 7.6
    ridge = e + 2.6
    parts = [_box(-W / 2, W / 2, -1.5, 2.8, -D / 2, D / 2, "stone_white", 0.5, 0.9),
             _box(-W / 2, W / 2, 2.8, e, -D / 2, D / 2, "chalet_wood", 0.45, 0.85)]
    roof = _gable_roof(W, D, e, ridge, 1.4, "roof_slate", "chalet_wood")
    parts.append(geo.transformed(roof, geo.rot_y(math.pi / 2), (0, 0, 0)) if rng.random() < 0.5 else roof)
    for y in (3.9, 6.2):
        for x in np.linspace(-W / 2 + 1.6, W / 2 - 1.6, 3):
            parts.append(_window(float(x), y, 1.1, 1.1, D / 2, 1))
            parts.append(_window(float(x), y, 1.1, 1.1, -D / 2, -1))
        # ベランダ(手すり)と, 赤い花の箱.
        parts.append(_box(-W / 2 + 0.3, W / 2 - 0.3, y - 1.1, y - 0.95, D / 2, D / 2 + 1.1, "chalet_wood", 0.5, 0.7))
        parts.append(_box(-W / 2 + 0.3, W / 2 - 0.3, y - 0.95, y - 0.3, D / 2 + 1.0, D / 2 + 1.1, "chalet_wood", 0.4, 0.6))
        parts.append(_box(-W / 2 + 0.5, W / 2 - 0.5, y - 0.3, y - 0.05, D / 2 + 0.95, D / 2 + 1.2, "roof_tile", 0.7, 0.9))
    parts.append(_window(0.0, 1.2, 1.2, 2.0, D / 2, 1, swatch="door"))
    return geo.merge(parts)


def _beam(p0, p1, w0, w1, swatch, lo=0.4, hi=0.8) -> Part:
    """2 点をむすぶ, 先が細くなる四角い柱(鉄骨・はり). どの向きでも使える."""
    p0, p1 = np.asarray(p0, float), np.asarray(p1, float)
    a = p1 - p0
    a /= max(np.linalg.norm(a), 1e-6)
    helper = np.array([0.0, 1.0, 0.0]) if abs(a[1]) < 0.9 else np.array([1.0, 0.0, 0.0])
    u = np.cross(a, helper)
    u /= np.linalg.norm(u)
    v = np.cross(a, u)
    corners = [(1, 1), (1, -1), (-1, -1), (-1, 1)]
    v0 = [p0 + (u * cu + v * cv) * w0 for cu, cv in corners]
    v1 = [p1 + (u * cu + v * cv) * w1 for cu, cv in corners]
    verts = np.array(v0 + v1)
    t = []
    for k in range(4):
        j = (k + 1) % 4
        t += [(k, j, 4 + j), (k, 4 + j, 4 + k)]
    t += [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7)]
    c = (p0 + p1) / 2
    part = _shaded(verts, t, swatch, min(p0[1], p1[1]), max(p0[1], p1[1]) + 1e-3, lo, hi, center=c)
    return part


def haussmann(rng) -> Part:
    """パリの石の建物(オスマン様式). 横 30・奥行 14・6 階・屋根(灰色のマンサード)のてっぺん 24 m. 正面は +z.
    1 階は石の店, 2 階と 5 階に鉄のバルコニー, 屋根には小さな窓と煙突."""
    W, D = 30.0, 14.0
    e, top = 19.5, 24.0
    stone = str(rng.choice(["wall_cream", "stone_paris_b", "stone_paris_c"]))
    parts = [_box(-W / 2, W / 2, -1.5, 4.5, -D / 2, D / 2, "wall_base", 0.45, 0.75),
             _box(-W / 2, W / 2, 4.5, e, -D / 2, D / 2, stone, 0.55, 0.98),
             _box(-W / 2 - 0.3, W / 2 + 0.3, e - 0.5, e, -D / 2 - 0.3, D / 2 + 0.3, "wall_base", 0.6, 0.8),
             _box(-W / 2 - 0.2, W / 2 + 0.2, 4.3, 4.8, -D / 2 - 0.2, D / 2 + 0.2, "wall_base", 0.6, 0.85)]
    # 階と階のあいだの, 細い石の帯.
    for y in (7.5, 10.5, 13.5, 16.5):
        parts.append(_box(-W / 2 - 0.08, W / 2 + 0.08, y - 0.12, y + 0.08, -D / 2 - 0.08, D / 2 + 0.08, stone, 0.5, 0.7))
    # 1 階の石積みの横のみぞ.
    for side in (-1, 1):
        for y in np.arange(0.6, 4.2, 0.75):
            zz = side * (D / 2 + 0.02)
            parts.append(_quad((-W / 2, y, zz), (W / 2, y, zz), (W / 2, y + 0.07, zz), (-W / 2, y + 0.07, zz),
                               "rock_dark", (0, 0, side), 0.5))
    # マンサード屋根: 急な下の面と, 平らな上.
    ins = 2.6
    v = [(-W / 2, e, D / 2), (W / 2, e, D / 2), (W / 2, e, -D / 2), (-W / 2, e, -D / 2),
         (-W / 2 + ins, top, D / 2 - ins), (W / 2 - ins, top, D / 2 - ins), (W / 2 - ins, top, -D / 2 + ins),
         (-W / 2 + ins, top, -D / 2 + ins)]
    t = [(0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7), (4, 5, 6), (4, 6, 7)]
    parts.append(_shaded(v, t, "roof_zinc", e, top, 0.45, 0.9, center=(0, e - 2.0, 0)))
    cols = np.arange(-W / 2 + 2.2, W / 2 - 1.5, 3.0)
    for side in (-1, 1):
        for x in cols:
            parts.append(_window(float(x), 2.2, 2.2, 3.0, side * D / 2, side, swatch="window", arch=True))
            for f in range(5):
                cy = 6.0 + f * 2.8
                parts.append(_window(float(x), cy, 1.1, 1.9, side * D / 2, side))
            # 屋根の小さな窓.
            if int((x + W) / 3.0) % 2 == 0:
                zz = side * (D / 2 - ins * 0.55)
                parts.append(_box(float(x) - 0.55, float(x) + 0.55, e + 1.0, e + 3.0, zz - 0.5, zz + 0.5, "wall_cream",
                                  0.6, 0.9))
                parts.append(_window(float(x), e + 2.0, 0.6, 1.0, zz + side * 0.5, side))
        # 鉄のバルコニー(2 階と 5 階).
        for y in (6.9, 15.3):
            zb = side * (D / 2 + 0.7)
            parts.append(_box(-W / 2 + 0.6, W / 2 - 0.6, y - 1.4, y - 1.25, min(side * D / 2, zb), max(side * D / 2, zb),
                              "wall_base", 0.5, 0.7))
            parts.append(_box(-W / 2 + 0.6, W / 2 - 0.6, y - 1.25, y - 0.4, zb - 0.06, zb + 0.06, "clock_hand", 0.4, 0.5))
    for x in (-W / 3, 0.0, W / 3):
        parts.append(_box(x - 0.8, x + 0.8, top - 0.2, top + 2.2, -1.0, 1.0, "roof_tile", 0.5, 0.8))
    return geo.merge(parts)


def arc_triomphe(rng) -> Part:
    """凱旋門のような, 大きな石の門. 門の中(近道)は横 ±4.7・高さ 15.5. 全体は横 ±9.4・高さ 24.5・奥行 ±3.5.
    横 x が道を横切る向き. 当たり判定は layout.py の _arch(パリ)と同じ数字."""
    hx_in, hx, hz, top_open, top = 4.69, 9.4, 3.5, 15.5, 24.5
    band = 19.0                                     # 柱の上の帯の高さ
    spring = top_open - hx_in                       # アーチの曲がり始め
    parts = []
    for sx in (-1, 1):
        parts.append(_box(min(sx * hx_in, sx * hx), max(sx * hx_in, sx * hx), -1.5, band, -hz, hz, "wall_cream",
                          0.5, 0.95))
        # 柱の飾り(浮き彫りの板).
        for zf in (-1, 1):
            cx = sx * (hx_in + hx) / 2
            parts.append(_window(cx, 8.5, 2.6, 5.0, zf * hz, zf, swatch="wall_base"))
    # アーチの上の石(前と後ろの面, アーチの下の曲面).
    seg = 12
    for zf in (-1, 1):
        for k in range(seg):
            a0, a1 = math.pi * k / seg, math.pi * (k + 1) / seg
            p0 = (math.cos(a0) * hx_in, spring + math.sin(a0) * hx_in)
            p1 = (math.cos(a1) * hx_in, spring + math.sin(a1) * hx_in)
            parts.append(_quad((p0[0], p0[1], zf * hz), (p1[0], p1[1], zf * hz), (p1[0], band, zf * hz),
                               (p0[0], band, zf * hz), "wall_cream", (0, 0, zf), 0.85))
            parts.append(_quad((p0[0], p0[1], -hz), (p1[0], p1[1], -hz), (p1[0], p1[1], hz), (p0[0], p0[1], hz),
                               "wall_base", (-(p0[0] + p1[0]), -(p0[1] + p1[1] - 2 * spring), 0), 0.55))
    parts.append(_box(-hx, hx, band, band + 0.6, -hz - 0.3, hz + 0.3, "wall_base", 0.6, 0.8))
    # 上の段(アティック)と, 上のふち.
    parts.append(_box(-hx, hx, band + 0.6, top - 0.6, -hz, hz, "wall_cream", 0.6, 0.95))
    parts.append(_box(-hx - 0.3, hx + 0.3, top - 0.6, top, -hz - 0.3, hz + 0.3, "wall_base", 0.6, 0.8))
    for x in np.linspace(-hx + 1.2, hx - 1.2, 8):
        for zf in (-1, 1):
            parts.append(_window(float(x), band + 2.6, 0.8, 1.2, zf * hz, zf, swatch="wall_base"))
    return geo.merge(parts)


def eiffel_tower(rng) -> Part:
    """エッフェル塔(高さ 240 m). 4 本の足 → 1 段目(58 m) → 2 段目(115 m) → 細い塔 → てっぺん."""
    H = 240.0
    parts = []
    iron = "iron"
    legs = [(sx, sz) for sx in (-1, 1) for sz in (-1, 1)]
    # 足(下の部分): ゆるく曲がりながら内がわへ.
    prof = [(0.0, 47.0, 5.0), (22.0, 36.0, 4.2), (44.0, 27.0, 3.6), (58.0, 22.0, 3.2)]
    for sx, sz in legs:
        for (y0, r0, w0), (y1, r1, w1) in zip(prof, prof[1:]):
            parts.append(_beam((sx * r0, y0, sz * r0), (sx * r1, y1, sz * r1), w0, w1, iron))
    # 足のあいだの筋かい(ななめの鉄骨)と, 横のはり.
    for side in range(4):
        rot = geo.rot_y(side * math.pi / 2)
        br = []
        for (y0, r0, _), (y1, r1, _) in zip(prof, prof[1:]):
            br.append(_beam((-r0, y0, r0), (r1, y1, r1), 0.6, 0.55, iron))
            br.append(_beam((r0, y0, r0), (-r1, y1, r1), 0.6, 0.55, iron))
        for y, r in ((22.0, 36.0), (44.0, 27.0)):
            br.append(_beam((-r, y, r), (r, y, r), 0.7, 0.7, iron))
        parts.append(geo.transformed(geo.merge(br), rot, (0, 0, 0)))
    # 足のあいだの大きなアーチ(4 面).
    for side in range(4):
        ang = side * math.pi / 2
        rot = geo.rot_y(ang)
        pts = []
        for k in range(13):
            a = math.pi * k / 12
            pts.append(np.array([math.cos(a) * 30.0, 22.0 + math.sin(a) * 24.0, 38.0]))
        arch = [_beam(pts[k], pts[k + 1], 1.1, 1.1, iron) for k in range(12)]
        parts.append(geo.transformed(geo.merge(arch), rot, (0, 0, 0)))
    # 1 段目.
    parts.append(_box(-27.0, 27.0, 57.0, 62.0, -27.0, 27.0, iron, 0.5, 0.8))
    # 中の部分: 4 本の足が近づく + ななめの筋かい.
    prof2 = [(62.0, 21.0, 2.8), (90.0, 15.0, 2.2), (115.0, 11.0, 1.8)]
    for sx, sz in legs:
        for (y0, r0, w0), (y1, r1, w1) in zip(prof2, prof2[1:]):
            parts.append(_beam((sx * r0, y0, sz * r0), (sx * r1, y1, sz * r1), w0, w1, iron))
    for side in range(4):
        rot = geo.rot_y(side * math.pi / 2)
        br = []
        for (y0, r0), (y1, r1) in (((62.0, 21.0), (90.0, 15.0)), ((90.0, 15.0), (115.0, 11.0))):
            br.append(_beam((-r0, y0, r0), (r1, y1, r1), 0.5, 0.5, iron))
            br.append(_beam((r0, y0, r0), (-r1, y1, r1), 0.5, 0.5, iron))
        parts.append(geo.transformed(geo.merge(br), rot, (0, 0, 0)))
    # 2 段目.
    parts.append(_box(-14.0, 14.0, 115.0, 119.0, -14.0, 14.0, iron, 0.5, 0.8))
    # 上の細い塔.
    prof3 = [(119.0, 10.0, 1.4), (160.0, 6.5, 1.1), (200.0, 4.2, 0.9), (226.0, 3.0, 0.7)]
    for sx, sz in legs:
        for (y0, r0, w0), (y1, r1, w1) in zip(prof3, prof3[1:]):
            parts.append(_beam((sx * r0, y0, sz * r0), (sx * r1, y1, sz * r1), w0, w1, iron))
    for side in range(4):
        rot = geo.rot_y(side * math.pi / 2)
        br = []
        for (y0, r0), (y1, r1) in zip([(p[0], p[1]) for p in prof3], [(p[0], p[1]) for p in prof3[1:]]):
            br.append(_beam((-r0, y0, r0), (r1, y1, r1), 0.35, 0.3, iron))
            br.append(_beam((r0, y0, r0), (-r1, y1, r1), 0.35, 0.3, iron))
        parts.append(geo.transformed(geo.merge(br), rot, (0, 0, 0)))
    parts.append(_box(-4.5, 4.5, 226.0, 232.0, -4.5, 4.5, iron, 0.5, 0.85))
    parts.append(_beam((0, 232.0, 0), (0, H, 0), 0.6, 0.15, iron))
    return geo.merge(parts)


BALLOON_COLORS = [("roof_tile", "meta_light"), ("house_blue", "clock_face"), ("sakura", "clock_face"),
                  ("leaf_light", "meta_light")]


def balloon(rng, style: int) -> Part:
    """気球. 中心(当たり判定の球, 半径 2.0)が原点. しま模様の球と, 下のかご."""
    a, b = BALLOON_COLORS[style % len(BALLOON_COLORS)]
    v, t = geo.icosphere(2)
    v = v * np.array([2.3, 2.6, 2.3])
    v[:, 1] += np.where(v[:, 1] < 0, v[:, 1] * 0.25, 0.0)      # 下がすぼまる形
    tv = v[t]
    ang = np.arctan2(tv.mean(1)[:, 2], tv.mean(1)[:, 0])
    stripe = (np.floor((ang + math.pi) / (2 * math.pi) * 10) % 2) == 0
    parts = [_shaded(v, t[stripe], a, -3.2, 2.6, 0.45, 0.98, center=(0, 0, 0)),
             _shaded(v, t[~stripe], b, -3.2, 2.6, 0.45, 0.98, center=(0, 0, 0))]
    parts.append(_box(-0.45, 0.45, -4.6, -3.8, -0.45, 0.45, "chalet_wood", 0.5, 0.8))
    for sx in (-1, 1):
        for sz in (-1, 1):
            parts.append(_beam((sx * 0.4, -3.8, sz * 0.4), (sx * 0.9, -2.9, sz * 0.9), 0.03, 0.03, "clock_hand"))
    return geo.merge(parts)


def pagoda(rng) -> Part:
    """五重塔(新倉山の忠霊塔のような). 朱色の柱と壁, 深い軒の黒っぽい屋根が 5 つ, てっぺんに相輪. 高さ約 34 m."""
    parts = [_box(-6.0, 6.0, -1.5, 1.2, -6.0, 6.0, "stone_white", 0.5, 0.8)]
    y = 1.2
    for k in range(5):
        w = 4.2 - k * 0.42                          # 階の半分の幅
        hgt = 4.0 if k == 0 else 3.2
        parts.append(_box(-w, w, y, y + hgt, -w, w, "vermilion", 0.45, 0.85))
        for side in (-1, 1):
            parts.append(_window(0.0, y + hgt * 0.45, w * 0.7, hgt * 0.55, side * w, side, swatch="door"))
            parts.append(_window_x(0.0, y + hgt * 0.45, w * 0.7, hgt * 0.55, side * w, side, swatch="door"))
        # 屋根: 深い軒(四すみが少し上がる).
        ro = w + 2.3
        ry = y + hgt
        v = [(-ro, ry - 0.2, ro), (ro, ry - 0.2, ro), (ro, ry - 0.2, -ro), (-ro, ry - 0.2, -ro),
             (-w * 0.55, ry + 1.5, w * 0.55), (w * 0.55, ry + 1.5, w * 0.55), (w * 0.55, ry + 1.5, -w * 0.55),
             (-w * 0.55, ry + 1.5, -w * 0.55)]
        v = [(a, b + (0.45 if abs(a) > w and abs(c) > w else 0.0), c) for a, b, c in v]
        t = [(0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7), (4, 5, 6), (4, 6, 7)]
        parts.append(_shaded(v, t, "roof_copper", ry - 0.2, ry + 1.5, 0.4, 0.8, center=(0, ry - 2.0, 0)))
        parts.append(_shaded([v[0], v[1], v[2], v[3]], [(0, 1, 2), (0, 2, 3)], "vermilion", ry - 1, ry, 0.35, 0.35,
                             center=(0, ry + 1.0, 0)))
        y = ry + 1.5
    # 相輪(てっぺんの金の飾り).
    parts.append(_beam((0, y, 0), (0, y + 7.5, 0), 0.35, 0.2, "acacia_gold"))
    for k in range(6):
        parts.append(_box(-0.6, 0.6, y + 1.0 + k * 0.9, y + 1.15 + k * 0.9, -0.6, 0.6, "acacia_gold", 0.6, 0.9))
    return geo.merge(parts)


def golden_gate(rng) -> Part:
    """ゴールデンゲートブリッジのような赤い吊り橋(横 x が橋の向き. 原点は道の中心の水面).
    塔は x = ±58(高さ 84), 橋げたは高さ 27〜31・奥行 ±8, 左はし -250・右はし +470."""
    import goldengate as gg
    parts = []
    o = "gg_orange"
    y0, y1 = gg.DECK
    x0, x1 = gg.SPAN
    # 橋げた(上は道路, 横は赤いはり, 下はトラス).
    parts.append(_box(x0, x1, y1 - 0.4, y1, -gg.DECK_HALF, gg.DECK_HALF, "asphalt", 0.5, 0.7))
    parts.append(_box(x0, x1, y0, y1 - 0.4, -gg.DECK_HALF, -gg.DECK_HALF + 0.6, o, 0.45, 0.8))
    parts.append(_box(x0, x1, y0, y1 - 0.4, gg.DECK_HALF - 0.6, gg.DECK_HALF, o, 0.45, 0.8))
    parts.append(_box(x0, x1, y0, y0 + 0.4, -gg.DECK_HALF, gg.DECK_HALF, o, 0.4, 0.6))
    for x in range(int(x0), int(x1), 8):
        for zs in (-1, 1):
            z = zs * (gg.DECK_HALF - 0.3)
            parts.append(_beam((x, y0, z), (x + 8, y1 - 0.4, z), 0.12, 0.12, o, 0.35, 0.6))
    for zs in (-1, 1):                                     # 手すり
        z = zs * (gg.DECK_HALF + 0.05)
        parts.append(_box(x0, x1, y1, y1 + 1.1, z - 0.05, z + 0.05, o, 0.6, 0.8))
    # 2 本の塔(足が 2 本. 横の門形のはりが 4 段).
    for tx in (-gg.TOWER_X, gg.TOWER_X):
        for zs in (-1, 1):
            z = zs * (gg.DECK_HALF + 1.6)
            parts.append(_beam((tx, -6.0, z), (tx, gg.TOWER_TOP, z), 2.6, 1.9, o, 0.4, 0.9))
        for yb in (y1 + 6.0, 50.0, 66.0, gg.TOWER_TOP - 3.0):
            parts.append(_box(tx - 1.6, tx + 1.6, yb - 1.4, yb + 1.4, -gg.DECK_HALF - 1.6, gg.DECK_HALF + 1.6, o,
                              0.45, 0.85))
        parts.append(_box(tx - 4.0, tx + 4.0, -6.0, 2.0, -gg.DECK_HALF - 5.0, gg.DECK_HALF + 5.0, "rock", 0.4, 0.7))
    # 太い主ケーブル(まん中は下がる)と, たてのつり下げケーブル.
    def cable_y(x):
        if -gg.TOWER_X <= x <= gg.TOWER_X:
            u = x / gg.TOWER_X
            return y1 + 2.5 + (gg.TOWER_TOP - 2.0 - y1 - 2.5) * u * u
        end = x0 if x < 0 else x1
        tx = -gg.TOWER_X if x < 0 else gg.TOWER_X
        u = (x - end) / (tx - end)
        return y1 + 1.0 + (gg.TOWER_TOP - 2.0 - y1 - 1.0) * u ** 1.6
    xs = list(range(int(x0), int(x1) + 1, 6))
    for zs in (-1, 1):
        z = zs * (gg.DECK_HALF + 1.6)
        for xa, xb in zip(xs, xs[1:]):
            parts.append(_beam((xa, cable_y(xa), z), (xb, cable_y(xb), z), 0.45, 0.45, o, 0.5, 0.8))
        for x in xs[1:-1:2]:
            if cable_y(x) - y1 > 1.5:
                parts.append(_beam((x, y1, z), (x, cable_y(x), z), 0.07, 0.07, o, 0.5, 0.7))
    return geo.merge(parts)


def hoodoo(rng) -> Part:
    """グランドキャニオンの岩の塔(フードゥー): 地層の色の帯をかさねた, ごつごつの柱. 上に平らな帽子の岩.
    当たり判定は氷の柱と同じ(半径 2.0・高さ 26)."""
    parts = []
    y = -1.0
    bands = [("canyon_dark", 5.0, 2.6), ("canyon_red", 6.0, 2.3), ("canyon_cream", 3.0, 2.0), ("canyon_red", 5.0, 1.9),
             ("canyon_dark", 3.0, 1.6), ("canyon_red", 4.0, 1.5)]
    for sw, hgt, r in bands:
        v, t = geo.cylinder(7, 2, r * (1 + (rng.random() - 0.5) * 0.15), r * 0.92, hgt)
        v[:, 0] += (rng.random(len(v)) - 0.5) * 0.4
        v[:, 2] += (rng.random(len(v)) - 0.5) * 0.4
        v[:, 1] += y
        parts.append(_faceted(v, t, sw, y + hgt, base=y))
        y += hgt
    cv, ct = capped_cylinder(7, 1, 2.7, 2.4, 1.6)
    cv[:, 1] += y
    parts.append(_faceted(cv, ct, "canyon_cream", y + 1.6, base=y))
    return geo.merge(parts)


def tree_meta(rng) -> Part:
    """メタセコイア: 細長い円すい形の, 黄緑の木(校舎のそば)."""
    h = 13.0 + rng.random() * 3.0
    parts = [trunk(h * 0.35, 0.35, 0.25, "trunk")]
    centers, radii = [], []
    for k in range(7):
        f = k / 6
        centers.append((0, h * (0.25 + 0.68 * f), 0))
        radii.append(2.6 * (1 - f * 0.82) + 0.3)
    parts.append(blob_cluster(rng, centers, radii, "meta", (0, h * 0.4, 0), noise_amp=0.18, squash=1.15))
    return geo.merge(parts)


def clock_tower(rng) -> Part:
    """時計台. 本体は横 60・奥行 16・軒 10.5・棟 15.2. まん中の塔は 9 m 角で, 高さ 25 m, 屋根の先 31.5 m.
    時計は塔の 4 面の, 地面から 20 m(まん中)."""
    W, D, eave, ridge = 60.0, 16.0, 10.5, 15.2
    parts = _hall_body(rng, W, D, eave, ridge, floors=2, portico_at=0.0, spacing=3.9, big_entrance=True)
    s = 4.5
    top = 25.0
    parts.append(_box(-s, s, 1.0, top, -s, s, "wall_cream", 0.55, 0.98))
    parts.append(_box(-s - 0.35, s + 0.35, top - 0.6, top, -s - 0.35, s + 0.35, "wall_base", 0.6, 0.8))
    parts.append(_box(-s - 0.25, s + 0.25, 16.0, 16.5, -s - 0.25, s + 0.25, "wall_base", 0.6, 0.8))
    # 塔の上の屋根(四角すい)と, てっぺんの飾り.
    hr = _hip_roof(2 * s, 2 * s, top, 31.5, 0.7)
    parts.append(hr)
    fv, ft = geo.cylinder(6, 1, 0.18, 0.05, 2.0)
    parts.append(_shaded(fv + np.array([0, 31.4, 0]), ft, "clock_hand", 31.4, 33.4, 0.4, 0.6))
    # 時計(4 面) と, 鐘のところのアーチの窓.
    cy, cr = 20.0, 2.3
    for ang in (0.0, math.pi / 2, math.pi, -math.pi / 2):
        face = []
        seg = 16
        ring = [(math.cos(2 * math.pi * k / seg) * cr, cy + math.sin(2 * math.pi * k / seg) * cr, s + 0.06)
                for k in range(seg)]
        v = np.array([(0, cy, s + 0.06)] + ring, float)
        t = np.array([(0, k + 1, (k + 1) % seg + 1) for k in range(seg)])
        face.append(_shaded(v, t, "clock_face", 0, 1, 0.9, 0.9, center=(0, cy, s - 1)))
        # ふち(濃い色の輪)
        rim = []
        for k in range(seg):
            a0, a1 = 2 * math.pi * k / seg, 2 * math.pi * (k + 1) / seg
            r0, r1 = cr, cr + 0.3
            rim.append(_quad((math.cos(a0) * r0, cy + math.sin(a0) * r0, s + 0.07),
                             (math.cos(a1) * r0, cy + math.sin(a1) * r0, s + 0.07),
                             (math.cos(a1) * r1, cy + math.sin(a1) * r1, s + 0.07),
                             (math.cos(a0) * r1, cy + math.sin(a0) * r1, s + 0.07), "clock_hand", (0, 0, 1), 0.5))
        face += rim
        # 針(10 時 10 分).
        for length, width, angle in ((1.3, 0.22, math.radians(150)), (1.9, 0.14, math.radians(30))):
            dx, dy = math.cos(angle), math.sin(angle)
            nx, ny = -dy * width / 2, dx * width / 2
            face.append(_quad((nx, cy + ny, s + 0.1), (-nx, cy - ny, s + 0.1),
                              (dx * length - nx, cy + dy * length - ny, s + 0.1),
                              (dx * length + nx, cy + dy * length + ny, s + 0.1), "clock_hand", (0, 0, 1), 0.5))
        face.append(_window(0.0, 23.0, 1.6, 1.4, s, 1, arch=True))
        face.append(_window(0.0, 13.0, 1.6, 2.4, s, 1, arch=True))
        parts.append(geo.transformed(geo.merge(face), geo.rot_y(ang), (0, 0, 0)))
    return geo.merge(parts)


HOUSE_STYLES = [("house_white", "roof_gray"), ("house_beige", "roof_brown"), ("house_pink", "roof_gray"),
                ("house_blue", "roof_blue")]


def house(rng, style: int) -> Part:
    """住宅地の家(2 階建て). 横 9・奥行 8・軒 5.4・棟 7.8. 正面は +z."""
    wall, roof = HOUSE_STYLES[style % len(HOUSE_STYLES)]
    W, D, eave, ridge = 9.0, 8.0, 5.4, 7.8
    parts = [_box(-W / 2, W / 2, -1.2, eave, -D / 2, D / 2, wall, 0.55, 0.95),
             _gable_roof(W, D, eave, ridge, 0.5, roof, wall)]
    for cx in (-2.2, 2.2):
        parts.append(_window(cx, 4.1, 1.3, 1.1, D / 2, 1))
        parts.append(_window(cx, 4.1, 1.3, 1.1, -D / 2, -1))
    parts.append(_window(-2.2, 1.5, 1.6, 1.3, D / 2, 1))
    parts.append(_window(2.0, 1.1, 1.0, 2.0, D / 2, 1, swatch="door"))
    for side in (-1, 1):
        parts.append(_window_x(0.0, 3.9, 1.0, 1.0, side * W / 2, side))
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
    if name == "CampusHallLong":
        return campus_hall(rng, "long")
    if name == "CampusHallShort":
        return campus_hall(rng, "short")
    if name == "TreeMeta":
        return tree_meta(rng)
    if name == "Chalet":
        return chalet(rng)
    if name == "Hoodoo":
        return hoodoo(rng)
    if name == "GoldenGate":
        return golden_gate(rng)
    if name == "Pagoda":
        return pagoda(rng)
    if name == "Haussmann":
        return haussmann(rng)
    if name == "ArcTriomphe":
        return arc_triomphe(rng)
    if name == "EiffelTower":
        return eiffel_tower(rng)
    if name == "Balloon":
        balloon.counter = getattr(balloon, "counter", -1) + 1
        return balloon(rng, balloon.counter)
    if name == "ClassroomWing":
        return classroom_wing(rng)
    if name == "CourtyardWing":
        return campus_hall(rng, "low")
    if name == "ClockTower":
        return clock_tower(rng)
    if name == "House":
        house.counter = getattr(house, "counter", -1) + 1
        return house(rng, house.counter)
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
    "CampusHallLong": dict(shadow=0.0, spacing=999.0, height=16.2),
    "CampusHallShort": dict(shadow=0.0, spacing=999.0, height=19.4),
    "TreeMeta": dict(shadow=2.4, spacing=999.0, height=14.0),
    "ClassroomWing": dict(shadow=0.0, spacing=999.0, height=19.4),
    "Chalet": dict(shadow=4.0, spacing=36.0, height=10.0),
    "Haussmann": dict(shadow=0.0, spacing=999.0, height=24.0),
    "Pagoda": dict(shadow=0.0, spacing=999.0, height=34.0),
    "GoldenGate": dict(shadow=0.0, spacing=999.0, height=84.0),
    "Hoodoo": dict(shadow=0.0, spacing=999.0, height=27.0),
    "ArcTriomphe": dict(shadow=0.0, spacing=999.0, height=24.5),
    "EiffelTower": dict(shadow=0.0, spacing=999.0, height=240.0),
    "Balloon": dict(shadow=0.0, spacing=999.0, height=5.0),
    "CourtyardWing": dict(shadow=0.0, spacing=999.0, height=10.2),
    "ClockTower": dict(shadow=0.0, spacing=999.0, height=31.5),
    "House": dict(shadow=0.0, spacing=999.0, height=7.8),
}

# 置き場所を地形が決める小物(ランダムには置かない). build_courses.py が障害物と一緒に置く.
PLACED_PROPS = {"Log", "StoneArch", "StoneFloat", "IceSpike", "CampusHallLong", "CampusHallShort", "ClockTower",
                "House", "TreeMeta", "ClassroomWing", "CourtyardWing", "Haussmann", "ArcTriomphe", "EiffelTower",
                "Balloon", "Pagoda", "GoldenGate", "Hoodoo"}
# 光る小物(アプリでは光る材質で描く).
GLOW_PROPS = {"LanternGround"}
