import SwiftUI

/// 画面の切り替え. どの画面を出すかは AppModel.screen で決まる.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            switch model.screen {
            case .title:
                TitleView().transition(.opacity)
            case .hangar:
                HangarView().transition(.move(edge: .trailing).combined(with: .opacity))
            case .game:
                if let game = model.game {
                    GameScreen(controller: game).transition(.opacity)
                }
            case .ranking:
                RankingView().transition(.move(edge: .trailing).combined(with: .opacity))
            case .settings:
                SettingsView().transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: model.screen)
    }
}
