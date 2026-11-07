import Foundation

/// リング(ゲート)をくぐったかどうかを調べる.
///
/// 1 コマで動いた線分(前の位置 → 今の位置)が, リングの面を横切ったかを見る.
/// 横切った点がリングの内側ならくぐった, 外側なら外した, とする.
/// 速くても「すり抜け」が起きない. 動くゲートは, その時刻の位置で調べる.
struct RingTracker: Equatable {
    enum Result: Equatable {
        /// くぐった. perfect は真ん中近くを通ったとき.
        case passed(index: Int, perfect: Bool, boost: Bool)
        case missed(index: Int)
    }

    let rings: [CourseData.Ring]
    private(set) var collected: Set<Int> = []
    private(set) var missed: Set<Int> = []

    /// 真ん中近く(半径のこの割合以内)を通ると「パーフェクト」.
    static let perfectRatio: Float = 0.38
    /// 当たり判定は, リングの見た目より大きくする: 輪に触れただけでも「くぐった」.
    /// (半径の 1.25 倍 + じゅうたんの横はばの半分. じゅうたんのはしが輪にかかれば取れる.)
    static let hitRatio: Float = 1.25
    static let carpetMargin: Float = 0.6

    init(rings: [CourseData.Ring]) { self.rings = rings }

    var collectedCount: Int { collected.count }

    mutating func update(from a: Vec3, to b: Vec3, time: Float = 0) -> [Result] {
        var results: [Result] = []
        for (i, ring) in rings.enumerated() where !collected.contains(i) && !missed.contains(i) {
            let n = ring.facing
            let c = ring.position(at: time)
            let da = (a - c).dot(n)
            let db = (b - c).dot(n)
            // 面の手前(da < 0)から向こう(db >= 0)へ進んだときだけ.
            guard da < 0, db >= 0 else { continue }
            let t = da / (da - db)
            let hit = a + (b - a) * t
            let dist = (hit - c).length
            if dist <= ring.r * Self.hitRatio + Self.carpetMargin {
                collected.insert(i)
                results.append(.passed(index: i, perfect: dist <= ring.r * Self.perfectRatio, boost: ring.isBoost))
            } else if dist < (ring.branch == nil ? 60 : 14) {
                // 近くを通り過ぎた: 外した. 遠いときは, 曲がりくねった道で別のリングの面を
                // 横切っただけなので数えない. 分かれ道の輪は, すぐそばを通ったときだけ.
                missed.insert(i)
                results.append(.missed(index: i))
            }
        }
        return results
    }

    /// 次にねらうリング(まだ取っても外してもいないもののうち, 一番手前).
    func nextRingIndex(after position: Vec3, time: Float = 0) -> Int? {
        for (i, ring) in rings.enumerated() where !collected.contains(i) && !missed.contains(i) {
            if (position - ring.position(at: time)).dot(ring.facing) < 0 { return i }
        }
        return nil
    }

    /// チェックポイントからやり直すとき, その区間のリングをもとに戻す.
    mutating func reset(_ indices: [Int]) {
        for i in indices {
            collected.remove(i)
            missed.remove(i)
        }
    }

    func isCollected(_ i: Int) -> Bool { collected.contains(i) }
    func isMissed(_ i: Int) -> Bool { missed.contains(i) }

    /// 保存しておいた状態に戻す(続きから遊ぶとき).
    mutating func restore(collected: Set<Int>, missed: Set<Int>) {
        self.collected = collected
        self.missed = missed
    }
}
