"""5 つのコース(田園・海辺・山の谷・夕焼け・雲の上)の設定表(空の色・太陽・霧・地形・小物).

色はすべて sRGB(画像編集ソフトで見る普通の色)の 0〜1 で書く.

座標はゲーム(RealityKit)と同じ: X が右, Y が上, 紙飛行機は -Z の方向へ進む.
太陽の向きは「方位角(0 = 正面, +90 = 右)」と「高度(地平線からの角度)」で書く.
"""

from __future__ import annotations

from dataclasses import dataclass, field


@dataclass
class SkyPalette:
    zenith: tuple            # 真上の色
    horizon: tuple           # 地平線の色
    mid: tuple | None = None  # 夕焼けのように途中で色が変わるとき
    glow: tuple = (1.0, 0.92, 0.75)    # 太陽のまわりの光
    cloud_lit: tuple = (1.0, 0.99, 0.97)
    cloud_shadow: tuple = (0.70, 0.77, 0.88)
    below: tuple | None = None  # 地平線より下(雲海コースでは雲の色)
    cloud_cover: float = 0.55   # 大きいほど雲が少ない(しきい値)


@dataclass
class CourseDef:
    id: str
    title: str               # 画面に出す名前
    subtitle: str
    kind: str                # 地形の種類: river / coast / valley / lake / clouds
    sky: SkyPalette
    sun_azimuth: float
    sun_elevation: float
    sun_color: tuple
    sun_intensity: float     # RealityKit の太陽光の強さ(lux の目安)
    ambient_intensity: float  # 空からの環境光の強さ
    fog_color: tuple
    fog_start: float
    fog_end: float
    length: float = 2000.0
    seed: int = 1
    palette: dict = field(default_factory=dict)  # 地面の色
    props: list = field(default_factory=list)    # (モデル名, 密度)
    backdrop: dict = field(default_factory=dict)  # 遠景の山の色と高さ


COURSES: list[CourseDef] = [
    CourseDef(
        id="countryside",
        title="はるの川",
        subtitle="桜の咲く川の谷をぬける",
        kind="river",
        sky=SkyPalette(zenith=(0.27, 0.55, 0.93), horizon=(0.80, 0.90, 0.99), cloud_cover=0.56),
        sun_azimuth=140.0, sun_elevation=52.0,
        sun_color=(1.0, 0.97, 0.90), sun_intensity=9000, ambient_intensity=1.0,
        fog_color=(0.76, 0.86, 0.96), fog_start=90, fog_end=900,
        seed=11,
        palette=dict(
            grass_a=(0.43, 0.70, 0.25), grass_b=(0.60, 0.80, 0.30), grass_dry=(0.74, 0.78, 0.38),
            rock=(0.55, 0.55, 0.56), rock_dark=(0.38, 0.39, 0.42), sand=(0.80, 0.76, 0.62),
            bed_shallow=(0.30, 0.72, 0.70), bed_deep=(0.08, 0.42, 0.50),
            flowers=[(1.0, 0.75, 0.85), (1.0, 0.95, 0.55), (0.95, 0.40, 0.45), (1.0, 1.0, 1.0)],
        ),
        props=[("TreeSakura", 1.0), ("TreeRound", 0.7), ("Bush", 0.9), ("RockA", 0.25)],
        backdrop=dict(color_low=(0.62, 0.74, 0.80), color_high=(0.42, 0.58, 0.68), height=(60, 150), snow=False),
    ),
    CourseDef(
        id="coast",
        title="あおい海辺",
        subtitle="崖と岩の柱のあいだを飛ぶ",
        kind="coast",
        sky=SkyPalette(zenith=(0.18, 0.50, 0.92), horizon=(0.78, 0.92, 1.0), cloud_cover=0.60),
        sun_azimuth=-120.0, sun_elevation=48.0,
        sun_color=(1.0, 0.98, 0.93), sun_intensity=9500, ambient_intensity=1.05,
        fog_color=(0.80, 0.91, 0.99), fog_start=110, fog_end=800,
        seed=23,
        palette=dict(
            grass_a=(0.40, 0.66, 0.28), grass_b=(0.55, 0.74, 0.32), grass_dry=(0.78, 0.76, 0.45),
            rock=(0.70, 0.62, 0.52), rock_dark=(0.50, 0.43, 0.37), sand=(0.95, 0.88, 0.70),
            bed_shallow=(0.35, 0.85, 0.82), bed_deep=(0.05, 0.38, 0.62),
            flowers=[(1.0, 1.0, 1.0), (1.0, 0.85, 0.40)],
        ),
        props=[("TreePalm", 1.0), ("Bush", 0.8), ("RockA", 0.6), ("RockB", 0.6)],
        backdrop=dict(color_low=(0.66, 0.80, 0.88), color_high=(0.50, 0.66, 0.78), height=(40, 110), snow=False),
    ),
    CourseDef(
        id="valley",
        title="雪山の谷",
        subtitle="けわしい谷を、川にそって",
        kind="valley",
        sky=SkyPalette(zenith=(0.20, 0.40, 0.80), horizon=(0.80, 0.87, 0.96),
                       cloud_shadow=(0.68, 0.74, 0.86), cloud_cover=0.58),
        sun_azimuth=160.0, sun_elevation=38.0,
        sun_color=(1.0, 0.97, 0.92), sun_intensity=9500, ambient_intensity=1.1,
        fog_color=(0.78, 0.84, 0.93), fog_start=120, fog_end=900,
        seed=41,
        palette=dict(
            grass_a=(0.30, 0.52, 0.30), grass_b=(0.42, 0.60, 0.32), grass_dry=(0.60, 0.62, 0.42),
            rock=(0.52, 0.53, 0.58), rock_dark=(0.32, 0.34, 0.40), sand=(0.66, 0.66, 0.64),
            bed_shallow=(0.42, 0.78, 0.82), bed_deep=(0.12, 0.42, 0.56),
            snow=(0.94, 0.96, 1.0),
            flowers=[(1.0, 1.0, 1.0)],
        ),
        props=[("TreePine", 1.0), ("RockA", 0.6), ("RockB", 0.5)],
        backdrop=dict(color_low=(0.60, 0.68, 0.80), color_high=(0.42, 0.50, 0.66), height=(180, 420), snow=True),
    ),
    CourseDef(
        id="sunset",
        title="夕焼けの草原",
        subtitle="金色の草原と湖",
        kind="lake",
        sky=SkyPalette(zenith=(0.24, 0.30, 0.58), horizon=(1.0, 0.70, 0.42), mid=(0.86, 0.50, 0.50),
                       glow=(1.0, 0.72, 0.38), cloud_lit=(1.0, 0.78, 0.58), cloud_shadow=(0.55, 0.42, 0.55),
                       cloud_cover=0.55),
        sun_azimuth=-42.0, sun_elevation=11.0,
        sun_color=(1.0, 0.74, 0.50), sun_intensity=7500, ambient_intensity=1.0,
        fog_color=(0.96, 0.68, 0.52), fog_start=80, fog_end=700,
        seed=53,
        palette=dict(
            grass_a=(0.88, 0.70, 0.34), grass_b=(0.96, 0.82, 0.44), grass_dry=(0.80, 0.58, 0.30),
            rock=(0.58, 0.45, 0.38), rock_dark=(0.40, 0.30, 0.28), sand=(0.88, 0.72, 0.52),
            bed_shallow=(0.40, 0.55, 0.62), bed_deep=(0.14, 0.24, 0.38),
            flowers=[(1.0, 0.85, 0.55)],
        ),
        props=[("TreeAcacia", 1.0), ("Bush", 0.6), ("RockA", 0.3)],
        backdrop=dict(color_low=(0.86, 0.56, 0.50), color_high=(0.56, 0.38, 0.48), height=(50, 130), snow=False),
    ),
    CourseDef(
        id="clouds",
        title="雲の上",
        subtitle="雲海と雲の塔のあいだを",
        kind="clouds",
        sky=SkyPalette(zenith=(0.08, 0.34, 0.86), horizon=(0.72, 0.86, 1.0), below=(0.93, 0.95, 1.0),
                       cloud_cover=0.72),
        sun_azimuth=60.0, sun_elevation=30.0,
        sun_color=(1.0, 0.97, 0.92), sun_intensity=10000, ambient_intensity=1.15,
        fog_color=(0.80, 0.89, 1.0), fog_start=160, fog_end=1100,
        seed=67,
        palette=dict(
            cloud_top=(1.0, 1.0, 1.0), cloud_mid=(0.86, 0.90, 0.98), cloud_low=(0.66, 0.74, 0.90),
        ),
        props=[("CloudTower", 1.0)],
        backdrop=dict(color_low=(0.88, 0.92, 1.0), color_high=(0.96, 0.97, 1.0), height=(80, 220), snow=False),
    ),
]


def by_id(course_id: str) -> CourseDef:
    for c in COURSES:
        if c.id == course_id:
            return c
    raise KeyError(course_id)
