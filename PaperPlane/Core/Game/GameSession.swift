import Foundation

/// 1 回のフライト(投げてから着地するまで)の進行役.
///
/// 画面のコマごとに `advance(by:input:)` を呼ぶと, 中で物理を 1/120 秒ずつ
/// 進め, その間に起きた出来事(リング・失速・着地など)を返す.
/// 描画や音はその出来事を見て演出を出す. ここ自体は画面のことを何も知らない.
struct GameSession {
    enum Phase: Equatable {
        /// 投げる前(手に持っている).
        case ready
        /// 手を離した直後. 少しのあいだ操縦が効かない.
        case launching(elapsed: Float)
        case flying
        case ended(EndReason)
    }

    enum EndReason: Equatable {
        case landed(CourseWorld.Surface)
        case finished
        case crashed(CourseWorld.Surface)
    }

    enum Event: Equatable {
        case launched(power: Float)
        case ringPassed(index: Int, perfect: Bool, boost: Bool, combo: Int)
        case ringMissed(index: Int)
        case stallStarted
        case stallEnded
        case enteredUpdraft
        case finished
        case ended(EndReason)
        case offCourseWarning(Bool)
    }

    let spec: PlaneSpec
    let world: CourseWorld
    private let model: FlightModel
    private(set) var phase: Phase = .ready
    private(set) var state: FlightState
    private(set) var rings: RingTracker
    private(set) var combo = ComboCounter()
    private(set) var score = ScoreBreakdown()
    private(set) var time: Float = 0
    /// 物理を進めきれずに残った時間(次のコマに持ち越す).
    private var accumulator: Float = 0
    private var inUpdraft = false
    private var warnedOffCourse = false
    private var finishPassed = false

    /// 投げた直後, 操縦が効かない時間.
    static let launchDuration: Float = 0.55

    init(spec: PlaneSpec, world: CourseWorld) {
        self.spec = spec
        self.world = world
        self.model = FlightModel(spec: spec)
        let start = world.data.start
        let dir = vec(start.f ?? [0, 0, -1])
        self.state = FlightState.launched(from: vec(start.p), direction: dir, speed: 0)
        self.rings = RingTracker(rings: world.data.rings)
    }

    var isOver: Bool {
        if case .ended = phase { return true }
        return false
    }

    var distance: Float { world.distance(of: state.position) }

    /// 地面からの高さ.
    var altitude: Float {
        state.position.y - world.collisionHeight(x: state.position.x, z: state.position.z)
    }

    /// 投げる. power は 0〜1(はじいた強さ).
    mutating func launch(power: Float) -> [Event] {
        guard phase == .ready else { return [] }
        let p = clamp(power, 0.35, 1)
        let start = world.data.start
        let dir = vec(start.f ?? [0, 0, -1])
        state = FlightState.launched(from: vec(start.p), direction: dir, speed: spec.launchSpeed * (0.55 + 0.45 * p),
                                     upAngle: 0.05 + 0.06 * p)
        phase = .launching(elapsed: 0)
        return [.launched(power: p)]
    }

    mutating func advance(by frameTime: Float, input: FlightInput) -> [Event] {
        guard !isOver, phase != .ready else { return [] }
        // 画面が一瞬止まったときに, 物理が一気に進みすぎないようにする.
        accumulator += min(frameTime, 0.1)
        var events: [Event] = []
        while accumulator >= FlightModel.fixedStep, !isOver {
            accumulator -= FlightModel.fixedStep
            events += substep(FlightModel.fixedStep, input: input)
        }
        return events
    }

    private mutating func substep(_ dt: Float, input: FlightInput) -> [Event] {
        var events: [Event] = []
        var effectiveInput = input
        if case .launching(let elapsed) = phase {
            effectiveInput = .neutral
            let e = elapsed + dt
            phase = e >= Self.launchDuration ? .flying : .launching(elapsed: e)
        }
        time += dt
        let before = state.position
        let wasStalled = state.isStalled
        model.step(&state, input: effectiveInput, wind: world, time: time, dt: dt)

        // リング.
        for r in rings.update(from: before, to: state.position) {
            switch r {
            case .passed(let index, let perfect, let boost):
                score.rings += 1
                if perfect { score.perfectRings += 1 }
                score.comboPoints += combo.hit()
                score.bestCombo = combo.best
                model.applyBoost(&state, amount: spec.ringBoost * (boost ? 2.0 : 1.0) * (perfect ? 1.15 : 1.0))
                events.append(.ringPassed(index: index, perfect: perfect, boost: boost, combo: combo.current))
            case .missed(let index):
                combo.miss()
                events.append(.ringMissed(index: index))
            }
        }

        // ゴール.
        if !finishPassed, crossedFinish(from: before, to: state.position) {
            finishPassed = true
            score.finished = true
            score.timeBonus = ScoreBreakdown.timeBonus(for: time, courseLength: world.data.length)
            events.append(.finished)
        }

        // 失速.
        if state.isStalled != wasStalled { events.append(state.isStalled ? .stallStarted : .stallEnded) }

        // 上昇気流.
        let up = state.verticalWind > 2.5
        if up && !inUpdraft { events.append(.enteredUpdraft) }
        inUpdraft = up

        // コースから外れそう.
        let far = world.isFarFromPath(state.position)
        if far != warnedOffCourse {
            warnedOffCourse = far
            events.append(.offCourseWarning(far))
        }

        score.distance = max(score.distance, world.distance(of: state.position))
        score.flightTime = time

        // 着地.
        let floor = world.collisionHeight(x: state.position.x, z: state.position.z)
        if state.position.y <= floor + 0.12 {
            state.position.y = floor + 0.12
            let surface = world.surface(at: state.position)
            // 急な角度・速さでぶつかったら「衝突」. ゆっくりなら「着地」.
            let steep = state.velocity.y < -6 || state.speed > spec.maxSpeed * 0.85
            let reason: EndReason = finishPassed ? .finished : (steep ? .crashed(surface) : .landed(surface))
            phase = .ended(reason)
            events.append(.ended(reason))
        } else if finishPassed && distance > world.data.length + 220 {
            // ゴールのずっと先まで飛び続けたら, そこで終わり.
            phase = .ended(.finished)
            events.append(.ended(.finished))
        }
        return events
    }

    private func crossedFinish(from a: Vec3, to b: Vec3) -> Bool {
        let f = world.data.finish
        let c = vec(f.p), n = vec(f.f).normalized()
        let da = (a - c).dot(n), db = (b - c).dot(n)
        guard da < 0, db >= 0 else { return false }
        let hit = a + (b - a) * (da / (da - db))
        // ゴールは大きな輪. 輪の外でも, 近くを通れば(半径の 2.5 倍)ゴールとする.
        return (hit - c).length < f.r * 2.5
    }
}
