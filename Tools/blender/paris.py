"""ワールド 8「パリ」の配置: シャンゼリゼ通りのような大通り・石の建物の並び・凱旋門・気球・エッフェル塔.

terrain.py(平らな地面と色)・build_courses.py(建物の小物)・layout.py(当たり判定の箱)が, この数字を使う.
大通りは, 飛ぶ道(Terrain.path_x)にそって曲がる. 道から 50 m より外に, 6 階建ての石の建物が並ぶ.
"""

from __future__ import annotations

import math

import numpy as np

import common

AVENUE = 50.0                 # 道の中心から, 建物の正面までの距離(m). 外回りの輪(20 m)より十分外
SIDEWALK = (24.0, 43.0)       # 歩道(並木)の範囲
HAUSS = dict(W=30.0, D=14.0, top=24.0)       # 石の建物 1 つの大きさ(props.py の haussmann と同じ)
ROW2 = 98.0                   # 2 列目の建物の中心(当たり判定なし. 街の奥行き)
EIFFEL_Z = -2780.0
EIFFEL_SIDE = 175.0           # 道の右, 何 m に立てるか
EIFFEL_H = 240.0


def _frame(terrain, z):
    px = float(terrain.path_x(np.array([z]))[0])
    dx = (float(terrain.path_x(np.array([z - 1.0]))[0]) - float(terrain.path_x(np.array([z + 1.0]))[0])) / 2
    f = np.array([dx, -1.0])
    f /= np.linalg.norm(f)
    r = np.array([-f[1], f[0]])            # 右(x, z)
    return px, f, r


def buildings(terrain, length: float, rng) -> list[dict]:
    """大通りの両がわの石の建物(1 列目は当たり判定あり, 2 列目は景色だけ)."""
    out = []
    step = HAUSS["W"] + 3.0
    k = 0
    for z in np.arange(-55.0, -length + 30.0, -step):
        k += 1
        if k % 5 == 0:
            continue                        # ときどき, 横の通り(すき間)
        px, f, r = _frame(terrain, float(z))
        for side in (-1, 1):
            for row, d in ((1, AVENUE + HAUSS["D"] / 2), (2, ROW2)):
                if row == 2 and rng.random() < 0.25:
                    continue
                cx = px + r[0] * d * side
                cz = float(z) + r[1] * d * side
                if row == 2 and math.hypot(cx - eiffel(terrain)[0], cz - EIFFEL_Z) < 75.0:
                    continue
                # 正面(+z の向き)は大通りの方: 右がわは -r, 左がわは +r を向く.
                fx, fz = (-r[0], -r[1]) if side > 0 else (r[0], r[1])
                yaw = math.atan2(fx, fz)
                out.append(dict(x=float(cx), z=float(cz), yaw=float(yaw), row=row,
                                variant=int(rng.integers(0, 4)), sy=float(0.92 + rng.random() * 0.16)))
    return out


def boxes(blds) -> list[dict]:
    """1 列目の建物の当たり判定の箱."""
    out = []
    for b in blds:
        if b["row"] != 1:
            continue
        c, s = math.cos(b["yaw"]), math.sin(b["yaw"])
        out.append(dict(x=b["x"], z=b["z"], hw=HAUSS["W"] / 2, hd=HAUSS["D"] / 2, dir=(c, -s),
                        top=HAUSS["top"] * b["sy"]))
    return out


def eiffel(terrain) -> tuple[float, float]:
    px, f, r = _frame(terrain, EIFFEL_Z)
    return px + r[0] * EIFFEL_SIDE, EIFFEL_Z + r[1] * EIFFEL_SIDE


def in_building_zone(terrain, x, z):
    """建物や大通りの上(木や草を生やさない所)."""
    d = np.abs(np.asarray(x) - terrain.path_x(z))
    return ((d > AVENUE - 2.0) & (d < AVENUE + HAUSS["D"] + 3.0)) | ((d > ROW2 - 10.0) & (d < ROW2 + 10.0)) \
        | (d < SIDEWALK[0])


def paint_overlay(terrain, out, X, Z, n_fine, n_mid):
    """大通り(石だたみ)・歩道・建物の下・街の地面を, 地面の色にかさねる."""
    ln = lambda c: common.srgb_to_linear(np.array(c, float))[None, None, :]  # noqa: E731
    d = np.abs(X - terrain.path_x(Z))
    city = (d > SIDEWALK[1])[..., None].astype(float)
    out = out * (1 - city) + ln((0.62, 0.62, 0.60)) * (0.9 + n_fine[..., None] * 0.16) * city
    walk = ((d > SIDEWALK[0]) & (d <= SIDEWALK[1]))[..., None].astype(float)
    out = out * (1 - walk) + ln((0.82, 0.78, 0.68)) * (0.93 + n_fine[..., None] * 0.1) * walk
    road = (d <= SIDEWALK[0])[..., None].astype(float)
    cobble = ln((0.56, 0.54, 0.52)) * (0.88 + n_fine[..., None] * 0.22)
    out = out * (1 - road) + cobble * road
    # 車線の白い線(点線).
    dash = ((np.abs(d - 7.0) < 0.18) | (np.abs(d - 15.0) < 0.18)) & (((Z / 6.0) % 2) < 1.0)
    out = np.where(dash[..., None], ln((0.92, 0.92, 0.90)), out)
    # エッフェル塔の下の広場(シャン・ド・マルス): 芝生.
    ex, ez = eiffel(terrain)
    park = (np.abs(X - ex) < 70.0) & (np.abs(Z - ez) < 160.0)
    out = np.where(park[..., None], ln((0.42, 0.66, 0.28)) * (0.92 + n_mid[..., None] * 0.15), out)
    return out
