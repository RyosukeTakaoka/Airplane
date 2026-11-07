"""魔法のじゅうたん(と, 宝石・灯り・形のちがうゲート)を作る.

使い方:
    python Tools/blender/build_carpet.py            # USDZ と柄の画像
    python Tools/blender/build_carpet.py --render   # 確認用の画像も描く(docs/images/carpet)

## じゅうたんの作り方
じゅうたんは, 前から後ろへ 10 枚の「帯」(Strip_0〜9)に分けて書き出す. アプリは帯を 1 枚ずつ
少しずつ傾けてつなぐので, 波のようにひらひら揺れる(1 枚の板を毎コマ作り直すより軽い).
帯 i は z = 前のはし + i × (長さ / 10) から始まる. 一番前と一番後ろの帯には房(ふさ)が付く.

大きさ: 長さ 1.9 m(z), はば 1.25 m(x), 厚さ 3 cm. 前は -Z(ゲームの「前」).

## 柄
ペルシャじゅうたんのような柄を, 数式で描く: ふちの帯(つる草の模様), 四すみの飾り,
まん中のメダリオン(八角の星と花), 地の小さな花の模様. 色の組み合わせは 3 つ(あかね・るり・こがね).
"""

from __future__ import annotations

import math
import os
import sys

import bpy  # noqa: F401
import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import common  # noqa: E402
import geo  # noqa: E402
from geo import Part  # noqa: E402

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
MODEL_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Models")
TEX_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Textures")
PREVIEW_DIR = os.path.join(REPO, "docs", "images", "carpet")

LENGTH, WIDTH, THICK = 1.9, 1.25, 0.03
STRIPS = 10

PALETTES = {
    # 地の色, ふちの色, メダリオンの色, 金, 濃い線, 明るい差し色
    "akane": dict(field=(0.62, 0.08, 0.10), border=(0.10, 0.14, 0.34), medal=(0.10, 0.18, 0.40),
                  gold=(0.95, 0.72, 0.28), line=(0.12, 0.05, 0.06), accent=(0.95, 0.90, 0.78)),
    "ruri": dict(field=(0.10, 0.18, 0.46), border=(0.58, 0.10, 0.12), medal=(0.70, 0.14, 0.14),
                 gold=(0.96, 0.78, 0.34), line=(0.05, 0.06, 0.14), accent=(0.94, 0.92, 0.84)),
    "kogane": dict(field=(0.86, 0.62, 0.20), border=(0.52, 0.08, 0.10), medal=(0.12, 0.30, 0.38),
                   gold=(1.0, 0.92, 0.62), line=(0.30, 0.10, 0.04), accent=(0.98, 0.96, 0.88)),
}


def lin(c):
    return common.srgb_to_linear(np.array(c, dtype=float))


def pattern(name: str, w: int = 640, h: int = 1024) -> np.ndarray:
    """じゅうたんの柄(sRGB). 画像の上が じゅうたんの前."""
    pal = {k: np.array(v) for k, v in PALETTES[name].items()}
    yy, xx = np.mgrid[0:h, 0:w].astype(float)
    u = (xx + 0.5) / w           # 0..1 横
    v = (yy + 0.5) / h           # 0..1 縦
    # ふちからの距離(じゅうたんの短い辺の長さを 1 として).
    ex = np.minimum(u, 1 - u) * WIDTH
    ey = np.minimum(v, 1 - v) * LENGTH
    edge = np.minimum(ex, ey)
    img = np.ones((h, w, 3)) * pal["field"]

    def put(mask, color, alpha=1.0):
        nonlocal img
        m = np.clip(mask, 0, 1)[..., None] * alpha
        img = img * (1 - m) + np.array(color)[None, None, :] * m

    # 地: 小さな花(ひし形の格子に 4 枚の花びら).
    gu, gv = u * WIDTH / 0.11, v * LENGTH / 0.11
    fu, fv = gu - np.floor(gu) - 0.5, gv - np.floor(gv) - 0.5
    shift = (np.floor(gu) + np.floor(gv)) % 2
    r = np.hypot(fu, fv)
    petal = common.smoothstep(0.22, 0.16, r * (1 + 0.6 * np.cos(4 * np.arctan2(fv, fu))))
    put(petal * (shift == 0), pal["accent"], 0.55)
    put(common.smoothstep(0.08, 0.05, r) * (shift == 0), pal["gold"])
    put(common.smoothstep(0.06, 0.03, r) * (shift == 1), pal["line"], 0.6)

    # まん中のメダリオン: 八角の星 + 花びら + 中心の花.
    cx, cy = (u - 0.5) * WIDTH, (v - 0.5) * LENGTH
    ang = np.arctan2(cy, cx)
    rad = np.hypot(cx, cy * 0.92)
    star = 0.36 + 0.07 * np.abs(np.cos(4 * ang)) ** 0.6
    put(common.smoothstep(star + 0.01, star - 0.01, rad), pal["line"])
    put(common.smoothstep(star - 0.005, star - 0.025, rad), pal["medal"])
    ring = np.abs(rad - 0.26)
    put(common.smoothstep(0.012, 0.004, ring), pal["gold"])
    petals = 0.18 + 0.05 * np.cos(8 * ang)
    put(common.smoothstep(petals + 0.01, petals - 0.01, rad), pal["field"])
    put(common.smoothstep(0.012, 0.0, np.abs(rad - petals)), pal["gold"])
    put(common.smoothstep(0.075, 0.06, rad), pal["gold"])
    put(common.smoothstep(0.045, 0.03, rad), pal["border"])
    # メダリオンの上下の飾り(しずく形).
    for sgn in (-1, 1):
        dy = cy - sgn * 0.52
        drop = np.hypot(cx * 1.8, dy * np.where(sgn * dy > 0, 1.4, 0.9))
        put(common.smoothstep(0.075, 0.06, drop), pal["medal"])
        put(common.smoothstep(0.03, 0.02, drop), pal["gold"])

    # 四すみの飾り(四分の一のメダリオン).
    for sx in (0, 1):
        for sy in (0, 1):
            qx = (u - sx) * WIDTH
            qy = (v - sy) * LENGTH
            qr = np.hypot(qx, qy)
            put(common.smoothstep(0.31, 0.29, qr), pal["medal"])
            put(common.smoothstep(0.01, 0.0, np.abs(qr - 0.24)), pal["gold"])

    # ふちの帯: 外側の細い線, 太い帯(つる草の波), 内側の細い線.
    put(common.smoothstep(0.155, 0.150, edge), pal["line"])
    put(common.smoothstep(0.145, 0.140, edge), pal["border"])
    along = np.where(ex < ey, v * LENGTH, u * WIDTH)
    across = edge
    vine = np.abs(across - (0.08 + 0.025 * np.sin(along / 0.09 * math.pi)))
    put(common.smoothstep(0.009, 0.003, vine) * (edge < 0.14), pal["gold"])
    leaf_phase = np.abs(((along / 0.09) % 2) - 1)
    leaf = np.hypot((leaf_phase - 0.5) * 0.09, across - 0.08)
    put(common.smoothstep(0.022, 0.016, leaf) * (edge < 0.14), pal["accent"], 0.85)
    put(common.smoothstep(0.035, 0.03, edge) * (edge > 0.012), pal["gold"])
    put(common.smoothstep(0.012, 0.008, edge), pal["line"])

    # 織り目: 細かい縦横の糸のむらと, 毛足のざらつき.
    weave = (np.sin(xx * math.pi * 0.9) * 0.5 + 0.5) * (np.sin(yy * math.pi * 0.9) * 0.5 + 0.5)
    fuzz = common.fbm(h, w, (60, 40), 3, 7)
    shade = 0.88 + weave * 0.08 + (fuzz - 0.5) * 0.14
    img = img * shade[..., None]
    return np.clip(img, 0, 1)


def strip_part(i: int) -> Part:
    """帯 i(前から i 番目). 上の面・下の面・まわりの面. UV は柄の画像の該当部分."""
    z0 = -LENGTH / 2 + LENGTH * i / STRIPS
    z1 = z0 + LENGTH / STRIPS
    nx = 12
    xs = np.linspace(-WIDTH / 2, WIDTH / 2, nx + 1)
    zs = np.linspace(z0, z1, 3)
    verts, norms, uvs, tris = [], [], [], []

    def add_grid(y, up):
        base = len(verts)
        for z in zs:
            for x in xs:
                verts.append((x, y, z))
                norms.append((0, 1 if up else -1, 0))
                # 画像の上(v = 1)がじゅうたんの前(-Z).
                uvs.append(((x + WIDTH / 2) / WIDTH, 1 - (z + LENGTH / 2) / LENGTH))
        for r in range(len(zs) - 1):
            for c in range(nx):
                a = base + r * (nx + 1) + c
                b, d, e = a + 1, a + nx + 1, a + nx + 2
                tris.extend([(a, d, b), (b, d, e)] if up else [(a, b, d), (b, e, d)])

    add_grid(THICK / 2, True)
    add_grid(-THICK / 2, False)
    # 左右のふち.
    for side in (-1, 1):
        x = side * WIDTH / 2
        base = len(verts)
        for z in zs:
            for y in (-THICK / 2, THICK / 2):
                verts.append((x, y, z))
                norms.append((side, 0, 0))
                uvs.append((0.0 if side < 0 else 1.0, 1 - (z + LENGTH / 2) / LENGTH))
        for r in range(len(zs) - 1):
            a = base + r * 2
            quad = [(a, a + 2, a + 1), (a + 1, a + 2, a + 3)]
            tris.extend(quad if side > 0 else [t[::-1] for t in quad])
    part = Part(np.array(verts, float), np.array(tris, int), np.array(norms, float), np.array(uvs, float))
    if i in (0, STRIPS - 1):
        part = geo.merge([part, tassels(front=(i == 0))])
    return part


def tassels(front: bool) -> Part:
    """房: 細い糸の束が, はしから 9 cm 垂れる. 柄の画像の「金」のところを UV で指す."""
    rng = np.random.default_rng(5 if front else 6)
    z = -LENGTH / 2 if front else LENGTH / 2
    sgn = -1 if front else 1
    parts = []
    for k in range(18):
        x = -WIDTH / 2 + 0.05 + (WIDTH - 0.1) * k / 17
        length = 0.08 + rng.random() * 0.025
        v, t = geo.cylinder(5, 3, 0.012, 0.018, length)
        v = v @ geo.rot_x(math.radians(90 * sgn + 15 * sgn)).T
        v += np.array([x, 0.0, z])
        n = geo.vertex_normals(v, t)
        uv = np.tile([[0.5, 0.995 if front else 0.005]], (len(v), 1))  # 外の細い線(濃い色)の近く
        parts.append(Part(v, t, n, uv))
        # 結び目.
        bv, bt = geo.icosphere(1)
        bv = bv * 0.016 + np.array([x, 0.0, z + sgn * 0.012])
        parts.append(Part(bv, bt, geo.normalize(bv - np.array([x, 0.0, z + sgn * 0.012])),
                          np.tile([[0.5, 0.97 if front else 0.03]], (len(bv), 1))))
    return geo.merge(parts)


def polygon_ring(sides: int, minor: float = 0.085, rotate: float = 0.0) -> Part:
    """角のある輪(六角形・ひし形). XY 平面にあり, 穴は Z 方向. 外接円の半径 1."""
    nv = 10
    verts, normals, uvs = [], [], []
    for i in range(sides + 1):
        a = 2 * math.pi * i / sides + rotate
        ca, sa = math.cos(a), math.sin(a)
        for j in range(nv + 1):
            b = 2 * math.pi * j / nv
            cb, sb = math.cos(b), math.sin(b)
            verts.append(((1 + minor * cb) * ca, (1 + minor * cb) * sa, minor * sb))
            normals.append((cb * ca, cb * sa, sb))
            uvs.append((i / sides, j / nv))
    tris = []
    for i in range(sides):
        for j in range(nv):
            a = i * (nv + 1) + j
            b = (i + 1) * (nv + 1) + j
            tris += [(a, b, a + 1), (a + 1, b, b + 1)]
    # 角ごとに頂点が 1 列なので, 辺はまっすぐ. 角の丸みは法線で少しだけ.
    return Part(np.array(verts), np.array(tris), np.array(normals), np.array(uvs))


def gem() -> Part:
    """宝石: 上が低く下が長い八角のカット. 高さ 1(中心が 0)."""
    sides = 8
    top_y, girdle_y, bottom_y = 0.32, 0.12, -0.62
    top_r, girdle_r = 0.30, 0.48
    verts = [(0, top_y, 0)]
    for k in range(sides):
        a = 2 * math.pi * k / sides
        verts.append((math.cos(a) * top_r, top_y, math.sin(a) * top_r))
    for k in range(sides):
        a = 2 * math.pi * (k + 0.5) / sides
        verts.append((math.cos(a) * girdle_r, girdle_y, math.sin(a) * girdle_r))
    verts.append((0, bottom_y, 0))
    tris = []
    for k in range(sides):
        a, b = 1 + k, 1 + (k + 1) % sides
        c = 1 + sides + k
        tris += [(0, b, a), (a, b, c)]
        c2 = 1 + sides + (k + 1) % sides
        tris += [(b, c2, c)]
        tris += [(c, c2, 1 + 2 * sides)]
    v = np.array(verts, float)
    t = np.array(tris, int)
    tv = v[t.ravel()]
    tt = np.arange(len(tv)).reshape(-1, 3)
    fn = np.cross(tv[tt[:, 1]] - tv[tt[:, 0]], tv[tt[:, 2]] - tv[tt[:, 0]])
    fn = geo.normalize(fn)
    # 外向きにそろえる.
    center = tv.reshape(-1, 3, 3).mean(1)
    flip = np.sum(fn * center, axis=1) < 0
    tt[flip] = tt[flip][:, ::-1]
    fn[flip] *= -1
    n = np.repeat(fn, 3, axis=0)
    uv = np.stack([np.zeros(len(tv)), (tv[:, 1] + 0.62) / 0.94], 1)
    return Part(tv, tt, n, uv)


def sky_lantern() -> Part:
    """空に浮かぶ灯り(紙の袋): 下が少しすぼまった四角い筒. 高さ 1.1 m. 下は開いている."""
    v, t = geo.cylinder(4, 4, 0.42, 0.50, 1.1, cap_top=True)
    v = v @ geo.rot_y(math.pi / 4).T
    v[:, 1] -= 0.45
    # 胴をふくらませる.
    f = (v[:, 1] + 0.45) / 1.1
    bulge = 1 + 0.12 * np.sin(np.clip(f, 0, 1) * math.pi)
    v[:, 0] *= bulge
    v[:, 2] *= bulge
    n = geo.vertex_normals(v, t)
    uv = np.stack([np.zeros(len(v)), np.clip(f, 0, 1)], 1)
    # 内がわからも見えるように裏の面も.
    t2 = np.concatenate([t, t[:, ::-1]])
    return Part(v, t2, n, uv)


def wave_angles(phase: float, amp: float = 0.07) -> list[float]:
    """帯ごとの傾き(前から順に足していく). アプリの CarpetRig と同じ式."""
    return [amp * math.sin(phase - i * 0.75) * (0.4 + 0.6 * i / (STRIPS - 1)) for i in range(STRIPS)]


def carpet_part(phase: float = 0.0) -> Part:
    """波打たせたじゅうたん 1 枚(帯をつないだもの). 確認画像用."""
    parts = []
    step = LENGTH / STRIPS
    pos = np.array([0.0, 0.0, -LENGTH / 2])
    total = 0.0
    for i, a in enumerate(wave_angles(phase)):
        total += a
        z0 = -LENGTH / 2 + step * i
        m = geo.rot_x(total)
        part = strip_part(i)
        part.v = (part.v - np.array([0, 0, z0])) @ m.T + pos
        part.n = part.n @ m.T
        parts.append(part)
        pos = pos + m @ np.array([0.0, 0.0, step])
    return geo.merge(parts)


def bird_parts():
    """鳥(体と, 左右のつばさ). つばさは付け根が原点(アプリが付け根を軸にはばたかせる).
    体の長さ 1 m・つばさの片がわ 1.3 m. 前は -Z."""
    bv, bt = geo.icosphere(2)
    body_v = bv * np.array([0.17, 0.15, 0.5])
    head_v = bv * 0.13 + np.array([0, 0.06, -0.48])
    beak_v, beak_t = geo.cylinder(5, 1, 0.035, 0.0, 0.14)
    beak_v = beak_v @ geo.rot_x(math.radians(-90)).T + np.array([0, 0.05, -0.6])
    tail_v = np.array([[0, 0.02, 0.4], [-0.16, 0.0, 0.72], [0.16, 0.0, 0.72]])
    tail_t = np.array([[0, 1, 2], [0, 2, 1]])

    def part(v, t, shade):
        n = geo.vertex_normals(v, t)
        return Part(v, t, n, np.tile([[0.5, shade]], (len(v), 1)))

    body = geo.merge([part(body_v, bt, 0.6), part(head_v, bt.copy(), 0.65), part(beak_v, beak_t, 0.95),
                      part(tail_v, tail_t, 0.4)])

    def wing(sign):
        # 付け根(x = 0)から先へ, はばが細くなる 2 つの面. 少し後ろへ反る.
        pts = [(0, 0, -0.18), (0, 0, 0.16), (0.7, 0.02, 0.22), (0.75, 0.03, -0.12), (1.3, 0.0, 0.18)]
        v = np.array([(sign * x, y, z) for x, y, z in pts], float)
        t = np.array([[0, 1, 2], [0, 2, 3], [3, 2, 4]])
        if sign < 0:
            t = t[:, ::-1]
        t = np.concatenate([t, t[:, ::-1]])
        n = np.tile([0.0, 1.0, 0.0], (len(v), 1))
        return Part(v, t, n, np.tile([[0.5, 0.5]], (len(v), 1)))

    return body, wing(-1), wing(1)


def build() -> None:
    common.reset_scene()
    os.makedirs(TEX_DIR, exist_ok=True)
    for name in PALETTES:
        common.write_png(os.path.join(TEX_DIR, f"Carpet_{name}.png"), pattern(name))
    mat = common.make_pbr_material("CarpetMat", base_tex=os.path.join(TEX_DIR, "Carpet_akane.png"), roughness=0.95)
    objs = [geo.to_blender_mesh(f"Strip_{i}", strip_part(i), [mat]) for i in range(STRIPS)]
    common.export_usd(os.path.join(MODEL_DIR, "Carpet.usdz"), objs)

    common.reset_scene()
    gold = common.make_pbr_material("GateGold", base_color=(1.0, 0.75, 0.25), roughness=0.3, metallic=1.0)
    hexa = geo.to_blender_mesh("RingHex", polygon_ring(6, 0.075), [gold])
    common.export_usd(os.path.join(MODEL_DIR, "RingHex.usdz"), [hexa])
    common.reset_scene()
    gold = common.make_pbr_material("GateGold", base_color=(1.0, 0.75, 0.25), roughness=0.3, metallic=1.0)
    dia = geo.to_blender_mesh("RingDiamond", polygon_ring(4, 0.08), [gold])
    common.export_usd(os.path.join(MODEL_DIR, "RingDiamond.usdz"), [dia])
    common.reset_scene()
    jewel = common.make_pbr_material("Gem", base_color=(0.3, 0.9, 1.0), roughness=0.1)
    g = geo.to_blender_mesh("Gem", gem(), [jewel])
    common.export_usd(os.path.join(MODEL_DIR, "Gem.usdz"), [g])
    common.reset_scene()
    paper = common.make_pbr_material("Lantern", base_color=(1.0, 0.7, 0.35), roughness=0.9)
    lt = geo.to_blender_mesh("Lantern", sky_lantern(), [paper])
    common.export_usd(os.path.join(MODEL_DIR, "Lantern.usdz"), [lt])
    common.reset_scene()
    feather = common.make_pbr_material("Feather", base_color=(0.9, 0.9, 0.9), roughness=0.8)
    b, wl, wr = bird_parts()
    objs = [geo.to_blender_mesh("Body", b, [feather]), geo.to_blender_mesh("WingL", wl, [feather]),
            geo.to_blender_mesh("WingR", wr, [feather])]
    common.export_usd(os.path.join(MODEL_DIR, "Bird.usdz"), objs)
    # 虹色の輪の色(輪にそって 1 周する).
    u = np.linspace(0, 1, 256)
    hues = np.stack([0.5 + 0.5 * np.cos(2 * math.pi * (u - k / 3)) for k in range(3)], 1)
    hues = 0.25 + 0.75 * hues
    common.write_png(os.path.join(TEX_DIR, "Ring_Rainbow.png"), np.repeat(hues[None, :, :], 8, axis=0))
    print("carpet, gates, gem, lantern: done")


def render_preview() -> None:
    """じゅうたん 3 色と, 宝石・ゲートの確認画像."""
    common.reset_scene()
    common.setup_cycles(1600, 900, samples=48)
    common.sky_world(sun_elevation_deg=40, sun_rotation_deg=200, strength=0.3, sun_energy=3.2)
    for k, name in enumerate(PALETTES):
        mat = common.make_pbr_material(f"C_{name}", base_tex=os.path.join(TEX_DIR, f"Carpet_{name}.png"), roughness=0.95)
        o = geo.to_blender_mesh(f"C{name}", carpet_part(phase=k * 1.7), [mat])
        o.location = ((k - 1) * 1.6, 0.0, 0.6)
        o.rotation_euler = (0, math.radians(-12 + 12 * k), math.radians(25))
    floor = geo.to_blender_mesh("Floor", Part(np.array([(-6, 0, -6), (6, 0, -6), (6, 0, 6), (-6, 0, 6)], float),
                                              np.array([(0, 2, 1), (0, 3, 2)]), np.tile([0, 1.0, 0], (4, 1)),
                                              np.zeros((4, 2))),
                                [common.make_pbr_material("F", base_color=(0.85, 0.82, 0.76), roughness=0.9)])
    floor.location = (0, 0, 0)
    common.add_camera((0.0, -4.4, 2.6), (0.0, 0.0, 0.4), lens=38)
    os.makedirs(PREVIEW_DIR, exist_ok=True)
    common.render_to(os.path.join(PREVIEW_DIR, "carpets.png"))


if __name__ == "__main__":
    build()
    if "--render" in sys.argv:
        render_preview()
