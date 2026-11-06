import Foundation

/// 1 コースの「当たり判定」と「風」. 描画とは関係なく, 数字だけを扱う.
struct CourseWorld: WindField {
    let data: CourseData
    let ground: Heightfield
    let far: Heightfield?
    private let gust: SmoothNoise
    /// 進行方向に一定に吹く弱い風.
    let prevailingWind: Vec3

    init(data: CourseData, ground: Heightfield, far: Heightfield? = nil) {
        self.data = data
        self.ground = ground
        self.far = far
        // hashValue は起動のたびに変わるので使わない(毎回同じ風にするため).
        self.gust = SmoothNoise(seed: stableHash(data.id))
        // 追い風ぎみの弱い横風(コースごとに少し違う).
        let side: Float = data.id.count.isMultiple(of: 2) ? 0.6 : -0.6
        self.prevailingWind = Vec3(side, 0, -0.4)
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
        var h = max(groundHeight(x: x, z: z), waterHeight(z: z))
        for o in data.obstacles {
            let dx = x - o.p[0], dz = z - o.p[2]
            if dx * dx + dz * dz < o.r * o.r { h = max(h, o.top) }
        }
        return h
    }

    enum Surface: Equatable { case ground, water, cloud }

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

    func ceiling(at position: Vec3) -> Float {
        data.start.p[1] + 26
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
