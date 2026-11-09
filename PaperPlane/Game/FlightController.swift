import Foundation
import Observation
import RealityKit
import UIKit

/// 1 つのワールドを飛ぶあいだの司会役.
///
/// 入力(指・傾き)を読んで物理(`GameSession`)を進め, カメラ(`CameraRig`)を動かし,
/// 描画(`SceneDirector`)・音(`SoundEngine`)・画面の表示(HUD)に知らせる.
/// 物理とルールは Core にあり, ここは「つなぐ」だけ.
///
/// ## 流れ
/// 読み込み → スタート待ち(タップ) → 飛ぶ → (失敗 → 「チェックポイントから」ボタン → 飛ぶ)
/// → 最後のワープの輪 → ワープの演出 → 次のワールドへ(AppModel が新しい司会役を作る).
///
/// ## 一時停止と続きから
/// ⏸ で止める. アプリを閉じると, その瞬間を `suspendedGame` で保存する.
/// 開き直すと, 保存した瞬間から「止まった状態」で始まり, 「つづける」で 3・2・1 のあと動き出す.
@MainActor
@Observable
final class FlightController {
    enum LoadState: Equatable {
        case loading(Double)
        case ready
        case failed(String)
    }

    enum Phase: Equatable {
        /// スタート待ち.
        case aiming
        case flying
        /// 失敗(パネルを出して, ボタンを待つ).
        case failed(GameSession.EndReason)
        /// ワープの輪を通った(ワープの演出中).
        case warping
    }

    /// 画面の上に出す数字(1 秒に 15 回だけ更新して, SwiftUI を重くしない).
    struct HUD: Equatable {
        var time: Float = 0
        var rings = 0
        var ringTotal = 0
        var gems = 0
        var gemTotal = 0
        var combo = 0
        var speed01: Float = 0
        var altitude: Float = 0
        var stalled = false
        var offCourse = false
        var score = 0
        var inUpdraft = false
        /// 滝の水しぶき(0〜1). 画面を白くかくす. 滝をぬけても少しのあいだ残る.
        var splash: Float = 0
        var section = 0
        var sectionCount = 3
        var sectionTitle = ""
        var sectionProgress: Float = 0
        /// 横風の向き(画面の右が +). 風が無ければ nil.
        var wind: Float?
        var lowFlying = false
        /// 雪崩までの距離(m). 追いかけられていないときは nil.
        var chaser: Float?
        /// ボスの区間の名前(ボスのときだけ).
        var boss: String?
        /// ボスの区間で, あと何個ゲートをくぐればいいか(必要ないときは nil).
        var ringsNeeded: Int?
    }

    /// 画面の中央にちょっと出る言葉(「パーフェクト!」など).
    struct Toast: Equatable, Identifiable {
        enum Style { case gold, blue, warning, info, green, boss }
        let id = UUID()
        let text: String
        let style: Style
        var stars: Int? = nil
    }

    private(set) var loadState: LoadState = .loading(0)
    private(set) var phase: Phase = .aiming
    private(set) var hud = HUD()
    private(set) var toast: Toast?
    /// 区間の始まりに出す案内(区間の名前とヒント).
    private(set) var banner: (title: String, hint: String?)?
    /// 一時停止中か. `countdown` が入っているあいだは, 3・2・1 の途中.
    private(set) var isPaused = false
    private(set) var countdown: Int?
    /// ワールドの結果(ワープのときに AppModel へ渡す).
    private(set) var results: [GameSession.SectionResult] = []

    /// 指でなぞった量(-1〜1). SwiftUI のジェスチャーが書き込む.
    @ObservationIgnored var dragStick: SIMD2<Float> = .zero

    let course: CourseInfo
    let spec: PlaneSpec
    let settings: GameSettings
    let sound: SoundEngine
    let pattern: CarpetPattern
    /// ワープで来たか(スタート待ちをせず, 飛んでいる状態で始まる).
    let arrivedByWarp: Bool
    @ObservationIgnored var onSectionCleared: ((GameSession.SectionResult, Set<Int>) -> Void)?
    @ObservationIgnored var onWorldCleared: ((GameSession) -> Void)?
    /// 状態を保存したいとき(チェックポイント・一時停止・数秒ごと)に呼ぶ.
    @ObservationIgnored var onSnapshot: ((SuspendedGame) -> Void)?

    // ここから下は画面に直接は出さない(毎コマ変わるので, SwiftUI の監視から外す).
    @ObservationIgnored private let assets = AssetLibrary()
    @ObservationIgnored private let motion = MotionInput()
    @ObservationIgnored private(set) var director: SceneDirector?
    @ObservationIgnored private var session: GameSession?
    @ObservationIgnored private var restoring: GameSession.Snapshot?
    @ObservationIgnored private var rig: CameraRig?
    @ObservationIgnored private var world: CourseWorld?
    @ObservationIgnored private var time: Float = 0
    @ObservationIgnored private var hudTimer: Float = 0
    @ObservationIgnored private var saveTimer: Float = 0
    @ObservationIgnored private var failedTimer: Float = 0
    @ObservationIgnored private var warpTimer: Float = 0
    @ObservationIgnored private var launchedAt: Float = 0
    @ObservationIgnored private var smoothedInput = FlightInput.neutral
    /// コースの雲を通ったかの判定(CourseScene の関数を受け取る).
    @ObservationIgnored private var sceneCloudHit: ((Vec3) -> Vec3?)?

    init(course: CourseInfo, settings: GameSettings, sound: SoundEngine, pattern: CarpetPattern,
         arrivedByWarp: Bool = false, restoring: GameSession.Snapshot? = nil) {
        self.course = course
        self.spec = .carpet
        self.settings = settings
        self.sound = sound
        self.pattern = pattern
        self.arrivedByWarp = arrivedByWarp
        self.restoring = restoring
    }

    // MARK: - 準備

    /// ARView を作り, コースを読み込む(GameView から 1 回だけ呼ばれる).
    func makeView() -> ARView {
        if let director { return director.view }
        let d = SceneDirector(quality: settings.quality)
        director = d
        d.onUpdate = { [weak self] dt in self?.frame(dt) }
        if arrivedByWarp { d.setFlash(1.0) }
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
            let carpet = try CarpetRig(assets: assets, pattern: pattern)
            let effects = FlightEffects(assets: assets, course: world.data)
            director?.install(course: scene, carpet: carpet, effects: effects, assets: assets, quality: settings.quality)
            sceneCloudHit = { [weak scene] p in scene?.cloudHit(at: p) }
            startSession()
            loadState = .ready
            sound.start()
            if settings.controlMode == .tilt { motion.start() }
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    private func startSession() {
        guard let world else { return }
        var s: GameSession
        if let snap = restoring {
            // 続きから: 保存した瞬間に戻し, 止まった状態で始める.
            s = GameSession(spec: spec, world: world, tuning: settings.tuning, restoring: snap)
            restoring = nil
            isPaused = true
        } else {
            s = GameSession(spec: spec, world: world, tuning: settings.tuning)
            if arrivedByWarp { s.startFlying() }
        }
        session = s
        var r = CameraRig(plane: s.state)
        r.mode = s.phase == .ready ? .aiming : .flight
        // カメラを先に落ち着かせておく(続きからのとき, 急に動かないように).
        if s.phase != .ready {
            for _ in 0..<180 { r.update(plane: s.state, spec: spec, dt: 1 / 60, shakeStrength: 0) }
        }
        rig = r
        results = s.results
        switch s.phase {
        case .ready: phase = .aiming
        case .failed(let reason): phase = .failed(reason); failedTimer = 10; showsFailurePanel = true
        case .cleared: phase = .warping
        default: phase = .flying
        }
        time = s.time
        hud = HUD(ringTotal: world.data.rings.count, gemTotal: s.totalCollectibles, sectionCount: s.sections.count)
        smoothedInput = .neutral
        director?.syncCourse(session: s, time: s.time)
        if s.phase != .ready {
            showBanner(for: s)
            if case .failed = s.phase {} else { handle(s.sectionStartEvents()) }
        }
        if arrivedByWarp { sound.play(.warp, gain: 0.6) }
    }

    // MARK: - 操作

    /// 画面をタップ(はじく)してスタート. power は 0〜1.
    func launch(power: Float) {
        guard loadState == .ready, phase == .aiming, !isPaused, var s = session else { return }
        let events = s.launch(power: power)
        session = s
        launchedAt = time
        rig?.mode = .launch
        phase = .flying
        if settings.controlMode == .tilt { motion.calibrate() }
        handle(events)
        handle(s.sectionStartEvents())
        showBanner(for: s)
    }

    /// 失敗したあと, チェックポイントからやり直す.
    func retryFromCheckpoint() {
        guard var s = session, s.isFailed else { return }
        s.respawn()
        session = s
        phase = .flying
        failedTimer = 0
        showsFailurePanel = false
        var r = CameraRig(plane: s.state)
        r.mode = .flight
        for _ in 0..<120 { r.update(plane: s.state, spec: spec, dt: 1 / 60, shakeStrength: 0) }
        rig = r
        director?.syncCourse(session: s, time: s.time)
        sound.play(.go, gain: 0.7)
        showBanner(for: s)
        handle(s.sectionStartEvents())
        if settings.controlMode == .tilt { motion.calibrate() }
        saveSnapshot()
    }

    func pause() {
        guard loadState == .ready, !isPaused else { return }
        isPaused = true
        countdown = nil
        sound.setWind(speed01: 0, active: false)
        saveSnapshot()
    }

    /// 「つづける」: 3・2・1 のあと動き出す.
    func resume() {
        guard isPaused, countdown == nil else { return }
        if phase != .flying {
            isPaused = false
            return
        }
        countdown = 3
        sound.play(.countdown)
        Task { [weak self] in
            for n in [2, 1] {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let self, self.countdown != nil else { return }
                self.countdown = n
                self.sound.play(.countdown)
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, self.countdown != nil else { return }
            self.countdown = nil
            self.isPaused = false
            self.sound.play(.go, gain: 0.8)
            if self.settings.controlMode == .tilt { self.motion.calibrate() }
        }
    }

    /// ワールドの最初からやり直す(一時停止のメニューから).
    func restartWorld() {
        guard let world else { return }
        var s = GameSession(spec: spec, world: world, tuning: settings.tuning)
        if arrivedByWarp { s.startFlying() }
        session = s
        phase = s.phase == .ready ? .aiming : .flying
        showsFailurePanel = false
        results = []
        isPaused = false
        countdown = nil
        var r = CameraRig(plane: s.state)
        r.mode = s.phase == .ready ? .aiming : .flight
        rig = r
        director?.syncCourse(session: s, time: s.time)
        hud = HUD(ringTotal: world.data.rings.count, gemTotal: s.totalCollectibles, sectionCount: s.sections.count)
    }

    func tearDown() {
        motion.stop()
        sound.setWind(speed01: 0, active: false)
        director?.tearDown()
    }

    /// 今の瞬間(続きから遊ぶため). スタート前・ワープ中は保存しない.
    var suspendedGame: SuspendedGame? {
        guard let s = session, s.phase != .ready, !s.isCleared else { return nil }
        return SuspendedGame(stageID: course.id, flight: s.snapshot, video: nil, savedAt: .now)
    }

    private func saveSnapshot() {
        if let g = suspendedGame { onSnapshot?(g) }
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
        director?.fadeFlash(dt: dt)
        if isPaused {
            render(state: s.state, rig: r, world: world, flying: false, dt: 0)
            return
        }
        time += dt

        // 入力は少しだけなめらかにする(指のふるえで機体ががたつかないように).
        let input = currentInput()
        smoothedInput.turn = mix(smoothedInput.turn, input.turn, approach(14, dt))
        smoothedInput.pitch = mix(smoothedInput.pitch, input.pitch, approach(14, dt))

        if phase == .aiming {
            // スタート前: じゅうたんが, ふわふわ浮いて待っている.
            var hold = s.state
            hold.position.y += sin(time * 2.2) * 0.08
            hold.pitch = 0.03 + sin(time * 1.7) * 0.02
            hold.bank = sin(time * 1.3) * 0.04
            r.update(plane: hold, spec: spec, dt: dt, shakeStrength: 0)
            render(state: hold, rig: r, world: world, flying: false, dt: dt)
            rig = r
            return
        }

        let events = s.advance(by: dt, input: smoothedInput)
        if r.mode == .launch && time - launchedAt > 1.0 { r.mode = .flight }
        if s.isFailed { r.mode = .landed }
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
            updateHUD(s, speed01: speed01)
        }

        // 数秒ごとに保存(電池が急に切れても, だいたいの所から続けられるように).
        saveTimer += dt
        if saveTimer > 5, phase == .flying {
            saveTimer = 0
            saveSnapshot()
        }

        if case .failed = phase {
            failedTimer += dt
            if failedTimer > 1.1, !showsFailurePanel { showsFailurePanel = true }
        }
        if phase == .warping {
            warpTimer += dt
            director?.warp(progress: min(warpTimer / 1.4, 1))
            if warpTimer > 1.4, warpTimer - dt <= 1.4 { onWorldCleared?(s) }
        }
    }

    /// 失敗のパネルを出しているか(落ちる様子を少し見せてから出す).
    private(set) var showsFailurePanel = false

    private func updateHUD(_ s: GameSession, speed01: Float) {
        hud.time = s.time
        hud.rings = s.score.rings
        hud.combo = s.combo.current
        hud.gems = s.collected.count
        hud.speed01 = speed01
        hud.altitude = s.altitude
        hud.stalled = s.state.isStalled
        hud.score = s.score.total
        hud.inUpdraft = s.state.verticalWind > 2.5
        hud.splash = max(s.waterfallSplash, hud.splash - 0.06)
        hud.section = s.section
        hud.sectionTitle = s.currentSection.title
        hud.sectionProgress = s.sectionProgress
        hud.chaser = s.isOver ? nil : s.chaserDistance
        hud.boss = s.currentSection.boss?.title
        hud.ringsNeeded = s.isOver ? nil : s.requiredGatesLeft
        hud.lowFlying = world?.data.lowBonus == true && s.altitude < GameSession.lowFlyHeight && s.phase == .flying
        if let w = world?.crosswindDirection(at: s.state.position) {
            // 画面の右(機体の右)へ向かう風を +.
            let right = s.state.basis.right.horizontal.normalized()
            hud.wind = clamp(w.dot(right) / 4, -1, 1)
        } else {
            hud.wind = nil
        }
    }

    private func render(state: FlightState, rig: CameraRig, world: CourseWorld, flying: Bool, dt: Float) {
        let floor = world.collisionHeight(x: state.position.x, z: state.position.z)
        director?.render(plane: state, spec: spec, pose: rig.pose, floorY: floor, flying: flying,
                         nextRing: session?.rings.nextRingIndex(after: state.position, time: session?.time ?? 0),
                         time: time, courseTime: session?.time ?? 0, chaserZ: session?.chaserZ, dt: dt)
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
            case .collected(let index):
                director?.collect(index)
                sound.play(.gem, gain: 0.8)
            case .stallStarted:
                sound.play(.stall, gain: 0.7)
                show("失速! 機首を下げよう", .warning)
            case .stallEnded:
                break
            case .enteredUpdraft:
                sound.play(.updraft, gain: 0.7)
                show("上昇気流!", .info)
            case .touchedGround(let surface):
                sound.play(.skid, gain: 0.6)
                if let s = session { director?.landed(at: s.state.position, surface: surface) }
            case .sectionCleared(let result):
                results.removeAll { $0.index == result.index }
                results.append(result)
                if let s = session { onSectionCleared?(result, s.collected) }
            case .checkpoint(let section):
                sound.play(.checkpoint)
                let stars = results.first { $0.index == section - 1 }?.stars ?? 1
                show("チェックポイント!", .green, stars: stars)
                if let s = session {
                    director?.passedGate(section - 1)
                    showBanner(for: s)
                }
                saveSnapshot()
            case .failed(let reason):
                phase = .failed(reason)
                failedTimer = 0
                hud.offCourse = false
                if let s = session {
                    director?.landed(at: s.state.position, surface: world?.surface(at: s.state.position) ?? .ground)
                }
                switch reason {
                case .landed(.water), .crashed(.water): sound.play(.landWater)
                case .landed(.cloud), .crashed(.cloud): sound.play(.landCloud)
                case .missedGate: sound.play(.fail)
                default: sound.play(.landGround)
                }
                sound.setWind(speed01: 0, active: false)
                saveSnapshot()
            case .cleared:
                phase = .warping
                warpTimer = 0
                sound.play(.finish)
                sound.play(.warp, gain: 0.8)
                show("ワープ!", .blue)
            case .offCourseWarning(let far):
                hud.offCourse = far
                if far { show("コースにもどろう", .warning) }
            case .crosswind(let on):
                // 強風の知らせは, 画面の下の「強風」の表示だけにする(上の文字と重ならないように).
                if on { sound.play(.skid, gain: 0.5) }
            case .hitSideWall:
                // 道のはしの魔法のかべ(失敗ではない. 押しもどされるだけ).
                sound.play(.skid, gain: 0.6)
            case .lowFlying(let on):
                if on { show("すれすれ!", .gold) }
            case .bossStarted(let boss):
                sound.play(.boss)
                show(boss.title, .boss)
            case .bossCleared:
                sound.play(.finish)
                show("ボス突破!", .gold, stars: 3)
            }
        }
    }

    private func show(_ text: String, _ style: Toast.Style, stars: Int? = nil) {
        let t = Toast(text: text, style: style, stars: stars)
        toast = t
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: stars == nil ? 1_300_000_000 : 2_000_000_000)
            if self?.toast?.id == t.id { self?.toast = nil }
        }
    }

    private func showBanner(for s: GameSession) {
        let sec = s.currentSection
        banner = ("\(s.section + 1)/\(s.sections.count)  \(sec.title)", sec.hint)
        let current = banner?.title
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if self?.banner?.title == current { self?.banner = nil }
        }
    }
}

extension GameSession.EndReason {
    /// 失敗のパネルに出す言葉.
    var message: String {
        switch self {
        case .landed: return "降りてしまった…"
        case .crashed: return "ぶつかった!"
        case .hitObstacle: return "障害物にぶつかった!"
        case .missedGate: return "ゲートを通らなかった…"
        case .caught: return "雪崩に追いつかれた!"
        }
    }

    var tip: String {
        switch self {
        case .landed: return "輪をくぐると加速. 低く飛びすぎないように"
        case .crashed: return "急に下へ向けすぎないように"
        case .hitObstacle: return "障害物の反対がわの輪をねらおう"
        case .missedGate: return "光るゲート(大きな輪)を くぐって進もう. 動くゲートは, 着くころの場所をねらおう"
        case .caught: return "止まらずに, 低く速く飛びつづけよう"
        }
    }
}
