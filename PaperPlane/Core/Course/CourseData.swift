import Foundation

/// コースの JSON(`Tools/blender/build_courses.py` が書き出す)をそのまま表す型.
///
/// 座標の配列 `[x, y, z]` は `Vec3` に変換して使う(`vec(_:)`).
struct CourseData: Codable, Equatable {
    struct Placement: Codable, Equatable {
        /// 位置 [x, y, z]
        var p: [Float]
        /// 進む向き [x, y, z](リングの穴が向く方向)
        var f: [Float]?
    }

    /// 動くゲートの動き方: 基準の位置から d の向きに, amp m だけ往復する.
    struct Motion: Codable, Equatable {
        var d: [Float]
        var amp: Float
        var period: Float
        var phase: Float
    }

    struct Ring: Codable, Equatable {
        var p: [Float]
        var f: [Float]
        var r: Float
        var kind: String
        /// 形: "ring"(丸い輪) / "hex"(六角形のゲート) / "diamond"(ひし形のゲート). 無いときは丸.
        var shape: String?
        /// 動くゲート(無いときは止まっている).
        var move: Motion?
        /// 分かれ道の番号. 同じ区間で番号のちがう輪は, どちらか一方しか通れない.
        var branch: Int?

        var position: Vec3 { vec(p) }
        var facing: Vec3 { vec(f).normalized() }
        var isBoost: Bool { kind == "boost" }

        /// その時刻の位置(動くゲートは往復する).
        func position(at time: Float) -> Vec3 {
            guard let m = move else { return position }
            return position + vec(m.d).normalized() * (m.amp * sin(time * 2 * .pi / max(m.period, 0.1) + m.phase))
        }
    }

    /// 区間(チェックポイントからチェックポイントまで).
    struct Section: Codable, Equatable {
        var title: String
        /// 区間の始まりと終わり(z. 紙飛行機は -Z へ進むので zStart > zEnd).
        var zStart: Float
        var zEnd: Float
        /// やり直すときに戻る場所と向き.
        var checkpoint: Placement
        /// ★3 になるタイム(秒).
        var targetTime: Float
        /// 区間の始まりに出す短い案内.
        var hint: String?
    }

    /// 集めるもの(宝石・灯り). クリアとは関係ない.
    struct Collectible: Codable, Equatable {
        var p: [Float]
        var kind: String
        var position: Vec3 { vec(p) }
    }

    /// 横風の吹く場所(z の範囲). v は風の速さ(m/s).
    struct WindZone: Codable, Equatable {
        var z0: Float
        var z1: Float
        var v: [Float]
    }

    struct Finish: Codable, Equatable {
        var p: [Float]
        var f: [Float]
        var r: Float
    }

    struct Updraft: Codable, Equatable {
        var p: [Float]
        var r: Float
        var top: Float
        var strength: Float
        var base: Vec3 { vec(p) }
    }

    struct Cloud: Codable, Equatable {
        var p: [Float]
        var w: Float
        var v: Int
    }

    /// 障害物. 形は 3 つ:
    /// - "cylinder"(無いときもこれ): 地面から立つ柱. 中心 p(y は無視), 半径 r, 下 bottom(無いときは地面の下から)〜上 top.
    /// - "capsule": a と b を結ぶ太さ r の棒(倒れた木・枝・石のアーチの上の石).
    /// - "sphere": 中心 p, 半径 r の玉(浮いている石).
    struct Obstacle: Codable, Equatable {
        var p: [Float]
        var r: Float
        var top: Float
        var shape: String?
        var a: [Float]?
        var b: [Float]?
        var bottom: Float?

        /// その点が障害物の中か(scale で当たる大きさを変える).
        func contains(_ q: Vec3, scale: Float, margin: Float = 0) -> Bool {
            let rr = r * scale + margin
            switch shape ?? "cylinder" {
            case "sphere":
                return (q - vec(p)).lengthSquared < rr * rr
            case "capsule":
                let pa = vec(a ?? p), pb = vec(b ?? p)
                let ab = pb - pa
                let t = clamp((q - pa).dot(ab) / max(ab.lengthSquared, 1e-6), 0, 1)
                return (q - (pa + ab * t)).lengthSquared < rr * rr
            default:
                let dx = q.x - p[0], dz = q.z - p[2]
                guard dx * dx + dz * dz < rr * rr else { return false }
                return q.y < top + margin && q.y > (bottom ?? -10_000)
            }
        }
    }

    struct Chunk: Codable, Equatable {
        var texture: String
        var zMax: Float
        var zMin: Float
        /// 小物: [種類, 形の番号, x, y, z, 向き, 大きさ x, y, z]
        var props: [PropInstance]
    }

    struct Sun: Codable, Equatable {
        var azimuth: Float
        var elevation: Float
        var color: [Float]
        var intensity: Float

        /// 太陽のある方向(長さ 1).
        var direction: Vec3 {
            let az = azimuth * .pi / 180, el = elevation * .pi / 180
            return Vec3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
        }
    }

    struct Fog: Codable, Equatable {
        var color: [Float]
        var start: Float
        var end: Float
    }

    struct Water: Codable, Equatable {
        var color: [Float]
        /// "river"(川の帯) / "flat"(海・湖. 高さ 0) / "none"
        var kind: String
    }

    var id: String
    var title: String
    var subtitle: String
    var version: Int
    var length: Float
    var kind: String
    var start: Placement
    var rings: [Ring]
    var finish: Finish
    var updrafts: [Updraft]
    var clouds: [Cloud]
    /// 飛ぶ道の中心(川の中心)を 20m ごとに. y は川の水面の高さ.
    var path: [[Float]]
    var chunks: [Chunk]
    var far: String
    var obstacles: [Obstacle]
    var sky: String
    var rock: String
    var sun: Sun
    var ambient: Float
    var fog: Fog
    var water: Water
    var heightfield: String
    var farHeightfield: String
    var farZ: [Float]
    /// 区間(無いコースは, 全体で 1 区間).
    var sections: [Section]?
    /// 区間の境目のチェックポイントのゲート(見た目だけ).
    var gates: [Finish]?
    var collectibles: [Collectible]?
    var winds: [WindZone]?
    /// 地面すれすれを飛ぶと点が増えるコース.
    var lowBonus: Bool?
    /// 空気の粒の種類(花びら・雪・ほたる など). 無いときは地形の種類で決まる.
    var ambientFX: String?

    /// 区間の一覧(無ければ全体を 1 区間にする).
    var sectionList: [Section] {
        if let sections, !sections.isEmpty { return sections }
        return [Section(title: title, zStart: start.p[2] + 1, zEnd: finish.p[2], checkpoint: start,
                        targetTime: length / 16, hint: nil)]
    }

    static func decode(from data: Data) throws -> CourseData {
        try JSONDecoder().decode(CourseData.self, from: data)
    }
}

/// 小物 1 つぶん. JSON では配列 `[名前, 番号, x, y, z, 向き, sx, sy, sz]`.
struct PropInstance: Codable, Equatable {
    var name: String
    var variant: Int
    var position: Vec3
    var yaw: Float
    var scale: Vec3

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        name = try c.decode(String.self)
        variant = try c.decode(Int.self)
        let x = try c.decode(Float.self), y = try c.decode(Float.self), z = try c.decode(Float.self)
        position = Vec3(x, y, z)
        yaw = try c.decode(Float.self)
        let sx = try c.decode(Float.self), sy = try c.decode(Float.self), sz = try c.decode(Float.self)
        scale = Vec3(sx, sy, sz)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(name)
        try c.encode(variant)
        try c.encode(position.x)
        try c.encode(position.y)
        try c.encode(position.z)
        try c.encode(yaw)
        try c.encode(scale.x)
        try c.encode(scale.y)
        try c.encode(scale.z)
    }
}

/// `[x, y, z]` → Vec3. 足りない要素は 0.
func vec(_ a: [Float]) -> Vec3 {
    Vec3(a.count > 0 ? a[0] : 0, a.count > 1 ? a[1] : 0, a.count > 2 ? a[2] : 0)
}
