import SwiftUI

/// かみひこうき チャレンジ.
///
/// 休み時間にさっと遊べる, iPad 用の 3D 紙飛行機ゲーム.
/// 画面は SwiftUI, 3D は RealityKit, 物理などのルールは `Core/`(描画から独立).
@main
struct PaperPlaneApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.light)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
                .task { await model.onLaunch() }
        }
    }
}
