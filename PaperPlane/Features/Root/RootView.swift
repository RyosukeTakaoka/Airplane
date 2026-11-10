import SwiftUI

/// 画面の切り替え. どの画面を出すかは AppModel.screen で決まる.
/// ワープのあいだは, ワールドの結果のカードを白い画面の上に重ねる.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            switch model.screen {
            case .title:
                TitleView().transition(.opacity)
            case .worlds:
                WorldSelectView().transition(.move(edge: .trailing).combined(with: .opacity))
            case .game:
                if let game = model.game {
                    GameScreen(controller: game)
                        .id(ObjectIdentifier(game))
                        .transition(.opacity)
                } else if let video = model.video {
                    VideoStageScreen(controller: video)
                        .id(ObjectIdentifier(video))
                        .transition(.opacity)
                }
            case .ranking:
                RankingView().transition(.move(edge: .trailing).combined(with: .opacity))
            case .settings:
                SettingsView().transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let card = model.warpCard {
                WarpCardView(card: card)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: model.screen)
        .animation(.easeInOut(duration: 0.6), value: model.warpCard)
    }
}

/// ワープ中のカード: クリアしたワールドの点・ミス・★と宝石, ランキングの送信の結果, 次のワールドの名前.
struct WarpCardView: View {
    @Environment(AppModel.self) private var model
    let card: AppModel.WarpCard

    var body: some View {
        ZStack {
            LinearGradient(colors: [.white, Color(red: 0.92, green: 0.88, blue: 1.0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Text("\(card.clearedTitle) クリア!").font(Theme.font(40)).foregroundStyle(Theme.coral)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(card.score)").font(Theme.font(46)).monospacedDigit()
                    Text("点").font(Theme.font(22))
                    if card.isBest {
                        Text("自己ベスト!").font(Theme.font(18)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .background(Capsule().fill(Theme.gold))
                    }
                }
                Text(card.misses == 0 ? "ノーミス!" : "ミス \(card.misses) 回(-\(card.misses * ScoreBreakdown.pointsPerMiss) 点)")
                    .font(Theme.font(18, .bold))
                    .foregroundStyle(card.misses == 0 ? Theme.leaf : Theme.coral)
                HStack(spacing: 18) {
                    ForEach(Array(card.stars.enumerated()), id: \.offset) { i, s in
                        VStack(spacing: 2) {
                            Text("区間 \(i + 1)").font(Theme.font(13, .bold)).opacity(0.6)
                            Stars(count: s)
                        }
                    }
                }
                Text("★ = クリア・輪を 8 割・ノーミス").font(Theme.font(12, .bold)).opacity(0.55)
                if card.gemTotal > 0 {
                    Label("宝石 \(card.gems) / \(card.gemTotal)", systemImage: "diamond.fill")
                        .font(Theme.font(20)).foregroundStyle(Theme.sky)
                }
                switch model.submitStatus {
                case .sending:
                    Text("ランキングに送っています…").font(Theme.font(14, .bold)).opacity(0.6)
                case .done(let message):
                    Text(message).font(Theme.font(14, .bold)).opacity(0.75)
                case .idle:
                    EmptyView()
                }
                Image(systemName: "arrow.down").font(.system(size: 26, weight: .black)).opacity(0.4)
                Text("つぎは  \(card.nextTitle)").font(Theme.font(30))
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 30, corner: 28)
        }
    }
}
