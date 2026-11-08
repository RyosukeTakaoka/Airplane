"""コースの「静止した飛行シーン」を Blender で描いて, 見た目を確かめる.

使い方:
    python Tools/blender/preview_course.py countryside            # 3 枚(序盤・中盤・終盤)
    python Tools/blender/preview_course.py countryside --quick    # 低画質で 1 枚だけ
    python Tools/blender/preview_course.py --all

アプリと同じ材料(高さマップ・地面の画像・小物の配置・リング・雲・空)から
シーンを組み立て, ゲームの追いかけカメラと同じ位置・画角で描く. 霧は
ゲームの後処理(`Fog.metal`)と同じ式で, 奥行きの画像を使って後からかける.

RealityKit と Blender(Cycles)では光の計算が違うので, 色や明るさは完全には
一致しない. 「形・配置・構図・色の方向性」を確かめるためのもの.
"""

from __future__ import annotations

import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Euler, Vector

sys.path.insert(0, os.path.dirname(__file__))
import build_carpet  # noqa: E402
import common  # noqa: E402
import props as props_mod  # noqa: E402
import geo  # noqa: E402
from build_courses import (COURSE_DIR, GROUND_DIR, PropLibrary, flat_water_part,  # noqa: E402
                           river_water_part, terrain_part)
from course_defs import COURSES, by_id  # noqa: E402
from terrain import (CELL, CHUNK_LENGTH, FAR_CELL, FAR_HALF_WIDTH, INNER_HALF_WIDTH,  # noqa: E402
                     Terrain, split_rock)

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TEX_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Textures")
OUT_DIR = os.path.join(REPO, "docs", "images", "courses")

# ゲームのカメラと同じ値(CameraRig.swift と合わせる).
CAM_BACK = 3.5
CAM_UP = 1.5
LOOK_AHEAD = 12.0
LOOK_UP = -0.3
FOV_DEG = 68.0  # 横方向の画角
FOG_MAX = 0.82  # 霧の最大の濃さ(遠くの山がうっすら見える)


def rk_to_bl(p):
    """ゲーム座標 (x, y, z) → Blender 座標 (x, -z, y)."""
    return Vector((p[0], -p[2], p[1]))


def emission_material(name, image_path=None, color=(1, 1, 1), strength=1.0, alpha=False):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = strength
    if image_path:
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = common.load_image(image_path)
        nt.links.new(tex.outputs["Color"], em.inputs["Color"])
    else:
        em.inputs["Color"].default_value = (*color, 1)
    if alpha and image_path:
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(tex.outputs["Alpha"], mix.inputs["Fac"])
        nt.links.new(tr.outputs["BSDF"], mix.inputs[1])
        nt.links.new(em.outputs["Emission"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    else:
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def water_material(color):
    """ゲームの水(水の色 + 空の映り込み, ほぼ不透明)に近い材質.

    ほとんど透明にすると, Cycles では暗い水底が透けて黒く見えてしまう.
    """
    mat = bpy.data.materials.new("WaterPreview")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    c = common.srgb_to_linear(np.array(color) * 1.15)
    bsdf.inputs["Base Color"].default_value = (*np.clip(c, 0, 1), 1)
    bsdf.inputs["Roughness"].default_value = 0.08
    bsdf.inputs["Alpha"].default_value = 0.93
    bsdf.inputs["IOR"].default_value = 1.33
    bsdf.inputs["Coat Weight"].default_value = 0.6
    bsdf.inputs["Coat Roughness"].default_value = 0.03
    return mat


def depth_material(alpha_image=None):
    """カメラからの距離をそのまま明るさにする材質(霧の計算用).

    alpha_image を渡すと, その画像の透明な部分は透明のままにする(雲の板用).
    """
    mat = bpy.data.materials.new("DepthOverride")
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    cam = nt.nodes.new("ShaderNodeCameraData")
    em = nt.nodes.new("ShaderNodeEmission")
    div = nt.nodes.new("ShaderNodeMath")
    div.operation = "DIVIDE"
    div.inputs[1].default_value = 10000.0
    nt.links.new(cam.outputs["View Distance"], div.inputs[0])
    nt.links.new(div.outputs["Value"], em.inputs["Strength"])
    em.inputs["Color"].default_value = (1, 1, 1, 1)
    if alpha_image is not None:
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = alpha_image
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix = nt.nodes.new("ShaderNodeMixShader")
        nt.links.new(tex.outputs["Alpha"], mix.inputs["Fac"])
        nt.links.new(tr.outputs["BSDF"], mix.inputs[1])
        nt.links.new(em.outputs["Emission"], mix.inputs[2])
        nt.links.new(mix.outputs["Shader"], out.inputs["Surface"])
    else:
        nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def sky_material(image_path):
    """空のドーム: カメラから見ると画像そのまま, ほかの物を照らす光としては弱め.

    (RealityKit では空の画像は環境光として別に強さを決めるので, それに近づける.)
    """
    mat = emission_material("SkyEm", image_path, strength=1.0)
    nt = mat.node_tree
    em = [n for n in nt.nodes if n.type == "EMISSION"][0]
    lp = nt.nodes.new("ShaderNodeLightPath")
    mx = nt.nodes.new("ShaderNodeMath")
    mx.operation = "MAXIMUM"
    nt.links.new(lp.outputs["Is Camera Ray"], mx.inputs[0])
    nt.links.new(lp.outputs["Is Glossy Ray"], mx.inputs[1])   # 水に映る空は明るいまま
    mapr = nt.nodes.new("ShaderNodeMapRange")
    mapr.inputs["To Min"].default_value = 0.35
    mapr.inputs["To Max"].default_value = 1.0
    nt.links.new(mx.outputs["Value"], mapr.inputs["Value"])
    nt.links.new(mapr.outputs["Result"], em.inputs["Strength"])
    return mat


MODELS_DIR = os.path.join(REPO, "PaperPlane", "Resources", "Models")


def glass_material(name, color, alpha):
    """半とうめいで光る材質(魔法のかべ)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    em.inputs["Strength"].default_value = 1.4
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    mix.inputs["Fac"].default_value = alpha
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def _box(name, center_rk, size_rk, yaw, mat):
    """ゲームの座標で, 横の向きを yaw(Y のまわり)に回した箱."""
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=rk_to_bl(center_rk))
    o = bpy.context.object
    o.name = name
    o.scale = (size_rk[0], size_rk[2], size_rk[1])
    o.rotation_euler = Euler((0, 0, yaw))
    o.data.materials.append(mat)
    return o


def add_gauntlet(data, focus_z):
    """ゲームらしい仕掛け(アプリの CourseScene.magicWall / crusher / ironBall と同じ形. 時刻 0 の位置)."""
    panel = glass_material("WallPanel", (0.62, 0.38, 1.0), 0.45)
    edge = emission_material("WallEdge", color=(1.0, 0.86, 0.45), strength=3.0)
    stone = common.make_pbr_material("Crusher", roughness=0.92)
    stone.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = (0.24, 0.22, 0.2, 1)
    warn = emission_material("CrusherBand", color=(1.0, 0.35, 0.2), strength=3.0)
    metal = common.make_pbr_material("IronBall", roughness=0.35)
    mb = metal.node_tree.nodes.get("Principled BSDF")
    mb.inputs["Base Color"].default_value = (0.03, 0.035, 0.045, 1)
    mb.inputs["Metallic"].default_value = 0.9
    for o in data["obstacles"]:
        model = o.get("model")
        if model not in ("wall", "crusher", "ironball") or abs(o["p"][2] - focus_z) > 700:
            continue
        mv = o.get("move")
        off = np.zeros(3)
        if mv:
            d = np.array(mv["d"], float)
            off = d / np.linalg.norm(d) * mv["amp"] * math.sin(mv["phase"])
        p = np.array(o["p"], float) + off
        if model == "ironball":
            bpy.ops.mesh.primitive_uv_sphere_add(radius=o["r"], location=rk_to_bl(p), segments=32, ring_count=16)
            bpy.context.object.data.materials.append(metal)
            continue
        b = o.get("b", [1.0, 0.0])
        yaw = math.atan2(-b[1], b[0])
        hw, hd = o["a"][0], o["a"][1]
        bottom = o.get("bottom", o["p"][1] - 6.0) + off[1]
        top = o["top"] + off[1]
        mid = np.array([p[0], (top + bottom) / 2, p[2]])
        h = top - bottom
        if model == "wall":
            _box("WallPanel", mid, (hw * 2, h, 0.3), yaw, panel)
            r = np.array([b[0], 0.0, b[1]])
            for sx in (-1, 1):
                _box("WallPost", mid + r * hw * sx, (0.7, h, 0.7), yaw, edge)
            _box("WallBeam", np.array([p[0], top, p[2]]), (hw * 2, 0.5, 0.5), yaw, edge)
        else:
            _box("Crusher", mid, (hw * 2, h, hd * 2), yaw, stone)
            _box("CrusherBand", mid, (hw * 2 + 0.2, 0.6, hd * 2 + 0.2), yaw, warn)


THEMED_COLORS = {
    "windmill": (0.9, 0.9, 0.9), "blade": (0.95, 0.95, 0.95), "swinglog": (0.35, 0.22, 0.12),
    "crane": (0.75, 0.25, 0.1), "mine": (0.12, 0.1, 0.15), "balloon": (0.85, 0.15, 0.12), "tether": (0.95, 0.95, 0.95),
    "lavaball": None, "fallrock": (0.55, 0.3, 0.2), "gondola": (0.8, 0.1, 0.12), "lightning": None,
}


def _motion_at(o, t=0.0):
    """CourseData.Motion と同じ式で, 時刻 t のずれ(spin は角度)を返す."""
    m = o.get("move")
    if not m:
        return np.zeros(3), 0.0
    d = np.array(m["d"], float)
    d = d / max(np.linalg.norm(d), 1e-6)
    turns = t / max(m["period"], 0.1) + m["phase"] / (2 * math.pi)
    kind = m.get("kind")
    if kind == "spin":
        return np.zeros(3), t * 2 * math.pi / max(m["period"], 0.1) + m["phase"]
    if kind == "saw":
        return d * m["amp"] * (2 * (turns - math.floor(turns)) - 1), 0.0
    if kind == "swing":
        L = max(m.get("length", 20.0), m["amp"] + 0.1)
        a = math.asin(min(m["amp"] / L, 0.99)) * math.sin(turns * 2 * math.pi)
        return d * L * math.sin(a) + np.array([0, L * (1 - math.cos(a)), 0]), 0.0
    return d * m["amp"] * math.sin(turns * 2 * math.pi), 0.0


def _rod(name, a_rk, b_rk, radius, mat):
    a, b = np.array(a_rk, float), np.array(b_rk, float)
    length = float(np.linalg.norm(b - a))
    bpy.ops.mesh.primitive_cylinder_add(radius=radius, depth=max(length, 0.01), location=rk_to_bl((a + b) / 2),
                                        vertices=16)
    o = bpy.context.object
    o.name = name
    direction = rk_to_bl(b) - rk_to_bl(a)
    o.rotation_mode = "QUATERNION"
    o.rotation_quaternion = direction.to_track_quat("Z", "Y")
    o.data.materials.append(mat)
    return o


def add_themed(data, focus_z):
    """ワールドの景色に合わせた仕掛け(形だけ. アプリの HazardVisuals.swift のかんたん版. 時刻 0 の位置)."""
    mats = {}
    for k, c in THEMED_COLORS.items():
        if c is None:
            continue
        m = common.make_pbr_material(f"Th_{k}", roughness=0.6)
        m.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = (*c, 1)
        mats[k] = m
    mats["lavaball"] = emission_material("Th_lava", color=(1.0, 0.35, 0.05), strength=4.0)
    mats["lightning"] = emission_material("Th_bolt", color=(1.0, 1.0, 0.8), strength=6.0)
    for o in data["obstacles"]:
        model = o.get("model")
        if model not in THEMED_COLORS or abs(o["p"][2] - focus_z) > 700:
            continue
        mat = mats[model]
        off, ang = _motion_at(o)
        p = np.array(o["p"], float) + off
        shape = o.get("shape", "cylinder")
        if model == "lightning":
            _rod("Bolt", (p[0], o["bottom"], p[2]), (p[0], o["top"], p[2]), 0.6, mat)
            continue
        if shape == "sphere":
            bpy.ops.mesh.primitive_uv_sphere_add(radius=o["r"], location=rk_to_bl(p), segments=24, ring_count=12)
            bpy.context.object.data.materials.append(mat)
        elif shape == "capsule":
            a = np.array(o["a"], float) + off
            b = np.array(o["b"], float) + off
            if ang:
                k = np.array(o["move"]["d"], float)
                k = k / np.linalg.norm(k)
                c = np.array(o["p"], float)

                def rot(v):
                    v = v - c
                    return c + v * math.cos(ang) + np.cross(k, v) * math.sin(ang) + k * np.dot(k, v) * (1 - math.cos(ang))
                a, b = rot(a), rot(b)
            _rod(model, a, b, o["r"], mat)
        elif shape == "box":
            bb = o.get("b", [1.0, 0.0])
            bottom = o.get("bottom", o["p"][1]) + off[1]
            top = o["top"] + off[1]
            _box(model, np.array([p[0], (top + bottom) / 2, p[2]]), (o["a"][0] * 2, top - bottom, o["a"][1] * 2),
                 math.atan2(-bb[1], bb[0]), mat)
        else:
            _rod(model, (p[0], o["p"][1], p[2]), (p[0], o["top"], p[2]), o["r"], mat)


def import_rider():
    """Rider.usdz(じゅうたんに乗る人)を読み込んで, 1 つの物にまとめる. 無ければ None."""
    path = os.path.join(MODELS_DIR, "Rider.usdz")
    if not os.path.exists(path):
        return None
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in new if o.type == "MESH"]
    if not meshes:
        return None
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    rider = bpy.context.view_layer.objects.active
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    for o in new:
        if o != rider and o.name in bpy.data.objects:
            bpy.data.objects.remove(o, do_unlink=True)
    return rider


def add_characters(data, focus_z):
    """ゴールの手前の石油王(CourseData.characters). 顔は, モデルの -Z(Blender の +Y)から yaw 回した向き."""
    for c in data.get("characters", []):
        if abs(c["p"][2] - focus_z) > 900:
            continue
        o = import_rider()
        if o is None:
            return
        o.location = rk_to_bl(c["p"])
        o.rotation_euler = Euler((0, 0, c["yaw"]))
        o.scale = (c["scale"],) * 3


def build_scene(course_id: str, focus_z: float):
    common.reset_scene()
    course = by_id(course_id)
    terrain = Terrain(course)
    data = json.load(open(os.path.join(COURSE_DIR, f"{course_id}.json"), encoding="utf-8"))
    scene_objs = []

    rock_mat = common.make_pbr_material("Rock", base_tex=os.path.join(TEX_DIR, f"Rock_{course_id}.jpg"), roughness=0.9)

    # 細かい地形: 見える範囲の区画だけ.
    for ch in data["chunks"]:
        if ch["zMin"] > focus_z + 80 or ch["zMax"] < focus_z - 900:
            continue
        part = terrain_part(terrain, -INNER_HALF_WIDTH, INNER_HALF_WIDTH, ch["zMax"], ch["zMin"], CELL)
        mat = common.make_pbr_material(f"G{ch['texture']}", base_tex=os.path.join(GROUND_DIR, ch["texture"] + ".jpg"),
                                       roughness=0.96)
        if course.kind == "clouds":
            b_ = mat.node_tree.nodes.get("Principled BSDF")
            b_.inputs["Emission Color"].default_value = (0.55, 0.62, 0.8, 1)
            b_.inputs["Emission Strength"].default_value = 0.35
        if course.kind != "clouds":
            ground_t, (rv, rt, rn, ruv) = split_rock(part.v, part.t, part.n, part.uv)
            part.t = ground_t
        else:
            rt = []
        scene_objs.append(geo.to_blender_mesh(f"T_{ch['texture']}", part, [mat]))
        if len(rt):
            scene_objs.append(geo.to_blender_mesh(f"R_{ch['texture']}", geo.Part(rv, rt, rn, ruv), [rock_mat]))
        if data["water"]["kind"] == "river":
            scene_objs.append(geo.to_blender_mesh(f"W_{ch['texture']}", river_water_part(terrain, ch["zMax"], ch["zMin"]),
                                                  [water_material(data["water"]["color"])]))
    far_z = data["farZ"]
    far = terrain_part(terrain, -FAR_HALF_WIDTH, FAR_HALF_WIDTH, far_z[0], far_z[1], FAR_CELL, lower_inner=2.5,
                       inner_z=(data["chunks"][0]["zMax"], data["chunks"][-1]["zMin"]))
    far_mat = common.make_pbr_material("Far", base_tex=os.path.join(GROUND_DIR, data["far"] + ".jpg"), roughness=0.97)
    geo.to_blender_mesh("Far", far, [far_mat])
    if data["water"]["kind"] == "flat":
        geo.to_blender_mesh("Sea", flat_water_part(FAR_HALF_WIDTH * 1.6, far_z[0], far_z[1]),
                            [water_material(data["water"]["color"])])

    # 小物: 種類と形ごとにメッシュを 1 つ作り, 置くたびにそれを共有する(軽い).
    lib = PropLibrary()
    atlas = common.make_pbr_material("Atlas", base_tex=os.path.join(TEX_DIR, "PropAtlas.png"), roughness=0.9)
    if course.kind == "clouds":
        # 雲は光を中まで通すので, 影の部分も明るい. 少し自分で光らせて近づける.
        b_ = atlas.node_tree.nodes.get("Principled BSDF")
        b_.inputs["Emission Color"].default_value = (0.55, 0.62, 0.8, 1)
        b_.inputs["Emission Strength"].default_value = 0.35
    glow_atlas = emission_material("AtlasGlow", os.path.join(TEX_DIR, "PropAtlas.png"), strength=3.0)
    meshes = {}
    for ch in data["chunks"]:
        if ch["zMin"] > focus_z + 80 or ch["zMax"] < focus_z - 700:
            continue
        for name, k, x, y, z, yaw, sx, sy, sz in ch["props"]:
            key = (name, k)
            if key not in meshes:
                mat = glow_atlas if name in props_mod.GLOW_PROPS else atlas
                obj = geo.to_blender_mesh(f"P_{name}_{k}", lib.variants[name][k], [mat])
                meshes[key] = obj.data
                bpy.data.objects.remove(obj)
            o = bpy.data.objects.new(f"{name}", meshes[key])
            bpy.context.scene.collection.objects.link(o)
            o.location = rk_to_bl((x, y, z))
            o.rotation_euler = Euler((0, 0, yaw))
            o.scale = (sx, sz, sy)

    # リング.
    ring_mat = bpy.data.materials.new("RingPreview")
    ring_mat.use_nodes = True
    b = ring_mat.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (1.0, 0.62, 0.12, 1)
    b.inputs["Metallic"].default_value = 1.0
    b.inputs["Roughness"].default_value = 0.25
    b.inputs["Emission Color"].default_value = (1.0, 0.55, 0.1, 1)
    b.inputs["Emission Strength"].default_value = 0.8
    boost_mat = ring_mat.copy()
    bb = boost_mat.node_tree.nodes.get("Principled BSDF")
    bb.inputs["Base Color"].default_value = (0.25, 0.75, 1.0, 1)
    bb.inputs["Emission Color"].default_value = (0.2, 0.7, 1.0, 1)
    import build_courses
    shapes = {"gold": build_courses.torus(1.0, 0.085), "ring": build_courses.torus(1.0, 0.085),
              "rainbow": build_courses.torus(1.0, 0.1), "hex": build_carpet.polygon_ring(6, 0.075),
              "diamond": build_carpet.polygon_ring(4, 0.08)}
    shape_meshes = {}
    for key, part in shapes.items():
        o = geo.to_blender_mesh(f"RingSrc_{key}", part, [ring_mat])
        shape_meshes[key] = o.data
        bpy.data.objects.remove(o)
    rainbow_mat = emission_material("Rainbow", os.path.join(TEX_DIR, "Ring_Rainbow.png"), strength=1.6)
    hex_mat = emission_material("HexWhite", color=(1.0, 0.97, 0.85), strength=2.2)
    gate_mat = emission_material("Gate", color=(0.35, 1.0, 0.85), strength=2.5)
    warp_mat = emission_material("Warp", color=(0.85, 0.6, 1.0), strength=3.0)

    def place_ring(r, mesh, mat):
        o = bpy.data.objects.new("Ring", mesh.copy())
        bpy.context.scene.collection.objects.link(o)
        o.data.materials[0] = mat
        o.location = rk_to_bl(r["p"])
        f = r["f"]
        o.rotation_euler = Euler((0, 0, math.atan2(-f[0], -f[2])))
        o.scale = (r["r"],) * 3

    for r in data["rings"]:
        shape = r.get("shape", "gold")
        mat = ring_mat
        if r["kind"] == "boost":
            mat = boost_mat
        elif shape == "rainbow":
            mat = rainbow_mat
        elif shape in ("hex", "diamond"):
            mat = hex_mat
        place_ring(r, shape_meshes.get(shape, shape_meshes["gold"]), mat)
    for g in data.get("gates", []):
        place_ring(g, shape_meshes["gold"], gate_mat)
    place_ring(data["finish"], shape_meshes["gold"], warp_mat)

    # 集めるもの: 宝石(光る水色)と, 夜の森の灯り(光るだいだい色).
    gem_obj = geo.to_blender_mesh("GemSrc", build_carpet.gem(), [emission_material("GemM", color=(0.4, 0.95, 1.0), strength=2.5)])
    lantern_obj = geo.to_blender_mesh("LanternSrc", build_carpet.sky_lantern(),
                                      [emission_material("LanternM", color=(1.0, 0.62, 0.25), strength=4.0)])
    for c in data.get("collectibles", []):
        src = lantern_obj if c["kind"] == "lantern" else gem_obj
        o = bpy.data.objects.new("Item", src.data)
        bpy.context.scene.collection.objects.link(o)
        o.location = rk_to_bl(c["p"])
        o.scale = (0.9,) * 3
    bpy.data.objects.remove(gem_obj)
    bpy.data.objects.remove(lantern_obj)
    add_gauntlet(data, focus_z)
    add_themed(data, focus_z)
    add_characters(data, focus_z)

    # 空のドーム(ゲームと同じ UV の約束)と太陽.
    dome = geo.to_blender_mesh("Sky", build_courses.sky_dome(), [sky_material(os.path.join(TEX_DIR, data["sky"] + ".png"))])
    rad = max(2600.0, data["fog"]["end"] * 1.1)          # アプリの Fog.skyRadius と同じ
    dome.scale = (rad, rad, rad)
    # ドームが太陽の光をさえぎらないように(影の計算から外す).
    dome.visible_shadow = False
    world = bpy.data.worlds.new("W")
    bpy.context.scene.world = world
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (*common.srgb_to_linear(np.array(course.fog_color)), 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.0
    sun = bpy.data.lights.new("Sun", "SUN")
    sun.energy = 4.6 * course.sun_intensity / 9000.0
    sun.color = tuple(common.srgb_to_linear(np.array(course.sun_color)))
    sun.angle = math.radians(1.5)
    sun_obj = bpy.data.objects.new("Sun", sun)
    bpy.context.scene.collection.objects.link(sun_obj)
    az, el = math.radians(course.sun_azimuth), math.radians(course.sun_elevation)
    to_sun = rk_to_bl((math.sin(az) * math.cos(el), math.sin(el), -math.cos(az) * math.cos(el)))
    sun_obj.rotation_euler = to_sun.to_track_quat("Z", "Y").to_euler()

    return data, terrain


def add_clouds(data, cam_pos_rk):
    """雲のビルボード: カメラの方を向いた板."""
    mats = [emission_material(f"Cloud{i}", os.path.join(TEX_DIR, f"Cloud_{i}.png"), strength=1.0, alpha=True)
            for i in range(4)]
    for c in data["clouds"]:
        w = c["w"]
        h = w * 320 / 512
        v = np.array([(-w / 2, 0, 0), (w / 2, 0, 0), (w / 2, h, 0), (-w / 2, h, 0)], float)
        t = np.array([(0, 1, 2), (0, 2, 3)])
        n = np.tile([0, 0, 1.0], (4, 1))
        uv = np.array([(0, 0), (1, 0), (1, 1), (0, 1.0)])
        p = np.array(c["p"], float)
        to_cam = np.array(cam_pos_rk) - p
        yaw = math.atan2(to_cam[0], to_cam[2])
        part = geo.transformed(geo.Part(v, t, n, uv), geo.rot_y(yaw), p - np.array([0, h * 0.35, 0]))
        geo.to_blender_mesh("Cloud", part, [mats[c["v"]]])


def place_plane(plane_obj, pos_rk, fwd_rk, bank_deg=-12.0, pitch_deg=-4.0):
    f = Vector((fwd_rk[0], -fwd_rk[2], 0)).normalized()
    yaw = math.atan2(-f.x, f.y)
    plane_obj.rotation_mode = "ZXY"
    plane_obj.rotation_euler = Euler((math.radians(pitch_deg), math.radians(bank_deg), yaw), "ZXY")
    plane_obj.location = rk_to_bl(pos_rk)


def render_view(course_id: str, ring_index: int, out_name: str, quick: bool, plane_kind: str = "akane",
                camera_override=None, size=None, out_dir: str | None = None, samples: int | None = None):
    """ゲームの追いかけカメラで 1 枚描く.

    camera_override(plane_pos, forward) → (カメラの位置, 注視点, レンズ) を渡すと, 別の角度から描く
    (アプリのアイコンや, 機体を選ぶ画面の絵).
    """
    data = json.load(open(os.path.join(COURSE_DIR, f"{course_id}.json"), encoding="utf-8"))
    ring = data["rings"][min(ring_index, len(data["rings"]) - 1)]
    f = np.array(ring["f"])
    plane_pos = np.array(ring["p"]) - f * 22.0 + np.array([0, 0.8, 0])
    data, terrain = build_scene(course_id, plane_pos[2])
    carpet_mat = common.make_pbr_material("CarpetPreview", base_tex=os.path.join(TEX_DIR, f"Carpet_{plane_kind}.png"),
                                          roughness=0.95)
    carpet = geo.to_blender_mesh("Carpet", build_carpet.carpet_part(phase=1.3), [carpet_mat])
    place_plane(carpet, plane_pos, f, bank_deg=-8.0, pitch_deg=-2.0)
    # 乗る人(アプリの CarpetRig と同じ: まん中より 12 cm 後ろ, 布の上 1.5 cm).
    rider = import_rider()
    if rider is not None:
        rider.parent = carpet
        rider.location = (0.0, -0.12, 0.015)

    up = np.array([0, 1.0, 0])
    cam_pos = plane_pos - f * CAM_BACK + up * CAM_UP
    look = plane_pos + f * LOOK_AHEAD + up * LOOK_UP
    lens = 18.0 / math.tan(math.radians(FOV_DEG / 2))
    if camera_override is not None:
        cam_pos, look, lens = camera_override(plane_pos, f)
    # 空のドームはカメラについていく(ゲームと同じ). ワールドの終わりの方でも空が切れない.
    if "Sky" in bpy.data.objects:
        bpy.data.objects["Sky"].location = rk_to_bl(cam_pos)
    add_clouds(data, cam_pos)

    w, h = size or ((960, 540) if quick else (1600, 900))
    common.setup_cycles(w, h, samples=samples or (10 if quick else 40))
    scene = bpy.context.scene
    scene.view_settings.exposure = -0.6
    cam = common.add_camera(tuple(rk_to_bl(cam_pos)), tuple(rk_to_bl(look)), lens=lens)
    cam.data.clip_end = 10000

    target_dir = out_dir or OUT_DIR
    os.makedirs(target_dir, exist_ok=True)
    beauty = os.path.join(target_dir, f"_{out_name}_beauty.png")
    common.render_to(beauty)

    # 奥行き: すべての材質を「距離 ÷ 10000 の明るさ」に置き換えてもう一度描く.
    plain = depth_material()
    for obj in scene.objects:
        if obj.type != "MESH":
            continue
        mats = obj.data.materials
        for i, m in enumerate(mats):
            if m is not None and m.name.startswith("Cloud"):
                img = [n for n in m.node_tree.nodes if n.type == "TEX_IMAGE"][0].image
                mats[i] = depth_material(img)
            else:
                mats[i] = plain
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.exposure = 0.0
    scene.render.image_settings.color_depth = "16"
    depth_path = os.path.join(target_dir, f"_{out_name}_depth.png")
    common.render_to(depth_path)

    apply_fog(beauty, depth_path, data, os.path.join(target_dir, f"{out_name}.png"))
    if "--keep" not in sys.argv:
        os.remove(beauty)
        os.remove(depth_path)


def apply_fog(beauty_path, depth_path, data, out_path):
    """ゲームの後処理と同じ式で霧をかける(Fog.metal の fogAmount と同じ)."""
    def load(p):
        img = bpy.data.images.load(p)
        w, h = img.size
        a = np.array(img.pixels[:]).reshape(h, w, 4)[::-1, :, :3]
        bpy.data.images.remove(img)
        return a
    color = load(beauty_path)
    depth = load(depth_path)[..., 0]
    # Blender は画像を読むとき自動で線形の明るさに直すので, そのまま距離にできる.
    dist = depth * 10000.0
    fog = data["fog"]
    amount = fog_amount(dist, fog["start"], fog["end"], max(2600.0, fog["end"] * 1.1) - 300.0)
    fc = np.array(fog["color"])
    out = color * (1 - amount[..., None]) + fc[None, None, :] * amount[..., None]
    common.write_png(out_path, out)


def fog_amount(dist, start, end, sky=2300.0):
    t = np.clip((dist - start) / (end - start), 0, 1)
    amount = 1 - np.exp(-t * t * 3.2)
    amount = amount / (1 - math.exp(-3.2))
    # 空のドームには霧をかけない.
    return np.where(dist > sky, 0.0, np.clip(amount, 0, 1) * FOG_MAX)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--") and not a.isdigit()]
    quick = "--quick" in sys.argv
    targets = [c.id for c in COURSES] if "--all" in sys.argv else args
    pattern_for = {"nightforest": "kogane", "icecanyon": "ruri", "snowhills": "akane", "coast": "ruri", "clouds": "kogane"}
    for cid in targets:
        views = [2] if quick else [2, 16, 30]
        if "--view" in sys.argv:
            views = [int(sys.argv[sys.argv.index("--view") + 1])]
        for vi in views:
            render_view(cid, vi, f"{cid}_{vi:02d}", quick, pattern_for.get(cid, "akane"))
            print("rendered", cid, vi)


if __name__ == "__main__":
    main()
