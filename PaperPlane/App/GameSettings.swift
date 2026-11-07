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
    /// むずかしさ(失速の助け・地面の助け・ぶつかる大きさ).
    var difficulty: Difficulty = .normal
    /// 曲がる強さ.
    var turnFeel: TurnFeel = .normal
    /// 曲がる強さを, 最初に選んでもらったか.
    var hasChosenTurnFeel = false
    /// 上下も自分で操作する(オフ = 左右だけ. 高さはコースに合わせて自動).
    var verticalControl = false
    /// 全部のステージを, はじめから選べるようにする(ためしに遊ぶとき用. あとで「せってい」で切れる).
    var unlockAll = true

    var tuning: FlightTuning { FlightTuning(difficulty: difficulty, turn: turnFeel, autoAltitude: !verticalControl) }

    private static let key = "PaperPlane.settings"

    init() {}

    /// 前の版で保存した設定(新しい項目が無い)も読めるように, 無い項目は既定の値にする.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GameSettings()
        controlMode = try c.decodeIfPresent(ControlMode.self, forKey: .controlMode) ?? d.controlMode
        invertPitch = try c.decodeIfPresent(Bool.self, forKey: .invertPitch) ?? d.invertPitch
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? d.sensitivity
        soundVolume = try c.decodeIfPresent(Double.self, forKey: .soundVolume) ?? d.soundVolume
        quality = try c.decodeIfPresent(Quality.self, forKey: .quality) ?? d.quality
        hasSeenTutorial = try c.decodeIfPresent(Bool.self, forKey: .hasSeenTutorial) ?? d.hasSeenTutorial
        difficulty = try c.decodeIfPresent(Difficulty.self, forKey: .difficulty) ?? d.difficulty
        turnFeel = try c.decodeIfPresent(TurnFeel.self, forKey: .turnFeel) ?? d.turnFeel
        hasChosenTurnFeel = try c.decodeIfPresent(Bool.self, forKey: .hasChosenTurnFeel) ?? d.hasChosenTurnFeel
        unlockAll = try c.decodeIfPresent(Bool.self, forKey: .unlockAll) ?? d.unlockAll
        verticalControl = try c.decodeIfPresent(Bool.self, forKey: .verticalControl) ?? d.verticalControl
    }

    static func load() -> GameSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(GameSettings.self, from: data) else { return GameSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
