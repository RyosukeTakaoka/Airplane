import Combine
import Foundation
import RealityKit
import UIKit

/// RealityKit の画面を受け持つ. 物理やルールは知らず, 渡された状態を描くだけ.
///
/// - ARView を「AR を使わないモード」で作り, 自分で置いたカメラから描く.
/// - 太陽(影つき)と, 空の画像からの環境光で照らす.
/// - 毎コマ `onUpdate` を呼び, その結果(機体・カメラの位置)を反映する.
@MainActor
final class SceneDirector {
    let view: ARView
    var onUpdate: ((Float) -> Void)?

    private let anchor = AnchorEntity(world: .zero)
    private let camera = PerspectiveCamera()
    private let sun = DirectionalLight()
    private var course: CourseScene?
    private var effects: FlightEffects?
    private let planeRoot = Entity()
    private var carpet: CarpetRig?
    private var post: PostProcessor?
    private var subscription: Cancellable?
    private var flutterTime: Float = 0
    private var flashLevel: Float = 0
    /// ワープの白さ(0〜1). ワープ中はこちらが優先.
    private var warpLevel: Float = 0

    /// 明るさの調整つまみ(実機で見て合わせる).
    /// コースの JSON の太陽の強さ(Blender の確認用シーンの基準)に掛ける数と,
    /// 空の画像からの環境光に足す明るさ(2 の何乗倍か).
    static let sunIntensityScale: Float = 0.33
    static let ambientExposureOffset: Float = 0.5

    init(quality: GameSettings.Quality) {
        view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.renderOptions.insert([.disableMotionBlur, .disableDepthOfField, .disablePersonOcclusion,
                                   .disableGroundingShadows, .disableCameraGrain,
                                   .disableAREnvironmentLighting])
        if quality == .standard { view.renderOptions.insert(.disableHDR) }
        view.environment.background = .color(UIColor(red: 0.8, green: 0.88, blue: 0.97, alpha: 1))
        camera.camera.near = 0.08
        camera.camera.far = 4000
        camera.camera.fieldOfViewInDegrees = 50
        anchor.addChild(camera)
        anchor.addChild(sun)
        anchor.addChild(planeRoot)
        view.scene.addAnchor(anchor)
        subscription = view.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.onUpdate?(Float(event.deltaTime))
        }
    }

    /// コースと機体を置く.
    func install(course: CourseScene, carpet: CarpetRig, effects: FlightEffects, assets: AssetLibrary,
                 quality: GameSettings.Quality) {
        self.course?.root.removeFromParent()
        self.effects?.root.removeFromParent()
        self.course = course
        self.effects = effects
        anchor.addChild(course.root)
        anchor.addChild(effects.root)

        self.carpet?.root.removeFromParent()
        self.carpet = carpet
        planeRoot.addChild(carpet.root)

        let data = course.world.data
        // 太陽: コースの JSON の向き・色・強さ.
        let toSun = data.sun.direction
        sun.light.color = UIColor(srgb: data.sun.color)
        sun.light.intensity = data.sun.intensity * Self.sunIntensityScale
        sun.look(at: .zero, from: toSun * 200, relativeTo: nil)
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: quality == .high ? 60 : 30, depthBias: 2.0)

        // 環境光: 空の画像そのものから. 影の側も空の色でほんのり明るくなる.
        // iPadOS 18 からの作り方(EnvironmentResource(equirectangular:))は完了を待つ処理なので,
        // 別の Task で作り, できあがったら差し替える(それまでは標準の環境光で描かれる).
        if let image = assets.cgImage(data.sky, ext: "png") {
            Task { @MainActor [weak self] in
                guard let env = try? await EnvironmentResource(equirectangular: image) else { return }
                self?.view.environment.lighting.resource = env
            }
        }
        view.environment.lighting.intensityExponent = log2(max(data.ambient, 0.1)) + Self.ambientExposureOffset
        view.environment.background = .color(UIColor(srgb: data.fog.color))

        let processor = PostProcessor(settings: .init(fogColorSRGB: vec(data.fog.color), fogStart: data.fog.start,
                                                      fogEnd: data.fog.end, vignette: quality == .high ? 0.16 : 0))
        post?.detach(from: view)
        processor.attach(to: view)
        post = processor
    }

    /// 毎コマ: じゅうたんとカメラを動かし, 景色と演出を更新する.
    /// time は画面の時間, courseTime はワールドの時間(動くゲートの位置を物理と合わせるため).
    func render(plane: FlightState, spec: PlaneSpec, pose: CameraRig.Pose, floorY: Float, flying: Bool,
                nextRing: Int?, time: Float, courseTime: Float, dt: Float) {
        // じゅうたん: 物理の向き + ほんの少しのゆれ. 布の波は CarpetRig が作る.
        flutterTime += dt
        let speed01 = clamp((plane.speed - spec.minSpeed) / (spec.maxSpeed - spec.minSpeed), 0, 1)
        let flutterAmp: Float = flying ? (0.004 + 0.008 * speed01 + 0.015 * min(plane.turbulence, 1)) : 0
        let flutterRoll = sin(flutterTime * 11) * flutterAmp + sin(flutterTime * 17 + 1) * flutterAmp * 0.5
        let flutterPitch = sin(flutterTime * 9 + 2) * flutterAmp * 0.6
        let basis = Basis(heading: plane.heading, pitch: plane.pitch + flutterPitch, bank: plane.bank + flutterRoll)
        planeRoot.position = plane.position
        planeRoot.orientation = simd_quatf(simd_float3x3(columns: (basis.right, basis.up, -basis.forward)))
        carpet?.update(dt: dt, speed01: flying ? speed01 : 0.15, turbulence: plane.turbulence,
                       climb: plane.velocity.y / max(plane.speed, 1))

        // カメラ.
        camera.look(at: pose.target, from: pose.position, relativeTo: nil)
        camera.orientation = camera.orientation * simd_quatf(angle: -pose.roll, axis: SIMD3(0, 0, 1))
        camera.camera.fieldOfViewInDegrees = pose.verticalFOV * 180 / .pi

        course?.update(camera: pose.position, plane: plane.position, nextRing: nextRing, time: time,
                       courseTime: courseTime, dt: dt)
        // 飛行機雲は, じゅうたんの後ろの 2 つの角から.
        let half = spec.halfSpan
        let tipL = plane.position - basis.right * half - basis.forward * 0.9
        let tipR = plane.position + basis.right * half - basis.forward * 0.9
        effects?.update(plane: plane, spec: spec, tips: (tipL, tipR), camera: pose.position, floorY: floorY,
                        flying: flying, dt: dt)

        applyFlash()
    }

    /// 白いもや(雲を抜けたとき・ワープ)を, 後処理の設定に反映する.
    private func applyFlash() {
        let level = max(flashLevel, warpLevel)
        if var s = post?.settings, abs(s.flash - level) > 0.005 {
            s.flash = level
            post?.settings = s
        }
    }

    /// 白いもやを少しずつ消す(止まっているときも呼ぶ).
    func fadeFlash(dt: Float) {
        flashLevel = max(0, flashLevel - dt * 1.4)
        applyFlash()
    }

    /// 画面を白くする(ワープで来たとき, 白から始めるため).
    func setFlash(_ level: Float) {
        flashLevel = level
    }

    /// ワープの演出. progress 0〜1 で画面が白くなり, じゅうたんの周りに光の粒が流れる.
    func warp(progress: Float) {
        warpLevel = smoothstep(0.15, 1.0, progress)
        effects?.warpStreaks(strength: progress)
        applyFlash()
    }

    // MARK: - 出来事の演出

    func ringCollected(_ index: Int, boost: Bool, time: Float) {
        course?.collectRing(index, time: time)
        if let p = course?.ringPosition(index) { effects?.ringBurst(at: p, boost: boost) }
    }

    func landed(at position: Vec3, surface: CourseWorld.Surface) {
        effects?.landing(at: position, surface: surface)
    }

    func passedThroughCloud(at position: Vec3) {
        flashLevel = 0.35
        effects?.cloudPuff(at: position)
    }

    func collect(_ index: Int) {
        if let p = course?.collect(index) { effects?.gemBurst(at: p) }
    }

    func passedGate(_ index: Int) {
        if let p = course?.passGate(index) { effects?.ringBurst(at: p, boost: true) }
    }

    /// 続きから・チェックポイントからのとき, リングと集めるものの見た目を, ルールの状態に合わせる.
    func syncCourse(session: GameSession, time: Float) {
        course?.sync(rings: { session.rings.isCollected($0) }, collected: session.collected,
                     passedGates: session.section)
    }

    func tearDown() {
        subscription?.cancel()
        subscription = nil
        post?.detach(from: view)
        onUpdate = nil
    }

}
