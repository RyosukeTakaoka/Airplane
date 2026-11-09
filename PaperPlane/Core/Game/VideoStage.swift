import Foundation

/// ソアリンの映像のステージのデータ(`Resources/Courses/soarin.json`).
///
/// 映像はカメラの動きが決まっているので, じゅうたんは「画面の中」を上下左右に動く.
/// 映像の時刻に合わせて, 奥から輪が飛んでくる. 時刻 t ちょうどに, じゅうたんの
/// いる面(画面の手前)を通るので, そのとき輪の中にいれば「くぐった」.
///
/// 座標: じゅうたんが動ける面の上で, x は右, y は上(m). 真ん中が (0, 0).
struct VideoStageData: Codable, Equatable {
    struct Section: Codable, Equatable {
        var title: String
        /// 映像の中の時刻(秒).
        var start: Float
        var end: Float
        /// false の区間は見るだけ(ランプの場面など).
        var playable: Bool
        /// クリアに必要な, くぐった輪の割合(ふつうのむずかしさのとき).
        var clearRatio: Float
        var hint: String?
        /// 画面の右上に出す「いまいる場所」.
        var place: String?
    }

    struct Target: Codable, Equatable {
        /// じゅうたんの面を通る時刻(映像の秒).
        var t: Float
        var x: Float
        var y: Float
        var r: Float
        /// "ring"(輪) / "boost"(青い輪. くぐると点が多い)
        var kind: String
    }

    var id: String
    var title: String
    var subtitle: String
    /// アプリに入れる映像のファイル名(拡張子なし)と拡張子.
    var video: String
    var videoExt: String
    /// 映像の長さ(秒). 最後の区間のあとは, この時刻まで流してから終わる.
    var duration: Float
    var sections: [Section]
    var targets: [Target]

    /// じゅうたんが動ける範囲(左右・上下の半分, m).
    static let fieldHalfWidth: Float = 4.2
    static let fieldHalfHeight: Float = 2.3
    /// 輪が見え始める時間(秒前).
    static let approachTime: Float = 2.4

    static func decode(from data: Data) throws -> VideoStageData {
        try JSONDecoder().decode(VideoStageData.self, from: data)
    }

    func targets(inSection i: Int) -> [Int] {
        let s = sections[i]
        return targets.indices.filter { targets[$0].t >= s.start && targets[$0].t < s.end }
    }
}

/// 映像のステージを遊ぶあいだの進行役.
struct VideoStageSession {
    enum Phase: Equatable, Codable {
        case ready
        case playing
        /// その区間で輪が足りなかった(区間の最初からやり直すのを待っている).
        case failed(section: Int)
        case cleared
    }

    struct SectionResult: Equatable, Codable {
        var index: Int
        var hits: Int
        var total: Int
        var stars: Int
    }

    enum Event: Equatable {
        case hit(index: Int, boost: Bool, combo: Int)
        case miss(index: Int)
        case sectionStarted(Int)
        case sectionCleared(SectionResult)
        case failed(section: Int)
        case cleared
    }

    struct Snapshot: Equatable, Codable {
        var phase: Phase
        var time: Float
        var position: SIMD2<Float>
        var velocity: SIMD2<Float>
        var section: Int
        var hits: [Int]
        var misses: [Int]
        var combo: ComboCounter
        var score: Int
        var sectionStartScore: Int
        var results: [SectionResult]
    }

    let data: VideoStageData
    let difficulty: Difficulty
    private(set) var phase: Phase = .ready
    /// 映像の時刻.
    private(set) var time: Float
    /// じゅうたんの位置と速さ(画面の面の上).
    private(set) var position = SIMD2<Float>(0, 0)
    private(set) var velocity = SIMD2<Float>(0, 0)
    private(set) var section = 0
    private(set) var hits: Set<Int> = []
    private(set) var misses: Set<Int> = []
    private(set) var combo = ComboCounter()
    private(set) var score = 0
    private(set) var results: [SectionResult] = []
    private var sectionStartScore = 0

    /// じゅうたんの当たる大きさ(半径 m).
    static let carpetRadius: Float = 0.55
    static let maxSpeed = SIMD2<Float>(6.5, 4.6)

    init(data: VideoStageData, difficulty: Difficulty = .normal) {
        self.data = data
        self.difficulty = difficulty
        self.time = data.sections.first?.start ?? 0
    }

    init(data: VideoStageData, difficulty: Difficulty = .normal, restoring s: Snapshot) {
        self.init(data: data, difficulty: difficulty)
        phase = s.phase
        time = s.time
        position = s.position
        velocity = s.velocity
        section = min(max(s.section, 0), data.sections.count - 1)
        hits = Set(s.hits)
        misses = Set(s.misses)
        combo = s.combo
        score = s.score
        sectionStartScore = s.sectionStartScore
        results = s.results
    }

    var snapshot: Snapshot {
        Snapshot(phase: phase, time: time, position: position, velocity: velocity, section: section,
                 hits: hits.sorted(), misses: misses.sorted(), combo: combo, score: score,
                 sectionStartScore: sectionStartScore, results: results)
    }

    var currentSection: VideoStageData.Section { data.sections[section] }
    var isOver: Bool { phase == .cleared }
    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// むずかしさで変わる, クリアに必要な割合.
    func clearRatio(_ s: VideoStageData.Section) -> Float {
        switch difficulty {
        case .easy: return s.clearRatio * 0.7
        case .normal: return s.clearRatio
        case .hard: return min(s.clearRatio * 1.2, 0.95)
        }
    }

    /// むずかしさで変わる, 輪の当たる大きさの倍率.
    var hitScale: Float {
        switch difficulty {
        case .easy: return 1.25
        case .normal: return 1.0
        case .hard: return 0.85
        }
    }

    func hitCount(inSection i: Int) -> Int { data.targets(inSection: i).filter { hits.contains($0) }.count }

    // MARK: - 操作

    mutating func start() -> [Event] {
        guard phase == .ready else { return [] }
        phase = .playing
        return [.sectionStarted(section)]
    }

    /// 足りなかった区間の最初からやり直す(映像もその時刻へ戻る).
    mutating func respawn() {
        guard isFailed else { return }
        time = currentSection.start
        for i in data.targets(inSection: section) {
            hits.remove(i)
            misses.remove(i)
        }
        score = sectionStartScore
        combo = ComboCounter()
        position = .zero
        velocity = .zero
        phase = .playing
    }

    /// 上下を自動にするか(ほかのワールドと同じく, 左右だけの操作で遊べるように).
    static let autoVertical = true

    mutating func advance(by dt: Float, input: FlightInput) -> [Event] {
        guard phase == .playing else { return [] }
        let dt = min(dt, 0.1)
        var events: [Event] = []
        let before = time
        time += dt

        // じゅうたん: 指の量で速さが決まり, なめらかについてくる. 端では止まる.
        let playable = currentSection.playable
        var target = playable ? SIMD2(clamp(input.turn, -1, 1), clamp(input.pitch, -1, 1)) * Self.maxSpeed
            : SIMD2<Float>(-position.x, -position.y) * 1.5   // 見るだけの区間は真ん中へ戻る
        if playable, Self.autoVertical {
            // 上下は自動: 次に来る輪の高さへ, なめらかに合わせる(遊ぶ人は左右だけ動かす. ほかのワールドと同じ).
            let next = data.targets.first { $0.t > time && $0.t < time + 2.5 }
            let wantY = next?.y ?? 0
            target.y = clamp((wantY - position.y) * 3.0, -Self.maxSpeed.y, Self.maxSpeed.y)
        }
        velocity += (target - velocity) * approach(6, dt)
        position += velocity * dt
        let hw = VideoStageData.fieldHalfWidth, hh = VideoStageData.fieldHalfHeight
        if abs(position.x) > hw { position.x = clamp(position.x, -hw, hw); velocity.x = 0 }
        if abs(position.y) > hh { position.y = clamp(position.y, -hh, hh); velocity.y = 0 }

        // 輪: この時刻にじゅうたんの面を通るもの.
        for (i, t) in data.targets.enumerated() where t.t > before && t.t <= time {
            guard !hits.contains(i), !misses.contains(i) else { continue }
            let d = (SIMD2(t.x, t.y) - position)
            let dist = (d * d).sum().squareRoot()
            // 輪に触れただけでも「くぐった」(輪より少し大きく + じゅうたんの大きさ).
            if dist <= t.r * 1.25 * hitScale + Self.carpetRadius {
                hits.insert(i)
                let boost = t.kind == "boost"
                score += (boost ? 120 : 60) + combo.hit()
                events.append(.hit(index: i, boost: boost, combo: combo.current))
            } else {
                misses.insert(i)
                combo.miss()
                events.append(.miss(index: i))
            }
        }

        // 区間の終わり.
        let s = currentSection
        if time >= s.end {
            let ids = data.targets(inSection: section)
            let got = hitCount(inSection: section)
            let ratio = ids.isEmpty ? 1 : Float(got) / Float(ids.count)
            if s.playable, ratio + 0.0001 < clearRatio(s) {
                time = s.end
                phase = .failed(section: section)
                events.append(.failed(section: section))
                return events
            }
            let stars = 1 + (ratio >= 0.8 ? 1 : 0) + (ratio >= 0.999 ? 1 : 0)
            let result = SectionResult(index: section, hits: got, total: ids.count, stars: s.playable ? stars : 3)
            results.removeAll { $0.index == section }
            results.append(result)
            events.append(.sectionCleared(result))
            if section + 1 < data.sections.count {
                section += 1
                sectionStartScore = score
                events.append(.sectionStarted(section))
            } else {
                // 最後の区間を抜けた. 映像の残り(スペシャルサンクスなど)は, 画面の方で流し続ける.
                phase = .cleared
                events.append(.cleared)
            }
        }
        return events
    }

    /// 輪が今どこにあるか(奥からの距離 0〜1. 1 = 一番奥, 0 = じゅうたんの面). 見えない輪は nil.
    func depth(of target: VideoStageData.Target) -> Float? {
        let dt = target.t - time
        guard dt > -0.35, dt < VideoStageData.approachTime else { return nil }
        return dt / VideoStageData.approachTime
    }
}
