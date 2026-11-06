import Foundation

/// スコアの内訳. ランキングには `total` を使う.
struct ScoreBreakdown: Equatable, Codable {
    /// 飛距離(m).
    var distance: Float = 0
    var rings = 0
    var perfectRings = 0
    /// 最大の連続リング数.
    var bestCombo = 0
    /// 連続リングで増えた点の合計.
    var comboPoints = 0
    var finished = false
    /// ゴールした時の残り時間による点.
    var timeBonus = 0
    /// 飛んでいた時間(秒).
    var flightTime: Float = 0
    /// 集めた宝石・灯り.
    var gems = 0
    /// 地面すれすれを飛んだ時間(秒. 「すれすれボーナス」のコースだけ).
    var lowFlyTime: Float = 0

    static let pointsPerRing = 50
    static let pointsPerPerfect = 25
    static let finishBonus = 500
    /// 連続 3 個目から, 1 個ごとに (連続数 × これ) 点.
    static let comboStep = 10
    static let pointsPerGem = 100
    /// すれすれ 1 秒あたりの点.
    static let lowFlyRate: Float = 20

    var distancePoints: Int { Int(distance.rounded(.down)) }
    var ringPoints: Int { rings * Self.pointsPerRing + perfectRings * Self.pointsPerPerfect }

    var lowFlyPoints: Int { Int(lowFlyTime * Self.lowFlyRate) }

    var total: Int {
        distancePoints + ringPoints + comboPoints + (finished ? Self.finishBonus : 0) + timeBonus
            + gems * Self.pointsPerGem + lowFlyPoints
    }

    /// 「ゴールまでの目安時間」より早いほど点が入る.
    static func timeBonus(for time: Float, courseLength: Float) -> Int {
        let target = courseLength / 14
        return max(0, Int(((target - time) * 12).rounded()))
    }

    /// そのコースで理論上とれる最高点(ランキングに送る前の簡単な確認に使う).
    static func maximumPossible(courseLength: Float, ringCount: Int, gemCount: Int = 0) -> Int {
        let combo = (3...max(3, ringCount)).reduce(0) { $0 + $1 * comboStep }
        let fastest = courseLength / 34
        // すれすれは, コースの全部を最高の速さで飛んだときの時間まで.
        let lowFly = Int(courseLength / 20 * lowFlyRate)
        return Int(courseLength) + 300 + ringCount * (pointsPerRing + pointsPerPerfect) + combo + finishBonus
            + timeBonus(for: fastest, courseLength: courseLength) + gemCount * pointsPerGem + lowFly
    }
}

/// 連続リング(コンボ)を数える.
struct ComboCounter: Equatable, Codable {
    private(set) var current = 0
    private(set) var best = 0

    /// リングをくぐった. 増えたコンボ点を返す.
    mutating func hit() -> Int {
        current += 1
        best = max(best, current)
        return current >= 3 ? current * ScoreBreakdown.comboStep : 0
    }

    mutating func miss() { current = 0 }
}
