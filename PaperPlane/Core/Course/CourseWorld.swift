import Foundation

/// 1 コースの「当たり判定」と「風」. 描画とは関係なく, 数字だけを扱う.
struct CourseWorld: WindField {
    let data: CourseData
    let ground: Heightfield
    let far: Heightfield?
    private let gust: SmoothNoise
    /// 進行方向に一定に吹く弱い風.
    let prevailingWind: Vec3
    /// 飛ぶ高さの道すじ(z, 高さ). 輪・ゲートの高さをつないだもの. z が大きい順.
    /// 「左右だけ」の操作では, じゅうたんはこの高さを自動で飛ぶ. 上下も操作するときは, この少し上が天井.
    let lane: [SIMD2<Float>]
    /// 天井: 道すじの高さより, これより上へは上がれない(m).
    static let ceilingAboveLane: Float = 8

    init(data: CourseData, ground: Heightfield, far: Heightfield? = nil) {
        self.data = data
        self.ground = ground
        self.far = far
        // hashValue は起動のたびに変わるので使わない(毎回同じ風にするため).
        self.gust = SmoothNoise(seed: stableHash(data.id))
        // 追い風ぎみの弱い横風(コースごとに少し違う).
        let side: Float = data.id.count.isMultiple(of: 2) ? 0.6 : -0.6
        self.prevailingWind = Vec3(side, 0, -0.4)
        var pts: [SIMD2<Float>] = [SIMD2(data.start.p[2], data.start.p[1])]
        for r in data.rings where r.branch == nil { pts.append(SIMD2(r.p[2], r.p[1])) }
        for g in data.gates ?? [] { pts.append(SIMD2(g.p[2], g.p[1])) }
        pts.append(SIMD2(data.finish.p[2], data.finish.p[1]))
        self.lane = pts.sorted { $0.x > $1.x }
    }

    /// 道すじの高さ(輪と輪のあいだは, なめらかにつなぐ).
    func laneHeight(z: Float) -> Float {
        guard let first = lane.first, let last = lane.last else { return 0 }
        if z >= first.x { return first.y }
        if z <= last.x { return last.y }
        var lo = 0, hi = lane.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if lane[mid].x > z { lo = mid } else { hi = mid }
        }
        let a = lane[lo], b = lane[hi]
        let t = (a.x - z) / max(a.x - b.x, 0.01)
        let s = t * t * (3 - 2 * t)
        return a.y + (b.y - a.y) * s
    }

    // MARK: - 道筋

    /// 飛ぶ道の中心の x と, 川の水面の高さ(z の位置で補間).
    func pathPoint(z: Float) -> (x: Float, waterY: Float) {
        let path = data.path
        guard let first = path.first, let last = path.last, path.count > 1 else { return (0, 0) }
        if z >= first[2] { return (first[0], first[1]) }
        if z <= last[2] { return (last[0], last[1]) }
        // path は z が 20m ずつ減っていく.
        let step = first[2] - path[1][2]
        let f = (first[2] - z) / step
        let i = min(Int(f), path.count - 2)
        let t = f - Float(i)
        let a = path[i], b = path[i + 1]
        return (mix(a[0], b[0], t), mix(a[1], b[1], t))
    }

    /// スタートから何 m 進んだか(飛距離). 前(-Z)へ進んだ長さ.
    func distance(of position: Vec3) -> Float {
        max(0, data.start.p[2] - position.z)
    }

    /// 飛ぶ道の中心からの横のずれ.
    func lateralOffset(of position: Vec3) -> Float {
        position.x - pathPoint(z: position.z).x
    }

    // MARK: - 高さ

    func groundHeight(x: Float, z: Float) -> Float {
        if ground.contains(x: x, z: z) { return ground.height(x: x, z: z) }
        if let far, far.contains(x: x, z: z) { return far.height(x: x, z: z) }
        return ground.height(x: x, z: z)
    }

    /// 水面の高さ. 水が無いコースでは -∞.
    func waterHeight(z: Float) -> Float {
        switch data.water.kind {
        case "river": return pathPoint(z: z).waterY
        case "flat": return 0
        default: return -.infinity
        }
    }

    /// これより下に行くと「着地」になる高さ(地面・水面・雲の塔).
    func collisionHeight(x: Float, z: Float) -> Float {
        var h = surfaceHeight(x: x, z: z)
        for o in data.obstacles where o.shape == nil && o.bottom == nil {
            let dx = x - o.p[0], dz = z - o.p[2]
            if dx * dx + dz * dz < o.r * o.r { h = max(h, o.top) }
        }
        return h
    }

    /// 地面と水面の高い方(障害物は入れない).
    func surfaceHeight(x: Float, z: Float) -> Float {
        max(groundHeight(x: x, z: z), waterHeight(z: z))
    }

    func floorHeight(at position: Vec3) -> Float {
        surfaceHeight(x: position.x, z: position.z)
    }

    /// 地面の傾き(1 m 進むと何 m 上がるか). 崖に横からぶつかったかを見分ける.
    func slope(x: Float, z: Float) -> Float {
        let e: Float = 1.5
        let dx = (groundHeight(x: x + e, z: z) - groundHeight(x: x - e, z: z)) / (2 * e)
        let dz = (groundHeight(x: x, z: z + e) - groundHeight(x: x, z: z - e)) / (2 * e)
        return (dx * dx + dz * dz).squareRoot()
    }

    /// 障害物に当たったか. 当たったら, その障害物の番号. 動く障害物は time の位置で調べる.
    func obstacleHit(at q: Vec3, scale: Float, time: Float = 0) -> Int? {
        for (i, o) in data.obstacles.enumerated() where o.contains(q, scale: scale, time: time) { return i }
        return nil
    }

    enum Surface: String, Equatable, Codable { case ground, water, cloud }

    /// 着地した場所が何か(効果音・演出を変えるため).
    func surface(at position: Vec3) -> Surface {
        if data.kind == "clouds" { return .cloud }
        let g = groundHeight(x: position.x, z: position.z)
        return waterHeight(z: position.z) > g + 0.05 ? .water : .ground
    }

    // MARK: - 風

    func wind(at position: Vec3, time: Float) -> Vec3 {
        // 突風: 時間と場所でゆっくり変わる.
        let g1 = gust.fractal(time * 0.35 + position.z * 0.004)
        let g2 = gust.fractal(time * 0.27 + 40 + position.x * 0.004)
        var w = prevailingWind + Vec3(g1 * 1.6, g2 * 0.5, g2 * 0.8)
        for u in data.updrafts {
            w.y += updraftStrength(u, at: position)
        }
        w += crosswind(at: position, time: time)
        // 道から大きく外れたら, 道へ戻す風が吹く(見えない壁のかわり).
        let off = lateralOffset(of: position)
        let limit: Float = 150
        if abs(off) > limit {
            w.x -= (off - (off > 0 ? limit : -limit)) * 0.35
        }
        return w
    }

    /// 上昇気流 1 本がその場所に与える上向きの風.
    func updraftStrength(_ u: CourseData.Updraft, at p: Vec3) -> Float {
        let dx = p.x - u.p[0], dz = p.z - u.p[2]
        let d2 = dx * dx + dz * dz
        let r2 = u.r * u.r * 1.6
        guard d2 < r2 else { return 0 }
        let radial = 1 - d2 / r2
        let vertical = smoothstep(u.p[1] - 2, u.p[1] + 4, p.y) * (1 - smoothstep(u.top - 10, u.top, p.y))
        return u.strength * radial * radial * vertical
    }

    /// 横風の場所の風. 端は 30 m かけて強くなり, 息をするように少し強弱がある.
    func crosswind(at position: Vec3, time: Float) -> Vec3 {
        guard let zones = data.winds else { return .zero }
        var w = Vec3.zero
        for zone in zones {
            if let c = zone.center, let radius = zone.radius {
                // つむじ風: 中心のまわりをまわる風(中心に近いほど強い). 少しだけ内がわへ吸いこむ.
                let d = (position - vec(c)).horizontal
                let r = d.length
                guard r < radius, r > 0.5 else { continue }
                let k = 1 - smoothstep(radius * 0.6, radius, r)
                let tangent = Vec3(0, 1, 0).cross(d / r)
                w += tangent * ((zone.spin ?? 6) * k) - (d / r) * (0.5 * k)
                continue
            }
            let hi = max(zone.z0, zone.z1), lo = min(zone.z0, zone.z1)
            let k = smoothstep(lo - 30, lo + 30, position.z) * (1 - smoothstep(hi - 30, hi + 30, position.z))
            guard k > 0 else { continue }
            let breath = 0.8 + 0.2 * sin(time * 0.9 + zone.z0 * 0.01)
            w += vec(zone.v) * (k * breath)
        }
        return w
    }

    /// その場所に横風が吹いているか(画面の矢印のため). 風の向き(水平)を返す.
    func crosswindDirection(at position: Vec3) -> Vec3? {
        let w = crosswind(at: position, time: 0)
        return w.horizontal.length > 1.5 ? w.horizontal : nil
    }

    /// 天井: 道すじの高さの少し上. ここより上では揚力がほとんど無くなり, 上がれない
    /// (高く飛んで, 仕掛けを全部とびこえられないように).
    func ceiling(at position: Vec3) -> Float {
        guard lane.count > 1 else { return max(data.start.p[1] + 26, pathPoint(z: position.z).waterY + 50) }
        return laneHeight(z: position.z) + Self.ceilingAboveLane
    }

    /// 道から外れすぎていて, 注意を出すべきか.
    func isFarFromPath(_ position: Vec3) -> Bool {
        abs(lateralOffset(of: position)) > 120
    }
}

/// 文字列から, いつ計算しても同じになる数を作る(FNV-1a).
func stableHash(_ s: String) -> UInt32 {
    var h: UInt32 = 2_166_136_261
    for b in s.utf8 {
        h ^= UInt32(b)
        h = h &* 16_777_619
    }
    return h
}
