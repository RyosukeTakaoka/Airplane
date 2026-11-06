"""アプリの中で使う絵(アイコン・コースの絵・機体の絵)を描いて, アセットカタログに入れる.

使い方:
    python Tools/blender/render_assets.py            # すべて
    python Tools/blender/render_assets.py --icon     # アイコンだけ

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

COURSE_VIEWS = {"countryside": ("glider", 2), "coast": ("dart", 3), "valley": ("stunt", 2),
                "sunset": ("glider", 4), "clouds": ("dart", 2)}
PLANE_VIEWS = {"dart": ("countryside", 6), "glider": ("sunset", 4), "stunt": ("valley", 2)}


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
        for kind, (cid, ring) in PLANE_VIEWS.items():
            if pick and f"plane_{kind}" not in pick:
                continue
            preview_course.render_view(cid, ring, f"plane_{kind}", False, kind, camera_override=plane_camera,
                                       size=(600, 400), out_dir=WORK, samples=48)
            imageset(f"Plane_{kind}", f"Plane_{kind}.jpg", load_rgb(os.path.join(WORK, f"plane_{kind}.png")))
            print("plane image", kind)
    preview_course.render_view("countryside", 2, "icon", False, "glider", camera_override=icon_camera,
                               size=(1024, 1024), out_dir=WORK, samples=64)
    icon = load_rgb(os.path.join(WORK, "icon.png"))
    folder = os.path.join(ASSETS, "AppIcon.appiconset")
    os.makedirs(folder, exist_ok=True)
    common.write_png(os.path.join(folder, "AppIcon.png"), icon)
    with open(os.path.join(folder, "Contents.json"), "w") as f:
        json.dump({"images": [{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios",
                               "size": "1024x1024"}], "info": {"author": "xcode", "version": 1}}, f, indent=2)
    print("icon")


if __name__ == "__main__":
    main()
