import SwiftUI

/// 設定: 操作・音・画質・SchoolMessage 連携.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    private var difficultyNote: String {
        switch model.settings.difficulty {
        case .easy: return "失速しにくく, 地面に触れても飛び続けられる. 魔法の力が強い"
        case .normal: return "失速の手前で助けが入る. 軽く地面に触れても大丈夫"
        case .hard: return "前の紙飛行機と同じきびしさ. 魔法の力なし"
        }
    }

    var body: some View {
        @Bindable var bindable = model
        ZStack {
            SkyBackground(imageName: "Course_sunset").blur(radius: 8)
            VStack(spacing: 16) {
                HStack {
                    BackButton { model.screen = .title }
                    Spacer()
                }
                HStack(alignment: .top, spacing: 16) {
                    // 項目が多いので, 高さが足りないときはスクロールする.
                    ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        LabelTab(text: "むずかしさ")
                        Picker("むずかしさ", selection: $bindable.settings.difficulty) {
                            ForEach(Difficulty.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text(difficultyNote).font(Theme.font(12, .bold)).opacity(0.6)
                        VStack(alignment: .leading) {
                            Text("曲がる強さ").font(Theme.font(17))
                            Picker("曲がる強さ", selection: $bindable.settings.turnFeel) {
                                ForEach(TurnFeel.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }
                        Toggle(isOn: $bindable.settings.unlockAll) {
                            VStack(alignment: .leading) {
                                Text("全部のステージを選べる").font(Theme.font(17))
                                Text("ためしに遊ぶとき用. オフにすると, クリアした次のステージだけ選べる").font(Theme.font(12, .bold)).opacity(0.6)
                            }
                        }
                        LabelTab(text: "そうさ")
                        Toggle(isOn: $bindable.settings.verticalControl) {
                            VStack(alignment: .leading) {
                                Text("上下も操作する").font(Theme.font(17))
                                Text("オフ: 左右だけ(高さはコースに合わせて自動). オン: 上下も. 高すぎる所へは上がれません")
                                    .font(Theme.font(12, .bold)).opacity(0.6)
                            }
                        }
                        Picker("操作", selection: $bindable.settings.controlMode) {
                            ForEach(GameSettings.ControlMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Toggle(isOn: $bindable.settings.invertPitch) {
                            VStack(alignment: .leading) {
                                Text("上下を反対にする").font(Theme.font(17))
                                Text("下へなぞる(手前に傾ける)と上昇. 本物の飛行機と同じ").font(Theme.font(12, .bold)).opacity(0.6)
                            }
                        }
                        VStack(alignment: .leading) {
                            Text("感度").font(Theme.font(17))
                            Slider(value: $bindable.settings.sensitivity, in: 0.5...1.5)
                        }
                        LabelTab(text: "音と画面")
                        VStack(alignment: .leading) {
                            Text("効果音の大きさ").font(Theme.font(17))
                            Slider(value: $bindable.settings.soundVolume, in: 0...1)
                            Text("iPad の消音スイッチ(またはコントロールセンターの消音)がオンのときは鳴りません")
                                .font(Theme.font(12, .bold)).opacity(0.6)
                        }
                        Picker("画質", selection: $bindable.settings.quality) {
                            ForEach(GameSettings.Quality.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Text("「かるい」は木と雲を減らし, 影を短くします(古い iPad 向け)")
                            .font(Theme.font(12, .bold)).opacity(0.6)
                    }
                    .foregroundStyle(Theme.ink)
                    .paperPanel(padding: 18)
                    .padding(4)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        LabelTab(text: "SchoolMessage 連携")
                        AccountChip()
                        Text("""
                        この iPad の iCloud で SchoolMessage に登録していれば, 自動でログインします. \
                        パスワードの入力はいりません.
                        ランキングには SchoolMessage の表示名で載ります. 記録はこの iPad にも保存されます.
                        """)
                        .font(Theme.font(14, .bold))
                        .opacity(0.8)
                        Button("もう一度たしかめる") { Task { await model.account.refresh() } }
                            .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 17))
                    }
                    .foregroundStyle(Theme.ink)
                    .paperPanel(padding: 18)
                    .frame(width: 380)
                }
            }
            .padding(24)
        }
    }
}
