"""5 つのコースの「材料」を作る: 地面の画像・高さマップ・小物の配置・コースの JSON.

使い方:
    python Tools/blender/build_courses.py              # 共有モデル + 全コース
    python Tools/blender/build_courses.py coast        # 共有モデル + 1 コースだけ
    python Tools/blender/build_courses.py --shared     # 共有モデル(リング・空のドーム・小物)だけ

## 何を Blender で作り, 何をアプリで組み立てるか
地形のメッシュをそのまま USDZ にすると 1 コース 100MB にもなる. そこで,
- Blender(このスクリプト)は「材料」を作る:
    高さマップ, 地面の色の画像(JPEG), 小物のモデル(種類ごとの USDZ),
    小物を置く場所の一覧, リング・上昇気流・雲の位置.
- アプリは材料から地形・水面のメッシュを組み立て, 小物を区画ごとに 1 つの
  メッシュへまとめる(`CourseBuilder.swift`).
同じ高さマップから地形と当たり判定を作るので, 見た目と判定はずれない.

できるもの:
    PaperPlane/Resources/Courses/<id>.json          リング・上昇気流・雲・小物・光・霧
    PaperPlane/Resources/Courses/<id>.height        細かい地形の高さ(3.2m 間隔)
    PaperPlane/Resources/Courses/<id>_far.height    遠景の地形の高さ(20m 間隔)
    PaperPlane/Resources/Ground/<id>_<番号>.jpg     256m ごとの地面の色
    PaperPlane/Resources/Ground/<id>_far.jpg        遠景の地面の色
    PaperPlane/Resources/Models/Ring.usdz, SkyDome.usdz, Prop_<種類>.usdz
    PaperPlane/Resources/Textures/PropAtlas.png

高さマップの形式(リトルエンディアン):
    "PPHF", UInt32 版(=1), UInt32 列数, UInt32 行数,
    Float32 originX, Float32 originZ, Float32 間隔, Float32 最小, Float32 最大,
    UInt16 × (列数 × 行数)  … 行 r は z = originZ - r × 間隔, 列 c は x = originX + c × 間隔
"""

from __future__ import annotations

import json
import math
import os
import struct
import sys

import bpy  # noqa: F401
import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import campus  # noqa: E402
import paris  # noqa: E402
import common  # noqa: E402
import geo  # noqa: E402
import layout as layout_mod  # noqa: E402
import props  # noqa: E402
from course_defs import COURSES, CourseDef, by_id  # noqa: E402
from geo import Part  # noqa: E402
from terrain import (CELL, CHUNK_LENGTH, FAR_CELL, FAR_HALF_WIDTH,  # noqa: E402
                     INNER_HALF_WIDTH, Terrain, paint, rock_texture)

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
MODEL_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Models")
COURSE_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Courses")
TEX_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Textures")
GROUND_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Ground")

Z_START = 40.0           # スタート地点より少し後ろから地形を作る
END_MARGIN = 280.0       # ゴールの先にも少し地形を続ける
TEX_W, TEX_H = 1536, 768     # 1 区画(640m × 256m)の地面の画像. 約 0.42m × 0.33m で 1 画素


def to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def save_jpeg(path: str, srgb: np.ndarray, quality: int = 88) -> None:
    """sRGB の画像を JPEG で保存する(地面の画像は大きいので PNG より小さくする)."""
    h, w, _ = srgb.shape
    img = bpy.data.images.new(os.path.basename(path), w, h, alpha=False)
    rgba = np.concatenate([srgb[::-1], np.ones((h, w, 1))], axis=-1).astype(np.float32)
    img.pixels.foreach_set(rgba.ravel())
    scene = bpy.context.scene
    scene.render.image_settings.file_format = "JPEG"
    scene.render.image_settings.quality = quality
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save_render(path, scene=scene)
    bpy.data.images.remove(img)


# ---------------------------------------------------------------------------
# 共有のモデル(リング・空のドーム)
# ---------------------------------------------------------------------------


def torus(major: float, minor: float, nu: int = 64, nv: int = 16) -> Part:
    """XY 平面にある輪(穴は Z 方向を向く). UV の u は輪に沿って 1 周."""
    verts, normals, uvs = [], [], []
    for i in range(nu + 1):
        a = 2 * math.pi * i / nu
        ca, sa = math.cos(a), math.sin(a)
        for j in range(nv + 1):
            b = 2 * math.pi * j / nv
            cb, sb = math.cos(b), math.sin(b)
            verts.append(((major + minor * cb) * ca, (major + minor * cb) * sa, minor * sb))
            normals.append((cb * ca, cb * sa, sb))
            uvs.append((i / nu, j / nv))
    tris = []
    for i in range(nu):
        for j in range(nv):
            a = i * (nv + 1) + j
            b = (i + 1) * (nv + 1) + j
            tris += [(a, b, a + 1), (a + 1, b, b + 1)]
    return Part(np.array(verts), np.array(tris), np.array(normals), np.array(uvs))


def sky_dome(nu: int = 96, nv: int = 48) -> Part:
    """内側を向いた球. UV は空の画像の約束(u = 0.5 が正面 -Z, v は上が 1)."""
    verts, uvs = [], []
    for j in range(nv + 1):
        vt = j / nv                              # 0 = 真上
        el = (0.5 - vt) * math.pi
        for i in range(nu + 1):
            u = i / nu
            az = (u - 0.5) * 2 * math.pi
            verts.append((math.sin(az) * math.cos(el), math.sin(el), -math.cos(az) * math.cos(el)))
            uvs.append((u, 1 - vt))
    tris = []
    for j in range(nv):
        for i in range(nu):
            a = j * (nu + 1) + i
            b = a + nu + 1
            tris += [(a, a + 1, b), (a + 1, b + 1, b)]
    v = np.array(verts)
    t = np.array(tris)
    # 内側から見る面にする: 法線を内向きにし, 面の向き(巻き順)もそれに合わせる.
    n = -v
    a, b, c = v[t[:, 0]], v[t[:, 1]], v[t[:, 2]]
    fn = np.cross(b - a, c - a)
    if np.mean(np.sum(fn * (a + b + c), axis=1)) > 0:
        t = t[:, ::-1]
    return Part(v, t, n, np.array(uvs))


def build_shared() -> None:
    common.reset_scene()
    props.build_atlas(os.path.join(TEX_DIR, "PropAtlas.png"))
    gold = common.make_pbr_material("RingMaterial", base_color=(1.0, 0.75, 0.25), roughness=0.3, metallic=1.0)
    ring = geo.to_blender_mesh("Ring", torus(1.0, 0.085), [gold])
    common.export_usd(os.path.join(MODEL_DIR, "Ring.usdz"), [ring])
    sky_mat = common.make_pbr_material("SkyMaterial", base_color=(0.5, 0.7, 1.0), roughness=1.0)
    dome = geo.to_blender_mesh("SkyDome", sky_dome(), [sky_mat])
    common.export_usd(os.path.join(MODEL_DIR, "SkyDome.usdz"), [dome])

    # 小物: 種類ごとに 1 ファイル. 中に形違い(Variant_0, 1, …)が並ぶ.
    lib = PropLibrary(SHARED_PROP_SEED)
    atlas_mat = common.make_pbr_material("PropAtlas", base_tex=os.path.join(TEX_DIR, "PropAtlas.png"), roughness=0.92)
    for name, variants in lib.variants.items():
        objs = [geo.to_blender_mesh(f"{name}_{k}", part, [atlas_mat]) for k, part in enumerate(variants)]
        common.export_usd(os.path.join(MODEL_DIR, f"Prop_{name}.usdz"), objs)
        print(f"  Prop_{name}: {len(variants)} variants, {sum(len(p.t) for p in variants)} triangles")


# ---------------------------------------------------------------------------
# 小物の配置
# ---------------------------------------------------------------------------


SHARED_PROP_SEED = 2026


class PropLibrary:
    """小物を種類ごとに何通りか作っておき, 置くときは使い回す.

    全コースで同じ形を使う(アプリに入れるモデルは種類ごとに 1 ファイルだけ).
    """

    def __init__(self, seed: int = SHARED_PROP_SEED):
        rng = np.random.default_rng(seed)
        self.variants: dict[str, list[Part]] = {}
        for name in props.PROP_INFO:
            count = 2 if name == "CloudTower" else 4
            self.variants[name] = [props.make_prop(name, rng) for _ in range(count)]
            if name == "TreePine":
                self.variants["TreePineSnow"] = [props.tree_pine(rng, snowy=True) for _ in range(count)]

    def pick(self, name: str, rng) -> tuple[int, Part]:
        options = self.variants[name]
        k = int(rng.integers(0, len(options)))
        return k, options[k]


def accept_prop(terrain: Terrain, name: str, x, z, h, water, slope):
    """その場所に小物を置いてよいか(地形の条件). 0〜1 の重みを返す."""
    kind = terrain.c.kind
    above = h - water
    d = np.abs(x - terrain.path_x(z))
    rel = h - terrain.base_level(z)
    ok = above > 0.8
    if terrain.c.features.get("landmark") == "paris":
        # パリ: 歩道の並木と, 街の奥(2 列目の建物より外)だけ.
        walk = (d > paris.SIDEWALK[0] + 4.0) & (d < paris.SIDEWALK[1] - 1.5)
        return ok & (slope < 0.4) & (walk | (d > paris.ROW2 + 14.0)) & ~paris.in_building_zone(terrain, x, z) \
            if name != "TreeRound" else ok & (walk | (d > paris.ROW2 + 14.0))
    if kind == "campus":
        # 校舎・芝生・住宅地には生やさない. 桜は川の谷(崖の上)だけ. 甲山は森.
        w = ok & (slope < (0.5 if name == "Bush" else 0.9)) & (rel > 5.0) & ~campus.near_building(x, z, 5.0)
        dome = campus.kabuto(x, z) > 4.0
        canyon = (z < campus.CANYON_START + 20.0) & (d < 110.0)
        in_camp = campus.in_campus(x, z) & (z > campus.CANYON_START)
        if name == "TreeSakura":
            return w & canyon & ~dome
        return w & (dome | canyon | in_camp & (d > 45.0))
    if name.startswith("Rock"):
        return ok & (slope < 1.3)
    if name == "Chalet":
        # 山小屋: 川から少し上の, ゆるい斜面. 道(飛ぶところ)からは, はなす.
        return ok & (slope < 0.45) & (rel > 1.5) & (d > 14.0)
    if name == "Bush":
        w = ok & (slope < 0.5)
        return w
    if name == "GrassTuft":
        return ok & (slope < 0.6) & (d > 7.0)
    if name == "LanternGround":
        return ok & (slope < 0.4) & (d > 6.5) & (d < 16.0)
    if name in ("IceBlock", "LogPile"):
        return ok & (slope < 0.35) & (d > 10.0)
    if name == "IceCrystal":
        return ok & (slope < 1.2) & (rel > 2.0)
    # 木.
    w = ok & (slope < (0.9 if kind in ("valley", "icecanyon") else 0.75 if kind == "jungle" else 0.45))
    if kind == "river":
        w &= rel > 5.0                         # 崖の上の台地にだけ
    elif kind == "jungle":
        w &= rel > 1.6                         # 岸から斜面まで, 水ぎわにも木が茂る
    elif kind == "valley":
        w &= (rel > 3.0) & (rel < 95.0)
    elif kind == "coast":
        w &= h < 45.0
    elif kind in ("lake", "savanna"):
        w &= d > (12.0 if kind == "lake" else 16.0)
    elif kind in ("forest", "hills", "meadow"):
        w &= d > (10.0 if kind == "forest" else 14.0)
    return w


MAX_PER_CHUNK = {"Chalet": 7, "Bush": 40, "RockA": 16, "RockB": 16, "GrassTuft": 90, "LanternGround": 10, "IceBlock": 10,
                 "LogPile": 6, "default": 55}


def place_props(terrain: Terrain, lib: PropLibrary, z_max: float, z_min: float, rng):
    """1 区画ぶんの小物を置く. (置いた一覧, 影を焼くための一覧) を返す.

    置いた一覧の 1 件は [種類, 形の番号, x, y, z, 向き(ラジアン), 大きさ x, y, z].
    """
    c = terrain.c
    placed = []
    shadows = []
    sun_az = math.radians(c.sun_azimuth)
    sun_xz = np.array([math.sin(sun_az), -math.cos(sun_az)])
    shadow_len = 1.0 / max(math.tan(math.radians(c.sun_elevation)), 0.35)
    for name, density in c.props:
        if name == "CloudTower" or name in props.PLACED_PROPS:
            continue
        info = props.PROP_INFO["TreePine" if name == "TreePineSnow" else name]
        spacing = info["spacing"] / math.sqrt(max(density, 0.05))
        xs = np.arange(-INNER_HALF_WIDTH + 10, INNER_HALF_WIDTH - 10, spacing)
        zs = np.arange(z_max - spacing / 2, z_min, -spacing)
        gx, gz = np.meshgrid(xs, zs)
        gx = gx + (rng.random(gx.shape) - 0.5) * spacing * 0.9
        gz = gz + (rng.random(gz.shape) - 0.5) * spacing * 0.9
        gx, gz = gx.ravel(), gz.ravel()
        h, water = terrain.height(gx, gz)
        hx, _ = terrain.height(gx + 1.5, gz)
        hz, _ = terrain.height(gx, gz + 1.5)
        slope = np.hypot(hx - h, hz - h) / 1.5
        mask = accept_prop(terrain, name, gx, gz, h, water, slope)
        # 林のように固まって生えるよう, ノイズで間引く. 飛ぶ道に近いほど多め
        # (遠くは霧で見えないので, 数を道の近くに集める).
        lateral = np.abs(gx - terrain.path_x(gz))
        grove = terrain.noise(terrain.n_mid, gx + 211 * len(name), gz, 70.0)
        near = np.clip(1.0 - (lateral - 30.0) / 200.0, 0.0, 1.0)
        mask &= (grove * near + rng.random(len(gx)) * 0.25) > 0.55
        mask &= lateral < 240.0
        mask &= np.hypot(gx, gz) > 30.0                   # スタート地点のまわりは空ける
        idx = np.nonzero(mask)[0]
        cap = MAX_PER_CHUNK.get(name, MAX_PER_CHUNK["default"])
        if len(idx) > cap:
            # 道に近いものを優先して残す.
            order = np.argsort(lateral[idx] + rng.random(len(idx)) * 60.0)
            idx = idx[order[:cap]]
        for i in idx:
            variant = name
            if name == "TreePine" and c.kind == "valley" and (h[i] - terrain.base_level(np.array([gz[i]]))[0]) > 55.0:
                variant = "TreePineSnow"
            k, _part = lib.pick(variant, rng)
            scale = 0.8 + rng.random() * 0.5
            yaw = rng.random() * 2 * math.pi
            placed.append([variant, k, round(float(gx[i]), 2), round(float(h[i]) - 0.25, 2), round(float(gz[i]), 2),
                           round(yaw, 3), round(scale, 3), round(scale, 3), round(scale, 3)])
            if info["shadow"] > 0:
                off = -sun_xz * min(info["height"] * scale * 0.45 * shadow_len, 7.0)
                shadows.append((gx[i] + off[0] * 0.5, gz[i] + off[1] * 0.5, info["shadow"] * scale, 0.42))
                shadows.append((gx[i], gz[i], info["shadow"] * scale * 0.55, 0.3))
    # 雲の塔(雲の上コース)は地形が決めた場所に置く.
    if c.kind == "clouds":
        for tx, tz, r, th in terrain.towers:
            if z_min <= tz < z_max:
                k, _part = lib.pick("CloudTower", rng)
                placed.append(["CloudTower", k, round(tx, 2), -8.0, round(tz, 2), round(rng.random() * 6.28, 3),
                               round(r / 12.0, 3), round(th / 50.0, 3), round(r / 12.0, 3)])
    return placed, shadows


def campus_rng_seed(course: CourseDef) -> int:
    return course.seed + 99


_CAMPUS_CACHE: dict = {}


def campus_props(terrain: Terrain, seed: int, z_max: float, z_min: float):
    """関学の校舎・時計台・並木・家を置く(campus.py の数字のまま). (置いた一覧, 影) を返す."""
    if seed not in _CAMPUS_CACHE:
        rng = np.random.default_rng(seed)
        items = []
        for b in campus.buildings() + [campus.tower(), campus.classroom(), campus.courtyard()]:
            dims = props.PROP_INFO[b["name"]]
            items.append((b["name"], b["variant"], b["x"], b["z"], b["yaw"], 1.0, b.get("sy", 1.0), 1.0,
                          ("box", b["W"], b["D"], dims["height"])))
        for name, x, z, sc in campus.lawn_trees():
            items.append((name, int(rng.integers(0, 4)), x, z, float(rng.random() * 6.28), sc, sc, sc, ("tree",)))
        for hs in campus.houses(rng):
            items.append(("House", hs["variant"], hs["x"], hs["z"], hs["yaw"], hs["scale"], hs["scale"], hs["scale"],
                          ("box", 9.0 * hs["scale"], 8.0 * hs["scale"], 7.8)))
        _CAMPUS_CACHE[seed] = items
    c = terrain.c
    sun_az = math.radians(c.sun_azimuth)
    sun_xz = np.array([math.sin(sun_az), -math.cos(sun_az)])
    placed, shadows = [], []
    for name, k, x, z, yaw, sx, sy, sz, info in _CAMPUS_CACHE[seed]:
        if not (z_min <= z < z_max):
            continue
        y = float(terrain.height(np.array([x]), np.array([z]))[0][0])
        placed.append([name, int(k), round(x, 2), round(y - 0.3, 2), round(z, 2), round(yaw, 3),
                       round(sx, 3), round(sy, 3), round(sz, 3)])
        if info[0] == "tree":
            shadows.append((x - sun_xz[0] * 3.0, z - sun_xz[1] * 3.0, 3.2 * sx, 0.42))
        else:
            # 建物の影: 建物の形にそって, 丸い影をならべる(地面に落ちる影のかわり).
            _, W, D, H = info
            cy, sy_ = math.cos(yaw), math.sin(yaw)
            ax = np.array([cy, -sy_])                       # 建物の横(長い向き)
            off = -sun_xz * min(H * 0.35, 6.0)
            r = D * 0.6
            for u in np.arange(-W / 2 + r * 0.5, W / 2, r * 0.8):
                shadows.append((x + ax[0] * u + off[0], z + ax[1] * u + off[1], r, 0.5))
    return placed, shadows


def paris_seed(course: CourseDef) -> int:
    return course.seed + 77


def paris_props(terrain: Terrain, course: CourseDef, z_max: float, z_min: float):
    """パリの石の建物(2 列)とエッフェル塔."""
    blds = paris.buildings(terrain, course.length, np.random.default_rng(paris_seed(course)))
    c = terrain.c
    sun_az = math.radians(c.sun_azimuth)
    sun_xz = np.array([math.sin(sun_az), -math.cos(sun_az)])
    placed, shadows = [], []
    for b in blds:
        if not (z_min <= b["z"] < z_max):
            continue
        y = float(terrain.height(np.array([b["x"]]), np.array([b["z"]]))[0][0])
        placed.append(["Haussmann", b["variant"], round(b["x"], 2), round(y - 0.3, 2), round(b["z"], 2),
                       round(b["yaw"], 3), 1.0, round(b["sy"], 3), 1.0])
        ax = np.array([math.cos(b["yaw"]), -math.sin(b["yaw"])])
        off = -sun_xz * 6.0
        for u in np.arange(-12.0, 13.0, 6.0):
            shadows.append((b["x"] + ax[0] * u + off[0], b["z"] + ax[1] * u + off[1], 8.0, 0.45))
    ex, ez = paris.eiffel(terrain)
    if z_min <= ez < z_max:
        y = float(terrain.height(np.array([ex]), np.array([ez]))[0][0])
        placed.append(["EiffelTower", 0, round(ex, 2), round(y - 0.3, 2), round(ez, 2), 0.3, 1.0, 1.0, 1.0])
    return placed, shadows


def splat_shadows(tex: np.ndarray, shadows, x0: float, z_max: float, px: float, pz: float) -> None:
    """木の下の影を地面の画像に焼き込む(浮いて見えないように)."""
    h, w, _ = tex.shape
    for sx, sz, r, strength in shadows:
        cx = (sx - x0) / px
        cy = (z_max - sz) / pz
        rx, ry = r / px * 1.6, r / pz * 1.6
        x_a, x_b = int(max(cx - rx, 0)), int(min(cx + rx + 1, w))
        y_a, y_b = int(max(cy - ry, 0)), int(min(cy + ry + 1, h))
        if x_a >= x_b or y_a >= y_b:
            continue
        yy, xx = np.mgrid[y_a:y_b, x_a:x_b]
        dist2 = ((xx - cx) * px) ** 2 + ((yy - cy) * pz) ** 2
        k = np.exp(-dist2 / (r * r * 0.5)) * strength
        tex[y_a:y_b, x_a:x_b] *= (1 - k)[..., None]


# ---------------------------------------------------------------------------
# 区画の書き出し
# ---------------------------------------------------------------------------


def terrain_part(terrain: Terrain, x_min, x_max, z_max, z_min, cell, lower_inner: float = 0.0,
                 inner_z: tuple[float, float] | None = None) -> Part:
    """格子の地形. lower_inner を渡すと, 細かい地形がある範囲だけ少し下げる
    (遠景の地形が細かい地形を突き抜けて見えないように)."""
    nx = int(round((x_max - x_min) / cell)) + 1
    nz = int(round((z_max - z_min) / cell)) + 1
    xs = np.linspace(x_min, x_max, nx)
    zs = np.linspace(z_max, z_min, nz)
    X, Z = np.meshgrid(xs, zs)
    H, _ = terrain.height(X, Z)
    if lower_inner > 0:
        inner = np.abs(X) < INNER_HALF_WIDTH - 0.01
        if inner_z is not None:
            inner &= (Z <= inner_z[0] + 0.01) & (Z >= inner_z[1] - 0.01)
        H = np.where(inner, H - lower_inner, H)
    v = np.stack([X.ravel(), H.ravel(), Z.ravel()], 1)
    n = terrain.normals(X.ravel(), Z.ravel(), eps=cell * 0.5)
    uv = np.stack([(X.ravel() - x_min) / (x_max - x_min), (Z.ravel() - z_min) / (z_max - z_min)], 1)
    t = geo.grid(nx, nz)
    # 面が上を向く巻き順にそろえる.
    a, b, c = v[t[0, 0]], v[t[0, 1]], v[t[0, 2]]
    if np.cross(b - a, c - a)[1] < 0:
        t = t[:, ::-1]
    return Part(v, t, n, uv)


def river_water_part(terrain: Terrain, z_max, z_min) -> Part:
    """川の水面: 川の中心に沿った細長い帯. 下流へ向かって少しずつ低くなる."""
    zs = np.arange(z_max, z_min - 0.01, -4.0)
    cols = np.linspace(-1, 1, 7)
    rows = []
    for z in zs:
        cx = float(terrain.path_x(np.array([z]))[0])
        level = float(terrain.base_level(np.array([z]))[0])
        half = 24.0
        rows.append([(cx + f * half, level, z) for f in cols])
    v = np.array(rows).reshape(-1, 3)
    t = geo.grid(len(cols), len(zs))
    a, b, c = v[t[0, 0]], v[t[0, 1]], v[t[0, 2]]
    if np.cross(b - a, c - a)[1] < 0:
        t = t[:, ::-1]
    n = np.tile([0.0, 1.0, 0.0], (len(v), 1))
    uv = np.stack([v[:, 0] / 24.0, -v[:, 2] / 24.0], 1)
    return Part(v, t, n, uv)


def flat_water_part(x_half: float, z_max: float, z_min: float, y: float = 0.0) -> Part:
    v = np.array([(-x_half, y, z_max), (x_half, y, z_max), (-x_half, y, z_min), (x_half, y, z_min)])
    # 上から見て反時計回り(面が上を向く). 逆にすると下向きの面になり, 空が映らず真っ黒になる.
    t = np.array([(0, 1, 2), (1, 3, 2)])
    n = np.tile([0.0, 1.0, 0.0], (4, 1))
    uv = np.stack([v[:, 0] / 24.0, -v[:, 2] / 24.0], 1)
    return Part(v, t, n, uv)


def build_course(course: CourseDef, lib: PropLibrary, skip_images: bool = False) -> dict:
    terrain = Terrain(course)
    rng = np.random.default_rng(course.seed + 7)
    lay = layout_mod.Layout(course, terrain, np.random.default_rng(course.seed + 13)).build()
    total = course.length + Z_START + END_MARGIN
    n_chunks = int(math.ceil(total / CHUNK_LENGTH))
    chunks = []
    px = 2 * INNER_HALF_WIDTH / TEX_W
    pz = CHUNK_LENGTH / TEX_H
    prop_count = 0
    for i in range(n_chunks):
        z_max = Z_START - i * CHUNK_LENGTH
        z_min = z_max - CHUNK_LENGTH
        xs = -INNER_HALF_WIDTH + (np.arange(TEX_W) + 0.5) * px
        zs = z_max - (np.arange(TEX_H) + 0.5) * pz
        X, Z = np.meshgrid(xs, zs)
        placed, shadows = place_props(terrain, lib, z_max, z_min, rng)
        placed += [p for p in lay.extra_props if z_min <= p[4] < z_max]
        if course.kind == "campus":
            more, more_shadows = campus_props(terrain, campus_rng_seed(course), z_max, z_min)
            placed += more
            shadows += more_shadows
        if course.features.get("landmark") == "fuji":
            pz = -1950.0
            if z_min <= pz < z_max:
                px = float(terrain.path_x(np.array([pz]))[0]) + 78.0
                py = float(terrain.height(np.array([px]), np.array([pz]))[0][0])
                placed.append(["Pagoda", 0, round(px, 2), round(py - 0.5, 2), pz, 0.35, 1.0, 1.0, 1.0])
        if course.features.get("landmark") == "paris":
            more, more_shadows = paris_props(terrain, course, z_max, z_min)
            placed += more
            shadows += more_shadows
        name = f"{course.id}_{i}"
        if not skip_images:
            color = paint(terrain, X, Z, (pz, px))
            splat_shadows(color, shadows, -INNER_HALF_WIDTH, z_max, px, pz)
            save_jpeg(os.path.join(GROUND_DIR, f"{name}.jpg"), to_srgb(color))
        chunks.append(dict(texture=name, zMax=z_max, zMin=z_min, props=placed))
        prop_count += len(placed)

    # 遠景(細かい地形の外側と, ずっと先・後ろ).
    far_z_max = Z_START + 700.0
    far_z_min = Z_START - n_chunks * CHUNK_LENGTH - 900.0 - course.features.get("far_extra", 0.0)
    fx = np.linspace(-FAR_HALF_WIDTH, FAR_HALF_WIDTH, 512)
    fz = np.linspace(far_z_max, far_z_min, 1024)
    FX, FZ = np.meshgrid(fx, fz)
    if not skip_images:
        far_color = paint(terrain, FX, FZ, ((far_z_max - far_z_min) / 1024, 2 * FAR_HALF_WIDTH / 512), detail=False)
        save_jpeg(os.path.join(GROUND_DIR, f"{course.id}_far.jpg"), to_srgb(far_color), quality=85)
        save_jpeg(os.path.join(TEX_DIR, f"Rock_{course.id}.jpg"), to_srgb(rock_texture(course)), quality=88)

    os.makedirs(COURSE_DIR, exist_ok=True)
    write_heightfield(os.path.join(COURSE_DIR, f"{course.id}.height"),
                      lambda X, Z: terrain.height(X, Z)[0],
                      -INNER_HALF_WIDTH, Z_START, CELL,
                      int(round(2 * INNER_HALF_WIDTH / CELL)) + 1, int(round(n_chunks * CHUNK_LENGTH / CELL)) + 1)
    write_heightfield(os.path.join(COURSE_DIR, f"{course.id}_far.height"),
                      lambda X, Z: terrain.height(X, Z)[0],
                      -FAR_HALF_WIDTH, far_z_max, FAR_CELL,
                      int(round(2 * FAR_HALF_WIDTH / FAR_CELL)) + 1, int(round((far_z_max - far_z_min) / FAR_CELL)) + 1)

    data = course_json(course, terrain, chunks, rng, lay)
    data["farZ"] = [far_z_max, far_z_min]
    with open(os.path.join(COURSE_DIR, f"{course.id}.json"), "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
    print(f"  chunks={n_chunks} props={prop_count} rings={len(data['rings'])}")
    return data


# ---------------------------------------------------------------------------
# リング・上昇気流・雲の配置と, 当たり判定の高さマップ
# ---------------------------------------------------------------------------


def floor_along(terrain: Terrain, x: float, z: float, radius: float = 5.0) -> float:
    """その場所のまわり(半径 radius)で一番高い地面."""
    ox = np.array([0, 1, -1, 0, 0, 0.7, -0.7, 0.7, -0.7]) * radius
    oz = np.array([0, 0, 0, 1, -1, 0.7, 0.7, -0.7, -0.7]) * radius
    return float(np.max(terrain.collision_height(x + ox, z + oz)))


def oil_magnate(lay, L: float) -> dict:
    """ワープの輪の手前で待っている石油王(0.8 m のモデルの 22 倍 = 約 18 m. 木より大きく). 道の横の, 低い所に立つ."""
    z = -L + 45.0
    best = None
    for lat in (24.0, 28.0, 32.0, 40.0, 50.0, -24.0, -28.0, -32.0, -40.0, -50.0):
        q = lay.point(z, lat, 0.0)
        y = lay.ground(float(q[0]), float(q[2]))
        if lay.c.kind in ("coast", "lake") and y < 0.5:
            continue                        # 海の上には立たせない
        if best is None or y < best[0] - 1.0:
            best = (y, q)
    y, q = best
    f = lay.forward(z)
    # モデル(Rider.usdz. じゅうたんに乗る人と同じ. 高さ 0.8 m・顔は -Z)を Y のまわりに yaw 回すと,
    # 顔は (-sin yaw, 0, -cos yaw) を向く. それを, 飛んでくる方(-f)へ.
    yaw = math.atan2(f[0], f[2])
    return dict(model="Rider", p=[round(float(q[0]), 2), round(y, 2), round(float(q[2]), 2)],
                yaw=round(yaw, 3), scale=22.0)


def course_json(course: CourseDef, terrain: Terrain, chunks, rng, lay) -> dict:
    L = course.length
    px, forward = lay.px, lay.forward
    base, swing = lay.base, lay.swing

    finish_z = -L
    fy = max(lay.ref(finish_z) + base + 4.0, lay.floor(px(finish_z), finish_z, 8.0) + 10.0)
    finish = dict(p=[round(px(finish_z), 2), round(fy, 2), finish_z], f=[round(v, 4) for v in forward(finish_z)], r=7.5)

    # 上昇気流は使わない(高く上がって仕掛けをとびこえられないように). 滝(下へ押す流れ)と,
    # つむじ風の目印(上へは押さない)だけ.
    updrafts = list(lay.updrafts_extra)

    clouds = []
    n_clouds = 60 if course.kind != "clouds" else 90
    for j in range(n_clouds):
        cz = 120.0 - rng.random() * (L + 900.0)
        cx = px(min(cz, 0.0)) + (rng.random() - 0.5) * 1300.0
        if course.kind == "clouds":
            y = (rng.random() * 26.0 - 6.0) if j % 3 != 0 else 90.0 + rng.random() * 120.0
            size = 40.0 + rng.random() * 70.0
            if abs(cx - px(min(cz, 0.0))) < 60 and y < 40:
                cx += 90.0 * (1 if rng.random() < 0.5 else -1)
        else:
            y = 140.0 + rng.random() * 140.0 + lay.ref(min(cz, 0.0))
            size = 70.0 + rng.random() * 110.0
        clouds.append(dict(p=[round(cx, 1), round(y, 1), round(cz, 1)], w=round(size, 1),
                           v=int(rng.integers(0, 4))))

    pal = course.palette
    water = pal.get("bed_shallow", (0.3, 0.6, 0.7))
    path = [[round(px(z), 2), round(lay.ref(float(z)), 2), round(float(z), 1)]
            for z in np.arange(Z_START, -L - END_MARGIN, -20.0)]
    river_kinds = ("river", "valley", "jungle", "savanna", "icecanyon", "campus")
    water_kind = "river" if course.kind in river_kinds else "flat" if course.kind in ("coast", "lake") else "none"
    obstacles = [dict(p=[round(tx, 2), 0.0, round(tz, 2)], r=round(r * 0.85, 2), top=round(th, 2))
                 for tx, tz, r, th in terrain.towers] + lay.obstacles
    lay._fix_rings()
    rings = sorted(lay.rings, key=lambda r: -r["p"][2])
    data = dict(
        id=course.id,
        title=course.title,
        subtitle=course.subtitle,
        place=course.place or course.title,
        version=2,
        length=L,
        kind=course.kind,
        start=lay.start_placement(),
        rings=rings,
        finish=finish,
        updrafts=updrafts,
        clouds=clouds,
        path=path,
        chunks=chunks,
        far=f"{course.id}_far",
        obstacles=obstacles,
        sky=f"Sky_{course.id}",
        rock=f"Rock_{course.id}",
        sun=dict(azimuth=course.sun_azimuth, elevation=course.sun_elevation,
                 color=list(course.sun_color), intensity=course.sun_intensity),
        ambient=course.ambient_intensity,
        fog=dict(color=list(course.fog_color), start=course.fog_start, end=course.fog_end),
        water=dict(color=[round(c * 0.8, 3) for c in water], kind=water_kind),
        heightfield=f"{course.id}",
        farHeightfield=f"{course.id}_far",
        sections=lay.sections,
        gates=lay.gates(),
        characters=[oil_magnate(lay, L)],
        collectibles=lay.collectibles,
        winds=lay.winds,
    )
    if course.features.get("mix"):
        data["laneHalfWidth"] = lay.lane_half_width()   # 道のはしの(近づくと光る)魔法のかべ
        data["arrows"] = lay.turn_arrows()               # 曲がり角の矢印の看板
    if course.features.get("speed"):
        data["speed"] = course.features["speed"]       # 最初のワールドは, じゅうたんを少しゆっくりに
    if course.features.get("low"):
        data["lowBonus"] = True
    if course.features.get("ambient"):
        data["ambientFX"] = course.features["ambient"]
    return data


def write_heightfield(path: str, fn, x0: float, z0: float, cell: float, cols: int, rows: int) -> None:
    xs = x0 + np.arange(cols) * cell
    zs = z0 - np.arange(rows) * cell
    X, Z = np.meshgrid(xs, zs)
    H = np.asarray(fn(X, Z), dtype=np.float64)
    lo, hi = float(H.min()), float(H.max())
    q = np.round((H - lo) / max(hi - lo, 1e-6) * 65535).astype("<u2")
    header = b"PPHF" + struct.pack("<III", 1, cols, rows) + struct.pack("<fffff", x0, z0, cell, lo, hi)
    with open(path, "wb") as f:
        f.write(header + q.tobytes())
    print(f"  {os.path.basename(path)} {cols}x{rows} range=({lo:.1f}, {hi:.1f})")


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if "--json-only" not in sys.argv:
        build_shared()
    if "--shared" in sys.argv:
        return
    targets = [by_id(a) for a in args] if args else COURSES
    lib = PropLibrary()
    for course in targets:
        print("course", course.id)
        build_course(course, lib, skip_images="--json-only" in sys.argv)


if __name__ == "__main__":
    main()
