# 動かすまでの手順

## 1. アプリをビルドする(Mac)

1. Xcode 16 以降で `PaperPlane.xcodeproj` を開く
   (リポジトリの直下にある `Package.swift` はテスト用. Xcode ではプロジェクトの方を開く)
2. ターゲット **PaperPlane** → **Signing & Capabilities**
   - Team: SchoolMessage と同じチーム(`5B2NQ74986`)
   - Bundle Identifier: `app.takaoka.com.paperplane`(変えてもよい)
   - iCloud → CloudKit → コンテナ `iCloud.com.schoolmessage.app` にチェック
     (ここが SchoolMessage と同じであることが連携の条件. `docs/SCHOOLMESSAGE.md`)
3. 実行先を iPad(iPadOS 18 以降)にして ▶︎
   - シミュレータでも動きますが, 3D の速さや見た目は実機で確かめてください

`PaperPlane/` フォルダは Xcode 16 の「フォルダ同期」で取り込んでいるので, ファイルを
足すだけでプロジェクトに入ります(SchoolMessage と同じ方式).

## 2. 最初のビルドで確かめること

この版は Linux の環境で書いたため, Apple の機能を使う部分はまだコンパイルしていません.
次の API は存在と使い方を確かめながら書きましたが, もしエラーになったら教えてください.

| 場所 | 使っている API |
|---|---|
| `Rendering/SceneDirector.swift` | `ARView(frame:cameraMode:automaticallyConfigureSession:)`, `renderOptions`, `EnvironmentResource.generate(fromEquirectangular:)`, `DirectionalLightComponent.Shadow` |
| `Rendering/PostProcess/PostProcessor.swift` | `ARView.renderCallbacks.postProcess`, `PostProcessContext`(`sourceDepthTexture`, `projection`) |
| `Rendering/FlightEffects.swift`, `CourseScene.swift` | `ParticleEmitterComponent`(`burst()`, `burstCount`, `emitterShape` など. iPadOS 18) |
| `Rendering/AssetLibrary.swift` | `MeshResource.contents`(`instances`, `models`, `parts`)から頂点を読む |
| `Services/SchoolMessage/*.swift` | `CKContainer.accountStatus()`, `userRecordID()`, `CKDatabase.records(matching:resultsLimit:)` |

実機で見たときに確かめたいこと:

- 地面の画像の向き: 川の絵と実際の川の位置が合っているか(UV の上下は起動時に自動で判定する.
  `AssetLibrary.detectUVOrigin`)
- 霧: 遠くの山がうっすら空の色に溶けているか. 真っ白・真っ黒になる場合は
  `PostProcessor` の `fogMax` を下げるか, `SceneDirector.install` の `processor.attach` をやめると霧なしで表示できる
- 傾き操作の向き(左右・上下)が逆になっていないか(`Services/Input/MotionInput.swift`)
- 明るさ: 白く飛ぶ・暗すぎるときは `SceneDirector` の `sunIntensityScale`(太陽)と
  `ambientExposureOffset`(空からの光)を調整する. 材質の色やつやは `Rendering/Materials.swift`
- 速さ: 「きれい」で 60fps が出ない古い iPad では, 設定の画質を「かるい」に

## 3. Core のテスト(Mac でも Linux でも)

```sh
swift test
```

飛行物理・コースの読み込み・リング判定・スコア・カメラ・地形メッシュのテストと,
自動操縦で 5 コース × 3 機を飛ばす釣り合いのテスト(結果の表が出ます)が動きます.

## 4. グラフィック・コースを作り直す(Blender)

アセットはすべて Python スクリプトで作っているので, 数字を変えて何度でも作り直せます.
Blender を Python のモジュールとして使います(Blender の画面は開きません).

```sh
python3.13 -m venv .venv && . .venv/bin/activate
pip install bpy==5.2.3                      # Blender 5.2 (Python 3.13 用)

python Tools/blender/build_carpet.py --render  # じゅうたん(3 色)・ゲート・宝石・灯り(USDZ)+ 確認画像
python Tools/blender/build_sky.py               # 空・雲・エフェクトの画像
python Tools/blender/build_courses.py           # 小物の USDZ・地面の画像・高さマップ・ワールドの JSON(11 個で約 7 分)
python Tools/blender/build_courses.py --json-only   # 配置(輪・障害物・宝石)だけ作り直す(数秒)
python Tools/blender/preview_course.py --all    # 静止飛行シーンの確認画像(docs/images/courses)
python Tools/blender/render_assets.py           # ワールドとじゅうたんの絵(アセットカタログ)
python Tools/blender/render_icon.py             # アプリのアイコン
python3 Tools/stage/build_soarin.py             # ソアリンの映像のステージの輪と区間(docs/SOARIN.md)
```

ワールドの雰囲気(空の色・太陽・霧・地面の色・木の種類)と仕掛け(区間の名前・輪の形・障害物・宝石・横風)は
`Tools/blender/course_defs.py`, 地形の形は `Tools/blender/terrain.py`, 輪・障害物・宝石の並べ方は
`Tools/blender/layout.py` で変えられます. 作り直したら `swift test` で, 自動操縦で全ワールドを
最後まで飛べるか(`CourseBalanceTests`)を確かめてください.

## 5. ソアリンの映像

`PaperPlane/Resources/Video/Soarin.mp4` に置きます(Git には入れない). くわしくは [`SOARIN.md`](SOARIN.md).
