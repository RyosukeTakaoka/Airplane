import Foundation
import Observation
import RealityKit
import UIKit

/// 1 回のゲーム画面の司会役.
///
/// 入力(指・傾き)を読んで物理(`GameSession`)を進め, カメラ(`CameraRig`)を動かし,
/// 描画(`SceneDirector`)・音(`SoundEngine`)・画面の表示(HUD)に知らせる.
/// 物理は Core にあり, ここは「つなぐ」だけ.
@MainActor
@Observable
final class FlightController {
    enum LoadState: Equatable {
        case loading(Double)
        case ready
        case failed(String)
    }

    enum Phase: Equatable { case aiming, flying, ended }

    /// 画面の上に出す数字(1 秒に 15 回だけ更新して, SwiftUI を重くしない).
    struct HUD: Equatable {
        var distance: Float = 0
        var time: Float = 0
        var rings = 0
        var ringTotal = 0
        var combo = 0
        var speed: Float = 0
        var speed01: Float = 0
        var altitude: Float = 0
        var stalled = false
        var offCourse = false
        var score = 0
        var inUpdraft = false
    }

    /// 画面の中央にちょっと出る言葉(「パーフェクト!」など).
    struct Toast: Equatable, Identifiable {
        enum Style { case gold, blue, warning, info }
        let id = UUID()
        let text: String
        let style: Style
    }

    private(set) var loadState: LoadState = .loading(0)
    private(set) var phase: Phase = .aiming
    private(set) var hud = HUD()
    private(set) var toast: Toast?
    private(set) var result: FlightResult?
    var isPaused = false

    /// 指でなぞった量(-1〜1). SwiftUI のジェスチャーが書き込む.
    @ObservationIgnored var dragStick: SIMD2<Float> = .zero

    let course: CourseInfo
    let spec: PlaneSpec
    let settings: GameSettings
    let sound: SoundEngine
    @ObservationIgnored var onFinished: ((FlightResult) -> Void)?

    // ここから下は画面に直接は出さない(毎コマ変わるので, SwiftUI の監視から外す).
    private let assets = AssetLibrary()
    private let motion = MotionInput()
    @ObservationIgnored private(set) var director: SceneDirector?
    @ObservationIgnored private var session: GameSession?
    @ObservationIgnored private var rig: CameraRig?
    @ObservationIgnored private var world: CourseWorld?
    @ObservationIgnored private var time: Float = 0
    @ObservationIgnored private var hudTimer: Float = 0
    @ObservationIgnored private var endedTimer: Float = 0
    @ObservationIgnored private var launchedAt: Float = 0
    @ObservationIgnored private var smoothedInput = FlightInput.neutral
    /// コースの雲を通ったかの判定(CourseScene の関数を受け取る).
    @ObservationIgnored private var sceneCloudHit: ((Vec3) -> Vec3?)?

    init(course: CourseInfo, plane: PlaneKind, settings: GameSettings, sound: SoundEngine) {
        self.course = course
        self.spec = .spec(for: plane)
        self.settings = settings
        self.sound = sound
    }

    // MARK: - 準備

    /// ARView を作り, コースを読み込む(GameView から 1 回だけ呼ばれる).
    func makeView() -> ARView {
        if let director { return director.view }
        let d = SceneDirector(quality: settings.quality)
        director = d
        d.onUpdate = { [weak self] dt in self?.frame(dt) }
        Task { await load() }
        return d.view
    }

    private func load() async {
        do {
            loadState = .loading(0.02)
            let id = course.id
            let world = try await Task.detached { try CourseCatalog.world(for: id) }.value
            self.world = world
            let scene = try await CourseScene.build(world: world, assets: assets, quality: settings.quality) { [weak self] p in
                self?.loadState = .loading(0.05 + p * 0.9)
            }
            let plane = try assets.model(spec.modelName)
            let effects = FlightEffects(assets: assets, course: world.data)
            director?.install(course: scene, plane: plane, effects: effects, assets: assets, quality: settings.quality)
            sceneCloudHit = { [weak scene] p in scene?.cloudHit(at: p) }
            resetSession()
            loadState = .ready
            sound.start()
            if settings.controlMode == .tilt { motion.start() }
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    private func resetSession() {
        guard let world else { return }
        let s = GameSession(spec: spec, world: world)
        session = s
        var r = CameraRig(plane: s.state)
        r.mode = .aiming
        rig = r
        phase = .aiming
        result = nil
        time = 0
        endedTimer = 0
        hud = HUD(ringTotal: world.data.rings.count)
        smoothedInput = .neutral
        director?.resetRings()
    }

    // MARK: - 操作

    /// 画面を上へはじいて投げる. power は 0〜1.
    func launch(power: Float) {
        guard loadState == .ready, phase == .aiming, var s = session else { return }
        let events = s.launch(power: power)
        session = s
        launchedAt = time
        rig?.mode = .launch
        phase = .flying
        if settings.controlMode == .tilt { motion.calibrate() }
        handle(events)
    }

    func restart() {
        resetSession()
    }

    func tearDown() {
        motion.stop()
        sound.setWind(speed01: 0, active: false)
        director?.tearDown()
    }

    private func currentInput() -> FlightInput {
        var raw: FlightInput
        switch settings.controlMode {
        case .drag:
            raw = FlightInput(turn: dragStick.x, pitch: -dragStick.y)
        case .tilt:
            raw = motion.input(sensitivity: 1)
        }
        let k = Float(settings.sensitivity)
        raw.turn = clamp(raw.turn * k, -1, 1)
        raw.pitch = clamp(raw.pitch * k * (settings.invertPitch ? -1 : 1), -1, 1)
        return raw
    }

    // MARK: - 毎コマ

    private func frame(_ rawDT: Float) {
        guard loadState == .ready, var s = session, var r = rig, let world else { return }
        let dt = min(rawDT, 1.0 / 20.0)
        if isPaused { return }
        time += dt

        // 入力は少しだけなめらかにする(指のふるえで機体ががたつかないように).
        let input = currentInput()
        smoothedInput.turn = mix(smoothedInput.turn, input.turn, approach(14, dt))
        smoothedInput.pitch = mix(smoothedInput.pitch, input.pitch, approach(14, dt))

        var events: [GameSession.Event] = []
        if phase == .aiming {
            // 投げる前: 手に持っているように, ふわふわ上下する.
            var hold = s.state
            hold.position.y += sin(time * 2.2) * 0.05
            hold.pitch = 0.05 + sin(time * 1.7) * 0.02
            r.update(plane: hold, spec: spec, dt: dt, shakeStrength: 0)
            render(state: hold, rig: r, world: world, flying: false, dt: dt)
            session = s
            rig = r
            return
        }

        events = s.advance(by: dt, input: smoothedInput)
        if r.mode == .launch && time - launchedAt > 1.0 { r.mode = .flight }
        if s.isOver { r.mode = .landed }
        let shake = (s.state.isStalled ? 0.6 : 0) + min(s.state.turbulence, 1) * 0.35
            + clamp((s.state.speed - spec.cruiseSpeed) / 10, 0, 0.4)
        r.update(plane: s.state, spec: spec, dt: dt, shakeStrength: s.isOver ? 0 : shake)
        r.keepAbove(floor: world.collisionHeight(x: r.pose.position.x, z: r.pose.position.z))
        session = s
        rig = r
        handle(events)
        render(state: s.state, rig: r, world: world, flying: !s.isOver, dt: dt)

        if !s.isOver, world.data.kind == "clouds", let hit = sceneCloudHit?(s.state.position) {
            director?.passedThroughCloud(at: hit)
        }

        let speed01 = clamp((s.state.speed - spec.minSpeed) / (spec.maxSpeed - spec.minSpeed), 0, 1)
        sound.setWind(speed01: speed01, active: !s.isOver)

        hudTimer += dt
        if hudTimer > 1.0 / 15.0 {
            hudTimer = 0
            hud.distance = s.score.distance
            hud.time = s.time
            hud.rings = s.score.rings
            hud.combo = s.combo.current
            hud.speed = s.state.speed
            hud.speed01 = speed01
            hud.altitude = s.altitude
            hud.stalled = s.state.isStalled
            hud.score = s.score.total
            hud.inUpdraft = s.state.verticalWind > 2.5
        }

        if s.isOver {
            endedTimer += dt
            if endedTimer > 2.2, result == nil { finish(s) }
        }
    }

    private func render(state: FlightState, rig: CameraRig, world: CourseWorld, flying: Bool, dt: Float) {
        let floor = world.collisionHeight(x: state.position.x, z: state.position.z)
        director?.render(plane: state, spec: spec, pose: rig.pose, floorY: floor, flying: flying,
                         nextRing: session?.rings.nextRingIndex(after: state.position), time: time, dt: dt)
    }

    private func handle(_ events: [GameSession.Event]) {
        for e in events {
            switch e {
            case .launched:
                sound.play(.launch)
            case .ringPassed(let index, let perfect, let boost, let combo):
                director?.ringCollected(index, boost: boost, time: time)
                sound.play(perfect ? .ringPerfect : .ring)
                if boost { sound.play(.boost, gain: 0.8) }
                if combo >= 3 { sound.play(.combo, gain: 0.6) }
                if boost {
                    show("ブースト!", .blue)
                } else if perfect {
                    show(combo >= 3 ? "パーフェクト! ×\(combo)" : "パーフェクト!", .gold)
                } else if combo >= 3 {
                    show("\(combo) れんぞく!", .gold)
                }
            case .ringMissed:
                break
            case .stallStarted:
                sound.play(.stall, gain: 0.7)
                show("失速! 機首を下げよう", .warning)
            case .stallEnded:
                break
            case .enteredUpdraft:
                sound.play(.updraft, gain: 0.7)
                show("上昇気流!", .info)
            case .finished:
                sound.play(.finish)
                show("ゴール!", .gold)
            case .ended(let reason):
                phase = .ended
                hud.offCourse = false
                if let s = session { director?.landed(at: s.state.position, surface: world?.surface(at: s.state.position) ?? .ground) }
                switch reason {
                case .landed(.water), .crashed(.water): sound.play(.landWater)
                case .landed(.cloud), .crashed(.cloud): sound.play(.landCloud)
                case .finished: break
                default: sound.play(.landGround)
                }
                sound.setWind(speed01: 0, active: false)
            case .offCourseWarning(let far):
                hud.offCourse = far
                if far { show("コースにもどろう", .warning) }
            }
        }
    }

    private func show(_ text: String, _ style: Toast.Style) {
        let t = Toast(text: text, style: style)
        toast = t
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            if self?.toast?.id == t.id { self?.toast = nil }
        }
    }

    private func finish(_ s: GameSession) {
        let r = FlightResult(courseID: course.id, plane: spec.kind, score: s.score, date: .now)
        result = r
        onFinished?(r)
    }
}
