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

/// ワープ中のカード: クリアしたワールドの★と宝石, 次のワールドの名前.
struct WarpCardView: View {
    let card: AppModel.WarpCard

    var body: some View {
        ZStack {
            LinearGradient(colors: [.white, Color(red: 0.92, green: 0.88, blue: 1.0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Text("\(card.clearedTitle) クリア!").font(Theme.font(40)).foregroundStyle(Theme.coral)
                HStack(spacing: 18) {
                    ForEach(Array(card.stars.enumerated()), id: \.offset) { i, s in
                        VStack(spacing: 2) {
                            Text("区間 \(i + 1)").font(Theme.font(13, .bold)).opacity(0.6)
                            Stars(count: s)
                        }
                    }
                }
                if card.gemTotal > 0 {
                    Label("宝石 \(card.gems) / \(card.gemTotal)", systemImage: "diamond.fill")
                        .font(Theme.font(20)).foregroundStyle(Theme.sky)
                }
                Image(systemName: "arrow.down").font(.system(size: 26, weight: .black)).opacity(0.4)
                Text("つぎは  \(card.nextTitle)").font(Theme.font(30))
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 30, corner: 28)
        }
    }
}
