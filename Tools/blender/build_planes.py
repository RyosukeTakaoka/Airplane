"""紙飛行機 3 機(Dart / Glider / Stunt)を作って USDZ に書き出す.

使い方:
    python Tools/blender/build_planes.py            # USDZ とテクスチャを作る
    python Tools/blender/build_planes.py --render   # 確認用の画像も描く

## 形の作り方
紙飛行機は「1 枚の紙が折れ曲がったもの」なので, 断面(機体を輪切りにした形)を
機首から尾まで何枚も並べ, となり合う断面どうしを面でつないで作る.

断面は右翼の先から始まり, 翼の折り目 → 翼の付け根 → 胴体(キール)の底 →
左の付け根 → 左の折り目 → 左翼の先, という 1 本の折れ線になっている.
1 枚の紙としてつながっているので, 厚みを付けると折り目が自然な「折り返し」になる.
"""

from __future__ import annotations

import math
import os
import sys
from dataclasses import dataclass, field

import bpy  # bpy を先に読み込むと bmesh なども使えるようになる
import bmesh
import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import common  # noqa: E402

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
MODEL_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Models")
TEX_DIR = os.path.join(REPO, "Tools", "blender", "build", "textures")
PREVIEW_DIR = os.path.join(REPO, "docs", "images", "planes")

PAPER_THICKNESS = 0.0035  # 実物より厚い. 画面で折り返しの縁が見えるように.


# ---------------------------------------------------------------------------
# 紙のテクスチャ
# ---------------------------------------------------------------------------


def paper_base(size: int, color, seed: int, variation: float = 0.035) -> np.ndarray:
    """紙の地色に, ゆるいむらと細かい繊維を足す."""
    low = common.fbm(size, size, (3, 3), 4, seed)
    fiber_a = common.fbm(size, size, (6, 90), 4, seed + 1)       # 縦に伸びた繊維
    fiber_b = common.fbm(size, size, (90, 6), 4, seed + 2)       # 横に伸びた繊維
    speck = common.fbm(size, size, (160, 160), 2, seed + 3)
    shade = (1.0 + (low - 0.5) * variation
             + (fiber_a - 0.5) * 0.025 + (fiber_b - 0.5) * 0.02
             - np.clip(speck - 0.82, 0, 1) * 0.12)
    img = np.ones((size, size, 3)) * np.array(color)[None, None, :]
    return img * shade[..., None]


def paper_height(size: int, seed: int) -> np.ndarray:
    """法線マップ用の「紙の凹凸」. 繊維と, ごく弱いしわ."""
    fiber = (common.fbm(size, size, (8, 120), 3, seed + 10) * 0.6
             + common.fbm(size, size, (120, 8), 3, seed + 11) * 0.4)
    wrinkle = common.fbm(size, size, (5, 5), 5, seed + 12)
    return fiber * 0.6 + wrinkle * 1.4


def notebook_paper(size: int) -> np.ndarray:
    """ノートの罫線紙(Dart 用). 機体を横切る水色の線."""
    img = paper_base(size, (0.955, 0.948, 0.915), 11)
    v = np.linspace(0, 1, size)[:, None]
    spacing = 1.0 / 26.0
    dist = np.abs(((v + 0.012) % spacing) - spacing / 2) * size
    line = np.clip(1.4 - dist, 0, 1)  # 約 1.5px の線
    line = np.broadcast_to(line, (size, size))
    ink = np.array((0.38, 0.60, 0.90))
    img = img * (1 - line[..., None] * 0.75) + ink * line[..., None] * 0.75
    return img


def seigaiha_paper(size: int) -> np.ndarray:
    """千代紙の青海波(Stunt 用). 重なった半円の波を同心円の線で描く."""
    base = np.array((0.94, 0.42, 0.24))
    light = np.array((0.99, 0.74, 0.52))
    img = paper_base(size, base, 21, variation=0.05)
    r = size / 9.0
    yy, xx = np.mgrid[0:size, 0:size].astype(float)
    best_row = np.full((size, size), -1.0)
    best_d = np.zeros((size, size))
    # 上の段から順に描き, 下の段(後に描いた方)の円が手前に来る.
    rows = int(size / (r * 0.5)) + 3
    for j in range(-1, rows):
        cy = j * r * 0.5
        offset = (j % 2) * r
        for i in range(-1, int(size / (2 * r)) + 2):
            cx = i * 2 * r + offset
            d = np.hypot(xx - cx, yy - cy)
            inside = (d < r) & (yy >= cy - r) & (j >= best_row)
            best_row = np.where(inside, j, best_row)
            best_d = np.where(inside, d, best_d)
    band = (best_d / r) * 4.0                      # 1 つの円に同心円の線が 4 本
    px_from_line = np.abs(band - np.round(band)) * (r / 4.0)
    line = np.clip(2.2 - px_from_line, 0, 1) * (best_row >= 0)  # 太さ 約 4px
    img = img * (1 - line[..., None] * 0.8) + light * line[..., None] * 0.8
    return img


def build_textures() -> dict[str, str]:
    size = 1024
    os.makedirs(TEX_DIR, exist_ok=True)
    out = {}

    def save(name, arr):
        path = os.path.join(TEX_DIR, name)
        common.write_png(path, arr)
        out[name] = path

    save("paper_notebook.png", notebook_paper(size))
    save("paper_origami_blue.png", paper_base(size, (0.40, 0.68, 0.91), 31, 0.05))
    save("paper_seigaiha.png", seigaiha_paper(size))
    save("paper_white_back.png", paper_base(size, (0.94, 0.935, 0.91), 41))
    save("paper_normal.png", common.normal_map_from_height(paper_height(size, 51), 2.2))
    return out


# ---------------------------------------------------------------------------
# 形の定義
# ---------------------------------------------------------------------------


@dataclass
class PlaneShape:
    """1 機ぶんの形. 関数は t(0=尾, 1=機首)を受け取って寸法を返す."""

    name: str
    length: float
    half_span: callable          # 翼の先までの横幅(片側)
    keel_depth: callable         # 胴体(キール)の深さ
    crease_ratio: float          # 翼の中の折り目の位置(付け根からの割合)
    inner_dihedral_deg: float    # 付け根〜折り目の上反角
    outer_dihedral_deg: float    # 折り目〜翼端の上反角
    nose_t: float = 1.0          # 機首の断面を置く位置(1 未満だと鈍い機首)
    fin_height: callable | None = None   # 翼端を上に折った小翼の高さ
    tail_curl_deg: float = 0.0   # 尾の外側を上に曲げる角度(昇降舵)
    keel_gap: float = 0.0035     # 付け根での左右の紙のすき間(胴体の厚み)
    stations: int = 48
    top_texture: str = ""
    back_texture: str = "paper_white_back.png"
    layers: list = field(default_factory=list)  # 重なった紙(折り返し)の板


def dart() -> PlaneShape:
    # 細い後退翼・鋭い機首・深いキール. 速く, 抵抗が小さい.
    return PlaneShape(
        name="PlaneDart",
        length=1.0,
        half_span=lambda t: 0.27 * (1 - t) ** 0.92 * (1 - 0.08 * math.sin(math.pi * t)),
        keel_depth=lambda t: 0.105 * (1 - t) ** 1.05,
        crease_ratio=0.42,
        inner_dihedral_deg=6.0,
        outer_dihedral_deg=13.0,
        top_texture="paper_notebook.png",
        back_texture="paper_notebook.png",
        layers=[("under", 0.0, 0.62, 0.52)],
    )


def glider() -> PlaneShape:
    # 幅広の翼・丸めた機首(先端を折り込んだ形)・浅いキール. よく浮く.
    def half_span(t):
        # 機首側は折り込みで幅 12cm ほどの平らな先端になる.
        return 0.06 + 0.42 * (1 - t) ** 0.75

    return PlaneShape(
        name="PlaneGlider",
        length=0.82,
        half_span=half_span,
        keel_depth=lambda t: 0.012 + 0.045 * (1 - t) ** 1.2,
        crease_ratio=0.30,
        inner_dihedral_deg=5.0,
        outer_dihedral_deg=12.0,
        nose_t=0.999,  # 先を折り込んだ鈍い機首(1 点に集めない)
        keel_gap=0.0045,
        top_texture="paper_origami_blue.png",
        layers=[("nose_lock", 0.0, 0.0, 0.0), ("under", 0.0, 0.55, 0.40)],
    )


def stunt() -> PlaneShape:
    # 小さなデルタ翼・翼端の小翼・尾の昇降舵. よく曲がる.
    def fin(t):
        return max(0.0, 0.075 * (1 - t / 0.62)) if t < 0.62 else 0.0

    return PlaneShape(
        name="PlaneStunt",
        length=0.64,
        half_span=lambda t: 0.30 * (1 - t) ** 0.82,
        keel_depth=lambda t: 0.075 * (1 - t) ** 1.0,
        crease_ratio=0.5,
        inner_dihedral_deg=4.0,
        outer_dihedral_deg=8.0,
        fin_height=fin,
        tail_curl_deg=14.0,
        top_texture="paper_seigaiha.png",
        layers=[("under", 0.0, 0.6, 0.55)],
    )


# ---------------------------------------------------------------------------
# 形状の組み立て
# ---------------------------------------------------------------------------


def cross_section(shape: PlaneShape, t: float) -> list[tuple[float, float]]:
    """t の位置の断面(右翼端 → … → 左翼端)を (x, z) の列で返す."""
    s = shape.half_span(t)
    k = shape.keel_depth(t)
    gap = shape.keel_gap * (1 - t) + 0.0005
    c = gap + (s - gap) * shape.crease_ratio
    zi = math.tan(math.radians(shape.inner_dihedral_deg)) * (c - gap)
    zo = zi + math.tan(math.radians(shape.outer_dihedral_deg)) * (s - c)

    # 尾の外側を上に曲げる(昇降舵). 尾から 8% の範囲だけ.
    curl = 0.0
    if shape.tail_curl_deg > 0 and t < 0.08:
        chord_left = (0.08 - t) * shape.length
        curl = math.tan(math.radians(shape.tail_curl_deg)) * chord_left

    right = []
    if shape.fin_height is not None:
        h = shape.fin_height(t)
        right.append((s - 0.002, zo + max(h, 0.0015)))
    right += [(s, zo + curl), (c, zi + curl * 0.35), (gap, 0.0)]
    pts = right + [(0.0, -k)] + [(-x, z) for (x, z) in reversed(right)]
    return pts


def build_sheet(shape: PlaneShape) -> bmesh.types.BMesh:
    """断面を並べて 1 枚の紙のつながった面を作る."""
    bm = bmesh.new()
    rows = []
    n = shape.stations
    for i in range(n + 1):
        # 機首に近いほど細かく区切る(曲線がカクカクしないように).
        u = i / n
        t = (1 - (1 - u) ** 1.6) * shape.nose_t
        t = min(t, 0.999 if shape.nose_t >= 1.0 else shape.nose_t)
        y = -shape.length / 2 + t * shape.length
        row = [bm.verts.new((x, y, z)) for (x, z) in cross_section(shape, t)]
        rows.append(row)

    for a, b in zip(rows[:-1], rows[1:]):
        for j in range(len(a) - 1):
            bm.faces.new((a[j], a[j + 1], b[j + 1], b[j]))

    if shape.nose_t >= 1.0:
        # 鋭い機首: 最後の断面を 1 点に集める.
        tip = bm.verts.new((0.0, shape.length / 2, 0.0))
        last = rows[-1]
        for j in range(len(last) - 1):
            bm.faces.new((last[j], last[j + 1], tip))
    bm.normal_update()
    # 面はすべて同じ巻き順で作ったので, 1 枚の紙として向きがそろっている
    # (翼の上面 → キールの内側, とつながる). 翼の上面が上を向くように全体をそろえる.
    up = sum(f.normal.z * f.calc_area() for f in bm.faces)
    if up < 0:
        for f in bm.faces:
            f.normal_flip()
    return bm


def wing_surface_z(shape: PlaneShape, t: float, x: float) -> float:
    """t の断面で, 横位置 x における翼の上面の高さ."""
    sec = cross_section(shape, t)
    # 翼の部分だけ(小翼とキールの底を除く): 右側の 翼端・折り目・付け根.
    right = [p for p in sec if p[0] > 0]
    if shape.fin_height is not None:
        right = right[1:]
    right = sorted(right)
    xs = np.array([p[0] for p in right])
    zs = np.array([p[1] for p in right])
    return float(np.interp(abs(x), xs, zs))


def build_layers(shape: PlaneShape) -> bmesh.types.BMesh:
    """紙を折り返して重なった部分を, 少し浮かせた別の板として作る.

    - under: 翼の裏に重なる三角の折り返し. 折り返した紙なので「表の色」が見える
      (折り紙なら, 白い裏面に色のついた三角が重なる).
    - nose_lock: 機首の先を上に折り返した三角(グライダー). こちらは「裏の白」が見える.

    厚み付け(solidify)は面の向きと反対へ押し出すので, 裏の板は下向き, 上の板は
    上向きに作り, 翼本体とは紙 0.15 枚ぶんのすき間をあける.
    """
    bm = bmesh.new()
    L = shape.length
    t_th = PAPER_THICKNESS
    for kind, _a, span_ratio, chord_ratio in shape.layers:
        if kind == "under":
            t_front, t_back = 0.9, 1.0 - chord_ratio
            for side in (1, -1):
                g = shape.keel_gap * 1.6
                pts = [
                    (g * side, t_front),
                    (g * side, t_back),
                    (shape.half_span(t_back) * span_ratio * side, t_back),
                ]
                verts = []
                for x, t in pts:
                    z = wing_surface_z(shape, t, x) - t_th * 2.15
                    verts.append(bm.verts.new((x, -L / 2 + t * L, z)))
                f = bm.faces.new(verts)
                f.normal_update()
                if f.normal.z > 0:
                    f.normal_flip()
                f.material_index = 0
        elif kind == "nose_lock":
            t0, t1 = 0.80, 0.995
            w = shape.half_span(t1) * 0.95
            verts = []
            for x, t in ((0.0, t0), (w, t1), (-w, t1)):
                z = wing_surface_z(shape, t, x) + t_th * 1.15 + t_th
                verts.append(bm.verts.new((x, -L / 2 + t * L, z)))
            f = bm.faces.new(verts)
            f.normal_update()
            if f.normal.z < 0:
                f.normal_flip()
            f.material_index = 1
    return bm


def assign_uvs(obj: bpy.types.Object, shape: PlaneShape) -> None:
    """真上からの投影で UV を付ける(紙の模様が機体全体に連続するように)."""
    me = obj.data
    uv = me.uv_layers.new(name="UVMap")
    span = shape.half_span(0.0) * 2 + 0.02
    for poly in me.polygons:
        n = poly.normal
        for li in poly.loop_indices:
            co = me.vertices[me.loops[li].vertex_index].co
            if abs(n.z) > 0.35:
                u = co.x / span + 0.5
                v = co.y / shape.length + 0.5
            else:
                # キールの側面: 横から投影.
                u = co.y / shape.length + 0.5
                v = co.z / 0.25 + 0.5
            uv.data[li].uv = (u, v)


def area_center_y(obj: bpy.types.Object) -> float:
    """翼の面積の中心(前後方向). ゲームでの回転の中心=重心の目安."""
    total = 0.0
    cy = 0.0
    for p in obj.data.polygons:
        if abs(p.normal.z) > 0.35:
            total += p.area
            cy += p.center.y * p.area
    return cy / max(total, 1e-6)


def shift_y(obj: bpy.types.Object, dy: float) -> None:
    for v in obj.data.vertices:
        v.co.y += dy


def add_paper_modifiers(obj: bpy.types.Object, material_offset: int) -> None:
    # 厚み: 面の向きと反対へ紙の厚さぶん押し出す.
    sol = obj.modifiers.new("Thickness", "SOLIDIFY")
    sol.thickness = PAPER_THICKNESS
    sol.offset = -1.0
    # 均一な厚み(use_even_offset)は鋭い折り目で頂点が飛び出すので使わない.
    sol.use_even_offset = False
    sol.material_offset = material_offset
    sol.material_offset_rim = material_offset
    sol.use_quality_normals = True
    # 縁をほんの少しだけ面取りする. 光が縁に当たって「紙の厚み」が見える.
    bev = obj.modifiers.new("Edge", "BEVEL")
    bev.width = PAPER_THICKNESS * 0.22
    bev.segments = 1
    bev.limit_method = "ANGLE"
    bev.angle_limit = math.radians(50)


def build_plane(shape: PlaneShape, tex: dict[str, str]) -> list[bpy.types.Object]:
    top = common.make_pbr_material(
        f"{shape.name}_Top", base_tex=tex[shape.top_texture], roughness=0.82,
        normal_tex=tex["paper_normal.png"], normal_strength=0.35)
    back = common.make_pbr_material(
        f"{shape.name}_Back", base_tex=tex[shape.back_texture], roughness=0.86,
        normal_tex=tex["paper_normal.png"], normal_strength=0.35)

    sheet = common.mesh_object(shape.name, build_sheet(shape))
    sheet.data.materials.append(top)
    sheet.data.materials.append(back)
    assign_uvs(sheet, shape)
    # 押し出してできた裏面と縁は 2 番目(裏の紙)のマテリアル.
    add_paper_modifiers(sheet, material_offset=1)
    common.shade_auto_smooth(sheet, 24)
    objs = [sheet]

    if shape.layers:
        layers = common.mesh_object(f"{shape.name}_Layers", build_layers(shape))
        layers.data.materials.append(top)
        layers.data.materials.append(back)
        assign_uvs(layers, shape)
        add_paper_modifiers(layers, material_offset=0)
        common.shade_auto_smooth(layers, 24)
        layers.parent = sheet
        objs.append(layers)

    dy = -area_center_y(sheet)
    for o in objs:
        shift_y(o, dy)
    return objs


# ---------------------------------------------------------------------------
# 確認用のレンダリング
# ---------------------------------------------------------------------------


def preview(planes: list[bpy.types.Object], quick: bool = False) -> None:
    from mathutils import Euler

    if quick:
        common.setup_cycles(640, 360, samples=12)
    else:
        common.setup_cycles(1280, 720, samples=64)
    common.sky_world(sun_elevation_deg=38, sun_rotation_deg=-35)

    # 草地っぽい地面(影が落ちて「浮いて見えない」かの確認用).
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=400)
    ground = common.mesh_object("Ground", bm)
    ground.location.z = -0.45
    ground.data.materials.append(common.make_pbr_material(
        "Ground", base_color=(0.05, 0.10, 0.03), roughness=0.95))

    positions = [(-1.25, 0.0, 0.0), (0.0, 0.0, 0.05), (1.2, 0.0, 0.0)]
    for obj, pos in zip(planes, positions):
        obj.location = pos
        obj.rotation_euler = Euler((math.radians(4), math.radians(-8), 0.0))

    common.add_camera((-0.8, 3.3, 1.45), (0.0, 0.0, -0.12), lens=36)
    common.render_to(os.path.join(PREVIEW_DIR, "planes_front.png"))
    if quick:
        return

    common.add_camera((0.7, -3.6, 1.5), (0.0, 0.2, -0.1), lens=34)
    common.render_to(os.path.join(PREVIEW_DIR, "planes_back.png"))

    # 1 機ずつ, ゲームの追いかけカメラに近い角度で.
    for obj, pos in zip(planes, positions):
        for o in planes:
            for part in [o, *o.children]:
                part.hide_render = o is not obj
        obj.rotation_euler = Euler((math.radians(2), math.radians(-14), 0.0))
        cam_pos = (pos[0] + 0.25, pos[1] - 1.75, pos[2] + 0.62)
        common.add_camera(cam_pos, (pos[0], pos[1] + 0.6, pos[2] - 0.02), lens=38)
        common.render_to(os.path.join(PREVIEW_DIR, f"{obj.name}_chase.png"))
        # 横下から: キールと折り返しの重なりを見る.
        obj.rotation_euler = Euler((math.radians(-12), math.radians(28), math.radians(10)))
        common.add_camera((pos[0] + 1.2, pos[1] + 0.35, pos[2] - 0.32), (pos[0], pos[1], pos[2]), lens=50)
        common.render_to(os.path.join(PREVIEW_DIR, f"{obj.name}_under.png"))


def main() -> None:
    common.reset_scene()
    tex = build_textures()
    groups = [build_plane(s, tex) for s in (dart(), glider(), stunt())]
    for objs in groups:
        name = objs[0].name
        common.export_usd(os.path.join(MODEL_DIR, f"{name}.usdz"), objs)
        if "--usda" in sys.argv:
            common.export_usd(os.path.join(REPO, "Tools", "blender", "build", f"{name}.usda"), objs)
    dg = bpy.context.evaluated_depsgraph_get()
    for objs in groups:
        faces = sum(len(o.evaluated_get(dg).to_mesh().polygons) for o in objs)
        print(f"{objs[0].name}: {faces} faces, dims={tuple(round(d, 3) for d in objs[0].dimensions)}")
    if "--render" in sys.argv:
        preview([objs[0] for objs in groups], quick="--quick" in sys.argv)


if __name__ == "__main__":
    main()
