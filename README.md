# かみひこうき チャレンジ(Paper Plane Challenge)

学校の休み時間にさっと遊べる, iPad 用の 3D 紙飛行機ゲーム.
紙飛行機を投げて, 川の谷・海辺・雪山・夕焼けの草原・雲の上を飛び, リングをくぐって
どこまで遠くへ行けるかを競います. ランキングは **SchoolMessage** のアカウントで参加できます.

![はるの川(静止飛行シーン)](docs/images/courses/countryside.jpg)

| 技術 | 使い方 |
|---|---|
| Swift / SwiftUI | 画面(タイトル・機体とコースの選択・数字の表示・結果・ランキング・設定) |
| RealityKit | 3D の描画(ARView を AR なしで使用). 霧は Metal の後処理で自前 |
| Blender(Python スクリプト) | 紙飛行機・木・岩・雲の塔・リング・空のドームのモデル(USDZ), 空・雲・地面の画像, コースのデータ |
| CloudKit | SchoolMessage と同じコンテナで, ログインとランキング |

Unity / Unreal Engine は使っていません.

## 遊び方

1. **あそぶ** → 紙飛行機とコースを選んで **とばす!**
2. 画面を **上へはじいて** 投げる(はじく速さで強さが変わる. 軽くタップしても投げられる)
3. 飛んだら **指でなぞって** 操縦. 上へなぞると機首が上がり, 左右で曲がる. 指をはなすとまっすぐ
   (設定で「iPad を傾ける」操作や, 上下の反転にもできる)
4. リングをくぐると加速. 真ん中を通ると **パーフェクト**, 続けてくぐると **れんぞく** の点
5. 上昇気流(白い粒が上がっている柱)に入ると高く上がれる
6. 地面か水に着いたら終わり. 飛距離 + リング + れんぞく + ゴールの点がスコア

| 紙飛行機 | 特徴 |
|---|---|
| ダート(ノートの罫線紙) | 速い. まっすぐ遠くへ. 曲がるのは苦手 |
| グライダー(水色の折り紙) | ゆっくり長く浮く. 上昇気流が得意 |
| スタント(千代紙・青海波) | くるっとよく曲がる. 少し落ちやすい |

| コース | むずかしさ |
|---|---|
| 夕焼けの草原(金色の草原と湖) | ★ |
| はるの川(桜の咲く川の谷) | ★★ |
| 雪山の谷(けわしい谷を川にそって) | ★★ |
| 雲の上(雲海と雲の塔) | ★★★ |
| あおい海辺(崖と岩の柱のあいだ) | ★★★ |

## 動かすまで(Mac で)

1. `PaperPlane.xcodeproj` を Xcode 16 以降で開く
2. **Signing & Capabilities** で Team を SchoolMessage と同じ(`5B2NQ74986`)にする
3. iPad(iPadOS 18 以降)をつないで実行
4. ランキングを使うには, CloudKit Console で `PaperPlaneScore` を用意する
   → [`docs/SCHOOLMESSAGE.md`](docs/SCHOOLMESSAGE.md)

詳しい手順と, うまくいかないときの確認は [`docs/SETUP.md`](docs/SETUP.md).

## 構成

```
PaperPlane/
  App/          起動, アプリ全体の状態(AppModel), 設定, コースの一覧
  Core/         ★ 描画から独立した「頭脳」. Linux でもテストできる
    Flight/       紙飛行機の性能表と空力モデル(揚力・抗力・重力・風・失速)
    Course/       コースの JSON, 高さマップ, 当たり判定と風, 地形メッシュの組み立て
    Game/         1 回のフライトの進行, リング判定, スコア
    Camera/       追いかけカメラ
    Math/         ベクトル・ノイズ
  Rendering/    RealityKit: 景色の組み立て, 材質, 演出, 後処理(霧)
  Game/         FlightController(物理・描画・音・画面をつなぐ)
  Features/     SwiftUI の画面
  Services/     SchoolMessage 連携(CloudKit), 記録, 効果音(その場で合成), 傾き操作
  Resources/    Blender で作ったモデル・画像・コースのデータ
Tools/blender/  アセットを作る Python スクリプト(Blender を Python から使う)
Tests/          Core のテスト(`swift test`)
docs/           設計・手順・確認画像
```

- **物理と描画を分けている**: `Core/` は RealityKit も SwiftUI も知らない. 同じ入力なら同じ結果.
  だから自動操縦で全コースを飛ばすテスト(`CourseBalanceTests`)が書ける.
- **見た目と当たり判定は同じデータから**: Blender のスクリプトが高さの関数から地面の画像・
  高さマップ・小物の配置を作り, アプリは同じ高さマップから地形のメッシュと当たり判定を作る.

## ドキュメント

| ファイル | 内容 |
|---|---|
| [`docs/GRAPHICS.md`](docs/GRAPHICS.md) | グラフィックの作り方(Blender → USDZ → RealityKit)と確認画像 |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | コードの設計, 飛行物理, カメラ, 性能の工夫 |
| [`docs/SCHOOLMESSAGE.md`](docs/SCHOOLMESSAGE.md) | SchoolMessage とのログイン・ランキング連携, CloudKit の準備 |
| [`docs/SETUP.md`](docs/SETUP.md) | Mac でのビルド, アセットの作り直し, テストの実行 |

## 現状(正直に)

- **Xcode でのビルドと, iPad 実機での確認はまだしていません.** この作業は Linux の環境で
  行ったため, Apple の機能(RealityKit・SwiftUI・CloudKit)を使う部分はコンパイルできていません.
  最初のビルドでエラーが出たら, その内容を教えてもらえれば直します
  (気をつけて書いた部分の一覧は [`docs/SETUP.md`](docs/SETUP.md) の「最初のビルドで確かめること」).
- `Core/`(物理・コース・リング・スコア・カメラ・地形メッシュ)は Linux の Swift 6.0 で
  ビルドし, **25 個のテストがすべて通っています**.
- グラフィックは Blender で同じ材料から組み立てた「静止飛行シーン」を描いて確かめました
  (`docs/images/`). RealityKit の光の計算は Blender と違うので, 実機では色や明るさが
  少し変わります. 実機で画面を撮って調整するのが次の一歩です.
