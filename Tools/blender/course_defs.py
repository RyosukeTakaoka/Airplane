"""11 のワールドの設定表(空の色・太陽・霧・地形・小物・仕掛け).

旅の順番は Core/Game/Campaign.swift の `stageIDs`. 各ワールドは 3 つの区間に分かれ,
「景色に慣れる → 主役の仕掛け → 組み合わせの山場」の順にむずかしくなる.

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
    night: bool = False         # 夜空(星と月)


@dataclass
class CourseDef:
    id: str
    title: str               # 画面に出す名前
    subtitle: str
    kind: str                # 地形の種類: river / coast / valley / lake / clouds / campus(関学)
    sky: SkyPalette
    sun_azimuth: float
    sun_elevation: float
    sun_color: tuple
    sun_intensity: float     # RealityKit の太陽光の強さ(lux の目安)
    ambient_intensity: float  # 空からの環境光の強さ
    fog_color: tuple
    fog_start: float
    fog_end: float
    length: float = 3300.0
    place: str = ""          # 画面の右上に出す「いまいる場所」(空なら title)
    seed: int = 1
    palette: dict = field(default_factory=dict)  # 地面の色
    props: list = field(default_factory=list)    # (モデル名, 密度)
    backdrop: dict = field(default_factory=dict)  # 遠景の山の色と高さ
    # 仕掛け. 区間ごとの (名前, 案内), 輪の形, 集めるもの, 障害物, 横風 など(build_courses.py が読む).
    sections: list = field(default_factory=list)
    features: dict = field(default_factory=dict)


COURSES: list[CourseDef] = [
    CourseDef(
        id="countryside",
        place="日本・西宮(関学)",
        title="関学の空",
        subtitle="教室の窓から, 世界への旅に出よう",
        kind="campus",
        length=1800.0,
        sky=SkyPalette(zenith=(0.27, 0.55, 0.93), horizon=(0.80, 0.90, 0.99), cloud_cover=0.56),
        sun_azimuth=140.0, sun_elevation=50.0,
        sun_color=(1.0, 0.97, 0.90), sun_intensity=9000, ambient_intensity=1.0,
        # 遠くの甲山が, 時計台の向こうに見えるように, 霧はうすめ.
        fog_color=(0.78, 0.86, 0.95), fog_start=320, fog_end=4200,
        seed=11,
        palette=dict(
            grass_a=(0.43, 0.68, 0.27), grass_b=(0.58, 0.78, 0.32), grass_dry=(0.72, 0.76, 0.40),
            rock=(0.58, 0.56, 0.54), rock_dark=(0.40, 0.39, 0.40), sand=(0.80, 0.76, 0.64),
            bed_shallow=(0.30, 0.70, 0.68), bed_deep=(0.08, 0.40, 0.48),
            flowers=[(1.0, 0.78, 0.86), (1.0, 0.95, 0.60), (1.0, 1.0, 1.0)],
        ),
        props=[("TreeSakura", 1.0), ("TreeRound", 0.9), ("Bush", 0.7)],
        backdrop=dict(color_low=(0.58, 0.70, 0.66), color_high=(0.40, 0.54, 0.52), height=(80, 200), snow=False),
        sections=[("教室から飛びだせ", "指を左右になぞって, 窓から外へ!"),
                  ("中央芝生と時計台", "時計台の横の 青い輪をねらおう"),
                  ("仁川の桜", "真ん中を通ると パーフェクト!")],
        features=dict(mix=dict(types=["walls", "crushers", "balls"], every=150.0, hard=0.0), speed=0.88, shape="rainbow", gems=8, gem_kind="gem", easy=True),
    ),
    CourseDef(
        id="coast",
        place="アメリカ・サンフランシスコ",
        title="ゴールデンゲートブリッジ",
        subtitle="赤い大きな橋の下を くぐりぬけろ",
        kind="coast",
        sky=SkyPalette(zenith=(0.18, 0.50, 0.92), horizon=(0.78, 0.92, 1.0), cloud_cover=0.60),
        sun_azimuth=-120.0, sun_elevation=48.0,
        sun_color=(1.0, 0.98, 0.93), sun_intensity=9500, ambient_intensity=1.05,
        # 橋が遠くから見えるように, 霧は少しうすめ.
        fog_color=(0.82, 0.90, 0.98), fog_start=150, fog_end=1500,
        seed=23,
        palette=dict(
            grass_a=(0.40, 0.66, 0.28), grass_b=(0.55, 0.74, 0.32), grass_dry=(0.78, 0.76, 0.45),
            rock=(0.70, 0.62, 0.52), rock_dark=(0.50, 0.43, 0.37), sand=(0.95, 0.88, 0.70),
            bed_shallow=(0.35, 0.85, 0.82), bed_deep=(0.05, 0.38, 0.62),
            flowers=[(1.0, 1.0, 1.0), (1.0, 0.85, 0.40)],
        ),
        props=[("TreePalm", 1.0), ("Bush", 0.8), ("RockA", 0.6), ("RockB", 0.6)],
        backdrop=dict(color_low=(0.66, 0.80, 0.88), color_high=(0.50, 0.66, 0.78), height=(40, 110), snow=False),
        sections=[("白い砂浜", "岩の柱にぶつからないように. 前に赤い橋!"),
                  ("ゴールデンゲートの下", "橋の塔のあいだ, 橋げたの下をくぐろう"),
                  ("海ぞいの横風", "風に流されないように")],
        features=dict(mix=dict(types=["balls", "slide_walls", "balloons", "walls"], every=150.0, hard=0.5), landmark="goldengate", zigzag=5.0, birds=[(0, 320.0, 3), (1, 220.0, 5), (2, 170.0, 6)], winds=[(2, 0.1, 0.9, 3.0)],
                      gems=14, gem_kind="gem"),
    ),
    CourseDef(
        id="valley",
        place="スイス・ツェルマット",
        title="マッターホルン",
        subtitle="アルプスの谷を, あの山へ向かって",
        kind="valley",
        sky=SkyPalette(zenith=(0.20, 0.40, 0.80), horizon=(0.80, 0.87, 0.96),
                       cloud_shadow=(0.68, 0.74, 0.86), cloud_cover=0.58),
        sun_azimuth=160.0, sun_elevation=38.0,
        sun_color=(1.0, 0.97, 0.92), sun_intensity=9500, ambient_intensity=1.1,
        # 谷のずっと先のマッターホルンが, スタートから見えるように, 霧はうすめ.
        fog_color=(0.80, 0.86, 0.95), fog_start=260, fog_end=5600,
        seed=41,
        palette=dict(
            grass_a=(0.30, 0.52, 0.30), grass_b=(0.42, 0.60, 0.32), grass_dry=(0.60, 0.62, 0.42),
            rock=(0.52, 0.53, 0.58), rock_dark=(0.32, 0.34, 0.40), sand=(0.66, 0.66, 0.64),
            bed_shallow=(0.42, 0.78, 0.82), bed_deep=(0.12, 0.42, 0.56),
            snow=(0.94, 0.96, 1.0),
            flowers=[(1.0, 1.0, 1.0)],
        ),
        props=[("TreePine", 1.0), ("RockA", 0.6), ("RockB", 0.5), ("Chalet", 0.6)],
        backdrop=dict(color_low=(0.60, 0.68, 0.80), color_high=(0.42, 0.50, 0.66), height=(180, 420), snow=True),
        sections=[("ツェルマットの谷", "谷にそって 曲がろう. 前にマッターホルン!"), ("氷河の横風", "風に流される! 風上へ向けて"),
                  ("けわしい谷底", "急なカーブと横風")],
        features=dict(mix=dict(types=["walls", "balls", "gondolas", "slide_walls"], every=100.0, hard=0.85), landmark="matterhorn",
                      winds=[(0, 0.4, 0.95, -2.8), (1, 0.02, 0.98, 3.4)], snowballs=[(2, 80.0)], low_lane=(2,),
                      birds=[(1, 300.0, 4)], gems=14, gem_kind="gem",
                      # 雪崩のボス: 後ろから迫るのは見えないので, 前の山から雪玉が次々に落ちてくる形にした
                      # (グランドキャニオンの落石と同じ. まん中にも落ちる).
                      boss=dict(section=2, kind="avalanche", title="ボス: 雪崩",
                                hint="山から雪玉が次々に落ちてくる! 落ちる所を見て よけよう")),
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
        sections=[("金色の丘", "大きな輪で 速く飛ぼう"), ("夕日の湖", "ブーストを続けて 最高速へ"),
                  ("草原の風", "速いまま カーブを曲がれるかな")],
        features=dict(mix=dict(types=["walls", "slide_walls", "balls", "windmills"], every=190.0, hard=0.1), speed=0.93, radius=3.6, boost_every=3, gems=12, gem_kind="gem", easy=True),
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
        sections=[("雲海の入口", "雲の塔に ぶつからないように"), ("動く輪の空", "動く輪を ねらおう"),
                  ("最後の空", "今までの全部! この先は 世界の空へ")],
        features=dict(mix=dict(types=["walls", "balls", "lightning", "slide_walls"], every=95.0, hard=1.0), moving=(1,), winds=[(0, 0.3, 0.95, 2.6), (1, 0.05, 0.95, -3.2)], vortex=[(2, 190.0, 10.0)],
                      birds=[(1, 260.0, 4), (2, 170.0, 7)],
                      gems=16, gem_kind="gem",
                      boss=dict(section=2, kind="storm", title="最後のボス: 嵐の大渦",
                                hint="大渦・鳥の群れ・雲の塔. 今までの全部で, 世界の空へ!")),
    ),
]

COURSES += [
    CourseDef(
        id="jungle",
        title="熱帯の川",
        subtitle="白い岩と 透きとおった水",
        kind="jungle",
        sky=SkyPalette(zenith=(0.22, 0.52, 0.88), horizon=(0.80, 0.92, 0.96), cloud_cover=0.52,
                       cloud_shadow=(0.66, 0.76, 0.84)),
        sun_azimuth=120.0, sun_elevation=55.0,
        sun_color=(1.0, 0.97, 0.88), sun_intensity=9200, ambient_intensity=1.05,
        fog_color=(0.74, 0.88, 0.90), fog_start=80, fog_end=820,
        seed=79,
        palette=dict(
            grass_a=(0.22, 0.52, 0.22), grass_b=(0.34, 0.62, 0.24), grass_dry=(0.52, 0.64, 0.30),
            rock=(0.88, 0.84, 0.74), rock_dark=(0.70, 0.66, 0.58), sand=(0.92, 0.88, 0.74),
            bed_shallow=(0.30, 0.86, 0.78), bed_deep=(0.06, 0.52, 0.56),
            flowers=[(1.0, 0.45, 0.55), (1.0, 0.85, 0.35)],
        ),
        props=[("TreeJungle", 1.0), ("TreePalm", 0.8), ("Bush", 1.0), ("RockLime", 0.9)],
        backdrop=dict(color_low=(0.48, 0.66, 0.56), color_high=(0.36, 0.54, 0.50), height=(70, 170), snow=False),
        sections=[("岩の門", "白い岩の谷へ"), ("倒れた木のトンネル", "木の上? 下? 上下によけよう"),
                  ("滝つぼの森", "倒れた木と 高さの変わる輪")],
        features=dict(mix=dict(types=["crushers", "swing_logs", "balls", "walls"], every=135.0, hard=0.4), logs=(1, 2), waterfalls=(2,), birds=[(1, 300.0, 3), (2, 160.0, 9)], gems=14, gem_kind="gem",
                      shape="gold",
                      boss=dict(section=2, kind="waterfall", title="ボス: 大瀑布",
                                hint="滝の下は押し下げられる! 滝と倒れた木のない側へ. 鳥の群れにも注意")),
    ),
    CourseDef(
        id="nightforest",
        title="夜の森と灯り",
        subtitle="月あかりの森を ほたると飛ぶ",
        kind="forest",
        sky=SkyPalette(zenith=(0.025, 0.04, 0.12), horizon=(0.12, 0.17, 0.32), glow=(0.55, 0.62, 0.85),
                       cloud_lit=(0.32, 0.38, 0.55), cloud_shadow=(0.12, 0.15, 0.27), cloud_cover=0.70, night=True),
        sun_azimuth=8.0, sun_elevation=24.0,
        sun_color=(0.72, 0.80, 1.0), sun_intensity=3200, ambient_intensity=0.62,
        fog_color=(0.10, 0.14, 0.27), fog_start=60, fog_end=650,
        seed=83,
        palette=dict(
            grass_a=(0.22, 0.42, 0.26), grass_b=(0.30, 0.50, 0.28), grass_dry=(0.34, 0.44, 0.30),
            rock=(0.56, 0.54, 0.70), rock_dark=(0.38, 0.36, 0.52), sand=(0.50, 0.46, 0.40),
            bed_shallow=(0.2, 0.3, 0.4), bed_deep=(0.1, 0.15, 0.25), path=(0.42, 0.36, 0.30),
            flowers=[(0.95, 0.70, 0.88), (0.80, 0.86, 1.0)],
        ),
        props=[("TreeFlower", 1.0), ("TreePine", 0.9), ("RockPurple", 0.6), ("Bush", 0.8), ("LanternGround", 0.8)],
        backdrop=dict(color_low=(0.14, 0.20, 0.30), color_high=(0.10, 0.14, 0.24), height=(60, 160), snow=False),
        sections=[("灯りの小道", "空に浮かぶ灯りを 集めよう"), ("光の柱", "緑の光の柱で 高く上がろう"),
                  ("月の丘", "上昇気流で 輪から輪へ")],
        features=dict(mix=dict(types=["walls", "slide_walls", "mines"], every=95.0, hard=0.6), birds=[(0, 300.0, 2), (1, 220.0, 4), (2, 180.0, 5)], gems=20, gem_kind="lantern",
                      ambient="fireflies", shape="gold"),
    ),
    CourseDef(
        id="savanna",
        title="サバンナの川",
        subtitle="金色の草原を 六角形のゲートが続く",
        kind="savanna",
        sky=SkyPalette(zenith=(0.12, 0.38, 0.86), horizon=(0.72, 0.86, 0.98), cloud_cover=0.58),
        sun_azimuth=-150.0, sun_elevation=46.0,
        sun_color=(1.0, 0.96, 0.86), sun_intensity=9800, ambient_intensity=1.05,
        fog_color=(0.80, 0.86, 0.94), fog_start=110, fog_end=950,
        seed=97,
        palette=dict(
            grass_a=(0.84, 0.66, 0.28), grass_b=(0.92, 0.76, 0.36), grass_dry=(0.74, 0.56, 0.26),
            rock=(0.62, 0.48, 0.36), rock_dark=(0.46, 0.34, 0.26), sand=(0.80, 0.62, 0.42),
            bed_shallow=(0.42, 0.74, 0.86), bed_deep=(0.14, 0.40, 0.62),
            flowers=[(1.0, 0.92, 0.60)],
        ),
        props=[("TreeAcacia", 1.0), ("GrassTuft", 1.0), ("RockSavanna", 0.5), ("Bush", 0.4)],
        backdrop=dict(color_low=(0.62, 0.66, 0.74), color_high=(0.48, 0.52, 0.64), height=(40, 110), snow=False),
        sections=[("アカシアの川", "六角形のゲートを 続けてくぐろう"), ("分かれ道の川", "道が 2 つに! 好きな方へ"),
                  ("ゲートの列", "続けてくぐると れんぞくの点")],
        features=dict(mix=dict(types=["walls", "crushers", "balls", "slide_walls"], every=85.0, hard=0.75), shape="hex", branches=(1,), moving_all=(2,), vortex=[(1, 320.0, 7.0), (2, 200.0, 9.0)],
                      birds=[(1, 300.0, 3)], gems=14, gem_kind="gem",
                      boss=dict(section=2, kind="gates", title="ボス: 動くゲートとつむじ風",
                                hint="大きな動くゲート 3 つを くぐれ! つむじ風に近づくと流されるよ")),
    ),
    CourseDef(
        id="snowhills",
        place="日本・山梨(富士山)",
        title="富士山",
        subtitle="雪の丘を すれすれに, 富士山へ",
        kind="hills",
        sky=SkyPalette(zenith=(0.0, 0.62, 0.92), horizon=(0.66, 0.92, 1.0), glow=(1.0, 0.96, 0.86), cloud_cover=0.66),
        sun_azimuth=38.0, sun_elevation=30.0,
        sun_color=(1.0, 0.96, 0.90), sun_intensity=9400, ambient_intensity=1.3,
        # 遠くの富士山が見えるように, 霧はうすめ.
        fog_color=(0.74, 0.88, 1.0), fog_start=240, fog_end=7000,
        seed=103,
        palette=dict(
            grass_a=(0.82, 0.92, 1.0), grass_b=(0.66, 0.82, 1.0), grass_dry=(0.56, 0.74, 0.98),
            rock=(0.56, 0.70, 0.95), rock_dark=(0.38, 0.52, 0.86), sand=(0.86, 0.94, 1.0),
            bed_shallow=(0.6, 0.8, 1.0), bed_deep=(0.4, 0.6, 0.9), path=(0.72, 0.84, 0.98),
            flowers=[],
        ),
        props=[("TreePineSnow", 1.0), ("IceBlock", 0.6), ("LogPile", 0.5), ("RockIce", 0.4)],
        backdrop=dict(color_low=(0.70, 0.84, 0.98), color_high=(0.86, 0.94, 1.0), height=(60, 160), snow=True),
        sections=[("朝日の丘", "地面すれすれを飛ぶと すれすれボーナス. 前に富士山!"),
                  ("五重塔の雪原", "低く飛んで 宝石を集めよう. 右に五重塔"),
                  ("丘の波", "上り下りの丘を すれすれに")],
        features=dict(mix=dict(types=["slide_walls", "balls", "volcano", "walls"], every=80.0, hard=0.8), landmark="fuji", far_extra=2000.0, low=True, vortex=[(0, 400.0, 4.5), (1, 300.0, 5.0), (2, 240.0, 5.5)], birds=[(2, 260.0, 4)],
                      winds=[(1, 0.05, 0.95, -2.4)], gems=22, gem_kind="gem", shape="gold"),
    ),
    CourseDef(
        id="stonemeadow",
        place="フランス・パリ",
        title="パリ",
        subtitle="凱旋門をくぐり, エッフェル塔へ",
        kind="meadow",
        sky=SkyPalette(zenith=(0.22, 0.48, 0.90), horizon=(0.82, 0.88, 0.98), cloud_cover=0.58,
                       cloud_lit=(1.0, 1.0, 1.0), cloud_shadow=(0.76, 0.80, 0.92)),
        sun_azimuth=100.0, sun_elevation=42.0,
        sun_color=(1.0, 0.97, 0.90), sun_intensity=9600, ambient_intensity=1.1,
        # エッフェル塔が遠くから見えるように, 霧はうすめ.
        fog_color=(0.82, 0.87, 0.95), fog_start=220, fog_end=3400,
        seed=109,
        palette=dict(
            grass_a=(0.40, 0.62, 0.28), grass_b=(0.50, 0.70, 0.30), grass_dry=(0.62, 0.68, 0.38),
            rock=(0.70, 0.66, 0.58), rock_dark=(0.52, 0.48, 0.42), sand=(0.80, 0.76, 0.66),
            bed_shallow=(0.3, 0.6, 0.7), bed_deep=(0.1, 0.4, 0.5),
            flowers=[(1.0, 1.0, 1.0), (1.0, 0.60, 0.65)],
        ),
        props=[("TreeRound", 1.4), ("Bush", 0.4)],
        backdrop=dict(color_low=(0.62, 0.66, 0.74), color_high=(0.52, 0.56, 0.66), height=(20, 60), snow=False),
        sections=[("シャンゼリゼ通り", "宝石を集めよう. 建物にぶつからないように"),
                  ("凱旋門の近道", "門の中は せまいけど近道"),
                  ("気球の空とエッフェル塔", "気球を よけながら, エッフェル塔へ")],
        features=dict(mix=dict(types=["crushers", "cranes", "walls", "balls"], every=80.0, hard=0.85), landmark="paris", arches=(1, 2), floating=(2,),
                      birds=[(0, 300.0, 3), (1, 260.0, 5), (2, 220.0, 5)],
                      vortex=[(2, 260.0, 7.5)], gems=24, gem_kind="gem", shape="gold"),
    ),
    CourseDef(
        id="icecanyon",
        place="アメリカ・アリゾナ(グランドキャニオン)",
        title="グランドキャニオン",
        subtitle="赤い岩の大峡谷を, 川にそって",
        kind="icecanyon",
        sky=SkyPalette(zenith=(0.24, 0.48, 0.86), horizon=(0.98, 0.86, 0.72), mid=(0.70, 0.76, 0.90),
                       glow=(1.0, 0.86, 0.66), cloud_lit=(1.0, 0.94, 0.86), cloud_shadow=(0.74, 0.66, 0.70),
                       cloud_cover=0.62),
        sun_azimuth=-35.0, sun_elevation=34.0,
        sun_color=(1.0, 0.90, 0.78), sun_intensity=9800, ambient_intensity=1.15,
        fog_color=(0.92, 0.82, 0.72), fog_start=160, fog_end=1700,
        seed=113,
        palette=dict(
            grass_a=(0.62, 0.58, 0.42), grass_b=(0.70, 0.62, 0.44), grass_dry=(0.80, 0.66, 0.48),
            rock=(0.80, 0.46, 0.30), rock_dark=(0.56, 0.30, 0.22), rock_light=(0.90, 0.80, 0.64),
            sand=(0.86, 0.70, 0.52),
            bed_shallow=(0.40, 0.56, 0.42), bed_deep=(0.20, 0.36, 0.30),
            flowers=[],
        ),
        props=[("Bush", 0.8), ("RockSavanna", 0.8), ("GrassTuft", 0.5)],
        backdrop=dict(color_low=(0.78, 0.52, 0.40), color_high=(0.86, 0.66, 0.52), height=(160, 380), snow=False),
        sections=[("峡谷の入口", "谷にそって 輪をくぐろう"), ("岩の塔の林", "岩の塔を よけて. 転がる岩にも注意"),
                  ("動くゲート", "ゲートが動く! よく見てくぐろう")],
        features=dict(mix=dict(types=["crushers", "rockfall", "walls", "balls"], every=145.0, hard=0.45), landmark="grandcanyon", spikes=(1, 2), moving=(2,), snowballs=[(1, 200.0), (2, 150.0)],
                      low_lane=(1, 2), winds=[(0, 0.2, 0.9, 2.6)], gems=16, gem_kind="gem"),
    ),
]


def by_id(course_id: str) -> CourseDef:
    for c in COURSES:
        if c.id == course_id:
            return c
    raise KeyError(course_id)
