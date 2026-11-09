"""ワールドの「遊びの配置」: 区間・チェックポイント・リング(ゲート)・障害物・集めるもの・横風.

build_courses.py が, 地面の画像を塗る前に呼ぶ(障害物の小物も地面の区画に入れるため).

## 区間
ワールドは長さを 3 つに分ける. 区間の境目にチェックポイントのゲート(大きな輪)を置き,
失敗したらその少し先から飛び直す. 区間ごとに「景色に慣れる → 主役の仕掛け →
組み合わせの山場」の順にむずかしくする.

## 当たり判定と見た目
障害物は, アプリの当たり判定(CourseData.Obstacle)と, 見た目の小物(props.py)を
ここで同じ数字から作る. 当たる大きさはアプリ側でさらに少し小さくする(理不尽に当たらないように).
"""

from __future__ import annotations

import math

import numpy as np

import campus
import goldengate
import paris
import props
from course_defs import CourseDef
from terrain import Terrain

# 道(水面・地面)からの, おすすめの飛ぶ高さ (基本, 上下のゆれ).
ALTITUDE = {
    "river": (9.0, 4.0), "valley": (20.0, 9.0), "coast": (15.0, 5.0), "lake": (13.0, 4.0), "clouds": (29.0, 7.0),
    "jungle": (11.0, 4.0), "forest": (9.0, 3.0), "savanna": (8.0, 3.0), "hills": (5.0, 1.5),
    "meadow": (8.0, 3.0), "icecanyon": (13.0, 5.0), "campus": (10.0, 3.5),
}
START_ALTITUDE = {
    "river": 26.0, "valley": 48.0, "coast": 32.0, "lake": 24.0, "clouds": 34.0,
    "jungle": 32.0, "forest": 20.0, "savanna": 22.0, "hills": 14.0, "meadow": 20.0, "icecanyon": 30.0,
    "campus": campus.START_UP,
}
SECTION_COUNT = 3
GAUNTLET_MODELS = ("wall", "crusher", "ironball",
                   # ワールドの景色に合わせた仕掛け(_themed)
                   "windmill", "blade", "swinglog", "mine", "balloon", "tether", "lavaball", "crane",
                   "gondola", "fallrock", "lightning")
RING_GAP = (72.0, 18.0)       # リングの間隔(基本, ゆれ)
CHECKPOINT_CLEAR = 45.0       # チェックポイントの前後は, 障害物を置かない(m)


class Layout:
    def __init__(self, course: CourseDef, terrain: Terrain, rng):
        self.c = course
        self.t = terrain
        self.rng = rng
        self.L = course.length
        self.f = course.features
        self.rings: list[dict] = []
        self.obstacles: list[dict] = []
        self.extra_props: list[list] = []
        self.collectibles: list[dict] = []
        self.winds: list[dict] = []
        self.updrafts_extra: list[dict] = []     # 滝(下へ押す流れ)・つむじ風の上昇気流
        self.sections: list[dict] = []
        self.base, self.swing = ALTITUDE[course.kind]
        self.boss_gates = {}     # 区間ごとの, ボスの大きなゲートの z
        self.gap_rings = set()   # かべのすき間の輪(id)
        self.mixed = None        # mix のときの, 仕掛けごとの (区間, z)
        bounds = np.linspace(0.0, -self.L, SECTION_COUNT + 1)
        self.bounds = [(float(bounds[i]), float(bounds[i + 1])) for i in range(SECTION_COUNT)]

    # ------------------------------------------------------------------
    # 道具
    # ------------------------------------------------------------------

    def px(self, z: float) -> float:
        return float(self.t.path_x(np.array([z]))[0])

    def ref(self, z: float) -> float:
        return float(self.t.ref_level(np.array([z]))[0])

    def forward(self, z: float) -> np.ndarray:
        dxdz = (self.px(z - 1.0) - self.px(z + 1.0)) / 2.0
        f = np.array([dxdz, 0.0, -1.0])
        return f / np.linalg.norm(f)

    def right(self, z: float) -> np.ndarray:
        f = self.forward(z)
        return np.array([-f[2], 0.0, f[0]])

    def floor(self, x: float, z: float, radius: float = 5.0) -> float:
        """その場所のまわりで一番高い地面(雲の塔も含む)."""
        ox = np.array([0, 1, -1, 0, 0, 0.7, -0.7, 0.7, -0.7]) * radius
        oz = np.array([0, 0, 0, 1, -1, 0.7, 0.7, -0.7, -0.7]) * radius
        return float(np.max(self.t.collision_height(x + ox, z + oz)))

    def ground(self, x: float, z: float) -> float:
        h, w = self.t.height(np.array([x]), np.array([z]))
        return float(max(h[0], w[0]))

    def point(self, z: float, lateral: float, up: float) -> np.ndarray:
        """道の中心から, 横に lateral, 基準の高さから up の点."""
        r = self.right(z)
        x = self.px(z) + lateral * r[0]
        zz = z + lateral * r[2]
        return np.array([x, self.ref(zz) + up, zz])

    def section_of(self, z: float) -> int:
        for i, (a, b) in enumerate(self.bounds):
            if z > b:
                return i
        return SECTION_COUNT - 1

    def in_feature(self, key: str, z: float) -> bool:
        return self.section_of(z) in self.f.get(key, ())

    def away_from_checkpoints(self, z: float) -> bool:
        return all(abs(z - b) > CHECKPOINT_CLEAR for _, b in self.bounds[:-1]) and z < -CHECKPOINT_CLEAR

    def add_ring(self, p, z_for_facing: float, r: float = 2.7, kind: str = "normal", shape: str | None = None,
                 move=None, branch=None, slide: bool = True):
        shape = shape or self.f.get("shape", "gold")
        if slide and branch is None:
            # 下に岩の柱や崖があるなら, 横へずらして, 低い方(飛ぶ道)へ寄せる.
            want = float(p[1]) - r - 3.0
            if self.floor(float(p[0]), float(p[2]), 7.0) > want:
                rr = self.right(z_for_facing)
                best = None
                for lat in (0, -5, 5, -10, 10, -15, 15, -20, 20):
                    q = np.array(p, float) + rr * lat
                    fl = self.floor(float(q[0]), float(q[2]), 7.0)
                    if best is None or fl < best[0] - 0.5:
                        best = (fl, q)
                p = best[1]
        y = max(float(p[1]), self.floor(float(p[0]), float(p[2]), 6.0) + r + 3.0)
        ring = dict(p=[round(float(p[0]), 2), round(y, 2), round(float(p[2]), 2)],
                    f=[round(float(v), 4) for v in self.forward(z_for_facing)], r=r, kind=kind, shape=shape)
        if move is not None:
            ring["move"] = move
        if branch is not None:
            ring["branch"] = branch
        self.rings.append(ring)
        return ring

    def add_gem(self, p):
        kind = self.f.get("gem_kind", "gem")
        y = max(float(p[1]), self.ground(float(p[0]), float(p[2])) + 1.8)
        self.collectibles.append(dict(p=[round(float(p[0]), 2), round(y, 2), round(float(p[2]), 2)], kind=kind))

    # ------------------------------------------------------------------
    # 組み立て
    # ------------------------------------------------------------------

    def build(self):
        self._obstacles()
        self._hazards()
        if self.c.kind == "campus":
            self._campus()
        if self.f.get("landmark") == "paris":
            self._paris()
        if self.f.get("landmark") == "goldengate":
            self._golden_gate()
        self._mix()
        self._gauntlet()
        self._themed()
        self._rings()
        self._birds()
        self._fix_rings()
        self._gems()
        self._gems_to_flying_height()
        self._winds()
        self._sections()
        return self

    def _rings(self):
        rng = self.rng
        radius = self.f.get("radius", 2.7)
        boost_every = self.f.get("boost_every", 5)
        zig = self.f.get("zigzag", 7.0)
        z = -95.0
        k = 0
        start_up = START_ALTITUDE[self.c.kind]
        while z > -self.L + 40:
            sec = self.section_of(z)
            lateral = math.sin(k * 1.3 + 0.4) * (zig if sec > 0 else 6.0)
            if self.c.kind == "coast":
                # 海辺は左が陸(崖). 輪は海の側へだけ大きく振る.
                lateral = clamp_lateral = min(max(lateral, -3.0), 7.0)
            up = self.base + self.swing * math.sin(k * 0.7)
            if self.c.kind == "campus":
                cu = campus.ring_up(z, k, self.base, self.swing)
                if cu is None:                      # 時計台のまわりは, 専用の輪だけ
                    z -= RING_GAP[0] + rng.random() * RING_GAP[1]
                    k += 1
                    continue
                up = cu
            if self.in_feature("low_lane", z):
                # 低く飛ぶ区間(転がる雪玉・雪崩): 地面(水面)のすぐ上.
                up = 4.0 + 0.8 * math.sin(k * 0.7)
            # 最初の数個はスタートの高さからなだらかに下りる.
            blend = min(1.0, k / 4.0) if self.c.kind != "campus" else 1.0   # 関学は正門から, すぐ芝生の高さ
            start_ref = self.ref(0.0)
            if blend < 1.0:
                target = start_ref + start_up
                p = self.point(z, lateral, up)
                p[1] = target * (1 - blend) * 0.9 + p[1] * (blend + (1 - blend) * 0.1)
            else:
                p = self.point(z, lateral, up)
            kind = "boost" if k % boost_every == boost_every - 1 else "normal"
            # 倒れた木・アーチのそばには, ふつうの輪を置かない(そこは木・アーチ用の輪だけ).
            if any(o.get("shape") == "capsule" and "move" not in o and -62.0 < o["p"][2] - z < 35.0 for o in self.obstacles) \
                    or any(o.get("model") in GAUNTLET_MODELS and abs(o["p"][2] - z) < 32.0 for o in self.obstacles):
                z -= RING_GAP[0] + rng.random() * RING_GAP[1]
                k += 1
                continue
            special = self._special_ring(z, k, p, radius, kind)
            if not special:
                self.add_ring(p, z, radius, kind)
            z -= RING_GAP[0] + rng.random() * RING_GAP[1]
            k += 1

    def _special_ring(self, z, k, p, radius, kind) -> bool:
        """そのワールドの仕掛けの区間なら, 特別な輪(またはゲートの組)を置く. 置いたら True."""
        f = self.f
        # 分かれ道(サバンナ): 3 回に 1 回, 左右 2 本の道に分ける.
        if self.in_feature("branches", z) and k % 3 == 0 and self.away_from_checkpoints(z):
            for side, branch in ((-1, 1), (1, 2)):
                q = self.point(z, side * 15.0, self.base + (5.0 if side > 0 else 0.0))
                self.add_ring(q, z, 2.7, "boost" if side > 0 else "normal", branch=branch)
                # 高い方の道には, 宝石のごほうび.
                if side > 0:
                    self.add_gem(self.point(z - 30.0, 15.0, self.base + 5.0))
            return True
        # ボスの大きな動くゲート(サバンナ): 区間に 3 つだけ. 大きく, ゆっくり左右に動く. これはかならずくぐる.
        # (ほかの輪は, ふつうの動かない輪. くぐると点と加速のごほうび.)
        if self.in_feature("moving_all", z):
            sec = self.section_of(z)
            placed = self.boss_gates.setdefault(sec, [])
            a, b = self.bounds[sec]
            if (len(placed) < 3 and a - z > 120.0 and z - b > 140.0
                    and (not placed or placed[-1] - z > 290.0) and self.away_from_checkpoints(z)):
                placed.append(z)
                move = dict(d=[round(float(v), 4) for v in self.right(z)], amp=3.5,
                            period=round(5.0 + self.rng.random() * 1.0, 2), phase=round(self.rng.random() * 6.28, 2))
                self.add_ring(self.point(z, 0.0, self.base), z, 6.0, "boost", move=move)
                self.rings[-1]["required"] = True
                return True
            return False
        # 動くゲート(氷の谷・雲の上).
        if self.in_feature("moving", z) and k % 2 == 1:
            amp = 3.5 if self.c.kind == "icecanyon" else 4.5
            d = self.right(z) if k % 4 == 1 else np.array([0.0, 1.0, 0.0])
            move = dict(d=[round(float(v), 4) for v in d], amp=amp, period=round(3.2 + self.rng.random() * 1.4, 2),
                        phase=round(self.rng.random() * 6.28, 2))
            self.add_ring(p, z, max(radius, 2.9), kind, move=move)
            return True
        return False

    def _fix_rings(self):
        """障害物とかさなったリングは, 上へずらす(それでもだめなら, 取りのぞく)."""
        keep = []
        # 止まっている障害物の, 道のまん中からの横のずれ(輪の すぐ先に同じ線の上の障害物があるかを調べる).
        fixed = [(o["p"][2], o["p"][0] - self.px(o["p"][2]), o["r"]) for o in self.obstacles
                 if "move" not in o and o.get("shape", "cylinder") == "cylinder" and self._near_lane(o)]
        for r in self.rings:
            if id(r) in self.gap_rings:
                keep.append(r)          # かべのすき間の輪(かべと一緒に動く. わざとかべのそば)
                continue
            if self.f.get("mix") and r.get("branch") is None:
                # 輪をくぐった すぐ先(25〜90 m)の同じ線の上に柱があると, くぐった直後にぶつかる(理不尽). その輪は置かない.
                rz, rl = r["p"][2], r["p"][0] - self.px(r["p"][2])
                if any(25.0 < rz - oz < 90.0 and abs(ol - rl) < orad + 4.0 for oz, ol, orad in fixed):
                    continue
                # 仕掛け(かべ・ゴンドラなど)の手前 25〜95 m のふつうの輪も置かない. 仕掛けには, 通る所を示す輪が
                # べつにある. ふつうの輪があると, ちがう所へさそわれて ぶつかる.
                if any(25.0 < rz - o["p"][2] < 95.0 for o in self.obstacles if o.get("model") in GAUNTLET_MODELS):
                    continue
            p = np.array(r["p"], float)
            ok = False
            for lift in (0, 3, 6, 9, 12):
                q = p + np.array([0, lift, 0])
                if not any(self._inside(o, q, r["r"] + 1.0) for o in self.obstacles):
                    r["p"][1] = round(float(q[1]), 2)
                    ok = True
                    break
            if ok:
                keep.append(r)
        self.rings = keep

    @staticmethod
    def _inside(o, q, margin):
        if "move" in o and o["move"].get("kind") == "spin":
            # 回る羽根: 羽根がとどく円(中心からいちばん遠い点まで)の中か.
            c = np.array(o["p"], float)
            reach = max(np.linalg.norm(np.array(o["a"]) - c), np.linalg.norm(np.array(o["b"]) - c)) + o["r"]
            return np.linalg.norm(q - c) < reach + margin
        if "move" in o:
            # 動く障害物は, 動く範囲全体(線分)で調べる.
            m = o["move"]
            d = np.array(m["d"], float)
            d = d / max(np.linalg.norm(d), 1e-6)
            c = np.array(o["p"], float)
            a, b = c - d * m["amp"], c + d * m["amp"]
            ab = b - a
            t = np.clip(np.dot(q - a, ab) / max(np.dot(ab, ab), 1e-6), 0, 1)
            return np.linalg.norm(q - (a + ab * t)) < o["r"] + margin
        shape = o.get("shape", "cylinder")
        if shape == "box":
            dx, dz = q[0] - o["p"][0], q[2] - o["p"][2]
            u = dx * o["b"][0] + dz * o["b"][1]
            w = -dx * o["b"][1] + dz * o["b"][0]
            return (abs(u) < o["a"][0] + margin and abs(w) < o["a"][1] + margin
                    and q[1] < o["top"] + margin and q[1] > o.get("bottom", -1e4) - margin)
        if shape == "sphere":
            return np.linalg.norm(q - np.array(o["p"])) < o["r"] + margin
        if shape == "capsule":
            a, b = np.array(o["a"]), np.array(o["b"])
            ab = b - a
            t = np.clip(np.dot(q - a, ab) / max(np.dot(ab, ab), 1e-6), 0, 1)
            return np.linalg.norm(q - (a + ab * t)) < o["r"] + margin
        d = math.hypot(q[0] - o["p"][0], q[2] - o["p"][2])
        return d < o["r"] + margin and q[1] < o["top"] + margin and q[1] > o.get("bottom", -1e4) - margin

    # ------------------------------------------------------------------
    # 障害物(見た目の小物も一緒に)
    # ------------------------------------------------------------------

    def _obstacles(self):
        f = self.f
        rng = self.rng
        lib_pick = lambda name: int(rng.integers(0, 4))  # noqa: E731
        z = -150.0
        k = 0
        while z > -self.L + 80:
            if not self.away_from_checkpoints(z):
                z -= 40.0
                continue
            # 倒れた木(熱帯の川): 川の上に, 低い木と高い木が交互に.
            far_from_cp = all(abs(z - b) > 160.0 for _, b in self.bounds[:-1])
            if self.in_feature("logs", z) and k % 2 == 0 and far_from_cp:
                # 倒れた木: 川の片がわの岸から, 川のまん中の少し先まで(飛ぶ高さに)倒れている. 反対がわを通る.
                side = 1 if (k // 2) % 2 == 0 else -1
                y = self.ref(z) + self.base
                r = self.right(z)
                c = np.array([self.px(z), y, z])
                a = c + r * (side * 26.0)
                b = c + r * (-side * 1.0)
                mid = (a + b) / 2
                self.obstacles.append(dict(p=[round(float(v), 2) for v in mid], r=0.9, top=0.0, shape="capsule",
                                           a=[round(float(v), 2) for v in a], b=[round(float(v), 2) for v in b]))
                yaw = math.atan2(r[2], r[0]) * -1
                self.extra_props.append(["Log", lib_pick("Log"), round(float(mid[0]), 2), round(float(mid[1]), 2),
                                         round(float(mid[2]), 2), round(yaw, 3), round(28.5, 2), 1.8, 1.8])
                # 木のない側に輪. その手前にも, 同じ側に輪(「こっちへ寄って」の目じるし. 速いので早めに).
                self.add_ring(self.point(z + 44.0, -side * 6.0, self.base), z + 44.0, 2.7, "normal", slide=False)
                self.add_ring(self.point(z - 2.0, -side * 7.5, self.base), z, 2.7, "normal", slide=False)
            # 石のアーチ(浮き石の草原): アーチの中を通る近道と, 外を回る道.
            if self.in_feature("arches", z) and k % 2 == 1:
                self._arch(z, k)
            # 浮かぶ石(浮き石の草原の山場).
            if self.in_feature("floating", z) and k % 2 == 0:
                for side in (-1, 1):
                    lat = side * (7.5 + rng.random() * 3.0)
                    up = self.base + (rng.random() - 0.3) * 6.0
                    q = self.point(z + side * 12.0, lat, up)
                    self.obstacles.append(dict(p=[round(float(v), 2) for v in q], r=2.0, top=0.0, shape="sphere"))
                    name = "Balloon" if self.f.get("landmark") == "paris" else "StoneFloat"
                    self.extra_props.append([name, lib_pick(name), round(float(q[0]), 2),
                                             round(float(q[1]), 2), round(float(q[2]), 2),
                                             round(rng.random() * 6.28, 3), 1.0, 1.0, 1.0])
            # 氷の柱(氷の谷): 谷の中に, 左右交互に.
            if self.in_feature("spikes", z):
                side = 1 if k % 2 == 0 else -1
                # (mix のワールドは速いので, 柱は道のまん中から少し外へ.)
                lat = side * ((6.5 if self.f.get("mix") else 4.5) + rng.random() * 2.5)
                q = self.point(z, lat, 0.0)
                base_y = self.ground(float(q[0]), float(q[2])) - 0.5
                self.obstacles.append(dict(p=[round(float(q[0]), 2), 0.0, round(float(q[2]), 2)], r=2.0,
                                           top=round(base_y + 26.0, 2), bottom=round(base_y - 2.0, 2)))
                spike = "Hoodoo" if self.f.get("landmark") == "grandcanyon" else "IceSpike"
                self.extra_props.append([spike, lib_pick(spike), round(float(q[0]), 2), round(base_y, 2),
                                         round(float(q[2]), 2), round(rng.random() * 6.28, 3), 1.0, 1.0, 1.0])
                # 柱の反対がわに輪(どちらへよければいいか分かるように).
                self.add_ring(self.point(z, -side * 5.0, self.base - 2.0), z, 2.6, "normal",
                              shape=None if self.f.get("landmark") == "grandcanyon" else "diamond", slide=False)
            # (じゅうたんが速くなったので, 柱のあいだは少し広め.)
            z -= (110.0 if self.f.get("mix") else 55.0) + rng.random() * 30.0
            k += 1

    # ------------------------------------------------------------------
    # 動く敵・自然の仕掛け(ボスの区間と, そのあと普通に出てくる敵)
    # ------------------------------------------------------------------

    def _feature(self, key):
        """仕掛けの (区間, 間隔) の一覧. mix のときは, 割りふった区間だけ."""
        if self.mixed is not None:
            return sorted({(sec, 0.0) for sec, _ in self.mixed.get(key, [])})
        return self.f.get(key, [])

    def _spots(self, key, sec, every, rng, shift=0.0):
        """仕掛けを置く z. mix のときは, 割りふった場所."""
        if self.mixed is not None:
            return [z for s_, z in self.mixed.get(key, []) if s_ == sec]
        return self._gauntlet_spots(sec, every, rng, shift)

    def _mix(self):
        """features の mix: 道のほぼ全部に, そのワールドの仕掛けを順番に置く(間隔 every m).
        同じ仕掛けが続かないように, 種類はまぜて割りふる."""
        m = self.f.get("mix")
        if not m:
            self.mixed = None
            return
        rng = np.random.default_rng(self.c.seed + 913)
        self.mixed = {}
        types = list(m["types"])
        last = None
        queue = []      # 種類を順番に使う(どの種類も出るように). 使い切ったら, また まぜて足す.
        for sec in m.get("sections", range(SECTION_COUNT)):
            for z in self._dense_spots(sec, m["every"], rng):
                if not queue:
                    queue = [types[i] for i in rng.permutation(len(types))]
                choices = [t for t in queue if t != last] or queue
                # 道が曲がっている所では, かべ(すき間をねらう)は置かない. ほかの仕掛けにする.
                # (速いので, 手前 160 m の曲がりも数える: 曲がり角を出たばかりの所も, かべは置かない.)
                bend = max(math.acos(max(-1.0, min(1.0, float(np.dot(self.forward(z + d0), self.forward(z - 20.0))))))
                           for d0 in (80.0, 160.0))
                if bend > 0.25:
                    # すき間が 1 つだけの仕掛け(かべ・気球の列・浮き玉の列)は, 曲がりながらでは通れないので置かない.
                    choices = [t for t in choices if t not in ("walls", "slide_walls", "balloons", "mines")] or choices
                t = choices[0]
                if t in queue:
                    queue.remove(t)
                self.mixed.setdefault(t, []).append((sec, z))
                last = t

    def lane_half_width(self):
        """道のはしのかべの位置(道の中心から m).
        地形で決める: 道の横で, 地面が「飛ぶ高さの半分」まで上がる所(峡谷なら斜面のなかほど)まではいける.
        道にそって 25 m ごとに左右を調べ, 狭い方から 2 割の所の値にする(ところどころ広い所があっても, 外へ出すぎない).
        輪より 6 m 外・28〜44 m のあいだ. 魔法のかべ(外のはし 60 m)が動いても, 横から回りこめない."""
        if getattr(self, "_half_cache", None) is not None:
            return self._half_cache
        far = max([abs(r["p"][0] - self.px(r["p"][2])) for r in self.rings] + [0.0])
        self._half_cache = round(min(44.0, max(far + 6.0, self.terrain_half())), 1)
        return self._half_cache

    def terrain_half(self):
        """地形だけで決める道のはば(半分). 輪を置く前にも使える(列の仕掛けを, はしまで広げるため).
        広い野原でも 36 m まで(はしが広すぎると, はしを飛んで仕掛けを全部よけられてしまう)."""
        if getattr(self, "_terrain_half", None) is not None:
            return self._terrain_half
        widths = []
        for z in np.arange(-60.0, -self.L + 40.0, -25.0):
            z = float(z)
            limit_y = self.ref(z) + 0.5 * self.base
            for side in (-1.0, 1.0):
                w = 60.0
                for lat in np.arange(8.0, 60.0, 2.0):
                    q = self.point(z, side * float(lat), 0.0)
                    if self.ground(float(q[0]), float(q[2])) >= limit_y:
                        w = float(lat)
                        break
                widths.append(w)
        terrain = float(np.percentile(widths, 20)) if widths else 30.0
        self._terrain_half = min(36.0, max(28.0, terrain))
        return self._terrain_half

    def _near_lane(self, o, width=28.0):
        """障害物が, 飛ぶ道(中心から width m)にかかっているか. 道の外の建物などは数えない."""
        x, z = o["p"][0], o["p"][2]
        reach = max(o.get("a", [0.0])[0], o["r"]) if o.get("shape") == "box" else o["r"]
        if o.get("shape") == "capsule":
            x = (o["a"][0] + o["b"][0]) / 2
            reach = max(abs(o["a"][0] - o["b"][0]) / 2, abs(o["a"][2] - o["b"][2]) / 2) + o["r"]
        return abs(x - self.px(z)) - reach < width

    def _spot_ok(self, z, sec, vortex_gap=80.0):
        """そこに仕掛けを置いてよいか. チェックポイント・スタート・ほかの固い障害物・急な曲がり角・つむじ風から, はなす."""
        a, b = self.bounds[sec]
        lead, tail = (90.0, 100.0) if self.f.get("mix") else (110.0, 140.0)
        if z > (-400.0 if self.f.get("mix") else -160.0) or z > a - lead or z < b + tail or not all(abs(z - bb) > 70.0 for _, bb in self.bounds[:-1]):
            return False
        clear = 45.0 if self.f.get("mix") else 55.0
        if any(abs(o["p"][2] - z) < clear for o in self.obstacles
               if "move" not in o and o.get("model") not in GAUNTLET_MODELS and self._near_lane(o)):
            return False
        if any(abs(o["p"][2] - z) < 60.0 for o in self.obstacles if o.get("model") in GAUNTLET_MODELS):
            return False
        # 急な曲がり角には置かない(曲がりながら よけるのは むずかしすぎる).
        f0, f1 = self.forward(z + 60.0), self.forward(z - 40.0)
        if math.acos(max(-1.0, min(1.0, float(np.dot(f0, f1))))) > (0.65 if self.f.get("mix") else 0.38):
            return False
        # つむじ風のそばには置かない(流されて, よけられない).
        if any(w.get("center") and abs(w["center"][2] - z) < vortex_gap for w in self.winds):
            return False
        return True

    def _gauntlet_spots(self, sec, every, rng, shift=0.0):
        """仕掛け(かべ・ブロック・鉄球)を置く z の一覧(だいたい every m ごと)."""
        a, b = self.bounds[sec]
        out = []
        for z in np.arange(a - 110.0 - shift, b + 150.0, -every):
            z = float(z) + (rng.random() - 0.5) * every * 0.25
            if self._spot_ok(z, sec):
                out.append(z)
        return out

    def _dense_spots(self, sec, every, rng):
        """mix 用: 置ける所を 5 m ごとに調べ, いつも every m くらいの間をあけて, できるだけたくさん置く."""
        a, b = self.bounds[sec]
        out = []
        last = None
        for z in np.arange(a - 90.0, b + 100.0, -5.0):
            z = float(z)
            if last is not None and last - z < every * (0.9 + rng.random() * 0.2):
                continue
            if self._spot_ok(z, sec, vortex_gap=50.0):
                out.append(z)
                last = z
        return out

    def _gauntlet(self):
        """ゲームらしい仕掛け(ミニゲームの飛行機のコースのような):
        - "walls": 道をふさぐ魔法のかべ. すき間(左・まん中・右)は 1 か所だけ. すき間に輪.
        - "slide_walls": すき間が左右に動くかべ(輪も一緒に動く).
        - "crushers": 道のまん中で上下する大きなブロック. 横へよける(輪はブロックの横).
        - "balls": 道を横切って左右にゆれる大きな鉄球.
        当たり判定は箱・球. 見た目はアプリが, この大きさから作る(model = wall / crusher / ironball)."""
        f = self.f
        rng = np.random.default_rng(self.c.seed + 501)
        # むずかしさ(mix の hard. 0〜1): 先のワールドほど, すき間がせまく, 玉が大きく速くなる.
        hard = float((f.get("mix") or {}).get("hard", 0.0))
        span, gap = 27.0, 6.3 - 1.6 * hard
        for key in ("walls", "slide_walls"):
            for sec, every in self._feature(key):
                for j, z in enumerate(self._spots(key, sec, every, rng)):
                    r = self.right(z)
                    d = [round(float(r[0]), 4), round(float(r[2]), 4)]
                    off = 5.5 + 2.5 * hard
                    g = float(rng.choice([-off, 0.0, off])) if key == "walls" else 0.0
                    move = None
                    if key == "slide_walls":
                        move = dict(d=[d[0], 0.0, d[1]], amp=7.0 + 3.0 * hard, period=round(4.2 - 1.0 * hard + rng.random() * 1.2, 2),
                                    phase=round(rng.random() * 6.28, 2))
                    ref = self.ref(z)
                    bottom, top = ref - 6.0, ref + self.base + 30.0
                    # 外がわは, 道のはしのかべより十分外まで(動くかべが端へ動いても, 横からは通れない).
                    outer = 60.0
                    for lo, hi in ((-outer, g - gap), (g + gap, outer)):
                        half = (hi - lo) / 2
                        q = self.point(z, (lo + hi) / 2, 0.0)
                        ob = dict(p=[round(float(q[0]), 2), round(ref, 2), round(float(q[2]), 2)],
                                  r=round(math.hypot(half, 0.8), 2), top=round(top, 2), bottom=round(bottom, 2),
                                  shape="box", a=[round(half, 2), 0.8], b=d, model="wall")
                        if move:
                            ob["move"] = move
                        self.obstacles.append(ob)
                    ring = self.add_ring(self.point(z, g, self.base), z, 2.8, "boost" if j % 3 == 2 else "normal",
                                         move=move, slide=False)
                    self.gap_rings.add(id(ring))
                    # 手前の目じるしの輪(すき間の線の上). 動くかべでは, まん中.
                    lead = self.add_ring(self.point(z + 46.0, g, self.base), z + 46.0, 2.7, "normal", slide=False)
                    self.gap_rings.add(id(lead))
                    if key == "slide_walls" and hard >= 0.7:
                        # コンボ(後ろのワールドだけ): 動くかべをぬけた すぐ先に, 止まったブロック.
                        # すき間をぬけたら, すぐ横へよけないといけない.
                        zc = z - 30.0
                        lat = float(rng.choice([-6.0, -2.5, 2.5, 6.0]))
                        qc = self.point(zc, lat, 0.0)
                        yc = self.ref(zc) + self.base
                        rc = self.right(zc)
                        self.obstacles.append(dict(p=[round(float(qc[0]), 2), round(yc, 2), round(float(qc[2]), 2)], r=4.0,
                                                   top=round(yc + 5.0, 2), bottom=round(yc - 5.0, 2), shape="box",
                                                   a=[3.0, 2.0], b=[round(float(rc[0]), 4), round(float(rc[2]), 4)],
                                                   model="crusher"))
        for sec, every in self._feature("crushers"):
            for j, z in enumerate(self._spots("crushers", sec, every, rng)):
                r = self.right(z)
                d = [round(float(r[0]), 4), round(float(r[2]), 4)]
                q = self.point(z, 0.0, 0.0)
                y = self.ref(z) + self.base
                # 左右に動く(高さは自動なので, 上下の動きは意味がなかった).
                camp = max(9.0 + 5.0 * hard, self.terrain_half() - (4.5 + 1.5 * hard) - 3.0)   # はしまで動く
                move = dict(d=[d[0], 0.0, d[1]], amp=round(camp, 2), period=round(3.4 + rng.random() * 0.8, 2),
                            phase=round(rng.random() * 6.28, 2))
                ch = 4.5 + 1.5 * hard          # ブロックの大きさの半分(横)
                self.obstacles.append(dict(p=[round(float(q[0]), 2), round(y, 2), round(float(q[2]), 2)], r=round(ch * 1.45, 2),
                                           top=round(y + 4.5, 2), bottom=round(y - 4.5, 2), shape="box",
                                           a=[round(ch, 2), 4.5], b=d, move=move, model="crusher"))
        for sec, every in self._feature("balls"):
            for j, z in enumerate(self._spots("balls", sec, every, rng)):
                r = self.right(z)
                q = self.point(z, 0.0, self.base + 0.5)
                # 道のはしのかべの近くまでゆれる(はしを飛んでも, よけられない). 速さは前と同じくらい.
                base_amp = 14.0 + 6.0 * hard
                amp = max(base_amp, self.terrain_half() - 6.0)
                move = dict(d=[round(float(r[0]), 4), 0.0, round(float(r[2]), 4)], amp=round(amp, 2),
                            period=round((3.8 - 1.0 * hard + rng.random() * 0.8) * (amp / base_amp) ** 0.5, 2), phase=round(rng.random() * 6.28, 2))
                self.obstacles.append(dict(p=[round(float(v), 2) for v in q], r=round(2.5 + 1.3 * hard, 2), top=0.0, shape="sphere",
                                           move=move, model="ironball"))

    # ------------------------------------------------------------------
    # ワールドの景色に合わせた仕掛け
    # ------------------------------------------------------------------

    def _ob(self, **kw):
        """障害物を 1 つ足す(数は小数 2 けたに丸める)."""
        def rnd(v):
            if isinstance(v, (list, tuple, np.ndarray)):
                return [rnd(x) for x in v]
            if isinstance(v, (float, np.floating)):
                return round(float(v), 4 if abs(v) <= 1.0 else 2)
            return v
        o = {k: rnd(v) for k, v in kw.items() if v is not None}
        self.obstacles.append(o)
        return o

    def _safe_ring(self, z, lateral, up=None, kind="normal"):
        """仕掛けのそばの輪(わざと仕掛けの近く. ずらしたり消したりしない)."""
        ring = self.add_ring(self.point(z, lateral, self.base if up is None else up), z, 2.8, kind, slide=False)
        self.gap_rings.add(id(ring))
        return ring

    @staticmethod
    def _clear_phase(hub, axis, right, reach, ring_p, rng):
        """風車の羽根が, 時刻 0 に輪(ring_p)にかからない回り始めの角度(アプリの spin と同じ回し方)."""
        up = np.array([0, 1.0, 0])
        k = axis / np.linalg.norm(axis)
        for _ in range(64):
            ph = rng.random() * 2 * math.pi
            ok = True
            for b in range(3):
                ang = b * 2 * math.pi / 3
                v = (right * math.cos(ang) + up * math.sin(ang))
                # ロドリゲスの回転(+ph). CourseData.Obstacle.localPoint の逆.
                v = v * math.cos(ph) + np.cross(k, v) * math.sin(ph) + k * np.dot(k, v) * (1 - math.cos(ph))
                a, bb = hub + v * 2.0, hub + v * reach
                ab = bb - a
                t = np.clip(np.dot(ring_p - a, ab) / np.dot(ab, ab), 0, 1)
                if np.linalg.norm(ring_p - (a + ab * t)) < 1.1 + 4.5:
                    ok = False
            if ok:
                return ph
        return 0.0

    def _themed(self):
        """ワールドごとの仕掛け(course_defs.py の features):
        - "windmills": 大きな風車. 羽根(3 枚)が回る. 羽根のあいだの輪をねらうか, 外を回る.
        - "swing_logs": つるでつるされた丸太が, ふりこのように道を横切る(熱帯の川).
        - "mines": ふわふわ上下する とげの浮き玉(夜の森). すき間に輪.
        - "balloons": 綱でつながれた気球の列(海). 気球と綱の両方が危ない.
        - "volcano": 地面の穴から噴き上がる溶岩の玉(富士山).
        - "cranes": 工事のクレーンから つるされた鉄骨の束が, 横にゆれる(パリ).
        - "gondolas": 道を横切るロープウェイのゴンドラ(マッターホルン).
        - "rockfall": 上から落ちてくる岩(グランドキャニオン).
        - "lightning": ときどき落ちる稲妻の柱(雲の上). 光る前に, うすく光って知らせる.
        """
        f = self.f
        rng = np.random.default_rng(self.c.seed + 777)
        hard = float((f.get("mix") or {}).get("hard", 0.0))      # 0〜1. 先のワールドほど むずかしく
        gid = [1000]

        def group():
            gid[0] += 1
            return gid[0]

        def flat(v):
            return [float(v[0]), float(v[2])]

        for sec, every in self._feature("windmills"):
            for j, z in enumerate(self._spots("windmills", sec, every, rng, every / 2)):
                side = 1 if j % 2 == 0 else -1
                R = 13.0
                hub_lat = side * max(9.0, self.terrain_half() - 14.0)   # 羽根が道のはしまでとどく
                q = self.point(z, hub_lat, 0.0)
                fl = self.floor(float(q[0]), float(q[2]), 4.0)
                hub_y = max(self.ref(z) + self.base + 6.0, fl + R + 2.0)
                hub = np.array([q[0], hub_y, q[2]])
                fw, rt = self.forward(z), self.right(z)
                g = group()
                # 塔(止まっている柱).
                self._ob(p=[hub[0], fl, hub[2]], r=1.4, top=hub_y - 1.0, model="windmill", group=g,
                         b=flat(fw))
                ring_p = self.point(z, hub_lat - side * 8.0, self.base)
                ring_p[1] = max(ring_p[1], self.floor(float(ring_p[0]), float(ring_p[2]), 6.0) + 2.8 + 3.0)
                phase = self._clear_phase(hub, fw, rt, R, ring_p, rng)
                # 最初のほうのワールドは, 羽根をゆっくり回す(すき間が見えてから通れる).
                move = dict(d=[float(v) for v in fw], amp=0.0, period=round(9.0 - 3.0 * hard + rng.random() * 1.5, 2),
                            phase=round(phase, 3), kind="spin")
                for k in range(3):
                    ang = k * 2 * math.pi / 3
                    dirv = rt * math.cos(ang) + np.array([0, 1.0, 0]) * math.sin(ang)
                    self._ob(p=hub, r=1.1, top=0.0, shape="capsule", a=hub + dirv * 2.0, b=hub + dirv * R,
                             move=move, model="blade", group=g)
                # 羽根の回る円の中(道のまん中の方)の輪. 羽根のあいだをすりぬける.
                self._safe_ring(z, hub_lat - side * 8.0)
                self._safe_ring(z + 45.0, hub_lat - side * 8.0)

        for sec, every in self._feature("swing_logs"):
            for j, z in enumerate(self._spots("swing_logs", sec, every, rng, every / 2)):
                rt, fw = self.right(z), self.forward(z)
                samp = max(13.0 + 4.0 * hard, self.terrain_half() - 6.0)
                L = samp + 10.0
                q = self.point(z, 0.0, self.base)
                move = dict(d=[float(rt[0]), 0.0, float(rt[2])], amp=samp, period=round(3.8 - 0.6 * hard + rng.random() * 0.8, 2),
                            phase=round(rng.random() * 6.28, 2), kind="swing", length=L)
                self._ob(p=q, r=1.3, top=0.0, shape="capsule", a=q - fw * 4.5, b=q + fw * 4.5, move=move,
                         model="swinglog")
                side = 1 if j % 2 == 0 else -1
                self._safe_ring(z, side * 15.0)

        for sec, every in self._feature("mines"):
            for j, z in enumerate(self._spots("mines", sec, every, rng, every / 2)):
                edge = self.terrain_half() - 3.0          # 列は道のはしのかべの近くまで(はしからは よけられない)
                lanes = list(np.linspace(-edge, edge, 6 if edge < 30 else 8))
                free = int(rng.integers(1, len(lanes) - 1))
                for k, lat in enumerate(lanes):
                    if k == free or (hard < 0.5 and k == (free + 3) % len(lanes)):
                        continue
                    zz = z + (rng.random() - 0.5) * 14.0
                    q = self.point(zz, lat, self.base)
                    rr = self.right(zz)
                    move = dict(d=[float(rr[0]), 0.0, float(rr[2])], amp=3.0, period=round(2.4 + rng.random() * 1.2, 2),
                                phase=round(rng.random() * 6.28, 2))
                    self._ob(p=q, r=1.9, top=0.0, shape="sphere", move=move, model="mine")
                self._safe_ring(z, lanes[free])

        for sec, every in self._feature("balloons"):
            for j, z in enumerate(self._spots("balloons", sec, every, rng, every / 2)):
                rt = self.right(z)
                edge = self.terrain_half() - 3.0
                lanes = list(np.linspace(-edge, edge, 6 if edge < 30 else 8))
                free = int(rng.integers(1, len(lanes) - 1))
                move = dict(d=[float(rt[0]), 0.0, float(rt[2])], amp=2.5, period=round(6.0 + rng.random() * 2.0, 2),
                            phase=round(rng.random() * 6.28, 2))
                for k, lat in enumerate(lanes):
                    if k == free:
                        continue
                    g = group()
                    c = self.point(z, lat, self.base + 3.0)
                    gy = self.ground(float(c[0]), float(c[2]))
                    self._ob(p=c, r=3.0, top=0.0, shape="sphere", move=move, model="balloon", group=g)
                    lo = np.array([c[0], gy - 1.0, c[2]])
                    hi = c - np.array([0, 3.2, 0])
                    self._ob(p=(lo + hi) / 2, r=0.8, top=0.0, shape="capsule", a=lo, b=hi, move=move,
                             model="tether", group=g)
                self._safe_ring(z, lanes[free])

        for sec, every in self._feature("volcano"):
            for j, z in enumerate(self._spots("volcano", sec, every, rng, every / 2)):
                e6 = self.terrain_half() - 6.0
                lanes = [-e6, -e6 / 2, 0.0, e6 / 2, e6]
                free = int(rng.integers(0, len(lanes)))
                for k, lat in enumerate(lanes):
                    if k == free:
                        continue
                    q = self.point(z + (rng.random() - 0.5) * 10.0, lat, 0.0)
                    gy = self.ground(float(q[0]), float(q[2]))
                    top = self.ref(z) + self.base + 14.0
                    bottom = gy - 2.0
                    move = dict(d=[0.0, 1.0, 0.0], amp=(top - bottom) / 2, period=round(1.9 + rng.random() * 0.6, 2),
                                phase=round(rng.random() * 6.28, 2), kind="saw")
                    self._ob(p=[q[0], (top + bottom) / 2, q[2]], r=2.2, top=0.0, shape="sphere", move=move,
                             model="lavaball", bottom=gy)
                self._safe_ring(z, lanes[free])

        for sec, every in self._feature("cranes"):
            for j, z in enumerate(self._spots("cranes", sec, every, rng, every / 2)):
                rt, fw = self.right(z), self.forward(z)
                side = 1 if j % 2 == 0 else -1
                camp = max(14.0 + 4.0 * hard, self.terrain_half() - 6.0)
                L = camp + 12.0
                q = self.point(z, 0.0, self.base)
                move = dict(d=[float(rt[0]), 0.0, float(rt[2])], amp=camp, period=round(4.2 - 0.6 * hard + rng.random() * 1.0, 2),
                            phase=round(rng.random() * 6.28, 2), kind="swing", length=L)
                # 鉄骨の束(横 2.6 m・前後 8 m・高さ 3 m の箱). 横の向き = 道の右.
                self._ob(p=q, r=4.4, top=float(q[1]) + 1.5, bottom=float(q[1]) - 1.5, shape="box", a=[1.3, 4.0],
                         b=flat(rt), move=move, model="crane")
                self._safe_ring(z, side * 16.0)

        for sec, every in self._feature("gondolas"):
            for j, z in enumerate(self._spots("gondolas", sec, every, rng, every / 2)):
                rt = self.right(z)
                q = self.point(z, 0.0, self.base)
                period = round(9.5 - 2.0 * hard + rng.random() * 2.0, 2)      # ゆっくり(来るのが見えてから よけられる)
                phase = rng.random() * 6.28
                g = group()
                pos0 = []
                for k in range(2):
                    ph = phase + k * math.pi
                    move = dict(d=[float(rt[0]), 0.0, float(rt[2])], amp=round(self.terrain_half() - 2.0, 2), period=period, phase=round(ph, 2))
                    self._ob(p=q, r=2.6, top=float(q[1]) + 1.7, bottom=float(q[1]) - 1.7, shape="box", a=[1.9, 1.9],
                             b=[float(rt[0]), float(rt[2])], move=move, model="gondola", group=g)
                    pos0.append((self.terrain_half() - 2.0) * math.sin(ph))
                # 時刻 0 にゴンドラのいない所に輪.
                lat = max((-12.0, -4.0, 4.0, 12.0), key=lambda L_: min(abs(L_ - p_) for p_ in pos0))
                self._safe_ring(z, lat)

        for sec, every in self._feature("rockfall"):
            for j, z in enumerate(self._spots("rockfall", sec, every, rng, every / 2)):
                e6 = self.terrain_half() - 6.0
                lanes = [-e6, -e6 / 2, 0.0, e6 / 2, e6]
                free = int(rng.integers(0, len(lanes)))
                for k, lat in enumerate(lanes):
                    if k == free:
                        continue
                    q = self.point(z + (rng.random() - 0.5) * 12.0, lat, 0.0)
                    gy = self.ground(float(q[0]), float(q[2]))
                    lane_y = self.ref(z) + self.base
                    top = lane_y + 34.0              # 高い所から落ちはじめる
                    bottom = max(gy - 2.0, lane_y - 12.0)
                    move = dict(d=[0.0, -1.0, 0.0], amp=(top - bottom) / 2, period=round(3.0 + rng.random() * 0.8, 2),
                                phase=round(rng.random() * 6.28, 2), kind="saw")
                    self._ob(p=[q[0], (top + bottom) / 2, q[2]], r=2.4, top=0.0, shape="sphere", move=move,
                             model="fallrock", bottom=gy)
                self._safe_ring(z, lanes[free])

        for sec, every in self._feature("lightning"):
            for j, z in enumerate(self._spots("lightning", sec, every, rng, every / 2)):
                e6 = self.terrain_half() - 6.0
                lanes = [-e6, -e6 / 2, 0.0, e6 / 2, e6]
                free = int(rng.integers(0, len(lanes)))
                period = round(2.8 + rng.random() * 0.6, 2)
                rt = self.right(z)
                for k, lat in enumerate(lanes):
                    if k == free:
                        continue
                    q = self.point(z + (k - 1.5) * 6.0, lat, 0.0)
                    y = self.ref(z) + self.base
                    # 稲妻の柱は, 左右に動く(止まっていると, 当たらないので).
                    lmove = dict(d=[float(rt[0]), 0.0, float(rt[2])], amp=5.0, period=round(3.0 + rng.random() * 1.0, 2),
                                 phase=round(rng.random() * 6.28, 2))
                    self._ob(p=[q[0], y, q[2]], r=2.4, top=y + 26.0, bottom=y - 26.0, move=lmove,
                             pulse=dict(period=period, on=round(0.25 + 0.1 * hard, 3), phase=round((k * 0.27 + rng.random() * 0.1) % 1.0, 3)),
                             model="lightning")
                self._safe_ring(z, lanes[free])

    def _hazards(self):
        f = self.f
        rng = self.rng
        # 滝(大瀑布): 崖から落ちる水. 川のはばの片がわをふさぎ, 下へ強く押しつける.
        for sec in f.get("waterfalls", ()):
            a, b = self.bounds[sec]
            for j, z in enumerate(np.arange(a - 120.0, b + 80.0, -135.0)):
                z = float(z)
                side = 1 if j % 2 == 0 else -1
                q = self.point(z, side * 5.5, 0.0)
                self.updrafts_extra.append(dict(p=[round(float(q[0]), 2), round(self.ref(z) - 0.5, 2), round(float(q[2]), 2)],
                                                r=9.0, top=round(self.ref(z) + 45.0, 2), strength=-11.0, kind="waterfall"))
                # 滝のない側に輪(どちらを通ればいいか分かるように).
                self.add_ring(self.point(z, -side * 6.5, self.base - 1.0), z, 2.7, "boost" if j % 3 == 2 else "normal",
                              slide=False)
        # つむじ風: 道のそばで, まわりながら上へ吹く. 近づくと横へ流される.
        for sec, every, strength in f.get("vortex", []):
            a, b = self.bounds[sec]
            for j, z in enumerate(np.arange(a - 150.0, b + 100.0, -every)):
                z = float(z)
                if not self.away_from_checkpoints(z):
                    continue
                side = 1 if j % 2 == 0 else -1
                q = self.point(z, side * 9.0, 0.0)
                self.winds.append(dict(z0=round(z, 1), z1=round(z, 1), v=[0.0, 0.0, 0.0],
                                       center=[round(float(q[0]), 2), 0.0, round(float(q[2]), 2)],
                                       radius=24.0, spin=round(strength, 2)))
                self.updrafts_extra.append(dict(p=[round(float(q[0]), 2), round(self.ground(float(q[0]), float(q[2])), 2),
                                                   round(float(q[2]), 2)],
                                                r=9.0, top=round(self.ref(z) + self.base + 26.0, 2), strength=0.0,
                                                kind="vortex"))
        # 転がる雪玉: 谷の底を, 左右に転がって行き来する.
        for sec, every in f.get("snowballs", []):
            a, b = self.bounds[sec]
            for j, z in enumerate(np.arange(a - 110.0, b + 60.0, -every)):
                z = float(z)
                if not self.away_from_checkpoints(z):
                    continue
                # 上から何度も落ちてくる雪玉(岩). 飛ぶ高さを通って落ちる. まん中の列にも落ちる.
                # (前は地面の近くを転がっていて, じゅうたんの高さに来なかった.)
                e6 = self.terrain_half() - 6.0
                lanes = [-e6, -e6 / 2, 0.0, e6 / 2, e6]
                pick = [0.0] + [lanes[i] for i in rng.permutation([0, 1, 3, 4])[:2]]
                lane_y = self.ref(z) + self.base
                for k, lat in enumerate(pick):
                    q = self.point(z + (k - 1) * 9.0, lat, 0.0)
                    gy = self.ground(float(q[0]), float(q[2]))
                    # 高い所(飛ぶ高さの 34 m 上)から落ちはじめる(低い所で急に出てくると見えにくい).
                    top, bottom = lane_y + 34.0, max(gy - 2.0, lane_y - 12.0)
                    move = dict(d=[0.0, -1.0, 0.0], amp=round((top - bottom) / 2, 2), period=round(3.0 + rng.random() * 0.8, 2),
                                phase=round(rng.random() * 6.28, 2), kind="saw")
                    self.obstacles.append(dict(p=[round(float(q[0]), 2), round((top + bottom) / 2, 2), round(float(q[2]), 2)],
                                               r=3.0, top=0.0, shape="sphere", move=move, model="snowball"))

    def _birds(self):
        """鳥: 道を横切って行ったり来たりする. ボスのときは大きな群れ.
        輪と輪のあいだ(まん中あたり)に置く(輪をねらいながら, 鳥もよけられるように)."""
        f = self.f
        rng = self.rng
        ring_z = sorted({r["p"][2] for r in self.rings}, reverse=True)
        for sec, every, flock in f.get("birds", []):
            a, b = self.bounds[sec]
            last = None
            for z0, z1 in zip(ring_z, ring_z[1:]):
                z = (z0 + z1) / 2
                if not (b + 60.0 < z < a - 90.0) or not self.away_from_checkpoints(z):
                    continue
                if last is not None and last - z < every:
                    continue
                # 動かない障害物(アーチ・倒れた木・氷の柱)のそばには置かない(よけきれないので).
                if any(abs(o["p"][2] - z) < 90.0 for o in self.obstacles
                       if "move" not in o or o.get("model") in GAUNTLET_MODELS):
                    continue
                # 岩の柱・崖のそばにも置かない(鳥をよけた先が岩, にならないように).
                if self.tall_rock_near(z):
                    continue
                last = z
                for i in range(flock):
                    zz = z + (i - (flock - 1) / 2) * 5.0
                    up = self.base + (rng.random() - 0.4) * 8.0
                    q = self.point(zz, (rng.random() - 0.5) * 6.0, up)
                    d = self.right(zz)
                    move = dict(d=[round(float(v), 4) for v in d], amp=round(13.0 + rng.random() * 6.0, 2),
                                period=round(4.2 + rng.random() * 1.6, 2), phase=round(rng.random() * 6.28, 2))
                    self.obstacles.append(dict(p=[round(float(v), 2) for v in q], r=0.9, top=0.0, shape="sphere",
                                               move=move, model="bird"))

    def tall_rock_near(self, z, side=38.0, span=45.0):
        """z の前後 span m・横 side m のなかに, 飛ぶ高さより高い地面(岩の柱など)があるか."""
        for dz in np.arange(-span, span + 1, 7.5):
            zz = z + dz
            c = np.array([self.px(zz), 0.0, zz])
            r = self.right(zz)
            for off in np.arange(-side, side + 1, 6.0):
                q = c + r * off
                if self.ground(float(q[0]), float(q[2])) > self.ref(zz) + self.base - 3.0:
                    return True
        return False

    def _campus(self):
        """関学: 校舎・時計台の当たり判定(箱), 並木(円柱), 時計台の横をぬける輪."""
        for b in campus.boxes():
            gy = self.ground(b["x"], b["z"])
            r = math.hypot(b["hw"], b["hd"])
            bottom = gy + b["bottom"] if "bottom" in b else gy - 2.0
            self.obstacles.append(dict(p=[round(b["x"], 2), round(gy, 2), round(b["z"], 2)], r=round(r, 2),
                                       top=round(gy + b["top"], 2), bottom=round(bottom, 2), shape="box",
                                       a=[round(b["hw"], 2), round(b["hd"], 2)],
                                       b=[round(b["dir"][0], 4), round(b["dir"][1], 4)]))
        for name, x, z, sc in campus.lawn_trees():
            rad, hgt = campus.TREE_SIZE[name]
            gy = self.ground(x, z)
            self.obstacles.append(dict(p=[round(x, 2), 0.0, round(z, 2)], r=round(rad * sc, 2),
                                       top=round(gy + hgt * sc, 2)))
        # 教室の窓から出て, 中庭の向こうの校舎の屋根をこえる.
        cz = campus.COURT_Z - campus.COURT["D"] / 2 - 9.0
        self.add_ring(self.point(cz, 0.0, campus.COURT["ridge"] + 4.5), cz, 2.8, "normal", slide=False)
        # 時計台: 手前で上がり, 時計の横(左)をぬけて, また下りる.
        tz = campus.TOWER_Z
        self.add_ring(self.point(tz + 44.0, -7.0, 14.0), tz + 44.0, 2.8, "normal", slide=False)
        self.add_ring(self.point(tz, campus.TOWER_PASS_X, campus.TOWER_PASS_UP), tz, 2.8, "boost", slide=False)
        self.add_ring(self.point(tz - 58.0, -5.0, 15.0), tz - 58.0, 2.8, "normal", slide=False)

    def _paris(self):
        """パリ: 大通りの両がわの石の建物の当たり判定(箱)."""
        blds = paris.buildings(self.t, self.L, np.random.default_rng(self.c.seed + 77))
        for b in paris.boxes(blds):
            gy = self.ground(b["x"], b["z"])
            self.obstacles.append(dict(p=[round(b["x"], 2), round(gy, 2), round(b["z"], 2)],
                                       r=round(math.hypot(b["hw"], b["hd"]), 2), top=round(gy + b["top"], 2),
                                       bottom=round(gy - 2.0, 2), shape="box",
                                       a=[round(b["hw"], 2), round(b["hd"], 2)],
                                       b=[round(b["dir"][0], 4), round(b["dir"][1], 4)]))

    def _golden_gate(self):
        """道を横切る吊り橋: 塔(2 本)と橋げたの当たり判定. 橋の下に, ブーストの輪."""
        import goldengate as gg
        z = gg.BRIDGE_Z
        r = self.right(z)
        c = np.array([self.px(z), 0.0, z])
        yaw = -math.atan2(r[2], r[0])
        self.extra_props.append(["GoldenGate", 0, round(float(c[0]), 2), 0.0, round(float(c[2]), 2), round(yaw, 3),
                                 1.0, 1.0, 1.0])
        d = [round(float(r[0]), 4), round(float(r[2]), 4)]
        for tx in (-gg.TOWER_X, gg.TOWER_X):
            q = c + r * tx
            self.obstacles.append(dict(p=[round(float(q[0]), 2), 0.0, round(float(q[2]), 2)], r=12.0,
                                       top=gg.TOWER_TOP, bottom=-10.0, shape="box", a=[3.0, gg.DECK_HALF + 3.0], b=d))
        mid = (gg.SPAN[0] + gg.SPAN[1]) / 2
        q = c + r * mid
        half = (gg.SPAN[1] - gg.SPAN[0]) / 2
        self.obstacles.append(dict(p=[round(float(q[0]), 2), 0.0, round(float(q[2]), 2)], r=round(half, 1),
                                   top=gg.DECK[1] + 1.2, bottom=gg.DECK[0], shape="box", a=[half, gg.DECK_HALF], b=d))
        self.add_ring(self.point(z, 0.0, self.base - 1.0), z, 2.8, "boost", slide=False)

    def _arch_paris(self, z):
        """パリ: 凱旋門のような石の門. 門の中(近道)と, 外を回る道."""
        r = self.right(z)
        c = np.array([self.px(z), 0.0, z])
        gy = self.ground(float(c[0]), float(c[2])) - 0.3
        yaw = -math.atan2(r[2], r[0])
        self.extra_props.append(["ArcTriomphe", 0, round(float(c[0]), 2), round(gy, 2), round(float(c[2]), 2),
                                 round(yaw, 3), 1.0, 1.0, 1.0])
        d = [round(float(r[0]), 4), round(float(r[2]), 4)]
        hx_in, hx, hz = 4.69, 9.4, 3.5
        for side in (-1, 1):
            q = c + r * (side * (hx_in + hx) / 2)
            self.obstacles.append(dict(p=[round(float(q[0]), 2), round(gy, 2), round(float(q[2]), 2)],
                                       r=round(math.hypot((hx - hx_in) / 2, hz), 2), top=round(gy + 24.5, 2),
                                       bottom=round(gy - 2.0, 2), shape="box", a=[round((hx - hx_in) / 2, 2), hz], b=d))
        self.obstacles.append(dict(p=[round(float(c[0]), 2), round(gy, 2), round(float(c[2]), 2)],
                                   r=round(math.hypot(hx, hz), 2), top=round(gy + 24.5, 2), bottom=round(gy + 15.5, 2),
                                   shape="box", a=[hx, hz], b=d))
        inside = np.array([c[0], gy + 8.5, c[2]])
        self.add_ring(inside, z, 2.2, "boost", branch=1)
        self.add_gem(inside + self.forward(z) * 14.0)
        outer = c + r * 20.0
        self.add_ring(np.array([outer[0], gy + 8.5, outer[2]]), z, 2.7, "normal", branch=2)

    def _arch(self, z, k):
        if self.f.get("landmark") == "paris":
            return self._arch_paris(z)
        """石のアーチ(1.4 倍の大きさ). 飛ぶ高さで, 柱のあいだ(近道)か, 外がわを回るかをえらぶ."""
        S = 1.4
        r = self.right(z)
        c = np.array([self.px(z), 0.0, z])
        gy = self.ground(float(c[0]), float(c[2])) - 0.3
        yaw = -math.atan2(r[2], r[0])
        self.extra_props.append(["StoneArch", int(self.rng.integers(0, 4)), round(float(c[0]), 2), round(gy, 2),
                                 round(float(c[2]), 2), round(yaw, 3), S, S, S])
        for side in (-1, 1):
            q = c + r * (4.6 * S * side)
            self.obstacles.append(dict(p=[round(float(q[0]), 2), 0.0, round(float(q[2]), 2)], r=1.25 * S,
                                       top=round(gy + 9.4 * S, 2), bottom=round(gy - 2.0, 2)))
        a = c + r * (-6.3 * S) + np.array([0, gy + 10.1 * S, 0])
        b = c + r * (6.3 * S) + np.array([0, gy + 10.1 * S, 0])
        self.obstacles.append(dict(p=[round(float(v), 2) for v in (a + b) / 2], r=1.15 * S, top=0.0, shape="capsule",
                                   a=[round(float(v), 2) for v in a], b=[round(float(v), 2) for v in b]))
        # 近道: アーチの中(せまい). 外回り: アーチの右を大きく回る(少し遠い).
        inside = np.array([c[0], gy + 4.8 * S, c[2]])
        self.add_ring(inside, z, 2.2, "boost", branch=1)
        self.add_gem(inside + self.forward(z) * 14.0)
        outer = c + r * 20.0
        self.add_ring(np.array([outer[0], gy + 4.8 * S, outer[2]]), z, 2.7, "normal", branch=2)

    # ------------------------------------------------------------------
    # 集めるもの・横風・区間
    # ------------------------------------------------------------------

    def _gems(self):
        """宝石(または灯り)を道に沿って置く. リングとリングの間に, 少しだけ道から外して."""
        n = self.f.get("gems", 12)
        rng = self.rng
        low = self.f.get("low", False)
        zs = np.linspace(-130.0, -self.L + 90.0, n)
        for i, z in enumerate(zs):
            z = float(z + (rng.random() - 0.5) * 30.0)
            lat = (rng.random() - 0.5) * 12.0
            if low:
                q = self.point(z, lat, 0.0)
                q[1] = self.ground(float(q[0]), float(q[2])) + 2.2
            elif self.f.get("gem_kind") == "lantern":
                q = self.point(z, lat, self.base + 2.0 + rng.random() * 9.0)
            else:
                q = self.point(z, lat, self.base + (rng.random() - 0.5) * 5.0)
            if any(self._inside(o, q, 2.5) for o in self.obstacles):
                q[1] += 6.0
                if any(self._inside(o, q, 2.5) for o in self.obstacles):
                    continue                    # 建物の中になるなら, 置かない
            self.add_gem(q)

    def lane_y(self, z: float) -> float:
        """じゅうたんが「高さ自動」で飛ぶ高さ(アプリの CourseWorld.laneHeight と同じ: スタート・輪・ゲートを
        なめらかにつないだ線). 地面が高い所では, 地面の 3.5 m 上(アプリの autoPitch と同じ)."""
        pts = [(0.0, self.start_placement()["p"][1])]
        pts += [(r["p"][2], r["p"][1]) for r in self.rings if r.get("branch") is None]
        pts += [(g["p"][2], g["p"][1]) for g in self.gates()]
        pts.sort(key=lambda t: -t[0])
        if z >= pts[0][0]:
            return pts[0][1]
        for (za, ya), (zb, yb) in zip(pts, pts[1:]):
            if za >= z >= zb:
                t = (za - z) / max(za - zb, 0.01)
                t = t * t * (3 - 2 * t)
                return ya + (yb - ya) * t
        return pts[-1][1]

    def turn_arrows(self) -> list[list[float]]:
        """曲がり角の矢印の看板: [x, y, z, 向き(+1 = 右へ曲がる / -1 = 左)].
        先 120 m で道の向きが 0.35 rad 以上 変わる所の手前, カーブの外がわ・飛ぶ高さに置く(200 m に 1 つまで)."""
        def heading(z):
            f = self.forward(z)
            return math.atan2(float(f[0]), float(-f[2]))
        out, last = [], None
        half = self.lane_half_width()
        for z in np.arange(-120.0, -self.L + 150.0, -20.0):
            z = float(z)
            d = heading(z - 120.0) - heading(z)
            if abs(d) < 0.35 or (last is not None and last - z < 200.0):
                continue
            turn = 1.0 if d > 0 else -1.0
            zs = z + 10.0
            q = self.point(zs, -turn * (half - 4.0), 0.0)
            y = max(self.lane_y(zs) + 1.5, self.ground(float(q[0]), float(q[2])) + 4.0)
            out.append([round(float(q[0]), 2), round(float(y), 2), round(float(q[2]), 2), turn])
            last = z
        return out

    def _gems_to_flying_height(self):
        """宝石(灯り)を, じゅうたんが実際に飛ぶ高さに置き直す(高さは自動なので, ずれていると取れない).
        横も, 道のはしのかべより内がわに."""
        half = self.lane_half_width() - 3.0
        keep = []
        for c in self.collectibles:
            x, y, z = c["p"]
            px = self.px(z)
            x = px + max(-half, min(half, x - px))
            y = max(self.lane_y(z), self.ground(x, z) + 3.5)
            q = np.array([x, y, z])
            if any(self._inside(o, q, 2.0) for o in self.obstacles if "move" not in o):
                continue                    # 止まっている障害物の中になるなら置かない
            c["p"] = [round(float(x), 2), round(float(y), 2), round(float(z), 2)]
            keep.append(c)
        self.collectibles = keep

    def _winds(self):
        for sec, f0, f1, vx in self.f.get("winds", []):
            a, b = self.bounds[sec]
            z0 = a + (b - a) * f0
            z1 = a + (b - a) * f1
            if self.f.get("mix"):
                vx *= 1.5               # 強風(よけながら流されるのが, ちょうどいい むずかしさになる)
            self.winds.append(dict(z0=round(z0, 1), z1=round(z1, 1), v=[round(vx, 2), 0.0, 0.0]))

    def _sections(self):
        names = self.c.sections or [(f"区間 {i + 1}", None) for i in range(SECTION_COUNT)]
        for i, (a, b) in enumerate(self.bounds):
            title, hint = names[i]
            if i == 0:
                cp = self.start_placement()
            else:
                cz = a - 8.0
                q = self.point(cz, 0.0, self.base)
                q[1] = max(q[1], self.floor(float(q[0]), float(q[2]), 10.0) + 6.0)
                cp = dict(p=[round(float(v), 2) for v in q], f=[round(float(v), 4) for v in self.forward(cz)])
            sec = dict(title=title, zStart=round(a + (1.0 if i == 0 else 0.0), 1), zEnd=round(b, 1), checkpoint=cp,
                       targetTime=round((a - b) / 27.0, 1))
            if hint:
                sec["hint"] = hint
            boss = self.f.get("boss")
            if boss and boss["section"] == i:
                sec["title"] = boss["title"]
                sec["hint"] = boss["hint"]
                info = dict(title=boss["title"], kind=boss["kind"])
                if "chaser" in boss:
                    info["chaser"] = boss["chaser"]
                sec["boss"] = info
                sec["targetTime"] = round((a - b) / 25.0, 1)
            self.sections.append(sec)

    def start_placement(self) -> dict:
        sy = self.ground(0.0, 0.0) if not self.t.has_water() or self.c.kind == "lake" else 0.0
        if self.c.kind in ("river", "valley", "jungle", "savanna", "icecanyon", "campus"):
            sy = self.ref(0.0)
        y = sy + START_ALTITUDE[self.c.kind]
        return dict(p=[0.0, round(y, 2), 0.0], f=[round(float(v), 4) for v in self.forward(0.0)])

    def gates(self) -> list[dict]:
        """区間の境目のチェックポイントのゲート(見た目だけ. 通らなくても区間は進む)."""
        out = []
        for i in range(1, SECTION_COUNT):
            z = self.bounds[i][0]
            q = self.point(z, 0.0, self.base)
            q[1] = max(q[1], self.floor(float(q[0]), float(q[2]), 10.0) + 6.0)
            out.append(dict(p=[round(float(v), 2) for v in q], f=[round(float(v), 4) for v in self.forward(z)], r=6.5))
        return out
