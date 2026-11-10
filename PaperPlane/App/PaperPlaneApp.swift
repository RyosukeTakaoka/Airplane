import SwiftUI

/// 石油王の旅(魔法のじゅうたんで, 世界をめぐる空の旅).
///
/// iPad 用の 3D の空の旅ゲーム. 11 のワールドを飛び, 最後はソアリンの映像の中を飛ぶ.
/// 画面は SwiftUI, 3D は RealityKit, 物理などのルールは `Core/`(描画から独立).
@main
struct PaperPlaneApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.light)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
                .task { await model.onLaunch() }
        }
        .onChange(of: scenePhase) { _, phase in
            // ホーム画面に戻る・ほかのアプリへ移る・画面が消える: その瞬間を保存して, 一時停止.
            if phase != .active { model.suspendNow() }
        }
    }
}
