"""キャラクターの .blend から, じゅうたんに乗る人のモデル(Resources/Models/Rider.usdz)を書き出す.

約束(docs/CHARACTER.md):
- 1 = 1 m. 高さ HEIGHT m くらい(じゅうたんは 長さ 1.9 m・はば 1.25 m).
- 原点は足もと(いちばん下)のまん中. 顔はゲームの前(-Z).
- 三角形は 2 万個くらいまで(iPad で軽く動くように).

使い方:
    blender --background --python Tools/blender/export_rider.py -- /path/to/oil_magnate.blend
(元の .blend は「顔が Blender の -Y を向いた, 立った人」として作ってあるもの. create_oil_king.py が作る.)

ワールドのゴールのそばにも, 同じモデルを大きくして立たせる(build_courses.py の oil_magnate).
"""

from __future__ import annotations

import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

HEIGHT = 0.8
MAX_TRIS = 20000
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(ROOT, "PaperPlane", "Resources", "Models", "Rider.usdz")


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if not args:
        raise SystemExit("usage: blender --background --python export_rider.py -- character.blend")
    bpy.ops.wm.open_mainfile(filepath=os.path.abspath(args[0]))
    for o in list(bpy.data.objects):
        if o.type not in ("MESH", "CURVE") or o.name == "Ground":
            bpy.data.objects.remove(o, do_unlink=True)
    char = list(bpy.data.objects)
    bpy.ops.object.select_all(action="DESELECT")
    for o in char:
        o.select_set(True)
    bpy.context.view_layer.objects.active = char[0]
    # 曲線と修飾子(なめらか)を確定して, 1 つのメッシュにまとめる.
    bpy.ops.object.convert(target="MESH")
    bpy.ops.object.join()
    body = bpy.context.view_layer.objects.active
    body.name = "Rider"

    # 顔を +Y へ(書き出しで「前方 -Z」にすると, ゲームの -Z を向く). 高さを HEIGHT に, 足もとを原点に.
    me = body.data
    me.transform(body.matrix_world)
    body.matrix_world = Matrix.Identity(4)
    me.transform(Matrix.Rotation(math.pi, 4, "Z"))
    zs = [v.co.z for v in me.vertices]
    xs = [v.co.x for v in me.vertices]
    ys = [v.co.y for v in me.vertices]
    k = HEIGHT / (max(zs) - min(zs))
    center = Vector(((max(xs) + min(xs)) / 2, (max(ys) + min(ys)) / 2, min(zs)))
    me.transform(Matrix.Scale(k, 4) @ Matrix.Translation(-center))
    me.update()

    # 三角形を減らす(形はほとんど変わらない).
    tris = sum(len(p.vertices) - 2 for p in me.polygons)
    if tris > MAX_TRIS:
        dec = body.modifiers.new("Lighter", "DECIMATE")
        dec.ratio = MAX_TRIS / tris * 0.95
        bpy.ops.object.modifier_apply(modifier=dec.name)
    tris = sum(len(p.vertices) - 2 for p in body.data.polygons)

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    bpy.ops.wm.usd_export(filepath=OUT, selected_objects_only=True, export_animation=False, export_uvmaps=True,
                          export_normals=True, export_materials=True, generate_preview_surface=True,
                          convert_orientation=True, export_global_forward_selection="NEGATIVE_Z",
                          export_global_up_selection="Y", evaluation_mode="RENDER", triangulate_meshes=True,
                          export_lights=False, export_cameras=False, root_prim_path="/Rider", meters_per_unit=1.0)
    print(f"Saved: {OUT}  ({tris} triangles, height {HEIGHT} m)")


main()
