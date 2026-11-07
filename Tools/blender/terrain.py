"""コースの地形: 高さの関数と, 地面の色の塗り方.

ここにある関数は, 地形のメッシュ・地面の画像・ゲームの当たり判定用の
高さマップ・小物の置き場所の「すべての元」になる. 同じ関数から作るので,
見た目と当たり判定がずれない.

座標はゲームと同じ(X 右, Y 上, 前が -Z). 紙飛行機は z = 0 から -Z へ飛ぶ.
"""

from __future__ import annotations

import math

import bpy  # noqa: F401
import numpy as np

import campus
import common
import goldengate
import paris
from course_defs import CourseDef

INNER_HALF_WIDTH = 320.0   # 細かい地形の範囲(左右)
CELL = 3.2                 # 細かい地形の格子の間隔(m)
CHUNK_LENGTH = 256.0       # 1 区画の長さ(m)
FAR_HALF_WIDTH = 1500.0    # 遠景の地形の範囲(左右)
FAR_CELL = 20.0


def lin(c):
    return common.srgb_to_linear(np.array(c, dtype=float))


class Terrain:
    """1 コースぶんの地形. height(x, z) で地面と水面の高さを返す."""

    def __init__(self, course: CourseDef):
        self.c = course
        rng = np.random.default_rng(course.seed)
        self.phase = rng.random(4) * 2 * math.pi
        # ループするノイズを何枚か用意し, 世界の座標を割って読む.
        self.n_big = common.tile_noise(512, 2.1, course.seed + 100)
        self.n_mid = common.tile_noise(512, 1.7, course.seed + 101)
        self.n_fine = common.tile_noise(512, 1.3, course.seed + 102)
        self.stacks = []     # 海辺の岩の柱 (x, z, 半径, 高さ)
        self.towers = []     # 雲の塔 (x, z, 半径, 高さ)
        self.basins = []     # 湖のくぼみ (x, z, 半径, 深さ)
        z_end = -course.length
        if course.kind == "coast":
            # 海岸線から沖へ e メートルの位置に立てる. 飛ぶ道は e = 35 なので,
            # 陸寄り(e = 12〜22)と沖寄り(e = 50〜75)に交互に置くと, 柱のあいだを抜ける形になる.
            for k, z in enumerate(np.arange(-160, z_end, -135)):
                # (じゅうたんが速くなったので, 柱は飛ぶ道から 20 m 以上はなす.)
                # 柱の太さ(半径)のぶんも足して, 柱のふちが道から 22 m 以上はなれるようにする.
                r = 7 + rng.random() * 6
                gap = r + 4 + 22 + rng.random() * (6 if k % 2 == 0 else 16)
                zz = float(z) + rng.normal() * 20     # 先に前後の位置を決めて, その場所の道からはかる
                if course.features.get("landmark") == "goldengate" and abs(zz - goldengate.BRIDGE_Z) < goldengate.STACK_CLEAR:
                    continue                           # 橋のまわりには, 岩の柱を立てない
                x = float(self.path_x(np.array([zz]))[0]) + (-gap if k % 2 == 0 else gap)
                self.stacks.append((x, zz, r, 18 + rng.random() * 16))
        if course.kind == "lake":
            for z in (-620.0, -1330.0):
                x = float(self.path_x(np.array([z]))[0]) + rng.normal() * 30
                self.basins.append((x, z, 150 + rng.random() * 40, 9.0))
        if course.kind == "clouds":
            for k, z in enumerate(np.arange(-120, z_end - 300, -95)):
                side = -1 if k % 2 == 0 else 1
                off = 34 + rng.random() * 60
                x = float(self.path_x(np.array([z]))[0]) + off * side
                self.towers.append((x, float(z) + rng.normal() * 15, 12 + rng.random() * 6, 40 + rng.random() * 30))

    # ------------------------------------------------------------------
    # 道筋(川・海岸線・飛ぶ道の中心)
    # ------------------------------------------------------------------

    def path_x(self, z: np.ndarray) -> np.ndarray:
        """飛ぶ道(川)の中心の x. ゆるい S 字に曲がる."""
        if self.c.kind == "campus":
            return campus.path_x(z)
        p = self.phase
        amp = 40.0 if self.c.kind != "clouds" else 44.0
        x = (amp * np.sin(z / 820.0 * 2 * math.pi + p[0])
             + 16.0 * np.sin(z / 390.0 * 2 * math.pi + p[1]))
        # スタート地点では 0 になるように引く.
        x0 = amp * math.sin(p[0]) + 16.0 * math.sin(p[1])
        return x - x0

    # 川の形(川のあるコースごと): 川の半分の幅, 崖の高さ(基本, ゆれ), 崖の幅(基本, ゆれ), けわしさ, 台地の丘の高さ.
    RIVER_STYLE = {
        "river": dict(w=(8.5, 4.0), rim=(13.0, 9.0), wall=(10.0, 8.0), deep=False, hills=14.0),
        "valley": dict(w=(8.5, 4.0), rim=(70.0, 55.0), wall=(70.0, 40.0), deep=True, hills=50.0),
        "jungle": dict(w=(12.0, 4.0), rim=(13.0, 7.0), wall=(12.0, 8.0), deep=False, hills=16.0),
        "savanna": dict(w=(11.0, 5.0), rim=(4.5, 3.0), wall=(22.0, 12.0), deep=False, hills=8.0),
        "icecanyon": dict(w=(11.0, 3.0), rim=(28.0, 12.0), wall=(20.0, 10.0), deep=True, hills=18.0),
        "campus": dict(w=(8.0, 3.0), rim=(campus.PLATEAU, 3.0), wall=(11.0, 6.0), deep=False, hills=8.0),
    }
    # 下流へ下がる割合(1 m 進むと何 m 下がるか).
    SLOPE = {"river": 0.028, "valley": 0.034, "jungle": 0.022, "savanna": 0.012, "icecanyon": 0.026, "campus": 0.010}

    def base_level(self, z: np.ndarray) -> np.ndarray:
        """川の水面の高さ(下流ほど低い). 海と湖では 0 のまま."""
        z = np.asarray(z, float)
        if self.c.kind in self.SLOPE:
            return self.SLOPE[self.c.kind] * np.minimum(z, 0)
        return np.zeros_like(z)

    def has_water(self) -> bool:
        return self.c.kind not in ("clouds", "forest", "hills", "meadow")

    def ref_level(self, z) -> np.ndarray:
        """飛ぶ高さの基準: 水のあるコースは水面, 無いコースは道の上の地面."""
        z = np.asarray(z, float)
        if self.c.kind == "campus":
            # キャンパスの台地の上は地面, 谷になってからは水面.
            h, _ = self.height(self.path_x(z), z)
            return np.maximum(self.base_level(z), h)
        if self.has_water() or self.c.kind == "clouds":
            return self.base_level(z)
        h, _ = self.height(self.path_x(z), z)
        return h

    def noise(self, which: np.ndarray, x, z, scale: float) -> np.ndarray:
        return common.sample_wrap(which, np.asarray(x) / scale, np.asarray(z) / scale)

    # ------------------------------------------------------------------
    # 高さ
    # ------------------------------------------------------------------

    def height(self, x, z):
        """(地面の高さ, 水面の高さ) を返す. 水が無いところの水面は -1000."""
        x = np.asarray(x, float)
        z = np.asarray(z, float)
        h, w = self._height_base(x, z)
        if self.c.features.get("landmark") == "matterhorn":
            h = np.maximum(h, self._matterhorn(x, z))
        if self.c.features.get("landmark") == "fuji":
            h = np.maximum(h, self._fuji(x, z))
        return h, w

    FUJI = (60.0, -4700.0, 1450.0, 1050.0)     # 中心 x, z, すその半径, 高さ

    def _fuji(self, x, z):
        """富士山: すそが広く, 上ほど急な, 左右対称の山. てっぺんは平らで, 少しくぼむ(火口)."""
        cx, cz, R, H = self.FUJI
        r = np.hypot(np.asarray(x, float) - cx, np.asarray(z, float) - cz)
        t = np.clip(1.0 - r / R, 0.0, 1.0)
        h = H * t ** 1.45
        h = np.minimum(h, H * 0.965) - np.where(r < R * 0.035, (1 - r / (R * 0.035)) * 18.0, 0.0)
        h = h + (self.noise(self.n_mid, x, z, 90.0) - 0.5) * 14.0 * np.sin(math.pi * t)
        return np.where(t > 0, h - 8.0, -1000.0)

    def _matterhorn(self, x, z):
        """マッターホルン: 4 つの稜線をもつ, とがった山. てっぺんは少し東(右)へ曲がる.
        谷のずっと先(ゴールの向こう)に立ち, スタートから見える."""
        cx, cz, R, H = 230.0, -4350.0, 640.0, 1600.0
        base = float(self.base_level(np.array([-3300.0]))[0]) - 20.0
        x = np.asarray(x, float)
        z = np.asarray(z, float)
        t = np.zeros(np.broadcast(x, z).shape)
        a = math.radians(24.0)
        for _ in range(3):
            # 上へ行くほど中心がずれる(てっぺんの「かぎ」).
            ox, oz = cx + 210.0 * t ** 2.5, cz + 70.0 * t ** 2.5
            u = (x - ox) * math.cos(a) - (z - oz) * math.sin(a)
            v = (x - ox) * math.sin(a) + (z - oz) * math.cos(a)
            r = (np.abs(u) ** 1.7 + np.abs(v * 1.1) ** 1.7) ** (1 / 1.7)     # 4 つのするどい稜線
            t = np.clip(1.0 - r / R, 0.0, 1.0)
        rough = (self.noise(self.n_mid, x, z, 140.0) - 0.5) * 60.0 * np.sin(math.pi * np.clip(t, 0, 1))
        h = base + H * t ** 1.05 + rough
        return np.where(t > 0, h, -1000.0)

    def _height_base(self, x, z):
        x = np.asarray(x, float)
        z = np.asarray(z, float)
        kind = self.c.kind
        if kind == "campus":
            return self._campus(x, z)
        if kind in self.RIVER_STYLE:
            return self._river(x, z, self.RIVER_STYLE[kind])
        if kind == "forest":
            return self._forest(x, z)
        if kind == "hills":
            return self._hills(x, z)
        if kind == "meadow":
            return self._meadow(x, z)
        if kind == "coast":
            return self._coast(x, z)
        if kind == "lake":
            return self._lake(x, z)
        return self._clouds(x, z)

    def _edge_mountains(self, x, z, height_range) -> np.ndarray:
        """遠くの左右に山を立てる(空との境目のシルエットになる)."""
        lo, hi = height_range
        a = np.abs(x - self.path_x(z))
        ridge = self.noise(self.n_big, x, z, 2200.0) * 0.7 + self.noise(self.n_mid, x, z, 700.0) * 0.3
        rise = np.clip((a - 520.0) / 700.0, 0, 1) ** 1.4
        return rise * (lo + (hi - lo) * ridge) * 1.6

    def _river(self, x, z, style: dict):
        deep = style["deep"]
        d = x - self.path_x(z)
        a = np.abs(d)
        side = np.sign(d)
        level = self.base_level(z)
        n1 = self.noise(self.n_mid, z * 0 + 7.0, z, 300.0)
        w_r = style["w"][0] + style["w"][1] * n1                # 川の半分の幅
        bank = 4.0 + 3.0 * self.noise(self.n_fine, x, z, 120.0)
        wall_wiggle = (self.noise(self.n_mid, side * 50 + 3, z, 90.0) - 0.5) * 10.0
        wall_start = w_r + bank + 2.0 + wall_wiggle
        rim = style["rim"][0] + style["rim"][1] * self.noise(self.n_big, x, z, 500.0 if deep else 380.0)
        wall_w = style["wall"][0] + style["wall"][1] * self.noise(self.n_mid, x, z, 260.0 if deep else 140.0)

        bed = -2.4 * (1 - np.clip(a / w_r, 0, 1) ** 2) - 0.25
        bank_h = 0.15 + np.clip((a - w_r) / bank, 0, 1) * 0.9
        t = np.clip((a - wall_start) / wall_w, 0, 1)
        if deep and self.c.features.get("landmark") == "grandcanyon":
            # グランドキャニオン: 高くて, 段々になった崖(地層ごとに, 平らな棚と急な崖がくり返す).
            rim = rim * 1.9
            sm = t * t * (3 - 2 * t)
            steps = sm * 6.0
            terrace = (np.floor(steps) + common.smoothstep(0.55, 1.0, steps - np.floor(steps))) / 6.0
            wall = 1.0 + (rim - 1.0) * np.minimum(terrace, sm * 1.15 + 0.02)
            wall += (self.noise(self.n_fine, x, z, 40.0) - 0.5) * 5.0 * np.sin(np.pi * t)
        elif deep:
            t = t ** 1.25
            wall = 1.0 + (rim - 1.0) * (t * t * (3 - 2 * t))
            # 岩のゴツゴツ.
            wall += (self.noise(self.n_fine, x, z, 40.0) - 0.5) * 9.0 * np.sin(np.pi * t)
        else:
            s = t * t * (3 - 2 * t)
            # 段々になった崖(地層). 少しだけ段をつける.
            steps = s + 0.025 * np.sin(s * math.pi * 6)
            wall = 1.0 + (rim - 1.0) * np.clip(steps, 0, 1)
        plateau_start = wall_start + wall_w
        hills = (self.noise(self.n_big, x, z, 520.0) - 0.4) * style["hills"]
        hills *= np.clip((a - plateau_start) / 90.0, 0, 1)
        prof = np.where(a < w_r, bed, np.where(a < wall_start, bank_h, wall + hills))
        h = level + prof + self._edge_mountains(x, z, self.c.backdrop["height"])
        water = level + 0.0
        return h, water

    def _campus(self, x, z):
        """関学: 平らな台地(キャンパスと住宅地) → 仁川の谷. 右の奥に甲山, 左の遠くに六甲の山なみ."""
        style = self.RIVER_STYLE["campus"]
        h, water = self._river(x, z, style)
        edge = self._edge_mountains(x, z, self.c.backdrop["height"])
        h = h - edge                                   # 山なみは, あとで左右の高さを変えて足す
        level = self.base_level(z)
        d = x - self.path_x(z)
        a = np.abs(d)
        # 台地: キャンパスの中は真っ平ら. 外は少しだけ波うつ.
        roll = (self.noise(self.n_big, x, z, 420.0) - 0.45) * 5.0 * common.smoothstep(170.0, 320.0, a)
        flat = level + campus.PLATEAU + roll
        fill = campus.plateau_fill(z)
        h = fill * flat + (1 - fill) * h
        # 甲山(谷の中にははみ出さない).
        h = h + campus.kabuto(x, z) * common.smoothstep(28.0, 260.0, a)    # なだらかに(崖にならないように)
        # 六甲の山なみ: 左(-x)の遠くは高く, 右は低い(大阪の平野).
        h = h + edge * np.where(d < 0, 0.9, 0.3)
        return h, water

    def _path_wave(self, z, amp: float) -> np.ndarray:
        """道の高さのゆるい上り下り(水の無いコース)."""
        p = self.phase
        return amp * (np.sin(np.asarray(z) / 610.0 * 2 * math.pi + p[2]) * 0.65
                      + np.sin(np.asarray(z) / 230.0 * 2 * math.pi + p[3]) * 0.35)

    def _forest(self, x, z):
        """夜の森: 谷の底に土の道. 両がわはゆるい丘で, 森になる."""
        a = np.abs(x - self.path_x(z))
        floor = self._path_wave(z, 4.0)
        bumps = (self.noise(self.n_mid, x, z, 60.0) - 0.5) * 1.6
        rise = common.smoothstep(9.0, 110.0, a)
        hills = 6.0 + 22.0 * self.noise(self.n_big, x, z, 300.0)
        h = floor + rise * hills + bumps * common.smoothstep(6.0, 20.0, a)
        h = h + self._edge_mountains(x, z, self.c.backdrop["height"])
        return h, np.full_like(h, -1000.0)

    def _hills(self, x, z):
        """雪の丘: どこまでも続く, なだらかな雪の丘. 道は丘の間の低いところ."""
        a = np.abs(x - self.path_x(z))
        floor = self._path_wave(z, 6.0)
        big = (self.noise(self.n_big, x, z, 260.0) - 0.45) * 26.0
        mid = (self.noise(self.n_mid, x, z, 90.0) - 0.5) * 7.0
        corridor = 0.25 + 0.75 * common.smoothstep(10.0, 90.0, a)
        h = floor + np.maximum(big + mid, -3.0) * corridor + 2.0 * common.smoothstep(20.0, 140.0, a)
        h = h + self._edge_mountains(x, z, self.c.backdrop["height"])
        return h, np.full_like(h, -1000.0)

    def _meadow(self, x, z):
        """浮き石の草原: ゆるやかに波うつ緑の草原."""
        a = np.abs(x - self.path_x(z))
        floor = self._path_wave(z, 5.0)
        rolls = (self.noise(self.n_big, x, z, 340.0) - 0.4) * 18.0 + (self.noise(self.n_mid, x, z, 110.0) - 0.5) * 6.0
        if self.c.features.get("landmark") == "paris":
            # パリ: 平らな街(遠くだけ少し起伏).
            floor = floor * 0.3
            rolls = rolls * 0.08 * common.smoothstep(150.0, 400.0, a)
        h = floor + rolls * (0.3 + 0.7 * common.smoothstep(14.0, 120.0, a))
        h = h + self._edge_mountains(x, z, self.c.backdrop["height"])
        return h, np.full_like(h, -1000.0)

    def _coast(self, x, z):
        xc = self.path_x(z) - 35.0                              # 海岸線(陸は -x 側)
        e = x - xc
        cliff_top = 24.0 + 16.0 * self.noise(self.n_big, x, z, 420.0)
        sea = -1.0 - np.minimum(np.maximum(e, 0) * 0.09, 14.0)
        beach_w = 12.0 + 6.0 * self.noise(self.n_mid, x * 0 + 1, z, 160.0)
        beach = (-e / beach_w) * 1.3 - 0.4
        t = np.clip((-e - beach_w) / (9.0 + 6.0 * self.noise(self.n_mid, x, z, 90.0)), 0, 1)
        cliff = 0.9 + (cliff_top - 0.9) * (t * t * (3 - 2 * t))
        hills = (self.noise(self.n_big, x, z, 380.0) - 0.4) * 16.0 * np.clip((-e - beach_w - 20) / 80.0, 0, 1)
        h = np.where(e > 0, sea, np.where(-e < beach_w, beach, cliff + hills))
        h = h + (self.noise(self.n_fine, x, z, 30.0) - 0.5) * 0.6
        for sx, sz, r, sh in self.stacks:
            dist = np.hypot(x - sx, z - sz)
            wob = (self.noise(self.n_fine, x, z, 14.0) - 0.5) * 3.0
            pillar = sh * common.smoothstep(r + 3.0, r - 1.0, dist + wob) + (self.noise(self.n_fine, x, z, 8.0) - 0.5) * 1.5
            h = np.maximum(h, np.where(dist < r + 4, pillar - 1.0, -100))
        if self.c.features.get("landmark") == "goldengate":
            # 橋の右はしを受ける, 沖の岬.
            dz = np.asarray(z, float) - goldengate.BRIDGE_Z
            dx = x - (self.path_x(np.full_like(np.asarray(z, float), goldengate.BRIDGE_Z)) + goldengate.HEADLAND_X + 60.0)
            head = 46.0 * common.smoothstep(150.0, 60.0, np.hypot(dx * 0.8, dz * 0.6)) \
                + (self.noise(self.n_mid, x, z, 60.0) - 0.5) * 6.0
            h = np.maximum(h, np.where(head > 1.0, head, -100.0))
        land = np.clip(-e / 600.0, 0, 1)
        h = h + self._edge_mountains(x, z, self.c.backdrop["height"]) * land
        return h, np.zeros_like(h)

    def _lake(self, x, z):
        d = x - self.path_x(z)
        a = np.abs(d)
        hills = 3.0 + 15.0 * (self.noise(self.n_big, x, z, 360.0) - 0.3)
        hills += 4.0 * (self.noise(self.n_mid, x, z, 120.0) - 0.5)
        valley = common.smoothstep(14.0, 110.0, a)
        h = 1.2 + np.maximum(hills, 0.5) * valley
        stream = -1.3 * (1 - np.clip(a / 6.0, 0, 1) ** 2)
        h = np.where(a < 6.0, np.minimum(h, stream + 0.2), h)
        for bx, bz, r, depth in self.basins:
            dist = np.hypot((x - bx) * 0.85, z - bz)
            bowl = depth * (1 - common.smoothstep(r * 0.55, r, dist))
            h = h - bowl
        # スタートは小さな丘の上から投げる.
        # (丘の外では何もしない. 外まで 0 との max を取ると湖が埋まってしまう.)
        start = np.hypot(x, z - 10.0)
        hill = 12.0 * (1 - common.smoothstep(15.0, 70.0, start))
        h = np.where(hill > 0.01, np.maximum(h, hill), h)
        h = h + self._edge_mountains(x, z, self.c.backdrop["height"])
        return h, np.zeros_like(h)

    def _clouds(self, x, z):
        # もこもこした雲海の上面. 「|ノイズ - 0.5|」を反転させると丸いうねりになる.
        b1 = 1 - np.abs(self.noise(self.n_mid, x, z, 220.0) - 0.5) * 2
        b2 = 1 - np.abs(self.noise(self.n_mid, x + 700, z, 90.0) - 0.5) * 2
        h = -6.0 + 6.0 * b1 ** 2 + 2.0 * b2 ** 3 + 8.0 * (self.noise(self.n_big, x, z, 600.0) - 0.5)
        far = np.clip((np.abs(x - self.path_x(z)) - 500.0) / 900.0, 0, 1)
        h = h + far * 30.0 * self.noise(self.n_big, x, z, 1500.0)
        return h, np.full_like(h, -1000.0)

    def collision_height(self, x, z) -> np.ndarray:
        """ゲームの当たり判定に使う高さ(地面と水面の高い方. 雲の塔も含む)."""
        h, w = self.height(x, z)
        out = np.maximum(h, w)
        for tx, tz, r, th in self.towers:
            dist = np.hypot(np.asarray(x) - tx, np.asarray(z) - tz)
            out = np.where(dist < r * 0.85, np.maximum(out, th), out)
        return out

    def normals(self, x, z, eps: float = 1.0) -> np.ndarray:
        """地面の法線(高さの傾きから計算. 区画の継ぎ目でもずれない)."""
        hx1, _ = self.height(x + eps, z)
        hx0, _ = self.height(x - eps, z)
        hz1, _ = self.height(x, z + eps)
        hz0, _ = self.height(x, z - eps)
        dx = (hx1 - hx0) / (2 * eps)
        dz = (hz1 - hz0) / (2 * eps)
        n = np.stack([-dx, np.ones_like(dx), -dz], -1)
        return n / np.linalg.norm(n, axis=-1, keepdims=True)


# ---------------------------------------------------------------------------
# 地面の色
# ---------------------------------------------------------------------------


def paint(terrain: Terrain, X: np.ndarray, Z: np.ndarray, pixel_size: tuple[float, float],
          detail: bool = True) -> np.ndarray:
    """上から見た地面の色(線形の RGB)を塗る. X, Z は画素ごとの世界の座標.

    pixel_size は (縦 1 画素の z 方向の長さ, 横 1 画素の x 方向の長さ).
    """
    c = terrain.c
    pal = c.palette
    H, W = terrain.height(X, Z)
    gz, gx = np.gradient(H, pixel_size[0], pixel_size[1])
    slope = np.hypot(gx, gz)
    above_water = H - W

    def col(name):
        return lin(pal[name])[None, None, :]

    n_big = terrain.noise(terrain.n_big, X, Z, 90.0)
    n_mid = terrain.noise(terrain.n_mid, X, Z, 25.0)
    n_fine = terrain.noise(terrain.n_fine, X, Z, 6.0)

    if c.kind == "clouds":
        top = col("cloud_top")
        mid = col("cloud_mid")
        low = col("cloud_low")
        hn = np.clip((H + 8.0) / 14.0, 0, 1)[..., None]
        base = low * (1 - hn) + top * hn
        base = base * (0.94 + n_mid[..., None] * 0.1)
        base = base * (1 - np.clip(slope, 0, 1)[..., None] * 0.25) + mid * np.clip(slope, 0, 1)[..., None] * 0.1
        return base

    # 草: 2 色のまだら + 乾いた草のむら.
    mix = common.smoothstep(0.3, 0.7, n_big * 0.6 + n_mid * 0.4)[..., None]
    grass = col("grass_a") * (1 - mix) + col("grass_b") * mix
    dry = common.smoothstep(0.62, 0.78, terrain.noise(terrain.n_mid, X + 500, Z, 60.0))[..., None]
    grass = grass * (1 - dry * 0.6) + col("grass_dry") * dry * 0.6
    grass = grass * (0.92 + n_fine[..., None] * 0.14)

    # 岩: 急な斜面. 高さで縞(地層)を入れる.
    strata = 0.86 + 0.14 * np.sin(H * 1.7 + n_mid * 4.0)
    rock = (col("rock") * (1 - n_mid[..., None] * 0.5) + col("rock_dark") * n_mid[..., None] * 0.5)
    rock = rock * strata[..., None] * (0.9 + n_fine[..., None] * 0.2)
    rock_t = common.smoothstep(0.55, 1.05, slope + (n_fine - 0.5) * 0.3)[..., None]

    # 砂: 水ぎわの平らなところ.
    sand_t = (common.smoothstep(1.4, 0.4, above_water) * common.smoothstep(0.7, 0.3, slope))[..., None]
    if c.kind == "coast":
        sand_t = np.maximum(sand_t, (common.smoothstep(2.2, 1.0, H) * common.smoothstep(0.5, 0.2, slope))[..., None])
    sand = col("sand") * (0.92 + n_fine[..., None] * 0.16)

    out = grass * (1 - rock_t) + rock * rock_t
    out = out * (1 - sand_t) + sand * sand_t

    # 土の道(水の無いコース): 道の中心に沿って, ふちがまだらな細い道.
    if "path" in pal:
        a = np.abs(X - terrain.path_x(Z))
        edge = 5.5 + (n_mid - 0.5) * 3.0
        path_t = common.smoothstep(edge + 1.8, edge - 0.8, a)[..., None]
        path_col = col("path") * (0.88 + n_fine[..., None] * 0.2)
        out = out * (1 - path_t) + path_col * path_t

    # 雪: 高いところ(谷のコース).
    if "snow" in pal:
        snow_line = 60.0 + 25.0 * n_big
        rel = H - terrain.base_level(Z)
        snow_t = (common.smoothstep(snow_line, snow_line + 12.0, rel) * common.smoothstep(1.6, 0.9, slope))[..., None]
        out = out * (1 - snow_t) + col("snow") * snow_t

    # 水の底: 深いほど濃い色.
    depth = np.clip(-above_water / 4.0, 0, 1)[..., None]
    bed = col("bed_shallow") * (1 - depth) + col("bed_deep") * depth
    under = common.smoothstep(0.1, -0.25, above_water)[..., None]
    out = out * (1 - under) + bed * under

    if detail:
        # 草むらの小さな花.
        rng = np.random.default_rng(terrain.c.seed + int(abs(Z[0, 0])))
        flowers = pal.get("flowers", [])
        if flowers:
            field_mask = (rock_t[..., 0] < 0.2) & (sand_t[..., 0] < 0.2) & (under[..., 0] < 0.1)
            cluster = terrain.noise(terrain.n_mid, X + 900, Z, 40.0) > 0.62
            dots = (rng.random(X.shape) > 0.985) & field_mask & cluster
            choice = rng.integers(0, len(flowers), X.shape)
            for i, fc in enumerate(flowers):
                m = (dots & (choice == i))[..., None]
                out = np.where(m, lin(fc)[None, None, :], out)
        # くぼみ(崖の下など)を少し暗く: 高さのラプラシアン(へこみ具合)を使う.
        lap = (np.roll(H, 3, 0) + np.roll(H, -3, 0) + np.roll(H, 3, 1) + np.roll(H, -3, 1) - 4 * H)
        cavity = np.clip(lap * 0.06, 0, 0.35)[..., None]
        out = out * (1 - cavity)

    if c.kind == "campus":
        out = campus.paint_overlay(out, X, Z, H, col, n_fine, n_mid, detail)
    if c.features.get("landmark") == "paris":
        out = paris.paint_overlay(terrain, out, X, Z, n_fine, n_mid)
    if c.features.get("landmark") == "fuji":
        # 富士山: 上は雪(すじ状に下へのびる), 下は青みがかった森.
        fj = terrain._fuji(X, Z)
        on = (fj >= H - 0.5)[..., None].astype(float)
        cx, cz, R, Hf = terrain.FUJI
        ang = np.arctan2(Z - cz, X - cx)
        rel = (fj + 8.0) / Hf
        line = 0.40 + 0.07 * np.sin(ang * 23.0 + n_mid * 4.0) + 0.04 * np.sin(ang * 61.0) + (n_fine - 0.5) * 0.04
        snow_t = common.smoothstep(line - 0.01, line + 0.03, rel)[..., None]
        forest = lin((0.20, 0.27, 0.30))[None, None, :] * (0.85 + n_mid[..., None] * 0.3)
        rocky = lin((0.42, 0.40, 0.42))[None, None, :] * (0.9 + n_fine[..., None] * 0.2)
        mid = common.smoothstep(0.22, 0.38, rel)[..., None]
        base_col = forest * (1 - mid) + rocky * mid
        snow = lin((0.96, 0.98, 1.0))[None, None, :]
        out = out * (1 - on) + (base_col * (1 - snow_t) + snow * snow_t) * on
    if c.features.get("landmark") == "matterhorn":
        # マッターホルン: 黒っぽい岩の面に, ゆるいところだけ雪のすじ. 稜線は白い.
        horn = terrain._matterhorn(X, Z)
        on = (horn >= H - 0.5)[..., None].astype(float)
        dark = lin((0.30, 0.29, 0.30))[None, None, :] * (0.85 + n_mid[..., None] * 0.3)
        streak = common.smoothstep(2.6, 1.9, slope + (n_mid - 0.5) * 1.8 + (n_fine - 0.5) * 0.8)[..., None]
        high = common.smoothstep(300.0, 900.0, H - terrain.base_level(Z))[..., None]
        snow = lin((0.95, 0.97, 1.0))[None, None, :]
        horn_col = dark * (1 - streak * (0.5 + 0.5 * high)) + snow * streak * (0.5 + 0.5 * high)
        out = out * (1 - on) + horn_col * on

    # 雲の影(ゆっくり大きなまだら).
    cs = common.smoothstep(0.62, 0.74, terrain.noise(terrain.n_big, X + 3000, Z, 420.0))[..., None]
    out = out * (1 - cs * 0.22)
    return out


# ---------------------------------------------------------------------------
# 崖: 急な斜面だけ別の材質(横から貼る岩の模様)にする
# ---------------------------------------------------------------------------

ROCK_SLOPE_NY = 0.62     # 面の法線の上向き成分がこれより小さい(=急な)面を崖とする
ROCK_TILE = 9.0          # 岩の模様 1 枚が覆う長さ(m)


def rock_texture(course: CourseDef, size: int = 512) -> np.ndarray:
    """継ぎ目なく繰り返せる岩の模様(線形 RGB). 横に伸びた地層の縞と割れ目."""
    pal = course.palette
    if "rock" not in pal:
        pal = dict(rock=(0.9, 0.92, 0.98), rock_dark=(0.75, 0.80, 0.92))
    rock = lin(pal["rock"])
    dark = lin(pal["rock_dark"])
    big = common.tile_noise(size, 2.0, course.seed + 300)
    fine = common.tile_noise(size, 1.2, course.seed + 301)
    v = np.arange(size)[:, None] / size
    # 地層: 縦方向(画像の上下 = 高さ)に周期的な縞. 横方向に少しうねらせる.
    strata = np.sin((v * 5 + big * 1.4) * 2 * np.pi) * 0.5 + 0.5
    bands = common.smoothstep(0.1, 0.95, strata)
    crack = common.smoothstep(0.62, 0.70, common.tile_noise(size, 1.5, course.seed + 302))
    t = np.clip(0.25 + bands * 0.28 + big * 0.45 + (fine - 0.5) * 0.3, 0, 1)
    out = dark[None, None, :] * (1 - t[..., None]) + rock[None, None, :] * t[..., None]
    out *= (1 - crack[..., None] * 0.35)
    if "rock_light" in pal:
        # 白っぽい地層の帯(グランドキャニオンの石灰岩・砂岩).
        light = lin(pal["rock_light"])
        band2 = common.smoothstep(0.62, 0.84, np.sin((v * 4 + big * 0.22) * 2 * np.pi + 1.3) * 0.5 + 0.5)
        out = out * (1 - band2[..., None] * 0.75) + light[None, None, :] * band2[..., None] * 0.75
    # 上向きの縁(段の上面)を少し明るく.
    edge = np.clip(np.roll(strata, 2, 0) - strata, 0, 1)
    out *= (1 + edge[..., None] * 0.35)
    return np.clip(out, 0, 1)


def split_rock(v: np.ndarray, t: np.ndarray, n: np.ndarray, uv: np.ndarray):
    """地形の三角形を「地面」と「崖」に分ける.

    崖の三角形は頂点を共有せず(三角形ごとに 3 つ), 面の向きに合わせて
    横から投影した UV(1 枚 = ROCK_TILE m)を付ける.
    戻り値: (地面の三角形, (崖の頂点, 三角形, 法線, UV))
    """
    a, b, c = v[t[:, 0]], v[t[:, 1]], v[t[:, 2]]
    fn = np.cross(b - a, c - a)
    fn /= np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-9)
    steep = fn[:, 1] < ROCK_SLOPE_NY
    ground_t = t[~steep]
    rt = t[steep]
    rv = v[rt.ravel()]
    rn = n[rt.ravel()]
    face = np.repeat(fn[steep], 3, axis=0)
    use_x = np.abs(face[:, 0]) > np.abs(face[:, 2])
    horiz = np.where(use_x, rv[:, 2], rv[:, 0])
    ruv = np.stack([horiz / ROCK_TILE, rv[:, 1] / ROCK_TILE], 1)
    tri = np.arange(len(rv)).reshape(-1, 3)
    return ground_t, (rv, tri, rn, ruv)
