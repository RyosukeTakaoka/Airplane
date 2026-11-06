import Foundation

/// 設定画面で変えられる値. UserDefaults に JSON で保存する.
struct GameSettings: Codable, Equatable {
    enum ControlMode: String, Codable, CaseIterable, Identifiable {
        /// 画面を指でなぞる(机に置いたままでも遊べる).
        case drag
        /// iPad を傾ける.
        case tilt
        var id: String { rawValue }
        var label: String { self == .drag ? "指でなぞる" : "iPad を傾ける" }
    }

    enum Quality: String, Codable, CaseIterable, Identifiable {
        case high
        case standard
        var id: String { rawValue }
        var label: String { self == .high ? "きれい" : "かるい" }
    }

    var controlMode: ControlMode = .drag
    /// 上下を反対にする(指を下へなぞると上昇. 飛行機の操縦かんと同じ).
    var invertPitch = false
    /// 操作の感度(0.5〜1.5).
    var sensitivity: Double = 1.0
    /// 効果音の大きさ(0〜1).
    var soundVolume: Double = 0.8
    var quality: Quality = .high
    /// 最初の 1 回だけ操作の説明を出す.
    var hasSeenTutorial = false

    private static let key = "PaperPlane.settings"

    static func load() -> GameSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(GameSettings.self, from: data) else { return GameSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
