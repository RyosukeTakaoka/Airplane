import Foundation

/// リングをくぐったかどうかを調べる.
///
/// 1 コマで動いた線分(前の位置 → 今の位置)が, リングの面を横切ったかを見る.
/// 横切った点がリングの内側ならくぐった, 外側なら外した, とする.
/// 速くても「すり抜け」が起きない.
struct RingTracker {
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
    /// 当たり判定はリングの見た目より少しだけ小さくする(縁をかすった時は外れ).
    static let hitRatio: Float = 0.93

    init(rings: [CourseData.Ring]) { self.rings = rings }

    var collectedCount: Int { collected.count }

    mutating func update(from a: Vec3, to b: Vec3) -> [Result] {
        var results: [Result] = []
        for (i, ring) in rings.enumerated() where !collected.contains(i) && !missed.contains(i) {
            let n = ring.facing
            let c = ring.position
            let da = (a - c).dot(n)
            let db = (b - c).dot(n)
            // 面の手前(da < 0)から向こう(db >= 0)へ進んだときだけ.
            guard da < 0, db >= 0 else { continue }
            let t = da / (da - db)
            let hit = a + (b - a) * t
            let dist = (hit - c).length
            if dist <= ring.r * Self.hitRatio {
                collected.insert(i)
                results.append(.passed(index: i, perfect: dist <= ring.r * Self.perfectRatio, boost: ring.isBoost))
            } else if dist < 60 {
                // 近く(60m 以内)を通り過ぎた: 外した. それより遠いときは,
                // 曲がりくねった道で別のリングの面を横切っただけなので数えない.
                missed.insert(i)
                results.append(.missed(index: i))
            }
        }
        return results
    }

    /// 次にねらうリング(まだ取っても外してもいないもののうち, 一番手前).
    func nextRingIndex(after position: Vec3) -> Int? {
        for (i, ring) in rings.enumerated() where !collected.contains(i) && !missed.contains(i) {
            if (position - ring.position).dot(ring.facing) < 0 { return i }
        }
        return nil
    }
}
