import Foundation
import RealityKit
import UIKit

/// 飛んでいるときの演出. どれも控えめにして, 数も絞る.
///
/// - 翼の先から伸びる細い飛行機雲
/// - 速さを感じる風の筋
/// - リングを通ったときの星のはじけ
/// - 地面に落ちる丸い影(高さが分かり, 浮いて見えない)
/// - コースごとの空気の粒(花びら・雪・光の粒)
/// - 雲を突き抜けたときのもや, 着地のしぶき
@MainActor
final class FlightEffects {
    let root = Entity()

    // 飛行機雲.
    private static let trailSegments = 22
    private static let trailInterval: Float = 0.04
    private var trailHistory: [[Vec3]] = [[], []]
    private var trailEntities: [[ModelEntity]] = [[], []]
    /// 今付いている材質の段階(同じなら付け替えない).
    private var trailLevels: [[Int]] = [[], []]
    private var trailMaterials: [UnlitMaterial] = []
    private var trailTimer: Float = 0
    private var trailStrength: Float = 0

    // 風の筋.
    private struct Streak {
        let entity: ModelEntity
        var position: Vec3
        var direction: Vec3
        var age: Float
        var life: Float
        var level = 0
    }
    private var streaks: [Streak] = []
    private var streakMaterials: [UnlitMaterial] = []
    private var streakTimer: Float = 0
    private var rng = SystemRandomNumberGenerator()

    // はじけ・しぶき.
    private let burstGold = Entity()
    private let burstBlue = Entity()
    private let puff = Entity()
    private let splash = Entity()
    private let burstGem = Entity()
    // ワープ: 前から後ろへ流れる光の筋.
    private let warpFX = Entity()
    private var lastPlane: FlightState?

    // 影.
    private let shadow: ModelEntity
    private var shadowMaterials: [UnlitMaterial] = []
    private var shadowLevel = 2

    // 空気の粒(カメラについていく).
    private let ambient = Entity()

    init(assets: AssetLibrary, course: CourseData) {
        let streakTex = try? assets.texture("FX_Streak", ext: "png")
        let softTex = try? assets.texture("FX_Soft", ext: "png")
        let starTex = try? assets.texture("FX_Star", ext: "png")

        // 影(既定の値を持たない定数)を最初に決める. これが決まるまで self は使えない.
        let shadowMats = (0..<5).map { i in Materials.overlay(softTex, color: .black, opacity: 0.08 * Float(i + 1)) }
        shadowMaterials = shadowMats
        shadow = ModelEntity(mesh: .generatePlane(width: 1, depth: 1), materials: [shadowMats[2]])

        // 古い部分ほど薄い材質を 6 段階用意しておく(毎コマ作り直さない).
        trailMaterials = (0..<6).map { i in
            Materials.overlay(streakTex, color: .white, opacity: 0.42 * (1 - Float(i) / 6))
        }
        let segment = MeshResource.generatePlane(width: 1, depth: 1)
        for side in 0..<2 {
            for _ in 0..<Self.trailSegments {
                let e = ModelEntity(mesh: segment, materials: [trailMaterials[0]])
                e.isEnabled = false
                root.addChild(e)
                trailEntities[side].append(e)
                trailLevels[side].append(0)
            }
        }

        streakMaterials = (0..<5).map { i in Materials.overlay(streakTex, color: .white, opacity: 0.05 + 0.05 * Float(i)) }
        let streakMesh = MeshResource.generatePlane(width: 0.035, height: 1)
        for _ in 0..<26 {
            let e = ModelEntity(mesh: streakMesh, materials: [streakMaterials[0]])
            e.isEnabled = false
            root.addChild(e)
            streaks.append(Streak(entity: e, position: .zero, direction: .forward, age: 1, life: 0))
        }

        root.addChild(shadow)

        func burst(_ entity: Entity, color: UIColor, count: Int, image: TextureResource?, size: Float, speed: Float) {
            var p = ParticleEmitterComponent()
            p.emitterShape = .sphere
            p.emitterShapeSize = SIMD3(repeating: 0.4)
            p.birthDirection = .normal
            p.speed = speed
            p.burstCount = count
            p.mainEmitter.birthRate = 0
            p.mainEmitter.lifeSpan = 0.9
            p.mainEmitter.size = size
            p.mainEmitter.color = .evolving(start: .single(color), end: .single(color.withAlphaComponent(0)))
            p.mainEmitter.opacityCurve = .linearFadeOut
            p.mainEmitter.blendMode = .additive
            p.mainEmitter.dampingFactor = 2.5
            if let image { p.mainEmitter.image = image }
            entity.components.set(p)
            root.addChild(entity)
        }
        burst(burstGold, color: UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1), count: 46, image: starTex, size: 0.16, speed: 4.5)
        burst(burstBlue, color: UIColor(red: 0.5, green: 0.9, blue: 1, alpha: 1), count: 60, image: starTex, size: 0.18, speed: 6)
        burst(puff, color: UIColor(white: 1, alpha: 0.6), count: 30, image: softTex, size: 1.2, speed: 1.5)
        burst(splash, color: UIColor(red: 0.85, green: 0.95, blue: 1, alpha: 0.9), count: 70, image: softTex, size: 0.22, speed: 3.5)
        burst(burstGem, color: UIColor(red: 0.85, green: 1.0, blue: 1.0, alpha: 1), count: 40, image: starTex, size: 0.12, speed: 3.2)

        var w = ParticleEmitterComponent()
        w.emitterShape = .box
        w.emitterShapeSize = SIMD3(14, 9, 2)
        w.emissionDirection = SIMD3(0, 0, 1)
        w.speed = 60
        w.mainEmitter.birthRate = 0
        w.mainEmitter.lifeSpan = 0.5
        w.mainEmitter.size = 0.05
        w.mainEmitter.stretchFactor = 30
        w.mainEmitter.color = .evolving(start: .single(UIColor(red: 0.9, green: 0.85, blue: 1, alpha: 1)),
                                        end: .single(UIColor(red: 0.6, green: 0.8, blue: 1, alpha: 0)))
        w.mainEmitter.blendMode = .additive
        if let streakTex { w.mainEmitter.image = streakTex }
        warpFX.components.set(w)
        root.addChild(warpFX)

        setupAmbient(course: course, image: softTex)
        root.addChild(ambient)
    }

    private func setupAmbient(course: CourseData, image: TextureResource?) {
        var p = ParticleEmitterComponent()
        p.emitterShape = .box
        p.emitterShapeSize = SIMD3(40, 14, 40)
        p.speed = 0.4
        p.mainEmitter.lifeSpan = 5
        p.mainEmitter.opacityCurve = .gradualFadeInOut
        if let image { p.mainEmitter.image = image }
        let color: UIColor
        if course.ambientFX == "fireflies" {
            // ほたる: 黄緑の光の粒が, ゆっくりただよう.
            p.emitterShapeSize = SIMD3(50, 16, 50)
            p.mainEmitter.birthRate = 28
            p.mainEmitter.size = 0.07
            p.mainEmitter.lifeSpan = 4
            p.mainEmitter.blendMode = .additive
            p.mainEmitter.acceleration = SIMD3(0, 0.1, 0)
            p.mainEmitter.color = .constant(.single(UIColor(red: 0.75, green: 1.0, blue: 0.45, alpha: 0.95)))
            ambient.components.set(p)
            return
        }
        switch course.kind {
        case "jungle":   // 花粉と小さな光
            p.mainEmitter.birthRate = 18
            p.mainEmitter.size = 0.04
            p.mainEmitter.blendMode = .additive
            p.mainEmitter.color = .constant(.single(UIColor(red: 1.0, green: 1.0, blue: 0.75, alpha: 0.6)))
            ambient.components.set(p)
            return
        case "savanna":  // 金色の砂ぼこり
            p.mainEmitter.birthRate = 22
            p.mainEmitter.size = 0.05
            p.mainEmitter.acceleration = SIMD3(0.4, 0.05, 0)
            p.mainEmitter.color = .constant(.single(UIColor(red: 1.0, green: 0.88, blue: 0.6, alpha: 0.6)))
            ambient.components.set(p)
            return
        case "hills", "icecanyon":  // 雪と氷のきらめき
            p.mainEmitter.birthRate = 40
            p.mainEmitter.size = 0.045
            p.mainEmitter.acceleration = SIMD3(0, -0.3, 0)
            p.mainEmitter.blendMode = .additive
            p.mainEmitter.color = .constant(.single(course.kind == "icecanyon"
                ? UIColor(red: 0.9, green: 0.85, blue: 1.0, alpha: 0.85) : UIColor(white: 1, alpha: 0.85)))
            ambient.components.set(p)
            return
        case "meadow":   // 白い花びら
            p.mainEmitter.birthRate = 24
            p.mainEmitter.size = 0.06
            p.mainEmitter.acceleration = SIMD3(0.25, -0.15, 0)
            p.mainEmitter.color = .constant(.single(UIColor(white: 1, alpha: 0.85)))
            ambient.components.set(p)
            return
        default:
            break
        }
        switch course.kind {
        case "river":   // 桜の花びら
            color = UIColor(red: 1.0, green: 0.78, blue: 0.86, alpha: 0.9)
            p.mainEmitter.birthRate = 30
            p.mainEmitter.size = 0.07
            p.mainEmitter.acceleration = SIMD3(0.2, -0.25, 0)
        case "valley":  // 雪
            color = UIColor(white: 1, alpha: 0.85)
            p.mainEmitter.birthRate = 45
            p.mainEmitter.size = 0.05
            p.mainEmitter.acceleration = SIMD3(0, -0.4, 0)
        case "lake":    // 夕日に光る粒
            color = UIColor(red: 1.0, green: 0.85, blue: 0.55, alpha: 0.7)
            p.mainEmitter.birthRate = 20
            p.mainEmitter.size = 0.04
            p.mainEmitter.blendMode = .additive
        case "clouds":  // 小さな雲のかけら
            color = UIColor(white: 1, alpha: 0.35)
            p.mainEmitter.birthRate = 6
            p.mainEmitter.size = 1.6
        default:        // 海のきらめき
            color = UIColor(white: 1, alpha: 0.5)
            p.mainEmitter.birthRate = 10
            p.mainEmitter.size = 0.04
            p.mainEmitter.blendMode = .additive
        }
        p.mainEmitter.color = .constant(.single(color))
        ambient.components.set(p)
    }

    // MARK: - 毎コマ

    /// tips: 左右の翼の先の位置. floorY: 機体の真下の地面(水面)の高さ.
    func update(plane: FlightState, spec: PlaneSpec, tips: (Vec3, Vec3), camera: Vec3, floorY: Float,
                flying: Bool, dt: Float) {
        lastPlane = plane
        let speed01 = clamp((plane.speed - spec.minSpeed) / (spec.maxSpeed - spec.minSpeed), 0, 1)
        updateTrails(tips: tips, camera: camera, active: flying && plane.speed > spec.minSpeed * 1.1, dt: dt)
        updateStreaks(plane: plane, camera: camera, speed01: speed01, active: flying, dt: dt)

        // 影: 真下の地面に. 高いほど大きく薄く, 25m より高いと見えない.
        let altitude = plane.position.y - floorY
        let visible = altitude < 25
        shadow.isEnabled = visible
        if visible {
            shadow.position = Vec3(plane.position.x, floorY + 0.06, plane.position.z)
            let size = 1.6 + altitude * 0.07
            shadow.scale = SIMD3(size, 1, size * 1.15)
            shadow.orientation = simd_quatf(angle: plane.heading, axis: SIMD3(0, -1, 0))
            let level = clamp(Int((1 - altitude / 25) * 5), 0, 4)
            if level != shadowLevel {
                shadowLevel = level
                shadow.model?.materials = [shadowMaterials[level]]
            }
        }

        // 空気の粒はカメラの少し前に.
        let ahead = plane.basis.forward.horizontal.normalized()
        ambient.position = camera + ahead * 14
    }

    private func updateTrails(tips: (Vec3, Vec3), camera: Vec3, active: Bool, dt: Float) {
        trailStrength = mix(trailStrength, active ? 1 : 0, approach(3, dt))
        trailTimer += dt
        if trailTimer >= Self.trailInterval {
            trailTimer = 0
            for side in 0..<2 {
                trailHistory[side].insert(side == 0 ? tips.0 : tips.1, at: 0)
                if trailHistory[side].count > Self.trailSegments + 1 { trailHistory[side].removeLast() }
            }
        }
        for side in 0..<2 {
            let tip = side == 0 ? tips.0 : tips.1
            let points = [tip] + trailHistory[side]
            for i in 0..<Self.trailSegments {
                let e = trailEntities[side][i]
                guard trailStrength > 0.05, i + 1 < points.count else {
                    if e.isEnabled { e.isEnabled = false }
                    continue
                }
                let a = points[i], b = points[i + 1]
                let seg = b - a
                let length = seg.length
                guard length > 0.01 else { e.isEnabled = false; continue }
                let axis = seg / length
                let mid = (a + b) * 0.5
                // 帯をカメラの方へ向ける(細い線がいつも見えるように).
                let toCam = (camera - mid).normalized()
                let side3 = axis.cross(toCam).normalized(or: .right)
                let normal = side3.cross(axis)
                e.isEnabled = true
                e.position = mid
                e.orientation = simd_quatf(simd_float3x3(columns: (axis, normal, side3)))
                let width = 0.022 * (1 - Float(i) / Float(Self.trailSegments) * 0.6)
                e.scale = SIMD3(length, 1, width)
                let level = min(Int(Float(i) / Float(Self.trailSegments) * 6 + (1 - trailStrength) * 6), 5)
                if trailLevels[side][i] != level {
                    trailLevels[side][i] = level
                    e.model?.materials = [trailMaterials[level]]
                }
            }
        }
    }

    private func updateStreaks(plane: FlightState, camera: Vec3, speed01: Float, active: Bool, dt: Float) {
        // 速いほどたくさん. ゆっくりのときはほとんど出さない.
        streakTimer += dt
        let interval = 0.22 - 0.18 * speed01
        let dir = plane.velocity.normalized()
        if active, speed01 > 0.12, streakTimer > interval, let slot = streaks.firstIndex(where: { $0.age >= $0.life }) {
            streakTimer = 0
            let right = dir.cross(.up).normalized(or: .right)
            let up = right.cross(dir)
            let ang = Float.random(in: 0..<(2 * .pi), using: &rng)
            let radius = Float.random(in: 1.6...4.5, using: &rng)
            let p = plane.position + dir * Float.random(in: 8...16, using: &rng) + (right * cos(ang) + up * sin(ang)) * radius
            streaks[slot].position = p
            streaks[slot].direction = dir
            streaks[slot].age = 0
            streaks[slot].life = 0.55
        }
        for i in streaks.indices {
            var s = streaks[i]
            s.age += dt
            let alive = s.age < s.life
            if s.entity.isEnabled != alive { s.entity.isEnabled = alive }
            if alive {
                let length = 1.2 + speed01 * 2.2
                let toCam = (camera - s.position).normalized()
                let x = s.direction.cross(toCam).normalized(or: .right)
                let z = x.cross(s.direction)
                s.entity.position = s.position
                s.entity.orientation = simd_quatf(simd_float3x3(columns: (x, s.direction, z)))
                s.entity.scale = SIMD3(1, length, 1)
                let k = sin(s.age / s.life * .pi) * speed01
                let level = clamp(Int(k * 5), 0, 4)
                if level != s.level {
                    s.level = level
                    s.entity.model?.materials = [streakMaterials[level]]
                }
            }
            streaks[i] = s
        }
    }

    // MARK: - 出来事

    func gemBurst(at position: Vec3) {
        burstGem.position = position
        if var p = burstGem.components[ParticleEmitterComponent.self] {
            p.burst()
            burstGem.components.set(p)
        }
    }

    /// ワープの光の筋. strength 0〜1.
    func warpStreaks(strength: Float) {
        guard let plane = lastPlane else { return }
        let f = plane.basis.forward
        warpFX.position = plane.position + f * 22
        warpFX.orientation = simd_quatf(from: SIMD3(0, 0, 1), to: simd_normalize(-f))
        if var p = warpFX.components[ParticleEmitterComponent.self] {
            p.mainEmitter.birthRate = 600 * strength
            warpFX.components.set(p)
        }
    }

    func ringBurst(at position: Vec3, boost: Bool) {
        let e = boost ? burstBlue : burstGold
        e.position = position
        if var p = e.components[ParticleEmitterComponent.self] {
            p.burst()
            e.components.set(p)
        }
    }

    func cloudPuff(at position: Vec3) {
        puff.position = position
        if var p = puff.components[ParticleEmitterComponent.self] {
            p.burst()
            puff.components.set(p)
        }
    }

    func landing(at position: Vec3, surface: CourseWorld.Surface) {
        let e = surface == .ground ? puff : splash
        e.position = position
        if var p = e.components[ParticleEmitterComponent.self] {
            p.burst()
            e.components.set(p)
        }
    }
}
