import AVFoundation
import Combine
import Foundation
import RealityKit
import UIKit

/// ソアリンの映像のステージの画面(RealityKit).
///
/// - カメラは動かない. ずっと奥に大きな板を置き, そこにソアリンの映像を貼る(`VideoMaterial`).
/// - じゅうたんは画面の手前(カメラから 7 m)の面を, 上下左右に動く.
/// - 輪は奥(62 m 先)から飛んできて, 決まった時刻にじゅうたんの面を通る.
/// 3D の世界と同じじゅうたん・輪・光の粒を使うので, 見た目がそろう.
@MainActor
final class VideoStageDirector {
    let view: ARView
    var onUpdate: ((Float) -> Void)?

    private let anchor = AnchorEntity(world: .zero)
    private let camera = PerspectiveCamera()
    private let sun = DirectionalLight()
    private let carpetRoot = Entity()
    private var carpet: CarpetRig?
    private var screen: ModelEntity?
    private var ringPool: [ModelEntity] = []
    private var ringMesh: MeshResource?
    private let burst = Entity()
    private var subscription: Cancellable?

    /// じゅうたんの面までの距離と, 輪が見え始める距離.
    static let carpetDepth: Float = 7
    static let farDepth: Float = 62
    static let fov: Float = 52

    init() {
        view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.renderOptions.insert([.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion,
                                   .disableGroundingShadows, .disableCameraGrain, .disableAREnvironmentLighting])
        view.environment.background = .color(UIColor(red: 0.05, green: 0.06, blue: 0.12, alpha: 1))
        camera.camera.near = 0.1
        camera.camera.far = 400
        camera.camera.fieldOfViewInDegrees = Self.fov
        camera.look(at: SIMD3(0, 0, -10), from: .zero, relativeTo: nil)
        anchor.addChild(camera)
        sun.light.intensity = 2600
        sun.light.color = UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        sun.look(at: .zero, from: SIMD3(2, 6, 4), relativeTo: nil)
        anchor.addChild(sun)
        anchor.addChild(carpetRoot)
        anchor.addChild(burst)
        view.scene.addAnchor(anchor)
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.onUpdate?(Float(event.deltaTime))
        }
    }

    /// 映像の板・じゅうたん・輪を置く. player が nil のときは, 映像の代わりに夕空の色の板.
    func install(player: AVPlayer?, assets: AssetLibrary, pattern: CarpetPattern) throws {
        // 映像の板: 縦の画角いっぱいに. 横は 16:9 なので, 4:3 の iPad では左右が少し切れる.
        let depth: Float = 120
        let height = 2 * depth * tan(Self.fov * .pi / 360) * 1.04
        let width = height * 16 / 9
        let plane = MeshResource.generatePlane(width: width, height: height)
        let material: RealityKit.Material
        if let player {
            material = VideoMaterial(avPlayer: player)
        } else {
            var m = UnlitMaterial()
            m.color = .init(tint: UIColor(red: 0.42, green: 0.55, blue: 0.85, alpha: 1))
            material = m
        }
        let s = ModelEntity(mesh: plane, materials: [material])
        s.position = SIMD3(0, 0, -depth)
        anchor.addChild(s)
        screen = s

        let rig = try CarpetRig(assets: assets, pattern: pattern)
        carpetRoot.addChild(rig.root)
        carpet = rig
        carpetRoot.scale = SIMD3(repeating: 0.9)

        ringMesh = try assets.mergedMesh("Ring").meshResource(name: "Ring")
        var p = ParticleEmitterComponent()
        p.emitterShape = .sphere
        p.emitterShapeSize = SIMD3(repeating: 0.3)
        p.birthDirection = .normal
        p.speed = 4
        p.burstCount = 50
        p.mainEmitter.birthRate = 0
        p.mainEmitter.lifeSpan = 0.8
        p.mainEmitter.size = 0.08
        p.mainEmitter.color = .evolving(start: .single(UIColor(red: 1, green: 0.88, blue: 0.5, alpha: 1)),
                                        end: .single(UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 0)))
        p.mainEmitter.blendMode = .additive
        p.mainEmitter.dampingFactor = 2.5
        if let star = try? assets.texture("FX_Star", ext: "png") { p.mainEmitter.image = star }
        burst.components.set(p)
    }

    /// 毎コマ: じゅうたんと, 見えている輪を描く.
    func render(session: VideoStageSession, carpetVisible: Float, dt: Float) {
        let pos = session.position
        let vel = session.velocity
        let base = SIMD3<Float>(0, -0.9, -Self.carpetDepth)
        carpetRoot.position = base + SIMD3(pos.x, pos.y, 0)
        // 少し上から見下ろす向き + 動く向きに傾ける.
        let bank = clamp(-vel.x * 0.09, -0.6, 0.6)
        let pitch = clamp(vel.y * 0.05, -0.35, 0.35) - 0.28
        carpetRoot.orientation = simd_quatf(angle: bank, axis: SIMD3(0, 0, 1)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))
        carpetRoot.isEnabled = carpetVisible > 0.02
        carpetRoot.scale = SIMD3(repeating: 0.9 * max(carpetVisible, 0.02))
        let speed = (vel * vel).sum().squareRoot()
        carpet?.update(dt: dt, speed01: clamp(0.4 + speed / 12, 0, 1), turbulence: 0.2, climb: vel.y / 6)

        // 輪.
        var used = 0
        for (i, t) in session.data.targets.enumerated() {
            guard let d = session.depth(of: t), !session.hits.contains(i) else { continue }
            if used >= ringPool.count {
                guard let ringMesh else { break }
                let e = ModelEntity(mesh: ringMesh, materials: [Materials.ring(boost: false, glow: 1)])
                anchor.addChild(e)
                ringPool.append(e)
            }
            let e = ringPool[used]
            used += 1
            e.isEnabled = true
            let z = -Self.carpetDepth - max(d, -0.2) * (Self.farDepth - Self.carpetDepth)
            e.position = SIMD3(t.x, t.y - 0.9, z)
            e.scale = SIMD3(repeating: t.r * session.hitScale)
            let fade = 1 - smoothstep(0.75, 1.0, d)
            let missed = session.misses.contains(i)
            var m = Materials.ring(boost: t.kind == "boost", glow: missed ? 0.2 : 1.2 + 0.8 * (1 - d))
            m.blending = .transparent(opacity: .init(floatLiteral: missed ? 0.35 * fade : fade))
            e.model?.materials = [m]
        }
        for k in used..<ringPool.count where ringPool[k].isEnabled { ringPool[k].isEnabled = false }
    }

    func hitBurst(at target: VideoStageData.Target) {
        burst.position = SIMD3(target.x, target.y - 0.9, -Self.carpetDepth)
        if var p = burst.components[ParticleEmitterComponent.self] {
            p.burst()
            burst.components.set(p)
        }
    }

    func tearDown() {
        subscription?.cancel()
        subscription = nil
        onUpdate = nil
    }
}
