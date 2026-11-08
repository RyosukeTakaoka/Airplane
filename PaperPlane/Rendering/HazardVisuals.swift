import Foundation
import RealityKit
import UIKit

/// ワールドの景色に合わせた仕掛けの見た目(`Tools/blender/layout.py` の `_themed`).
///
/// どれも当たり判定(`CourseData.Obstacle`)と同じ大きさ・同じ動きで作る. USDZ は使わず, 箱・円柱・球を組み合わせる.
/// 動かし方は `CourseScene.update` の `MoverVisual.Kind` で決まる:
/// - spin(風車の羽根): 中心に置き, 軸のまわりに回す. 子の形は「回る前」の向きで作る.
/// - swing(ふりこ: 丸太・クレーンのつり荷): つるした点(中心の真上 length m)に置き, 傾ける. 子は length m 下.
/// - pulse(稲妻): 光っている間だけ稲妻を出す. 光る少し前に, うすく光って知らせる.
/// - tumble(落石・溶岩の玉): 進みながら回る. 動きの始めは小さく(急に現れないように).
extension CourseScene {
    // MARK: - 材質

    static func pbr(_ color: UIColor, roughness: Float = 0.8, metallic: Float = 0) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.roughness = .init(floatLiteral: roughness)
        m.metallic = .init(floatLiteral: metallic)
        return m
    }

    static func glow(_ color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        var m = UnlitMaterial()
        m.color = .init(tint: color)
        if opacity < 1 { m.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        return m
    }

    /// from から to へのびる, 太さ radius の円柱(綱・つる・柱).
    static func rod(from a: Vec3, to b: Vec3, radius: Float, material: RealityKit.Material) -> ModelEntity {
        let d = b - a
        let len = max(d.length, 0.01)
        let e = ModelEntity(mesh: .generateCylinder(height: len, radius: radius), materials: [material])
        e.position = (a + b) * 0.5
        e.orientation = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(d / len))
        return e
    }

    /// 横の向き dir(水平)を, 子の -Z(前)にする回転.
    static func facing(horizontal dir: Vec3) -> simd_quatf {
        let f = dir.horizontal.normalized(or: .forward)
        return simd_quatf(angle: atan2(-f.x, -f.z), axis: SIMD3(0, 1, 0))
    }

    // MARK: - 風車(夕焼けの草原)

    /// 風車の塔(止まっている). o.p の y は地面, top は軸の少し下. b は道の前の向き.
    static func windmillTower(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let white = pbr(UIColor(white: 0.92, alpha: 1), roughness: 0.6)
        let h = max(o.top - o.p[1] + 2, 2)
        let tower = ModelEntity(mesh: .generateCylinder(height: h, radius: o.r), materials: [white])
        tower.position = SIMD3(0, h / 2 - 2, 0)
        e.addChild(tower)
        let fw = Vec3(o.b?.first ?? 0, 0, (o.b?.count ?? 0) > 1 ? o.b![1] : -1)
        let nacelle = ModelEntity(mesh: .generateBox(size: SIMD3(2.0, 2.0, 5.0), cornerRadius: 0.6), materials: [white])
        nacelle.position = SIMD3(0, o.top - o.p[1] + 1, 0) - fw.normalized(or: .forward) * 1.2
        nacelle.orientation = facing(horizontal: fw)
        e.addChild(nacelle)
        return e
    }

    /// 風車の羽根 1 枚. 置く場所は回る中心(o.p). 子は「回る前(時刻の角度 0)」の向き.
    static func windmillBlade(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let c = vec(o.p), a = vec(o.a ?? o.p) - c, b = vec(o.b ?? o.p) - c
        let axis = vec(o.move?.d ?? [0, 0, -1]).normalized(or: .forward)
        let x = (b - a).normalized(or: .right)
        let y = axis.cross(x).normalized(or: .up)
        let len = (b - a).length + o.r
        let blade = ModelEntity(mesh: .generateBox(size: SIMD3(len, o.r * 2.2, 0.35), cornerRadius: 0.15),
                                materials: [pbr(UIColor(white: 0.96, alpha: 1), roughness: 0.5)])
        blade.position = (a + b) * 0.5
        blade.orientation = simd_quatf(simd_float3x3(columns: (x, y, axis)))
        e.addChild(blade)
        // 先の赤い印(遠くからでも回っているのが分かるように).
        let tip = ModelEntity(mesh: .generateBox(size: SIMD3(2.0, o.r * 2.3, 0.4)), materials: [glow(UIColor(red: 0.95, green: 0.25, blue: 0.2, alpha: 1))])
        tip.position = b - x * 1.0
        tip.orientation = blade.orientation
        e.addChild(tip)
        // まん中の丸いふた(3 枚とも同じ所に作るが, 小さいので気にしない).
        e.addChild(ModelEntity(mesh: .generateSphere(radius: 1.3), materials: [pbr(UIColor(white: 0.85, alpha: 1))]))
        return e
    }

    // MARK: - ふりこ(熱帯の川の丸太・パリのクレーン)

    /// ふりこの糸の長さ.
    static func swingLength(_ o: CourseData.Obstacle) -> Float {
        guard let m = o.move else { return 20 }
        return max(m.length ?? 20, m.amp + 0.1)
    }

    /// つるの先の丸太. 置く場所はつるした点(中心の真上). 子は length m 下.
    static func swingLog(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let l = swingLength(o)
        let c = vec(o.p), a = vec(o.a ?? o.p) - c, b = vec(o.b ?? o.p) - c
        let down = Vec3(0, -l, 0)
        let bark = pbr(UIColor(red: 0.42, green: 0.29, blue: 0.18, alpha: 1), roughness: 0.95)
        e.addChild(rod(from: down + a, to: down + b, radius: o.r, material: bark))
        let vine = pbr(UIColor(red: 0.22, green: 0.45, blue: 0.16, alpha: 1), roughness: 0.9)
        for end in [a * 0.8, b * 0.8] {
            e.addChild(rod(from: down + end, to: end * 0.3, radius: 0.18, material: vine))
        }
        return e
    }

    /// クレーンのつり荷(鉄骨の束)と綱. 置く場所はつるした点. 子は length m 下.
    static func craneLoad(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let l = swingLength(o)
        let hw = o.a?.first ?? 1.3, hd = (o.a?.count ?? 0) > 1 ? o.a![1] : 4
        let h = max(o.top - (o.bottom ?? o.top - 3), 1)
        let load = Entity()
        load.position = SIMD3(0, -l, 0)
        load.orientation = yaw(of: o)
        let steel = pbr(UIColor(red: 0.78, green: 0.32, blue: 0.16, alpha: 1), roughness: 0.55, metallic: 0.6)
        // 3 本の鉄骨(I 形の代わりに細長い箱)を積んだ束.
        for k in 0..<3 {
            let beam = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2 / 3 - 0.1, h, hd * 2)), materials: [steel])
            beam.position = SIMD3(-hw + hw * 2 / 3 * (Float(k) + 0.5), 0, 0)
            load.addChild(beam)
        }
        let strap = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2 + 0.1, h + 0.1, 0.4)), materials: [glow(UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1))])
        load.addChild(strap)
        e.addChild(load)
        e.addChild(rod(from: Vec3(0, -l + h / 2, 0), to: .zero, radius: 0.12, material: pbr(UIColor(white: 0.15, alpha: 1), metallic: 0.8)))
        return e
    }

    /// クレーンの塔と腕(止まっている). 道の右(b の向き)30 m に塔, 腕はつるした点の上をこえる.
    static func craneFrame(_ o: CourseData.Obstacle, world: CourseWorld) -> Entity {
        let e = Entity()
        let l = swingLength(o)
        let pivot = vec(o.p) + Vec3(0, l, 0)
        let r = Vec3(o.b?.first ?? 1, 0, (o.b?.count ?? 0) > 1 ? o.b![1] : 0).normalized(or: .right)
        let base = pivot + r * 30
        let ground = world.surfaceHeight(x: base.x, z: base.z)
        let yellow = pbr(UIColor(red: 0.98, green: 0.78, blue: 0.12, alpha: 1), roughness: 0.6, metallic: 0.3)
        let top = Vec3(base.x, pivot.y + 3, base.z)
        let mast = rod(from: Vec3(base.x, ground, base.z), to: top, radius: 1.0, material: yellow)
        e.addChild(mast)
        // 腕: 塔の上から, つるした点をこえて 8 m 先まで.
        e.addChild(rod(from: top + Vec3(0, 1, 0) + r * 8, to: pivot - r * 8 + Vec3(0, 1, 0), radius: 0.7, material: yellow))
        // 腕の先から, 小さな滑車.
        let trolley = ModelEntity(mesh: .generateBox(size: SIMD3(1.2, 0.8, 1.2)), materials: [pbr(UIColor(white: 0.2, alpha: 1))])
        trolley.position = pivot + Vec3(0, 0.3, 0)
        e.addChild(trolley)
        return e
    }

    // MARK: - 浮き玉(夜の森)

    static func mine(_ o: CourseData.Obstacle) -> Entity {
        let ball = ModelEntity(mesh: .generateSphere(radius: o.r * 0.85),
                               materials: [pbr(UIColor(red: 0.16, green: 0.14, blue: 0.20, alpha: 1), roughness: 0.4, metallic: 0.7)])
        let spike = MeshResource.generateCone(height: o.r * 0.55, radius: o.r * 0.2)
        let red = glow(UIColor(red: 1.0, green: 0.25, blue: 0.3, alpha: 1))
        let dirs: [SIMD3<Float>] = [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1],
                                    [0.7, 0.7, 0], [-0.7, 0.7, 0], [0.7, -0.7, 0], [-0.7, -0.7, 0]]
        for d in dirs {
            let n = simd_normalize(d)
            let c = ModelEntity(mesh: spike, materials: [red])
            c.position = n * (o.r * 0.85 + o.r * 0.2)
            c.orientation = simd_quatf(from: SIMD3(0, 1, 0), to: n)
            ball.addChild(c)
        }
        return ball
    }

    // MARK: - 気球と綱(ゴールデンゲートブリッジ)

    static func balloon(_ o: CourseData.Obstacle) -> Entity {
        let e = ModelEntity(mesh: .generateSphere(radius: o.r), materials: [pbr(UIColor(red: 0.90, green: 0.22, blue: 0.18, alpha: 1), roughness: 0.5)])
        e.scale = SIMD3(1, 1.12, 1)
        let band = ModelEntity(mesh: .generateCylinder(height: o.r * 0.5, radius: o.r * 1.01), materials: [pbr(UIColor(white: 0.97, alpha: 1), roughness: 0.5)])
        e.addChild(band)
        return e
    }

    /// 綱: 赤と白のしま + 小さな旗(細くても見えるように).
    static func tether(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let c = vec(o.p), a = vec(o.a ?? o.p) - c, b = vec(o.b ?? o.p) - c
        e.addChild(rod(from: a, to: b, radius: 0.22, material: pbr(UIColor(white: 0.95, alpha: 1))))
        let flag = glow(UIColor(red: 1.0, green: 0.45, blue: 0.1, alpha: 1))
        let n = 6
        for k in 1..<n {
            let p = a + (b - a) * (Float(k) / Float(n))
            let f = ModelEntity(mesh: .generateBox(size: SIMD3(1.4, 0.9, 0.05)), materials: [flag])
            f.position = p + Vec3(0.75, 0, 0)
            e.addChild(f)
        }
        return e
    }

    // MARK: - 溶岩の玉(富士山)・落石(グランドキャニオン)

    static func lavaBall(_ o: CourseData.Obstacle) -> Entity {
        let e = ModelEntity(mesh: .generateSphere(radius: o.r), materials: [glow(UIColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 1))])
        let crust = ModelEntity(mesh: .generateSphere(radius: o.r * 1.04),
                                materials: [glow(UIColor(red: 0.25, green: 0.08, blue: 0.04, alpha: 1), opacity: 0.45)])
        e.addChild(crust)
        return e
    }

    /// 溶岩の吹き出し口(止まっている. 地面の光る輪).
    static func lavaVent(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        e.position = SIMD3(o.p[0], o.bottom ?? o.p[1], o.p[2])
        let rim = ModelEntity(mesh: .generateCylinder(height: 0.6, radius: o.r * 1.8), materials: [pbr(UIColor(white: 0.18, alpha: 1), roughness: 1)])
        e.addChild(rim)
        let hot = ModelEntity(mesh: .generateCylinder(height: 0.7, radius: o.r * 1.2), materials: [glow(UIColor(red: 1.0, green: 0.35, blue: 0.05, alpha: 1))])
        e.addChild(hot)
        return e
    }

    static func fallRock(_ o: CourseData.Obstacle) -> Entity {
        let e = ModelEntity(mesh: .generateSphere(radius: o.r), materials: [pbr(UIColor(red: 0.62, green: 0.36, blue: 0.24, alpha: 1), roughness: 0.95)])
        e.scale = SIMD3(1.05, 0.85, 1.1)
        return e
    }

    // MARK: - ゴンドラ(マッターホルン)

    /// ゴンドラの箱と, 上の綱へのつり手(箱と一緒に動く).
    static func gondola(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let hw = o.a?.first ?? 1.9
        let h = max(o.top - (o.bottom ?? o.top - 3.4), 1)
        let midY = (o.top + (o.bottom ?? o.top - h)) / 2 - o.p[1]
        let cabin = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2, h, hw * 2), cornerRadius: 0.4),
                                materials: [pbr(UIColor(red: 0.85, green: 0.12, blue: 0.14, alpha: 1), roughness: 0.4)])
        cabin.position = SIMD3(0, midY, 0)
        e.addChild(cabin)
        let window = ModelEntity(mesh: .generateBox(size: SIMD3(hw * 2 + 0.05, h * 0.35, hw * 2 + 0.05)),
                                 materials: [pbr(UIColor(red: 0.55, green: 0.75, blue: 0.9, alpha: 1), roughness: 0.15, metallic: 0.3)])
        window.position = SIMD3(0, midY + h * 0.12, 0)
        e.addChild(window)
        let topY = o.top - o.p[1]
        e.addChild(rod(from: Vec3(0, topY, 0), to: Vec3(0, topY + gondolaCableAbove, 0), radius: 0.15,
                       material: pbr(UIColor(white: 0.2, alpha: 1), metallic: 0.8)))
        return e
    }

    /// ゴンドラの綱の高さ(箱の上から).
    static let gondolaCableAbove: Float = 9

    /// ゴンドラの綱と, 両はしの支柱(止まっている).
    static func ropeway(_ o: CourseData.Obstacle, world: CourseWorld) -> Entity {
        let e = Entity()
        guard let m = o.move else { return e }
        let d = vec(m.d).normalized(or: .right)
        let y = o.top + gondolaCableAbove
        let c = Vec3(o.p[0], y, o.p[2])
        let span = m.amp + 14
        let a = c - d * span, b = c + d * span
        let steel = pbr(UIColor(white: 0.22, alpha: 1), roughness: 0.4, metallic: 0.8)
        e.addChild(rod(from: a, to: b, radius: 0.12, material: steel))
        let grey = pbr(UIColor(white: 0.55, alpha: 1), roughness: 0.6, metallic: 0.4)
        for end in [a, b] {
            let g = world.surfaceHeight(x: end.x, z: end.z)
            e.addChild(rod(from: Vec3(end.x, g - 1, end.z), to: end + Vec3(0, 1.5, 0), radius: 0.8, material: grey))
        }
        return e
    }

    // MARK: - 稲妻(雲の上)

    /// 稲妻: 上の黒い雲(いつも見える)・知らせの光(Warn)・稲妻(Bolt).
    static func lightning(_ o: CourseData.Obstacle) -> Entity {
        let e = Entity()
        let bottom = o.bottom ?? o.p[1] - 20
        let h = max(o.top - bottom, 1)
        let mid = (o.top + bottom) / 2 - o.p[1]
        let cloud = ModelEntity(mesh: .generateSphere(radius: 6), materials: [pbr(UIColor(white: 0.22, alpha: 1), roughness: 1)])
        cloud.scale = SIMD3(1.6, 0.45, 1.6)
        cloud.position = SIMD3(0, o.top - o.p[1] + 2, 0)
        e.addChild(cloud)
        let warn = ModelEntity(mesh: .generateCylinder(height: h, radius: o.r),
                               materials: [glow(UIColor(red: 1.0, green: 0.95, blue: 0.5, alpha: 1), opacity: 0.18)])
        warn.name = "Warn"
        warn.position = SIMD3(0, mid, 0)
        warn.isEnabled = false
        e.addChild(warn)
        let bolt = Entity()
        bolt.name = "Bolt"
        bolt.isEnabled = false
        // ジグザグの光(短い円柱をつなぐ)と, まわりのうすい光.
        let white = glow(UIColor(red: 1.0, green: 1.0, blue: 0.85, alpha: 1))
        var p = Vec3(0, o.top - o.p[1], 0)
        let steps = 7
        for k in 0..<steps {
            let side: Float = k % 2 == 0 ? 1 : -1
            let q = Vec3(side * o.r * 0.45, o.top - o.p[1] - h * Float(k + 1) / Float(steps), side * o.r * 0.2)
            bolt.addChild(rod(from: p, to: q, radius: 0.35, material: white))
            p = q
        }
        let aura = ModelEntity(mesh: .generateCylinder(height: h, radius: o.r),
                               materials: [glow(UIColor(red: 0.75, green: 0.85, blue: 1.0, alpha: 1), opacity: 0.35)])
        aura.position = SIMD3(0, mid, 0)
        bolt.addChild(aura)
        e.addChild(bolt)
        return e
    }

    /// 稲妻の光り方を, その時刻に合わせる.
    static func updateLightning(_ e: Entity, pulse: CourseData.Pulse, time: Float, wallTime: Float) {
        let u = pulse.cycle(at: time)
        let active = u < pulse.on
        // 落ちる 1 秒前から, うすく光って知らせる(見てから よけられるように).
        let warnFrom = 1 - min(1.0 / max(pulse.period, 0.1), 0.45)
        let warning = !active && u > warnFrom
        for child in e.children {
            switch child.name {
            case "Bolt":
                if child.isEnabled != active { child.isEnabled = active }
                // ちらちら(左右に少しゆらす).
                if active { child.orientation = simd_quatf(angle: sin(wallTime * 37) * 0.5, axis: SIMD3(0, 1, 0)) }
            case "Warn":
                let on = warning && sin(wallTime * 30) > -0.3
                if child.isEnabled != on { child.isEnabled = on }
            default:
                break
            }
        }
    }
}
