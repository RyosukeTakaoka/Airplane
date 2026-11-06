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

    struct Ring: Codable, Equatable {
        var p: [Float]
        var f: [Float]
        var r: Float
        var kind: String
        var position: Vec3 { vec(p) }
        var facing: Vec3 { vec(f).normalized() }
        var isBoost: Bool { kind == "boost" }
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

    struct Obstacle: Codable, Equatable {
        var p: [Float]
        var r: Float
        var top: Float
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
