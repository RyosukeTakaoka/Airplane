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
    /// 失敗した回数(1 回ごとに点が減る). 区間をぬけたときに, そこまでの回数が入る.
    var misses = 0

    static let pointsPerRing = 50
    static let pointsPerPerfect = 25
    static let finishBonus = 500
    /// 連続 3 個目から, 1 個ごとに (連続数 × これ) 点(連続数は comboCap まで).
    static let comboStep = 10
    static let pointsPerGem = 100
    /// 失敗 1 回で減る点.
    static let pointsPerMiss = 300
    /// 連続ボーナスは, この連続数で頭打ち(1 個のがしただけで, 点が大きく減りすぎないように).
    static let comboCap = 10

    var distancePoints: Int { Int(distance.rounded(.down)) }
    var ringPoints: Int { rings * Self.pointsPerRing + perfectRings * Self.pointsPerPerfect }

    var total: Int {
        max(0, distancePoints + ringPoints + comboPoints + (finished ? Self.finishBonus : 0) + timeBonus
            + gems * Self.pointsPerGem - misses * Self.pointsPerMiss)
    }

    init() {}

    /// 前の版で保存した記録(misses が無い)も読めるようにする.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        distance = try c.decode(Float.self, forKey: .distance)
        rings = try c.decode(Int.self, forKey: .rings)
        perfectRings = try c.decode(Int.self, forKey: .perfectRings)
        bestCombo = try c.decode(Int.self, forKey: .bestCombo)
        comboPoints = try c.decode(Int.self, forKey: .comboPoints)
        finished = try c.decode(Bool.self, forKey: .finished)
        timeBonus = try c.decodeIfPresent(Int.self, forKey: .timeBonus) ?? 0
        flightTime = try c.decodeIfPresent(Float.self, forKey: .flightTime) ?? 0
        gems = try c.decodeIfPresent(Int.self, forKey: .gems) ?? 0
        misses = try c.decodeIfPresent(Int.self, forKey: .misses) ?? 0
    }

    /// 「ゴールまでの目安時間」より早いほど点が入る.
    static func timeBonus(for time: Float, courseLength: Float) -> Int {
        let target = courseLength / 14
        return max(0, Int(((target - time) * 12).rounded()))
    }

    /// そのコースで理論上とれる最高点(ランキングに送る前の簡単な確認に使う).
    /// (前の版の記録も消えないように, 連続ボーナスの頭打ち・タイムボーナスの廃止の前の, ゆるい上限のまま.)
    static func maximumPossible(courseLength: Float, ringCount: Int, gemCount: Int = 0) -> Int {
        let combo = (3...max(3, ringCount)).reduce(0) { $0 + $1 * comboStep }
        let fastest = courseLength / 34
        return Int(courseLength) + 300 + ringCount * (pointsPerRing + pointsPerPerfect) + combo + finishBonus
            + timeBonus(for: fastest, courseLength: courseLength) + gemCount * pointsPerGem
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
        return current >= 3 ? min(current, ScoreBreakdown.comboCap) * ScoreBreakdown.comboStep : 0
    }

    mutating func miss() { current = 0 }
}
