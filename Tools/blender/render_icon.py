"""アプリのアイコン: 空のグラデーションと雲の上に, 水色の折り紙のグライダー.

アイコンは小さく表示されるので, 景色を入れずに紙飛行機だけを大きく描く.
紙飛行機は背景を透明にして描き, 空と雲(Cloud_*.png)の上に重ねる.

使い方: python Tools/blender/render_icon.py
"""

from __future__ import annotations

import math
import os
import sys

import bpy
import numpy as np
from mathutils import Euler

sys.path.insert(0, os.path.dirname(__file__))
import build_carpet  # noqa: E402
import geo  # noqa: E402
import common  # noqa: E402

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(REPO, "PaperPlane", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")
TEX = os.path.join(REPO, "PaperPlane", "Resources", "Textures")
SIZE = 1024


def load_rgba(path):
    img = bpy.data.images.load(path)
    w, h = img.size
    a = np.array(img.pixels[:]).reshape(h, w, 4)[::-1]
    bpy.data.images.remove(img)
    return a


def main():
    common.reset_scene()
    mat = common.make_pbr_material("C", base_tex=os.path.join(build_carpet.TEX_DIR, "Carpet_akane.png"), roughness=0.95)
    plane = geo.to_blender_mesh("Carpet", build_carpet.carpet_part(phase=1.1), [mat])
    plane.rotation_mode = "ZXY"
    plane.rotation_euler = Euler((math.radians(8), math.radians(-16), math.radians(-38)), "ZXY")
    common.setup_cycles(SIZE, SIZE, samples=96)
    scene = bpy.context.scene
    scene.render.film_transparent = True
    scene.view_settings.exposure = -0.95
    common.sky_world(sun_elevation_deg=50, sun_rotation_deg=-40)
    common.add_camera((0.5, -2.6, 1.7), (0.0, 0.0, -0.05), lens=40)
    path = os.path.join(REPO, "Tools", "blender", "build", "icon_plane.png")
    scene.render.image_settings.color_mode = "RGBA"
    common.render_to(path)

    # 空: 上は濃い青, 下は明るい水色.
    y = np.linspace(0, 1, SIZE)[:, None, None]
    top = np.array([0.24, 0.55, 0.94])
    bottom = np.array([0.80, 0.92, 1.0])
    sky = np.broadcast_to(top * (1 - y) + bottom * y, (SIZE, SIZE, 3)).copy()
    # 雲を 3 つ.
    for name, (cx, cy, w) in (("Cloud_0", (0.22, 0.78, 0.62)), ("Cloud_2", (0.82, 0.86, 0.55)), ("Cloud_1", (0.75, 0.2, 0.36))):
        c = load_rgba(os.path.join(TEX, f"{name}.png"))
        cw = int(SIZE * w)
        ch = int(cw * c.shape[0] / c.shape[1])
        ys = (np.arange(ch) * c.shape[0] / ch).astype(int)
        xs = (np.arange(cw) * c.shape[1] / cw).astype(int)
        cs = c[ys][:, xs]
        x0, y0 = int(SIZE * cx - cw / 2), int(SIZE * cy - ch / 2)
        for yy in range(ch):
            ty = y0 + yy
            if not 0 <= ty < SIZE:
                continue
            xa, xb = max(x0, 0), min(x0 + cw, SIZE)
            seg = cs[yy, xa - x0:xb - x0]
            a = seg[:, 3:4] * 0.95
            sky[ty, xa:xb] = sky[ty, xa:xb] * (1 - a) + seg[:, :3] * a
    p = load_rgba(path)
    a = p[..., 3:4]
    out = sky * (1 - a) + p[..., :3] * a
    common.write_png(OUT, out)
    print("icon", OUT)


if __name__ == "__main__":
    main()
