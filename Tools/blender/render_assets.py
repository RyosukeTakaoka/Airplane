"""アプリの中で使う絵(コースの絵・機体の絵)を描いて, アセットカタログに入れる.

使い方:
    python Tools/blender/render_assets.py            # すべて
    python Tools/blender/render_assets.py --only=course_coast,plane_dart   # 選んだものだけ

コースの絵は「ゲームの追いかけカメラ」と同じ構図, 機体の絵は斜め前から.
"""

from __future__ import annotations

import json
import os
import sys

import bpy
import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import common  # noqa: E402
import preview_course  # noqa: E402

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ASSETS = os.path.join(REPO, "PaperPlane", "Assets.xcassets")
WORK = os.path.join(REPO, "Tools", "blender", "build", "asset_renders")

# (じゅうたんの柄, 何番目のリングの手前から描くか)
COURSE_VIEWS = {"countryside": ("akane", 2), "sunset": ("akane", 4), "jungle": ("akane", 6),
                "nightforest": ("kogane", 5), "coast": ("ruri", 3), "savanna": ("akane", 18),
                "snowhills": ("akane", 4), "stonemeadow": ("ruri", 20), "valley": ("akane", 2),
                "icecanyon": ("ruri", 14), "clouds": ("kogane", 2)}


def load_rgb(path):
    img = bpy.data.images.load(path)
    w, h = img.size
    a = np.array(img.pixels[:]).reshape(h, w, 4)[::-1, :, :3]
    bpy.data.images.remove(img)
    return a


def save_jpeg(path, rgb, quality=86):
    from build_courses import save_jpeg as _save
    _save(path, rgb, quality)


def imageset(name: str, filename: str, rgb: np.ndarray, png: bool = False):
    folder = os.path.join(ASSETS, f"{name}.imageset")
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, filename)
    if png:
        common.write_png(path, rgb)
    else:
        save_jpeg(path, rgb)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"images": [{"filename": filename, "idiom": "universal"}],
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)


def plane_camera(plane_pos, f):
    """斜め前・少し上から, 機体を大きく."""
    right = np.array([-f[2], 0.0, f[0]])
    cam = plane_pos + f * 2.1 - right * 1.4 + np.array([0, 0.75, 0])
    look = plane_pos + f * 0.1
    return cam, look, 32.0


def icon_camera(plane_pos, f):
    right = np.array([-f[2], 0.0, f[0]])
    cam = plane_pos + f * 1.7 - right * 0.9 + np.array([0, 1.05, 0])
    look = plane_pos - f * 0.1
    return cam, look, 30.0


def render_carpet_card(pattern: str):
    """じゅうたん 1 枚を, 斜め上から. 背景はすきとおらせる."""
    import math as _m
    import build_carpet
    import geo
    common.reset_scene()
    common.setup_cycles(720, 420, samples=40)
    bpy.context.scene.render.film_transparent = True
    common.sky_world(sun_elevation_deg=45, sun_rotation_deg=210, strength=0.35, sun_energy=3.0)
    mat = common.make_pbr_material("C", base_tex=os.path.join(build_carpet.TEX_DIR, f"Carpet_{pattern}.png"), roughness=0.95)
    o = geo.to_blender_mesh("Carpet", build_carpet.carpet_part(phase=0.9), [mat])
    o.rotation_euler = (0, 0, _m.radians(-60))
    common.add_camera((1.9, -1.6, 1.55), (0.0, 0.0, 0.0), lens=42)
    out = os.path.join(WORK, f"carpet_{pattern}.png")
    common.render_to(out)
    img = bpy.data.images.load(out)
    w, h = img.size
    rgba = np.array(img.pixels[:]).reshape(h, w, 4)[::-1].copy()
    bpy.data.images.remove(img)
    # Blender は読みこんだ画像を線形の明るさにするので, sRGB へ戻す.
    from build_courses import to_srgb
    rgba[..., :3] = to_srgb(rgba[..., :3])
    folder = os.path.join(ASSETS, f"CarpetCard_{pattern}.imageset")
    os.makedirs(folder, exist_ok=True)
    common.write_png(os.path.join(folder, f"CarpetCard_{pattern}.png"), rgba)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"images": [{"filename": f"CarpetCard_{pattern}.png", "idiom": "universal"}],
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)
    print("carpet card", pattern)


def main():
    only_icon = "--icon" in sys.argv
    # --only=course_coast,plane_dart のように, 描き直すものだけを選べる.
    pick = next((a.split("=", 1)[1].split(",") for a in sys.argv if a.startswith("--only=")), None)
    os.makedirs(WORK, exist_ok=True)
    if not only_icon:
        for cid, (plane, ring) in COURSE_VIEWS.items():
            if pick and f"course_{cid}" not in pick:
                continue
            preview_course.render_view(cid, ring, f"course_{cid}", False, plane, size=(1280, 720),
                                       out_dir=WORK, samples=40)
            imageset(f"Course_{cid}", f"Course_{cid}.jpg", load_rgb(os.path.join(WORK, f"course_{cid}.png")))
            print("course image", cid)
        # 最後のステージ(ソアリンの映像): 雲の上の, ワープの輪のそばから.
        if not pick or "course_soarin" in pick:
            import json as _json
            d = _json.load(open(os.path.join(preview_course.REPO, "PaperPlane", "Resources", "Courses", "clouds.json")))
            preview_course.render_view("clouds", len(d["rings"]) - 1, "course_soarin", False, "kogane", size=(1280, 720),
                                       out_dir=WORK, samples=40)
            imageset("Course_soarin", "Course_soarin.jpg", load_rgb(os.path.join(WORK, "course_soarin.png")))
        # じゅうたんの絵(柄をえらぶところ・タイトル). 背景はすきとおった PNG.
        for p in ("akane", "ruri", "kogane"):
            if pick and f"carpet_{p}" not in pick:
                continue
            render_carpet_card(p)
    # アイコンは render_icon.py で作る(景色を入れない, すっきりした絵).


if __name__ == "__main__":
    main()
