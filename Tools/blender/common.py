"""Blender アセット生成スクリプトの共通部品.

このフォルダのスクリプトは, すべて `bpy`(Blender を Python モジュールとして
使うパッケージ)で動く. Blender の画面を開かずに, モデル・テクスチャ・確認用の
レンダリング画像を何度でも同じ結果で作り直せるようにするのが目的.

座標の約束(このファイル以降すべて共通):
- Blender の中では Z が上, 紙飛行機の機首は +Y を向く.
- USD に書き出すときに「Y が上, 機首は -Z」へ変換する(RealityKit の約束).
- 長さの単位はメートル. 紙飛行機は全長およそ 1m として作る
  (ゲームの世界は「おもちゃの箱庭」なので, 実物の 30cm より大きく作る).
"""

from __future__ import annotations

import math
import os
import struct
import zlib

import bpy  # bpy を先に読み込むと bmesh なども使えるようになる
import bmesh
import numpy as np

# ---------------------------------------------------------------------------
# 画像(PNG)の読み書き
# ---------------------------------------------------------------------------


def write_png(path: str, rgba: np.ndarray) -> None:
    """float(0〜1) の (H, W, 3|4) 配列を 8bit PNG で保存する.

    bpy の画像機能を使わずに書くのは, 空のテクスチャなど Blender と関係ない
    画像も同じ関数で作れるようにするため.
    """
    arr = np.clip(rgba, 0.0, 1.0)
    if arr.shape[2] == 3:
        color_type = 2
    else:
        color_type = 6
    data = (arr * 255.0 + 0.5).astype(np.uint8)
    h, w, c = data.shape
    raw = b"".join(b"\x00" + data[y].tobytes() for y in range(h))

    def chunk(tag: bytes, payload: bytes) -> bytes:
        return (struct.pack(">I", len(payload)) + tag + payload
                + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF))

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, color_type, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)


# ---------------------------------------------------------------------------
# ノイズ(テクスチャの「ゆらぎ」を作る道具)
# ---------------------------------------------------------------------------


def _smooth_upsample(grid: np.ndarray, h: int, w: int) -> np.ndarray:
    """粗い乱数の格子を, なめらかに(smoothstep 補間で)拡大する."""
    gh, gw = grid.shape
    ys = np.linspace(0, gh - 1.0001, h)
    xs = np.linspace(0, gw - 1.0001, w)
    y0 = np.floor(ys).astype(int)
    x0 = np.floor(xs).astype(int)
    ty = ys - y0
    tx = xs - x0
    ty = ty * ty * (3 - 2 * ty)
    tx = tx * tx * (3 - 2 * tx)
    a = grid[y0][:, x0]
    b = grid[y0][:, x0 + 1]
    c = grid[y0 + 1][:, x0]
    d = grid[y0 + 1][:, x0 + 1]
    top = a + (b - a) * tx[None, :]
    bot = c + (d - c) * tx[None, :]
    return top + (bot - top) * ty[:, None]


def _wrap_upsample(grid: np.ndarray, h: int, w: int) -> np.ndarray:
    """横方向が輪になっている(右端と左端がつながる)なめらかな拡大."""
    gh, gw = grid.shape
    ys = np.linspace(0, gh - 1.0001, h)
    xs = np.linspace(0, gw, w, endpoint=False)
    y0 = np.floor(ys).astype(int)
    x0 = np.floor(xs).astype(int)
    ty = ys - y0
    tx = xs - x0
    ty = ty * ty * (3 - 2 * ty)
    tx = tx * tx * (3 - 2 * tx)
    x1 = (x0 + 1) % gw
    a = grid[y0][:, x0]
    b = grid[y0][:, x1]
    c = grid[y0 + 1][:, x0]
    d = grid[y0 + 1][:, x1]
    top = a + (b - a) * tx[None, :]
    bot = c + (d - c) * tx[None, :]
    return top + (bot - top) * ty[:, None]


def fbm_wrap(h: int, w: int, cells: tuple[int, int] = (4, 8), octaves: int = 5,
             seed: int = 0, gain: float = 0.5) -> np.ndarray:
    """横に継ぎ目の無いフラクタルノイズ(360° の空の画像用)."""
    rng = np.random.default_rng(seed)
    total = np.zeros((h, w))
    amp, norm = 1.0, 0.0
    cy, cx = cells
    for _ in range(octaves):
        total += amp * _wrap_upsample(rng.random((cy + 2, cx)), h, w)
        norm += amp
        amp *= gain
        cy *= 2
        cx *= 2
    total /= norm
    lo, hi = total.min(), total.max()
    return (total - lo) / max(hi - lo, 1e-6)


def smoothstep(e0, e1, x):
    t = np.clip((np.asarray(x, dtype=float) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def fbm(h: int, w: int, cells: tuple[int, int] = (4, 4), octaves: int = 5,
        seed: int = 0, gain: float = 0.5) -> np.ndarray:
    """フラクタルノイズ(雲や紙のむらの元). 0〜1 に正規化して返す.

    cells は一番粗い層の格子数(縦, 横). 縦と横を変えると, 繊維のように
    一方向に伸びた模様になる.
    """
    rng = np.random.default_rng(seed)
    total = np.zeros((h, w))
    amp = 1.0
    norm = 0.0
    cy, cx = cells
    for _ in range(octaves):
        grid = rng.random((cy + 2, cx + 2))
        total += amp * _smooth_upsample(grid, h, w)
        norm += amp
        amp *= gain
        cy *= 2
        cx *= 2
    total /= norm
    lo, hi = total.min(), total.max()
    return (total - lo) / max(hi - lo, 1e-6)


def normal_map_from_height(height: np.ndarray, strength: float) -> np.ndarray:
    """高さの画像から法線マップ(凹凸の向きを色で表した画像)を作る."""
    gy, gx = np.gradient(height)
    nx = -gx * strength
    ny = gy * strength  # 画像の上下と UV の v が逆なので符号を反転
    nz = np.ones_like(height)
    length = np.sqrt(nx * nx + ny * ny + nz * nz)
    n = np.stack([nx / length, ny / length, nz / length], axis=-1)
    return n * 0.5 + 0.5


def tile_noise(n: int, beta: float, seed: int, cutoff: float | None = None) -> np.ndarray:
    """上下左右に継ぎ目の無いノイズ. 周波数の世界で作るので自然にループする.

    beta が大きいほど大きな模様(なめらか), 小さいほど細かい模様になる.
    cutoff を渡すと, それより細かい模様を消した「ぼかし版」になる
    (同じ seed なら同じ模様のぼかし版なので, 遠くの雲に使える).
    """
    rng = np.random.default_rng(seed)
    fx = np.fft.fftfreq(n)[None, :]
    fy = np.fft.fftfreq(n)[:, None]
    f = np.sqrt(fx * fx + fy * fy)
    f[0, 0] = 1.0
    amp = 1.0 / np.power(f, beta)
    amp[0, 0] = 0.0
    if cutoff is not None:
        amp *= np.exp(-(f / cutoff) ** 2)
    phase = rng.random((n, n)) * 2 * np.pi
    spec = amp * np.exp(1j * phase)
    img = np.real(np.fft.ifft2(spec))
    img -= img.min()
    return img / img.max()


def sample_wrap(tex: np.ndarray, u: np.ndarray, v: np.ndarray) -> np.ndarray:
    """ループする画像を (u, v)(単位は「画像 1 枚 = 1」)で双線形補間して読む."""
    n = tex.shape[0]
    x = (u % 1.0) * n
    y = (v % 1.0) * n
    x0 = np.floor(x).astype(int) % n
    y0 = np.floor(y).astype(int) % n
    x1 = (x0 + 1) % n
    y1 = (y0 + 1) % n
    tx = x - np.floor(x)
    ty = y - np.floor(y)
    a = tex[y0, x0] * (1 - tx) + tex[y0, x1] * tx
    b = tex[y1, x0] * (1 - tx) + tex[y1, x1] * tx
    return a * (1 - ty) + b * ty


def srgb_to_linear(c):
    c = np.asarray(c, dtype=float)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


# ---------------------------------------------------------------------------
# シーン操作
# ---------------------------------------------------------------------------


def reset_scene() -> None:
    """空のシーンから始める(前に作ったものが混ざらないように)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for block in (bpy.data.meshes, bpy.data.materials, bpy.data.images,
                  bpy.data.textures, bpy.data.curves, bpy.data.lights,
                  bpy.data.cameras):
        for item in list(block):
            block.remove(item)


def mesh_object(name: str, bm: bmesh.types.BMesh, collection=None) -> bpy.types.Object:
    """bmesh(編集用の形状データ)からオブジェクトを作ってシーンに置く."""
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    (collection or bpy.context.scene.collection).objects.link(obj)
    return obj


def shade_auto_smooth(obj: bpy.types.Object, angle_deg: float) -> None:
    """折り目(角度の大きい辺)だけをくっきり, それ以外はなめらかに陰影をつける."""
    me = obj.data
    me.shade_smooth()
    me.set_sharp_from_angle(angle=math.radians(angle_deg))


def load_image(path: str, non_color: bool = False) -> bpy.types.Image:
    img = bpy.data.images.load(path, check_existing=True)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    return img


def make_pbr_material(name: str, *, base_color=(0.8, 0.8, 0.8), base_tex: str | None = None,
                      roughness: float = 0.5, metallic: float = 0.0,
                      normal_tex: str | None = None, normal_strength: float = 1.0,
                      emission=None, emission_strength: float = 0.0,
                      alpha_tex: bool = False) -> bpy.types.Material:
    """UsdPreviewSurface に変換できる範囲だけで PBR マテリアルを作る.

    RealityKit は USD の UsdPreviewSurface を読む. Blender の高度なノードは
    変換されないので, 「色(テクスチャ)・粗さ・金属・法線・発光・不透明度」
    だけを使う.
    """
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if base_tex:
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = load_image(base_tex)
        tex.location = (-400, 200)
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        if alpha_tex:
            nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
            mat.blend_method = "BLEND" if hasattr(mat, "blend_method") else None
    else:
        bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    if normal_tex:
        ntex = nt.nodes.new("ShaderNodeTexImage")
        ntex.image = load_image(normal_tex, non_color=True)
        ntex.location = (-600, -200)
        nmap = nt.nodes.new("ShaderNodeNormalMap")
        nmap.inputs["Strength"].default_value = normal_strength
        nmap.location = (-300, -200)
        nt.links.new(ntex.outputs["Color"], nmap.inputs["Color"])
        nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


# ---------------------------------------------------------------------------
# 書き出し
# ---------------------------------------------------------------------------


def export_usd(path: str, objects: list[bpy.types.Object]) -> None:
    """選んだオブジェクトだけを USD(.usdz / .usda)に書き出す.

    - 機首 +Y・上 +Z(Blender)を, 機首 -Z・上 +Y(RealityKit)に変換する.
    - 修飾子(厚み付け・面取り)は適用した形で書き出す.
    """
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.wm.usd_export(
        filepath=path,
        selected_objects_only=True,
        export_animation=False,
        export_uvmaps=True,
        export_normals=True,
        export_materials=True,
        generate_preview_surface=True,
        generate_materialx_network=False,
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        export_textures_mode="NEW",
        overwrite_textures=True,
        evaluation_mode="RENDER",
        triangulate_meshes=True,
        export_lights=False,
        export_cameras=False,
        use_instancing=False,
        convert_world_material=False,
        root_prim_path="/root",
        meters_per_unit=1.0,
    )


# ---------------------------------------------------------------------------
# 確認用のレンダリング
# ---------------------------------------------------------------------------


def setup_cycles(width: int, height: int, samples: int = 48) -> None:
    """CPU の Cycles で確認画像を描く設定(GPU の無い環境でも動く)."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = "OPENIMAGEDENOISE"
    except TypeError:
        pass
    scene.cycles.max_bounces = 6
    scene.render.resolution_x = width
    scene.render.resolution_y = height
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.film_transparent = False
    # 素材の色をそのまま保つ色変換. AgX は明るい色の彩度を落としすぎるため使わない.
    try:
        scene.view_settings.view_transform = "Khronos PBR Neutral"
    except TypeError:
        scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = -0.9


def sky_world(sun_elevation_deg: float = 35.0, sun_rotation_deg: float = 30.0,
              strength: float = 0.22, sun_energy: float = 2.6) -> bpy.types.Object:
    """物理的な空(Nishita 系)と太陽ライトを置く. 確認用レンダリング専用."""
    world = bpy.data.worlds.new("PreviewWorld")
    bpy.context.scene.world = world
    world.use_nodes = True
    nt = world.node_tree
    bg = nt.nodes.get("Background")
    sky = nt.nodes.new("ShaderNodeTexSky")
    for t in ("MULTIPLE_SCATTERING", "NISHITA", "HOSEK_WILKIE"):
        try:
            sky.sky_type = t
            break
        except TypeError:
            continue
    try:
        sky.sun_elevation = math.radians(sun_elevation_deg)
        sky.sun_rotation = math.radians(sun_rotation_deg)
    except AttributeError:
        pass
    nt.links.new(sky.outputs["Color"], bg.inputs["Color"])
    bg.inputs["Strength"].default_value = strength

    light = bpy.data.lights.new("Sun", type="SUN")
    light.energy = sun_energy
    light.angle = math.radians(2.0)
    light.color = (1.0, 0.96, 0.9)
    sun = bpy.data.objects.new("Sun", light)
    bpy.context.scene.collection.objects.link(sun)
    sun.rotation_euler = (math.radians(90 - sun_elevation_deg), 0.0,
                          math.radians(sun_rotation_deg + 180))
    return sun


def add_camera(location, look_at, lens: float = 40.0, roll_deg: float = 0.0) -> bpy.types.Object:
    cam_data = bpy.data.cameras.new("Cam")
    cam_data.lens = lens
    cam_data.clip_start = 0.02
    cam_data.clip_end = 5000
    cam = bpy.data.objects.new("Cam", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    cam.location = location
    direction = np.array(look_at, dtype=float) - np.array(location, dtype=float)
    from mathutils import Vector
    rot = Vector(direction).to_track_quat("-Z", "Y").to_euler()
    rot.rotate_axis("Z", math.radians(roll_deg))
    cam.rotation_euler = rot
    bpy.context.scene.camera = cam
    return cam


def render_to(path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
