"""空(360° 画像)・雲のビルボード・エフェクト用の画像を作る.

使い方:
    python Tools/blender/build_sky.py

できるもの(PaperPlane/Resources/Textures/):
- Sky_<コース>.png     360° の空(正距円筒図法). 背景のドームと環境光の両方に使う.
- Cloud_0〜3.png       ふわっとした積雲. 3D 空間にビルボード(常にカメラを向く板)で置く.
- FX_Star.png ほか     リングを通ったときの星, 風の筋, 水面の揺らぎ.

## 空の画像の向き(ゲーム側と必ず合わせる約束)
画像の横(u)は方位角. u = 0.5 が正面(-Z), u = 0.75 が右(+X).
画像の縦(v, 上が 0)は高度. v = 0 が真上, v = 0.5 が地平線.
"""

from __future__ import annotations

import math
import os
import sys

import bpy  # noqa: F401  (bpy を読むと numpy なども Blender と同じものになる)
import numpy as np

sys.path.insert(0, os.path.dirname(__file__))
import common  # noqa: E402
from course_defs import COURSES, CourseDef  # noqa: E402

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
TEX_OUT = os.path.join(REPO, "PaperPlane", "Resources", "Textures")


def lin(c):
    return common.srgb_to_linear(np.array(c, dtype=float))


def to_srgb(c):
    c = np.clip(c, 0, None)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


tile_noise = common.tile_noise
sample_wrap = common.sample_wrap


def sun_vector(course: CourseDef) -> np.ndarray:
    az = math.radians(course.sun_azimuth)
    el = math.radians(course.sun_elevation)
    return np.array([math.sin(az) * math.cos(el), math.sin(el), -math.cos(az) * math.cos(el)])


def build_sky(course: CourseDef, width: int = 2048, height: int = 1024) -> np.ndarray:
    pal = course.sky
    v = (np.arange(height) + 0.5) / height
    u = (np.arange(width) + 0.5) / width
    el = (0.5 - v)[:, None] * math.pi           # 高度(ラジアン)
    az = (u - 0.5)[None, :] * 2 * math.pi       # 方位角
    dx = np.sin(az) * np.cos(el)
    dy = np.sin(el) * np.ones_like(az)
    dz = -np.cos(az) * np.cos(el)
    sun = sun_vector(course)
    cos_sun = np.clip(dx * sun[0] + dy * sun[1] + dz * sun[2], -1, 1)

    zen, hor = lin(pal.zenith), lin(pal.horizon)
    t = np.clip(dy, 0, 1) ** 0.55
    if pal.mid is not None:
        mid = lin(pal.mid)
        t2 = np.clip(dy, 0, 1)
        low = hor[None, None, :] * (1 - smooth(t2 / 0.18))[..., None] + mid[None, None, :] * smooth(t2 / 0.18)[..., None]
        col = low * (1 - smooth((t2 - 0.12) / 0.6))[..., None] + zen[None, None, :] * smooth((t2 - 0.12) / 0.6)[..., None]
    else:
        col = hor[None, None, :] * (1 - t[..., None]) + zen[None, None, :] * t[..., None]

    # 地平線のもや: 地平線ちかくほど白っぽく明るい.
    haze = np.exp(-np.abs(dy) * 9.0)[..., None]
    col = col * (1 - haze * 0.35) + lin(course.fog_color)[None, None, :] * haze * 0.35

    # 太陽のまわりの光(大気の散乱). 低い太陽ほど地平線全体が色づく.
    glow = lin(pal.glow)[None, None, :]
    g = (np.power(np.clip(cos_sun, 0, 1), 6) * 0.35 + np.power(np.clip(cos_sun, 0, 1), 60) * 0.8)
    low_sun = 1.0 + max(0.0, 1.0 - course.sun_elevation / 20.0) * 1.5
    col = col + glow * (g * low_sun)[..., None] * 0.6

    # 雲: 高さ 1 の「空の天井」に模様を置き, 視線がそこに当たる点で読む(遠近感が出る).
    # 地平線に近い(遠い)ところほど模様が細かく詰まってちらつくので,
    # 遠さに応じて「ぼかし版」の模様へ切り替える.
    sharp = (tile_noise(1024, 2.0, course.seed) * 0.82
             + tile_noise(1024, 1.45, course.seed + 1) * 0.18)
    soft = (tile_noise(1024, 2.0, course.seed, cutoff=0.02) * 0.82
            + tile_noise(1024, 1.45, course.seed + 1, cutoff=0.02) * 0.18)
    softer = (tile_noise(1024, 2.0, course.seed, cutoff=0.006) * 0.82
              + tile_noise(1024, 1.45, course.seed + 1, cutoff=0.006) * 0.18)
    up = np.clip(dy, 0.02, 1)
    reach = 1.0 / up                                  # 雲までの距離(真上 = 1)
    px = dx * reach * 0.09
    pz = dz * reach * 0.09
    w_soft = common.smoothstep(2.0, 6.0, reach)
    w_softer = common.smoothstep(6.0, 18.0, reach)

    def cloud_noise(x, z):
        a_ = sample_wrap(sharp, x, z)
        b_ = sample_wrap(soft, x, z)
        c_ = sample_wrap(softer, x, z)
        return a_ * (1 - w_soft) + (b_ * (1 - w_softer) + c_ * w_softer) * w_soft

    n = cloud_noise(px, pz)
    n = (n - n.min()) / (n.max() - n.min())
    dens = common.smoothstep(pal.cloud_cover, pal.cloud_cover + 0.22, n)
    # 太陽の方へ少しずらした場所の濃さと比べ, 濃くなるなら影になる(簡単な雲の陰影).
    sx, sz = sun[0] * 0.01, sun[2] * 0.01
    n2 = cloud_noise(px + sx, pz + sz)
    n2 = (n2 - n2.min()) / (n2.max() - n2.min())
    shade = np.clip(0.6 + (n - n2) * 7.0 - dens * 0.15, 0, 1)
    lit = lin(pal.cloud_lit)[None, None, :]
    shd = lin(pal.cloud_shadow)[None, None, :]
    ccol = shd * (1 - shade[..., None]) + lit * shade[..., None]
    # 太陽に近い雲は縁が光る.
    ccol = ccol + glow * (np.power(np.clip(cos_sun, 0, 1), 18) * 0.9)[..., None]
    dist_fade = np.exp(-(reach - 1.0) * 0.05)          # 遠くの雲はもやに溶ける
    alpha = (dens * dist_fade * (dy > 0))[..., None] * 0.95
    if pal.night:
        col = col + night_stars(course, width, height, dx, dy, dz)
    col = col * (1 - alpha) + ccol * alpha

    # 太陽そのもの(夜は月).
    if pal.night:
        disk = common.smoothstep(math.cos(math.radians(2.3)), math.cos(math.radians(2.0)), cos_sun)
        craters = sample_wrap(tile_noise(256, 1.6, course.seed + 50), u[None, :] * 40.0, v[:, None] * 20.0)
        moon = lin((0.96, 0.97, 1.0)) * 2.4
        col = col * (1 - disk[..., None]) + moon[None, None, :] * (0.8 + craters[..., None] * 0.25) * disk[..., None]
    else:
        disk = common.smoothstep(math.cos(math.radians(1.6)), math.cos(math.radians(1.1)), cos_sun)
        col = col + lin((1.0, 0.98, 0.92))[None, None, :] * disk[..., None] * 6.0

    # 地平線より下.
    below = lin(pal.below) if pal.below is not None else lin(course.fog_color)
    m = common.smoothstep(0.0, -0.06, dy)[..., None]
    if pal.below is not None:
        # 雲海: 下の「雲の床」に模様を投影して, もこもこした白い海にする.
        dn = np.clip(-dy, 0.01, 1)
        qx, qz = dx / dn * 0.2, dz / dn * 0.2
        sea = sample_wrap(soft, qx + 0.3, qz) * 0.6 + sample_wrap(sharp, qx * 4, qz * 4) * 0.4
        sea_col = (lin(course.palette["cloud_mid"])[None, None, :] * (1 - sea[..., None])
                   + lin(course.palette["cloud_top"])[None, None, :] * sea[..., None])
        far = np.exp(-dn * 6)[..., None]
        sea_col = sea_col * (1 - far) + hor[None, None, :] * far
        col = col * (1 - m) + sea_col * m
    else:
        col = col * (1 - m) + below[None, None, :] * m

    # 太陽は明るすぎると 8bit で白く飛ぶだけなので, なだらかに丸める.
    col = col / (1 + np.maximum(col - 1, 0) * 0.5)
    return to_srgb(col)


def night_stars(course: CourseDef, width: int, height: int, dx, dy, dz) -> np.ndarray:
    """星: 上半分にばらまいた点. 明るさと色を少しずつ変え, 地平線の近くは薄くする."""
    rng = np.random.default_rng(course.seed + 77)
    out = np.zeros((height, width, 3))
    n = 2600
    az = rng.random(n) * 2 * math.pi - math.pi
    el = np.arcsin(rng.random(n) ** 0.8)           # 上の方ほど少しまばら
    bright = rng.random(n) ** 3 * 2.2 + 0.25
    tint = np.where(rng.random(n) < 0.25, 0, 1)
    for a, e, b, t in zip(az, el, bright, tint):
        cx = (a / (2 * math.pi) + 0.5) * width
        cy = (0.5 - e / math.pi) * height
        x0, y0 = int(cx), int(cy)
        r = 2 if b > 1.2 else 1
        for yy in range(y0 - r, y0 + r + 1):
            for xx in range(x0 - r, x0 + r + 1):
                if 0 <= yy < height:
                    d2 = (xx + 0.5 - cx) ** 2 + (yy + 0.5 - cy) ** 2
                    k = math.exp(-d2 / (0.35 + 0.25 * r)) * b
                    c = (0.80, 0.86, 1.0) if t == 0 else (1.0, 0.97, 0.90)
                    out[yy, xx % width] += np.array(c) * k * 0.6
    fade = common.smoothstep(0.02, 0.25, dy)[..., None]
    return out * fade


def smooth(x):
    return common.smoothstep(0.0, 1.0, x)


# ---------------------------------------------------------------------------
# 雲のビルボード
# ---------------------------------------------------------------------------


def build_cloud_sprite(seed: int, w: int = 512, h: int = 320) -> np.ndarray:
    """ふわっとした積雲 1 つ. 下は平ら, 上はもこもこ. 透明部分にも雲の色を入れておく
    (縁の補間で黒いふちが出ないように)."""
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:h, 0:w].astype(float)
    base_y = h * 0.78
    dens = np.zeros((h, w))
    count = rng.integers(7, 11)
    for i in range(count):
        cx = w * (0.18 + 0.64 * (i + rng.random() * 0.8) / count)
        middle = 1 - abs(cx / w - 0.5) * 2
        r = h * (0.16 + 0.22 * middle + rng.random() * 0.08)
        cy = base_y - r * (0.55 + rng.random() * 0.35)
        d = np.hypot(xx - cx, (yy - cy) * 1.05) / r
        dens = np.maximum(dens, 1 - d)
    erosion = common.fbm(h, w, (3, 5), 5, seed + 7)
    dens = dens + (erosion - 0.5) * 0.35 * common.smoothstep(-0.3, 0.2, dens)
    # 画像の端には何も残さない(四隅のゴミ防止).
    edge = np.minimum(np.minimum(xx, w - 1 - xx) / (w * 0.08), np.minimum(yy, h - 1 - yy) / (h * 0.08))
    dens *= np.clip(edge, 0, 1)
    dens *= common.smoothstep(base_y + h * 0.06, base_y - h * 0.04, yy)  # 平らな底
    alpha = common.smoothstep(0.02, 0.32, dens)

    # 陰影: 上から光が当たり, 下ほど青みがかった影.
    vert = np.clip((yy - (base_y - h * 0.6)) / (h * 0.6), 0, 1)
    detail = common.fbm(h, w, (6, 10), 4, seed + 9)
    light = np.clip(1.05 - vert * 0.75 + (detail - 0.5) * 0.25 + dens * 0.2, 0, 1)
    lit = np.array((0.97, 0.97, 0.98))
    shd = np.array((0.64, 0.70, 0.84))
    col = shd[None, None, :] * (1 - light[..., None]) + lit[None, None, :] * light[..., None]
    return np.concatenate([col, alpha[..., None]], axis=-1)


# ---------------------------------------------------------------------------
# エフェクト用の小さな画像
# ---------------------------------------------------------------------------


def star_sprite(size: int = 128) -> np.ndarray:
    yy, xx = np.mgrid[0:size, 0:size].astype(float)
    x = (xx - size / 2) / (size / 2)
    y = (yy - size / 2) / (size / 2)
    ang = np.arctan2(y, x)
    r = np.hypot(x, y)
    star_r = 0.42 + 0.48 * np.power(np.abs(np.cos(ang * 2.5)), 6)
    a = common.smoothstep(star_r + 0.04, star_r - 0.04, r)
    glow = np.exp(-r * r * 6) * 0.35
    alpha = np.clip(a + glow, 0, 1)
    col = np.ones((size, size, 3))
    return np.concatenate([col, alpha[..., None]], axis=-1)


def soft_dot(size: int = 64) -> np.ndarray:
    yy, xx = np.mgrid[0:size, 0:size].astype(float)
    r = np.hypot(xx - size / 2, yy - size / 2) / (size / 2)
    alpha = np.clip(np.exp(-r * r * 4.0) * (1 - r), 0, 1)
    return np.concatenate([np.ones((size, size, 3)), alpha[..., None]], axis=-1)


def streak(w: int = 16, h: int = 256) -> np.ndarray:
    """風の筋. 細長く, 両端が透明になる."""
    yy, xx = np.mgrid[0:h, 0:w].astype(float)
    across = 1 - np.abs((xx + 0.5) / w * 2 - 1)
    along = np.sin(np.clip((yy + 0.5) / h, 0, 1) * math.pi) ** 1.5
    alpha = np.power(across, 1.5) * along
    return np.concatenate([np.ones((h, w, 3)), alpha[..., None]], axis=-1)


def water_normal(size: int = 512) -> np.ndarray:
    """水面のさざ波. ループするので, ゲーム側でずらし続けると流れて見える."""
    hgt = tile_noise(size, 1.6, 99) * 0.7 + tile_noise(size, 1.1, 98) * 0.3
    return common.normal_map_from_height(hgt, 6.0)


def main() -> None:
    os.makedirs(TEX_OUT, exist_ok=True)
    for course in COURSES:
        common.write_png(os.path.join(TEX_OUT, f"Sky_{course.id}.png"), build_sky(course))
        print("sky", course.id)
    for i in range(4):
        common.write_png(os.path.join(TEX_OUT, f"Cloud_{i}.png"), build_cloud_sprite(100 + i))
    common.write_png(os.path.join(TEX_OUT, "FX_Star.png"), star_sprite())
    common.write_png(os.path.join(TEX_OUT, "FX_Soft.png"), soft_dot())
    common.write_png(os.path.join(TEX_OUT, "FX_Streak.png"), streak())
    common.write_png(os.path.join(TEX_OUT, "Water_Normal.png"), water_normal())


if __name__ == "__main__":
    main()
