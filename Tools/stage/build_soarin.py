"""ソアリンの映像ステージのデータ(PaperPlane/Resources/Courses/soarin.json)を作る.

使い方:
    python3 Tools/stage/build_soarin.py

時刻は GoogleEarth リポジトリの `AI版/ソアリンの動かし方_キュー表.md`(1 分 50.9 秒の版)から.
映像を作り直して時刻が変わったら, SECTIONS の秒と, 下の輪の並びの秒を直して, もう一度動かす.

座標: じゅうたんが動く面の上で, x は右(-4.2〜4.2 m), y は上(-2.3〜2.3 m).
輪は, その時刻にじゅうたんの面を通る. 映像の動き(左右に曲がる・急降下する など)に
合わせて, 輪の並び方を決めてある.
"""
import json
import math
import os

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "PaperPlane", "Resources", "Courses", "soarin.json")

# (名前, 始まり, 終わり, 遊べるか, クリアに必要な割合, 案内)
SECTIONS = [
    ("ニューヨーク", 12.7, 27.7, True, 0.6, "ビルの間を左右に! 最後は上へ"),
    ("滝", 27.7, 32.7, True, 0.6, "しぶきの中へ, まっすぐ"),
    ("ヴェネツィア", 32.7, 39.4, True, 0.6, "運河へ下りていこう"),
    ("ドバイ", 39.4, 51.9, True, 0.6, "上がって, 塔のそばを"),
    ("香港", 51.9, 60.1, True, 0.6, "夜景の上を, ゆったりと"),
    ("ピラミッド", 60.1, 71.5, True, 0.6, "急降下! スフィンクスの間をぬけて, 壁にそって上へ"),
    ("砂漠と魔法のランプ", 71.5, 90.9, False, 0.0, "ランプが…!"),
    ("帰り道", 90.9, 110.9, True, 0.5, "おうちへ帰ろう"),
]
# 画面の右上に出す「いまいる場所」.
PLACES = {"ニューヨーク": "アメリカ・ニューヨーク", "滝": "アイスランドの滝", "ヴェネツィア": "イタリア・ヴェネツィア",
          "ドバイ": "アラブ首長国連邦・ドバイ", "香港": "中国・香港", "ピラミッド": "エジプト・ギザ",
          "砂漠と魔法のランプ": "アラビアの砂漠", "帰り道": "日本・西宮(関学)"}
DURATION = 118.9   # 1:50.9 + スペシャルサンクス 8 秒

targets = []


def ring(t, x, y, kind="ring", r=1.15):
    targets.append(dict(t=round(t, 2), x=round(max(-4.0, min(4.0, x)), 2), y=round(max(-2.1, min(2.1, y)), 2),
                        r=r, kind=kind))


# 1. ニューヨーク: 13〜20.7 秒はビルの間を左右に(スラローム). 23 秒ごろ屋上をこえて上昇.
for k in range(8):
    t = 13.6 + k * 0.95
    ring(t, 2.6 * math.sin(k * 1.25), -0.3 + 0.35 * math.cos(k * 0.9), "boost" if k == 4 else "ring")
for k in range(5):
    t = 21.6 + k * 0.85
    ring(t, 0.6 * math.sin(k), -1.0 + k * 0.75, "boost" if k == 4 else "ring")
# 2. 滝: 川の上 → 31 秒でしぶきへつっこむ(少し下へ).
for k in range(5):
    ring(28.3 + k * 0.75, -1.2 + k * 0.6, 0.4 - k * 0.35, "boost" if k == 4 else "ring")
# 3. ヴェネツィア: 高い所から運河へ下りる → 運河の上.
for k in range(7):
    t = 33.4 + k * 0.85
    y = 1.6 - min(k, 4) * 0.8
    ring(t, 1.8 * math.sin(k * 0.8 + 0.5), y, "boost" if k == 6 else "ring")
# 4. ドバイ: 進みながら上がる → 46.5 秒からブルジュ・ハリファへ(右へ寄る).
for k in range(6):
    ring(40.3 + k * 0.9, -1.5 + k * 0.3, -1.4 + k * 0.6)
for k in range(7):
    t = 46.2 + k * 0.75
    ring(t, 1.0 + k * 0.4, 1.2 - 0.25 * k, "boost" if k == 3 else "ring")
# 5. 香港: ゆっくり大きく波を描く.
for k in range(7):
    t = 52.6 + k * 1.05
    ring(t, 3.0 * math.sin(k * 0.7), 0.8 * math.cos(k * 1.1), "boost" if k == 6 else "ring")
# 6. ピラミッド: 61.0 急降下(上 → 下へ), 62.8 低く, 64.6 から壁にそって上昇, 70.3 てっぺんをこえる.
for k in range(4):
    ring(60.8 + k * 0.5, 0.0, 1.9 - k * 1.25, "boost" if k == 3 else "ring")
for k in range(3):
    ring(63.0 + k * 0.55, -0.9 + k * 0.9, -1.9)
for k in range(7):
    t = 64.9 + k * 0.85
    ring(t, 0.5 * math.sin(k * 1.4), -1.5 + k * 0.55, "boost" if k == 6 else "ring")
# 7. 砂漠と魔法のランプ: 見るだけ.
# 8. 帰り道: 後ろへ引っぱられて上昇(90.9〜95.9) → 関学の上空から窓へ下りる(96.5〜102.9).
for k in range(5):
    ring(91.6 + k * 0.85, 1.5 * math.sin(k * 1.3), -1.0 + k * 0.5)
for k in range(6):
    ring(97.0 + k * 0.95, -1.2 + k * 0.45, 1.2 - k * 0.55, "boost" if k == 5 else "ring")

data = dict(
    id="soarin", title="世界をめぐる空の旅", subtitle="ソアリンの映像の中を飛ぶ",
    video="Soarin", videoExt="mp4", duration=DURATION,
    sections=[dict(title=n, start=a, end=b, playable=p, clearRatio=c, hint=h, place=PLACES.get(n))
              for n, a, b, p, c, h in SECTIONS],
    targets=sorted(targets, key=lambda d: d["t"]),
)
with open(OUT, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=1)
print("targets:", len(targets))
