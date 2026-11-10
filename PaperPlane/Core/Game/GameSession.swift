import Foundation

/// 1 つのワールド(3 つの区間)を飛ぶあいだの進行役.
///
/// 画面のコマごとに `advance(by:input:)` を呼ぶと, 中で物理を 1/120 秒ずつ
/// 進め, その間に起きた出来事(リング・区間クリア・失敗など)を返す.
/// 描画や音はその出来事を見て演出を出す. ここ自体は画面のことを何も知らない.
///
/// ## 区間とチェックポイント
/// ワールドは区間に分かれていて, 区間の終わりを通ると次の区間の始まりが
/// チェックポイントになる. 失敗したら `respawn()` でその区間の最初から.
/// 区間の点・リング・集めたものも, 区間の最初の状態に戻る.
///
/// ## 途中で閉じても続きから
/// `snapshot` に, その瞬間の状態がすべて入る(位置・速さ・向き・時間・点…).
/// `init(spec:world:tuning:restoring:)` で, その瞬間から続けられる.
struct GameSession {
    enum Phase: Equatable, Codable {
        /// スタート前(じゅうたんが浮いて待っている).
        case ready
        /// 走り出した直後. 少しのあいだ操縦が効かない.
        case launching(elapsed: Float)
        case flying
        /// 失敗(チェックポイントからやり直すのを待っている).
        case failed(EndReason)
        /// 最後の区間を抜けた(ワールドクリア).
        case cleared
    }

    enum EndReason: Equatable, Codable {
        /// ゆっくり降りてしまった.
        case landed(CourseWorld.Surface)
        /// 強くぶつかった(急降下・崖).
        case crashed(CourseWorld.Surface)
        /// 木・岩・柱などにぶつかった.
        case hitObstacle
        /// チェックポイントのゲート(またはワープの輪)を通らなかった.
        case missedGate
        /// 後ろから迫るもの(雪崩)に追いつかれた.
        case caught
    }

    /// 1 つの区間の結果.
    struct SectionResult: Equatable, Codable {
        var index: Int
        var time: Float
        var rings: Int
        var ringTotal: Int
        var gems: Int
        /// ★の数(1〜3): クリア / リング 8 割 / ノーミス(その区間で 1 回も失敗しなかった).
        var stars: Int
        /// その区間で失敗した回数.
        var misses: Int?
    }

    enum Event: Equatable {
        case launched(power: Float)
        case ringPassed(index: Int, perfect: Bool, boost: Bool, combo: Int)
        case ringMissed(index: Int)
        case collected(index: Int)
        case stallStarted
        case stallEnded
        case enteredUpdraft
        case touchedGround(CourseWorld.Surface)
        /// 区間を抜けた. その結果.
        case sectionCleared(SectionResult)
        /// 次の区間に入った(ここがチェックポイント).
        case checkpoint(section: Int)
        case failed(EndReason)
        /// ワールドクリア(最後のワープの輪を通った).
        case cleared
        case offCourseWarning(Bool)
        /// 道のはしの(見えない)かべに当たった. 失敗ではなく, 押しもどされるだけ.
        case hitSideWall
        case crosswind(Bool)
        /// ボスの区間に入った / 突破した.
        case bossStarted(CourseData.Boss)
        case bossCleared(CourseData.Boss)
    }

    /// その瞬間の状態(保存して, 続きから遊ぶため).
    struct Snapshot: Equatable, Codable {
        var phase: Phase
        var state: FlightState
        var ringsCollected: [Int]
        var ringsMissed: [Int]
        var combo: ComboCounter
        var score: ScoreBreakdown
        var time: Float
        var section: Int
        var sectionTime: Float
        var sectionStartScore: ScoreBreakdown
        var sectionStartCombo: ComboCounter
        var results: [SectionResult]
        var collected: [Int]
        var collectedThisSection: [Int]
        var accumulator: Float = 0
        var sectionStartTime: Float = 0
        /// 失敗した回数(ワールド全体 / 今の区間). 前の版の保存には無いので, 無くてもよい.
        var fails: Int?
        var failsThisSection: Int?
    }

    let spec: PlaneSpec
    let world: CourseWorld
    let tuning: FlightTuning
    let sections: [CourseData.Section]
    private let model: FlightModel
    private(set) var phase: Phase = .ready
    private(set) var state: FlightState
    private(set) var rings: RingTracker
    private(set) var combo = ComboCounter()
    private(set) var score = ScoreBreakdown()
    /// ワールドに入ってからの時間(動くゲートの位置もこの時間で決まる).
    private(set) var time: Float = 0
    /// 今の区間の番号と, 区間に入ってからの時間.
    private(set) var section = 0
    private(set) var sectionTime: Float = 0
    /// クリアした区間の結果(このワールドで).
    private(set) var results: [SectionResult] = []
    /// 集めたもの(番号).
    private(set) var collected: Set<Int> = []
    private var collectedThisSection: Set<Int> = []
    /// 失敗した回数(ワールド全体). やり直しても減らない. 1 回ごとに点が減る(`ScoreBreakdown.misses`).
    private(set) var fails = 0
    /// 今の区間で失敗した回数(★の「ノーミス」に使う).
    private(set) var failsThisSection = 0
    private var sectionStartScore = ScoreBreakdown()
    /// 今の区間に入ったときのワールドの時間. やり直すときはこの時間に戻す
    /// (動くゲート・鳥・風が, 毎回同じ動きになるように).
    private var sectionStartTime: Float = 0
    private var sectionStartCombo = ComboCounter()
    /// 物理を進めきれずに残った時間(次のコマに持ち越す).
    private var accumulator: Float = 0
    private var inUpdraft = false
    private var warnedOffCourse = false
    private var inWind = false
    private var lastTouch: Float = -10
    /// リング・集めるものが, どの区間にあるか.
    private let ringSection: [Int]
    private let collectibleSection: [Int]

    /// 走り出した直後, 操縦が効かない時間.
    static let launchDuration: Float = 0.55
    /// 集めるものに触れたとみなす距離(m).
    static let collectRadius: Float = 2.6
    /// 道のはしのかべに, いまふれているか(音を 1 回だけ鳴らすため).
    private var touchingSideWall = false

    init(spec: PlaneSpec, world: CourseWorld, tuning: FlightTuning = .standard) {
        self.spec = spec
        self.world = world
        var tuning = tuning
        tuning.worldSpeed = world.data.speed
        self.tuning = tuning
        self.model = FlightModel(spec: spec, tuning: tuning)
        let sections = world.data.sectionList
        self.sections = sections
        let start = world.data.start
        self.state = FlightState.launched(from: vec(start.p), direction: vec(start.f ?? [0, 0, -1]), speed: 0)
        self.rings = RingTracker(rings: world.data.rings)
        self.ringSection = world.data.rings.map { Self.sectionIndex(z: $0.p[2], in: sections) }
        self.collectibleSection = (world.data.collectibles ?? []).map { Self.sectionIndex(z: $0.p[2], in: sections) }
    }

    /// 保存しておいた瞬間から続ける.
    init(spec: PlaneSpec, world: CourseWorld, tuning: FlightTuning = .standard, restoring snap: Snapshot) {
        self.init(spec: spec, world: world, tuning: tuning)
        phase = snap.phase
        state = snap.state
        rings.restore(collected: Set(snap.ringsCollected), missed: Set(snap.ringsMissed))
        combo = snap.combo
        score = snap.score
        time = snap.time
        section = min(max(snap.section, 0), sections.count - 1)
        sectionTime = snap.sectionTime
        sectionStartScore = snap.sectionStartScore
        sectionStartCombo = snap.sectionStartCombo
        results = snap.results
        collected = Set(snap.collected)
        collectedThisSection = Set(snap.collectedThisSection)
        accumulator = snap.accumulator
        sectionStartTime = snap.sectionStartTime
        fails = snap.fails ?? 0
        failsThisSection = snap.failsThisSection ?? 0
    }

    var snapshot: Snapshot {
        Snapshot(phase: phase, state: state, ringsCollected: rings.collected.sorted(), ringsMissed: rings.missed.sorted(),
                 combo: combo, score: score, time: time, section: section, sectionTime: sectionTime,
                 sectionStartScore: sectionStartScore, sectionStartCombo: sectionStartCombo, results: results,
                 collected: collected.sorted(), collectedThisSection: collectedThisSection.sorted(),
                 accumulator: accumulator, sectionStartTime: sectionStartTime,
                 fails: fails, failsThisSection: failsThisSection)
    }

    static func sectionIndex(z: Float, in sections: [CourseData.Section]) -> Int {
        for (i, s) in sections.enumerated() where z > s.zEnd { return i }
        return max(sections.count - 1, 0)
    }

    // MARK: - 状態

    var isOver: Bool {
        switch phase {
        case .failed, .cleared: return true
        default: return false
        }
    }

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    var isCleared: Bool { phase == .cleared }

    var distance: Float { world.distance(of: state.position) }

    /// 地面からの高さ.
    var altitude: Float {
        state.position.y - world.surfaceHeight(x: state.position.x, z: state.position.z)
    }

    var currentSection: CourseData.Section { sections[section] }

    /// 画面に出す点: 今までの失敗のぶんも引いた点(区間をぬけたとき, `score` も同じになる).
    var displayScore: Int {
        var s = score
        s.misses = fails
        return s.total
    }

    /// 雪崩(追いかけてくるもの)の先頭の z. まだ動いていないときや, 無い区間は nil.
    var chaserZ: Float? {
        guard let c = currentSection.boss?.chaser, sectionTime > c.delay else { return nil }
        return currentSection.zStart + c.gap - chaserSpeed(c) * (sectionTime - c.delay)
    }

    /// じゅうたんの, ふつうに飛んでいるときの速さ(m/s).
    var nominalSpeed: Float {
        tuning.autoAltitude ? spec.maxSpeed * tuning.speedScale * 0.93 : spec.cruiseSpeed
    }

    private func chaserSpeed(_ c: CourseData.Chaser) -> Float {
        if let r = c.relative { return nominalSpeed * r }
        return c.speed
    }

    /// いまの区間の「かならずくぐるゲート」のうち, まだくぐっていない数(そういうゲートが無い区間は nil).
    var requiredGatesLeft: Int? {
        let range = currentSection.zEnd...currentSection.zStart
        let idx = world.data.rings.indices.filter { world.data.rings[$0].required == true && range.contains(world.data.rings[$0].p[2]) }
        guard !idx.isEmpty else { return nil }
        return idx.filter { !rings.isCollected($0) }.count
    }

    /// 滝の中にいる強さ(0〜1). 高さは自動なので, 滝に当たっても下へは落ちない. かわりに画面が水しぶきで見えにくくなる.
    var waterfallSplash: Float {
        var k: Float = 0
        for u in world.data.updrafts where u.kind == "waterfall" {
            let s = world.updraftStrength(u, at: state.position)
            k = max(k, clamp(-s / max(-u.strength, 0.1) * 2.5, 0, 1))
        }
        return k
    }

    /// 雪崩までの距離(m). 小さいほど危ない.
    var chaserDistance: Float? {
        chaserZ.map { $0 - state.position.z }
    }

    /// 区間の中でどこまで進んだか(0〜1).
    var sectionProgress: Float {
        let s = currentSection
        return clamp((s.zStart - state.position.z) / max(s.zStart - s.zEnd, 1), 0, 1)
    }

    func ringIndices(inSection i: Int) -> [Int] {
        ringSection.indices.filter { ringSection[$0] == i }
    }

    func collectibleIndices(inSection i: Int) -> [Int] {
        collectibleSection.indices.filter { collectibleSection[$0] == i }
    }

    /// その区間で取れるリングの数(分かれ道は, 多い方の道の数だけ数える).
    func ringTotal(inSection i: Int) -> Int {
        var main = 0
        var branches: [Int: Int] = [:]
        for idx in ringIndices(inSection: i) {
            if let b = world.data.rings[idx].branch { branches[b, default: 0] += 1 } else { main += 1 }
        }
        return main + (branches.values.max() ?? 0)
    }

    func ringsCollected(inSection i: Int) -> Int {
        ringIndices(inSection: i).filter { rings.isCollected($0) }.count
    }

    var totalCollectibles: Int { world.data.collectibles?.count ?? 0 }

    // MARK: - 操作

    /// スタートする. power は 0〜1(はじいた強さ).
    mutating func launch(power: Float) -> [Event] {
        guard phase == .ready else { return [] }
        let p = clamp(power, 0.35, 1)
        let start = world.data.start
        state = FlightState.launched(from: vec(start.p), direction: vec(start.f ?? [0, 0, -1]),
                                     speed: spec.launchSpeed * (0.75 + 0.25 * p), upAngle: 0.04 + 0.04 * p)
        phase = .launching(elapsed: 0)
        return [.launched(power: p)]
    }

    /// ワープで前のワールドから来たとき: 待たずに, 飛んでいる状態で始める.
    mutating func startFlying() {
        guard phase == .ready else { return }
        let start = world.data.start
        state = FlightState.launched(from: vec(start.p), direction: vec(start.f ?? [0, 0, -1]),
                                     speed: spec.cruiseSpeed * 1.08, upAngle: 0.03)
        phase = .launching(elapsed: Self.launchDuration * 0.4)
    }

    /// 失敗したあと, 今の区間の最初(チェックポイント)からやり直す.
    mutating func respawn() {
        guard isFailed else { return }
        let cp = currentSection.checkpoint
        state = FlightState.launched(from: vec(cp.p), direction: vec(cp.f ?? [0, 0, -1]),
                                     speed: spec.cruiseSpeed * 1.08, upAngle: 0.03)
        rings.reset(ringIndices(inSection: section))
        score = sectionStartScore
        combo = sectionStartCombo
        collected.subtract(collectedThisSection)
        collectedThisSection = []
        sectionTime = 0
        time = sectionStartTime
        accumulator = 0
        inUpdraft = false
        warnedOffCourse = false
        inWind = false
        phase = .launching(elapsed: 0)
    }

    /// 区間の始まり(スタート・チェックポイント・やり直し)で出す出来事.
    func sectionStartEvents() -> [Event] {
        if let boss = currentSection.boss { return [.bossStarted(boss)] }
        return []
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

    // MARK: - 1 コマ

    private mutating func substep(_ dt: Float, input: FlightInput) -> [Event] {
        var events: [Event] = []
        var effectiveInput = input
        if case .launching(let elapsed) = phase {
            effectiveInput = .neutral
            let e = elapsed + dt
            phase = e >= Self.launchDuration ? .flying : .launching(elapsed: e)
        }
        time += dt
        sectionTime += dt
        let before = state.position
        let wasStalled = state.isStalled
        if tuning.autoAltitude, phase == .flying {
            effectiveInput.pitch = autoPitch()
        }
        model.step(&state, input: effectiveInput, wind: world, time: time, dt: dt)
        var launching = false
        if case .launching = phase { launching = true }
        if let half = world.data.laneHalfWidth, phase == .flying || launching {
            // 道のはしのかべ: これより外へは出られない. 外向きの速さを消して, 少し内がわへ押しもどす.
            let mid = world.pathPoint(z: state.position.z).x
            let off = state.position.x - mid
            if abs(off) > half {
                let side: Float = off > 0 ? 1 : -1
                state.position.x = mid + side * half
                if state.velocity.x * side > 0 { state.velocity.x = -state.velocity.x * 0.25 }
                if !touchingSideWall { events.append(.hitSideWall) }
                touchingSideWall = true
            } else if abs(off) < half - 1 {
                touchingSideWall = false
            }
        }
        if tuning.autoAltitude, phase == .flying, !state.isStalled {
            // 速く飛んで曲がると, 揚力が大きすぎて機首を下げても浮き上がる. 高さが自動のときは,
            // 上下の速さを直接ねらいへ近づける(遊ぶ人は高さを動かせないので, 道すじの高さを必ず守る).
            let (wantVy, _) = autoClimb()
            state.velocity.y += (wantVy - state.velocity.y) * min(1, 3 * dt)
        }

        // リング.
        for r in rings.update(from: before, to: state.position, time: time) {
            switch r {
            case .passed(let index, let perfect, let boost):
                score.rings += 1
                if perfect { score.perfectRings += 1 }
                score.comboPoints += combo.hit()
                score.bestCombo = max(score.bestCombo, combo.best)
                model.applyBoost(&state, amount: spec.ringBoost * (boost ? 2.0 : 1.0) * (perfect ? 1.15 : 1.0))
                events.append(.ringPassed(index: index, perfect: perfect, boost: boost, combo: combo.current))
            case .missed(let index):
                combo.miss()
                events.append(.ringMissed(index: index))
                if world.data.rings[index].required == true {
                    events += fail(.missedGate)
                    return events
                }
            }
        }

        // 集めるもの: この 1 コマで動いた線分の近くにあれば取る.
        if let items = world.data.collectibles {
            for (i, item) in items.enumerated() where !collected.contains(i) {
                let c = item.position
                guard abs(c.z - state.position.z) < 6 else { continue }
                let ab = state.position - before
                let t = clamp((c - before).dot(ab) / max(ab.lengthSquared, 1e-6), 0, 1)
                var d = c - (before + ab * t)
                // 高さが自動のときは, 高さは自分で合わせられないので, 上か下を 6 m 以内で通れば取れる.
                if tuning.autoAltitude, abs(d.y) < 6 { d.y = 0 }
                if d.lengthSquared < Self.collectRadius * Self.collectRadius {
                    collected.insert(i)
                    collectedThisSection.insert(i)
                    score.gems += 1
                    events.append(.collected(index: i))
                }
            }
        }

        // 失速.
        if state.isStalled != wasStalled { events.append(state.isStalled ? .stallStarted : .stallEnded) }

        // 上昇気流.
        let up = state.verticalWind > 2.5
        if up && !inUpdraft { events.append(.enteredUpdraft) }
        inUpdraft = up

        // 横風.
        let windy = world.crosswindDirection(at: state.position) != nil
        if windy != inWind {
            inWind = windy
            events.append(.crosswind(windy))
        }

        // コースから外れそう.
        let far = world.isFarFromPath(state.position)
        if far != warnedOffCourse {
            warnedOffCourse = far
            events.append(.offCourseWarning(far))
        }

        score.distance = max(score.distance, world.distance(of: state.position))
        score.flightTime = time

        // 区間の終わりのゲート: 通れば次の区間がチェックポイントになる. 外を通ったら失敗.
        if section < sections.count - 1, let gate = gate(after: section) {
            switch Self.cross(gate, from: before, to: state.position) {
            case .inside:
                if let boss = currentSection.boss { events.append(.bossCleared(boss)) }
                events.append(.sectionCleared(finishSection()))
                section += 1
                sectionTime = 0
                sectionStartTime = time
                sectionStartScore = score
                sectionStartCombo = combo
                collectedThisSection = []
                failsThisSection = 0
                events.append(.checkpoint(section: section))
                events += sectionStartEvents()
            case .outside:
                events += fail(.missedGate)
                return events
            case .none:
                break
            }
        }
        // ゲートの無いワールド(テスト用など)は, z で区間を進める.
        while world.data.gates == nil, section < sections.count - 1, state.position.z < sections[section].zEnd {
            events.append(.sectionCleared(finishSection()))
            section += 1
            sectionTime = 0
            sectionStartTime = time
            sectionStartScore = score
            sectionStartCombo = combo
            collectedThisSection = []
            failsThisSection = 0
            events.append(.checkpoint(section: section))
        }

        // 最後の区間: ワープの輪(ゴール)を通ったらワールドクリア. 外を通ったら失敗.
        if section == sections.count - 1 {
            switch Self.cross(world.data.finish, from: before, to: state.position) {
            case .inside:
                score.finished = true
                if let boss = currentSection.boss { events.append(.bossCleared(boss)) }
                events.append(.sectionCleared(finishSection()))
                phase = .cleared
                events.append(.cleared)
                return events
            case .outside:
                events += fail(.missedGate)
                return events
            case .none:
                break
            }
        }

        // 障害物(動く鳥・雪玉は, その時刻の位置で).
        if world.obstacleHit(at: state.position, scale: tuning.obstacleScale, time: time) != nil {
            events += fail(.hitObstacle)
            return events
        }

        // 雪崩に追いつかれた.
        if let d = chaserDistance, d < 0 {
            events += fail(.caught)
            return events
        }

        // 地面・水面.
        let floor = world.surfaceHeight(x: state.position.x, z: state.position.z)
        if state.position.y <= floor + 0.12 {
            let surface = world.surface(at: state.position)
            let wall = surface == .ground && world.slope(x: state.position.x, z: state.position.z) > 1.1
            let sink = state.velocity.y < -tuning.crashSinkSpeed
            let tooSlow = state.speed < spec.minSpeed * 0.9
            if tuning.canSkid, !wall, !sink, !tooSlow {
                // 軽く触れただけ: すべって, はねて, 飛び続ける.
                state.position.y = floor + 0.15
                state.velocity.y = max(1.4, -state.velocity.y * 0.25)
                let flat = state.velocity.horizontal * 0.985
                state.velocity = Vec3(flat.x, state.velocity.y, flat.z)
                state.pitch = max(state.pitch, 0.06)
                if time - lastTouch > 0.4 { events.append(.touchedGround(surface)) }
                lastTouch = time
            } else {
                state.position.y = floor + 0.12
                events += fail(wall || sink ? .crashed(surface) : .landed(surface))
            }
        }
        return events
    }

    /// 「左右だけ」の操作のときの, 自動の上下: 道すじの高さ(地面より 3 m 以上上)へ, なめらかに近づける.
    /// 高さが自動のとき: ねらう上下の速さ(m/s)と, 高さのずれ.
    private func autoClimb() -> (wantVy: Float, err: Float) {
        let p = state.position
        // 少し先(0.4 秒後)の道すじの高さをねらう. 地面が上がってくるなら, 早めに(1.2 秒先まで見て)上がる.
        let v = state.velocity.horizontal
        var target = world.laneHeight(z: p.z + v.z * 0.4)
        for k in 0...4 {
            let q = p + v * (Float(k) * 0.3)
            target = max(target, world.surfaceHeight(x: q.x, z: q.z) + 3.5 - Float(k) * 0.4)
        }
        let err = target - p.y
        return (clamp(err * 1.4, -9, 11), err)
    }

    private func autoPitch() -> Float {
        let (wantVy, err) = autoClimb()
        return clamp((wantVy - state.velocity.y) * 0.16 + err * 0.03, -1, 1)
    }

    private mutating func fail(_ reason: EndReason) -> [Event] {
        phase = .failed(reason)
        combo.miss()
        fails += 1
        failsThisSection += 1
        return [.failed(reason)]
    }

    /// 今の区間をクリアしたことにして, 結果を作る(失敗の回数も点に入れる).
    /// ★: クリアで 1 つ, リング 8 割で 1 つ, ノーミス(この区間で 1 回も失敗しない)で 1 つ.
    /// (前の「タイム」の★は, 速さが自動なので だれでも取れてしまい, 意味がなかった. タイムの点も同じ理由でやめた.)
    private mutating func finishSection() -> SectionResult {
        let got = ringsCollected(inSection: section)
        let total = ringTotal(inSection: section)
        let ringsOK = total == 0 || Float(got) >= Float(total) * 0.8
        let noMiss = failsThisSection == 0
        score.misses = fails
        let result = SectionResult(index: section, time: sectionTime, rings: got, ringTotal: total,
                                   gems: collectedThisSection.count, stars: 1 + (ringsOK ? 1 : 0) + (noMiss ? 1 : 0),
                                   misses: failsThisSection)
        results.removeAll { $0.index == section }
        results.append(result)
        return result
    }

    /// 区間 i の終わりのゲート.
    func gate(after i: Int) -> CourseData.Finish? {
        guard let gates = world.data.gates, i < gates.count else { return nil }
        return gates[i]
    }

    enum Crossing { case none, inside, outside }

    /// ゲート(大きな輪)の面を越えたか. ゲートは大きく, 近くを通れば通ったことにする
    /// (横は半径の 7 倍か 45 m, 上下は 3.5 倍か 25 m の大きい方まで).
    static func cross(_ g: CourseData.Finish, from a: Vec3, to b: Vec3) -> Crossing {
        let c = vec(g.p), n = vec(g.f).normalized()
        let da = (a - c).dot(n), db = (b - c).dot(n)
        guard da < 0, db >= 0 else { return .none }
        let hit = a + (b - a) * (da / (da - db))
        let d = hit - c
        // ゲートの面をどこで越えても, 必ず「通った」か「外を通った」になる
        // (遠くを越えたのを数えないと, ゲートを過ぎたのに区間が進まなくなるため).
        let inside = d.horizontal.length < max(g.r * 7, 45) && abs(d.y) < max(g.r * 3.5, 25)
        return inside ? .inside : .outside
    }
}
