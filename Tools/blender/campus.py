"""ワールド 1「関学の空」の配置: 中央芝生・校舎・時計台・住宅地・甲山.

地形(terrain.py)・小物(build_courses.py)・遊びの配置(layout.py)が, みんなこの数字を使う.
同じ数字から作るので, 見た目と当たり判定がずれない.

## 形(本物を, ゲームに合わせてデフォルメ)
- スタート(z = 0)は正門の上. そこから -Z(奥)へ, 中央芝生の上を低く飛ぶ
- 芝生の両がわに, 赤い瓦屋根・クリーム色の壁の校舎(スパニッシュ・ミッション・スタイル)
- 芝生の奥に時計台. その横を, 時計と同じ高さで抜ける. 時計台の向こうに甲山(お椀をふせた形の山)
- 時計台の先は高等部の校舎とグラウンド. キャンパスのはしで, 仁川の谷へ下りる
- 区間 2・3 は仁川の桜の谷. 3 つめの区間で, 甲山のふもとを右に見ながら飛ぶ

座標はゲームと同じ(X 右, Y 上, 前が -Z). 校舎の大きさの単位は m.
"""

from __future__ import annotations

import math

import numpy as np

import common

# キャンパスの台地の高さ(川の水面から). 区間 1 は台地の上, そのあとは川の谷.
PLATEAU = 14.0
# 台地が谷に変わるところ(z). この間で, 道の下の台地が川の谷へ下りていく.
CANYON_START, CANYON_FULL = -950.0, -1070.0

# 中央芝生(道の中心 x = 0 のまわり).
LAWN_HALF = 32.0
LAWN_Z = (-55.0, -470.0)
WALK = 5.0                      # 芝生のまわりの歩道の幅

# 時計台(芝生の奥, 道の上). 道はその左(-x)を, 時計と同じ高さで抜ける.
TOWER_Z = -522.0
TOWER_PASS_X = -15.0            # 時計台の横の輪の x
TOWER_PASS_UP = 21.0            # 時計台の横の輪の高さ(地面から)

# 甲山(右の奥). 半径・高さは, ゲームで見ばえするように本物より少し大きく.
KABUTO = (235.0, -2700.0)
KABUTO_R = 430.0
KABUTO_H = 190.0

# 校舎の形(props.py の CampusHallLong / CampusHallShort / ClockTower と同じ数字).
HALL_LONG = dict(W=100.0, D=14.0, eave=12.6, ridge=16.2)        # 3 階建て・寄せ棟(中央芝生のまわり)
HALL_SHORT = dict(W=60.0, D=15.0, eave=15.6, ridge=19.4)        # 4 階建て・ミッション風の妻壁(高等部)
CLOCK = dict(W=60.0, D=16.0, eave=10.5, ridge=15.2, tower=9.0, tower_top=25.0, roof_top=31.5)


def smoothstep(e0, e1, x):
    return common.smoothstep(e0, e1, x)


def path_x(z):
    """飛ぶ道(芝生のまん中 → 仁川)の中心の x. 芝生と時計台のところは, まっすぐ."""
    z = np.asarray(z, float)
    s1 = smoothstep(-640.0, -1250.0, z)
    x = -110.0 * s1
    # 川になってからは, ゆるく曲がる.
    s2 = smoothstep(-1000.0, -1350.0, z)
    x = x + s2 * (22.0 * np.sin((z + 1000.0) / 560.0 * 2 * math.pi) + 8.0 * np.sin((z + 1000.0) / 270.0 * 2 * math.pi))
    return x


def plateau_fill(z):
    """1 = キャンパスの台地(道の下も平ら), 0 = 川の谷."""
    return smoothstep(CANYON_FULL, CANYON_START, np.asarray(z, float))


def kabuto(x, z):
    """甲山の高さ(お椀をふせた形). 山のふもとは, なだらかに地面へ."""
    d = np.hypot(np.asarray(x, float) - KABUTO[0], np.asarray(z, float) - KABUTO[1])
    t = np.clip(1.0 - (d / KABUTO_R) ** 2, 0.0, 1.0)
    return KABUTO_H * t ** 1.25


# ---------------------------------------------------------------------------
# 校舎・時計台・並木・家
# ---------------------------------------------------------------------------


def _hall(name, cx, cz, front, eave_scale=1.0, variant=0):
    """校舎 1 つ. front は正面(入口)の向き(+1 = +x を向く, -1 = -x を向く).

    yaw は「建物の長い向き(横 x)が, 世界の z にそろう」ように回す.
    (props の y 軸まわりの回し方: 横 x → (cos, -sin), 前 z → (sin, cos).)
    """
    dims = HALL_LONG if name == "CampusHallLong" else HALL_SHORT
    yaw = math.pi / 2 if front > 0 else -math.pi / 2
    return dict(name=name, variant=variant, x=cx, z=cz, yaw=yaw, W=dims["W"], D=dims["D"],
                eave=dims["eave"] * eave_scale, ridge=dims["ridge"] * eave_scale, sy=eave_scale)


def buildings() -> list[dict]:
    """校舎(中央芝生のまわり・高等部). 時計台は tower() で別に."""
    out = []
    # 芝生の両がわ: 長い校舎が 3 つずつ. 正面は芝生の方.
    inner = LAWN_HALF + WALK + 6.0 + HALL_LONG["D"] / 2       # 校舎の中心の |x|
    for k, cz in enumerate((-120.0, -250.0, -380.0)):
        out.append(_hall("CampusHallLong", -inner, cz, +1, eave_scale=1.0 + 0.06 * (k % 2), variant=k % 4))
        out.append(_hall("CampusHallLong", inner, cz, -1, eave_scale=1.0 + 0.06 * ((k + 1) % 2), variant=(k + 2) % 4))
    # 時計台の先(高等部): 道の左右に, 少しはなして.
    for cz, side, name in ((-650.0, -1, "CampusHallShort"), (-760.0, -1, "CampusHallLong"),
                           (-880.0, 1, "CampusHallShort"), (-640.0, 1, "CampusHallShort")):
        px = float(path_x(np.array([cz]))[0])
        off = 62.0 if name == "CampusHallLong" else 58.0
        if side > 0 and cz > -700:
            off = 200.0                                     # グラウンドの向こう
        out.append(_hall(name, px + side * off, cz, -side, variant=int(abs(cz)) % 4))
    return out


def tower() -> dict:
    """時計台(芝生の奥). 正面(時計の顔)は +z(スタートの方)を向く."""
    return dict(name="ClockTower", variant=0, x=0.0, z=TOWER_Z, yaw=0.0, **CLOCK)


def boxes() -> list[dict]:
    """当たり判定の箱(建物). p = 中心(地面の高さは build で入れる), 半分の幅・奥行き, 横の向き, 高さ."""
    out = []
    for b in buildings():
        c, s = math.cos(b["yaw"]), math.sin(b["yaw"])
        out.append(dict(x=b["x"], z=b["z"], hw=b["W"] / 2, hd=b["D"] / 2, dir=(c, -s), top=b["ridge"]))
    t = tower()
    out.append(dict(x=t["x"], z=t["z"], hw=t["W"] / 2, hd=t["D"] / 2, dir=(1.0, 0.0), top=t["ridge"]))
    out.append(dict(x=t["x"], z=t["z"], hw=t["tower"] / 2, hd=t["tower"] / 2, dir=(1.0, 0.0), top=t["roof_top"]))
    return out


def lawn_trees() -> list[tuple[str, float, float, float]]:
    """芝生のまわりの並木 (種類, x, z, 大きさ). 丸い木とメタセコイアが交互. 当たり判定もある."""
    out = []
    x = LAWN_HALF + WALK + 2.5
    for k, z in enumerate(np.arange(LAWN_Z[0] - 10.0, LAWN_Z[1] + 5.0, -21.0)):
        s = 1.15 + 0.12 * math.sin(k * 1.7)
        name = "TreeMeta" if k % 3 == 1 else "TreeRound"
        out.append((name, -x, float(z), s if name == "TreeRound" else 0.9))
        out.append((name, x, float(z) - 10.0, s if name == "TreeRound" else 0.9))
    return out


TREE_SIZE = {"TreeRound": (2.4, 7.0), "TreeMeta": (1.6, 15.0)}   # 当たり判定 (半径, 高さ) ×大きさ


def field_mask(x, z):
    """高等部のグラウンド(楕円)."""
    px = path_x(z)
    cx, cz = px + 115.0, -690.0
    return ((np.asarray(x) - cx) / 70.0) ** 2 + ((np.asarray(z) - cz) / 48.0) ** 2


def in_campus(x, z, pad=0.0):
    """キャンパスの中(家を建てない所)."""
    x = np.asarray(x, float)
    z = np.asarray(z, float)
    a = np.abs(x - path_x(z))
    return (z > CANYON_START - 40.0) & (a < 150.0 + pad) | (field_mask(x, z) < 1.3)


def near_building(x, z, pad=4.0):
    """校舎・時計台・芝生・グラウンドの上か(木や家を置かない所)."""
    x = np.asarray(x, float)
    z = np.asarray(z, float)
    hit = np.zeros(np.broadcast(x, z).shape, bool)
    for b in boxes():
        dx, dz = x - b["x"], z - b["z"]
        u = dx * b["dir"][0] + dz * b["dir"][1]
        w = -dx * b["dir"][1] + dz * b["dir"][0]
        hit |= (np.abs(u) < b["hw"] + pad) & (np.abs(w) < b["hd"] + pad)
    lawn = (np.abs(x) < LAWN_HALF + WALK + 1.0) & (z < LAWN_Z[0] + WALK) & (z > TOWER_Z - 30.0)
    return hit | lawn | (field_mask(x, z) < 1.15)


STREET = 38.0          # 住宅地の道の間隔(m)


def street_mask(x, z, width=6.0):
    """住宅地の道(碁盤の目)."""
    gx = np.abs(((np.asarray(x) + 7.0) % STREET) - STREET / 2)
    gz = np.abs(((np.asarray(z) + 11.0) % STREET) - STREET / 2)
    return (gx > STREET / 2 - width / 2) | (gz > STREET / 2 - width / 2)


def houses(rng) -> list[dict]:
    """住宅地の家(キャンパスのまわり). 道に面した区画に, 2〜4 けん."""
    out = []
    for cz in np.arange(-11.0 - STREET * 0.5, CANYON_START - 260.0, -STREET):
        for cx in np.arange(-7.0 - STREET * 8.5, STREET * 9.0, STREET):
            if in_campus(cx, cz, pad=20.0) or kabuto(cx, cz) > 3.0:
                continue
            # 谷になってからは, 谷のふち(崖)から十分はなれた所だけ.
            if cz < CANYON_START and abs(cx - float(path_x(np.array([cz]))[0])) < 110.0:
                continue
            if abs(cx) > 300.0:
                continue
            for qx, qz in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
                if rng.random() < 0.18:
                    continue
                hx = cx + qx * 8.2 + (rng.random() - 0.5) * 1.5
                hz = cz + qz * 8.2 + (rng.random() - 0.5) * 1.5
                yaw = (0.0 if rng.random() < 0.5 else math.pi / 2) + (rng.random() - 0.5) * 0.08
                if qx * qz < 0:
                    yaw += math.pi
                out.append(dict(x=float(hx), z=float(hz), yaw=float(yaw), variant=int(rng.integers(0, 4)),
                                scale=float(0.92 + rng.random() * 0.22)))
    return out


# ---------------------------------------------------------------------------
# 輪の高さ
# ---------------------------------------------------------------------------


def ring_up(z: float, k: int, base: float, swing: float):
    """輪の高さ(地面・水面から). 芝生の上は低く(屋根より下), 時計台の前で上がる.
    None を返したら, そこには, ふつうの輪を置かない(時計台のまわり)."""
    if LAWN_Z[0] > z > LAWN_Z[1] + 15.0:
        return 7.5 + 1.2 * math.sin(k * 0.9)
    if TOWER_Z + 70.0 > z > TOWER_Z - 75.0:
        return None
    if z > CANYON_START:
        return 12.0 + 1.5 * math.sin(k * 0.7)
    return base + swing * math.sin(k * 0.7)


# ---------------------------------------------------------------------------
# 地面の色
# ---------------------------------------------------------------------------


def paint_overlay(out, X, Z, H, col, n_fine, n_mid, detail=True):
    """芝生のしま模様・歩道・グラウンド・住宅地の道・甲山の森を, 地面の色にかさねる."""
    a = np.abs(X)
    ln = lambda c: common.srgb_to_linear(np.array(c, float))[None, None, :]  # noqa: E731

    # 甲山の森(遠くから見ても森に見えるように, 濃い緑のまだら).
    kb = kabuto(X, Z)
    forest = common.smoothstep(2.0, 14.0, kb)[..., None]
    fc = ln((0.20, 0.42, 0.20)) * (1 - n_mid[..., None] * 0.5) + ln((0.32, 0.52, 0.24)) * n_mid[..., None] * 0.5
    out = out * (1 - forest * 0.85) + fc * (0.9 + n_fine[..., None] * 0.2) * forest * 0.85

    # 住宅地: 灰色がかった地面と, 碁盤の目の道.
    camp = in_campus(X, Z)
    resid = (~camp & (Z > CANYON_START - 260.0) & (kb < 3.0))
    if Z.min() < CANYON_START:
        resid &= ~((Z < CANYON_START) & (np.abs(X - path_x(Z)) < 100.0))
    resid_t = resid[..., None].astype(float)
    lot = ln((0.62, 0.66, 0.52)) * (0.9 + n_fine[..., None] * 0.2)
    out = out * (1 - resid_t * 0.6) + lot * resid_t * 0.6
    street = (street_mask(X, Z) & resid)[..., None].astype(float)
    out = out * (1 - street) + ln((0.58, 0.58, 0.60)) * (0.95 + n_fine[..., None] * 0.1) * street

    # キャンパスの中の通り(道の中心にそって, 時計台の先からキャンパスのはしまで).
    px = path_x(Z)
    road = (np.abs(X - px) < 4.5) & (Z < TOWER_Z - 25.0) & (Z > CANYON_START - 20.0)
    road_t = road[..., None].astype(float)
    pave = ln((0.86, 0.80, 0.68)) * (0.94 + n_fine[..., None] * 0.1)
    out = out * (1 - road_t) + pave * road_t

    # 時計台の前の広場と, 芝生のまわりの歩道.
    walk = ((a < LAWN_HALF + WALK) & (Z < LAWN_Z[0] + WALK) & (Z > TOWER_Z - 14.0))
    walk |= (np.abs(X) < 9.0) & (Z > LAWN_Z[0]) & (Z < 40.0)                     # 正門からの道
    walk_t = walk[..., None].astype(float)
    out = out * (1 - walk_t) + pave * walk_t

    # 中央芝生: しま模様(芝刈りのあと).
    lawn = (a < LAWN_HALF) & (Z < LAWN_Z[0]) & (Z > LAWN_Z[1])
    stripe = ((np.floor((X + 200.0) / 6.4) % 2) == 0)[..., None]
    g = np.where(stripe, ln((0.42, 0.72, 0.27)), ln((0.34, 0.63, 0.22)))
    g = g * (0.95 + n_fine[..., None] * 0.08)
    lawn_t = lawn[..., None].astype(float)
    out = out * (1 - lawn_t) + g * lawn_t

    # 校舎のまわりの石だたみ.
    apron = near_building(X, Z, pad=5.0) & ~lawn & ~(field_mask(X, Z) < 1.15)
    apron_t = apron[..., None].astype(float)
    out = out * (1 - apron_t) + ln((0.82, 0.78, 0.70)) * (0.94 + n_fine[..., None] * 0.1) * apron_t

    # グラウンド: あざやかな緑の人工芝と, 白い線.
    fm = field_mask(X, Z)
    dirt_t = (fm < 1.0)[..., None].astype(float)
    out = out * (1 - dirt_t) + ln((0.24, 0.66, 0.30)) * (0.96 + n_fine[..., None] * 0.06) * dirt_t
    line = ((np.abs(fm - 0.82) < 0.025) | (np.abs(fm - 0.64) < 0.025))[..., None].astype(float)
    out = out * (1 - line) + ln((0.95, 0.94, 0.90)) * line
    return out
