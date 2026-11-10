import Foundation
import XCTest
@testable import PaperPlaneCore

/// 人に近い自動操縦: 自動操縦(上手な人)に, 反応のおくれと手のゆれを足したもの.
/// seed ごとに, ゆれ方と反応のおくれが変わる(同じ seed なら毎回同じ結果).
struct HumanPilot {
    /// おくれがあるので, 自動操縦より少しだけおだやかに切る(人も, おくれに合わせて そうする).
    /// ゴールをめざして飛ぶ(輪はおまけなので追いかけない).
    var pilot = Autopilot(aggressiveness: 0.9, chaseRings: false)
    let noise: SmoothNoise
    /// 反応のおくれ(コマ数. 60 コマ = 1 秒).
    let delay: Int
    /// 手のゆれの大きさ(左右の入力).
    let wobble: Float
    private var queue: [FlightInput] = []

    init(seed: UInt32) {
        noise = SmoothNoise(seed: seed &* 2654435761 &+ 17)
        delay = 6 + Int(seed % 5)              // 0.1〜0.17 秒
        wobble = 0.12 + Float(seed % 5) * 0.02
    }

    mutating func input(for session: GameSession) -> FlightInput {
        var now = pilot.input(for: session)
        now.turn = clamp(now.turn + noise.fractal(session.time * 0.9) * wobble, -1, 1)
        queue.append(now)
        if queue.count > delay { return queue.removeFirst() }
        return .neutral
    }
}

/// 1 回だけ飛ぶ(チェックポイントからのやり直し なし). ゴールできたか と, 失敗した場所.
func flyOnce(_ world: CourseWorld, seed: UInt32, maxTime: Float = 600) -> (cleared: Bool, failZ: Float?, reason: String) {
    var session = GameSession(spec: .carpet, world: world, tuning: FlightTuning(difficulty: .hard, autoAltitude: true))
    _ = session.launch(power: 0.8)
    var pilot = HumanPilot(seed: seed)
    var t: Float = 0
    while !session.isCleared && !session.isFailed && t < maxTime {
        _ = session.advance(by: 1.0 / 60.0, input: pilot.input(for: session))
        t += 1.0 / 60.0
    }
    var reason = ""
    if case .failed(let r) = session.phase {
        switch r {
        case .missedGate:
            let gs = (world.data.gates ?? []) + [world.data.finish]
            let pos = session.state.position
            if let g = gs.min(by: { abs($0.p[2] - pos.z) < abs($1.p[2] - pos.z) }) {
                let d = pos - vec(g.p)
                reason = String(format: "G(%.0f,%.0f)", d.horizontal.length, d.y)
            } else { reason = "G" }
        case .hitObstacle: reason = "o"
        default: reason = "x"
        }
        if r == .hitObstacle, let i = world.obstacleHit(at: session.state.position, scale: 1, time: session.time) {
            reason += world.data.obstacles[i].model ?? "fixed"
        }
    }
    return (session.isCleared, session.isFailed ? session.state.position.z : nil, reason)
}

/// むずかしさの目安: 人に近い自動操縦で 15 回ずつ, 1 回も失敗せずにゴールできた回数.
/// 時間がかかる(数分)ので, ふだんは飛ばす. 調べるときは:
///     DIFFICULTY_REPORT=1 swift test --filter DifficultyTests
final class DifficultyTests: XCTestCase {
    static let runs = 15

    func testClearRateReport() throws {
        guard ProcessInfo.processInfo.environment["DIFFICULTY_REPORT"] != nil else {
            throw XCTSkip("DIFFICULTY_REPORT=1 のときだけ")
        }
        let only = ProcessInfo.processInfo.environment["DIFFICULTY_WORLDS"]?.split(separator: ",").map(String.init)
        let ids = only ?? allCourseIDs
        let worlds = try ids.map { try loadWorld($0) }
        let jobs = ids.indices.flatMap { w in (0..<Self.runs).map { (w, UInt32($0 + 1)) } }
        var results = [(cleared: Bool, failZ: Float?, reason: String)](repeating: (false, nil, ""), count: jobs.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: jobs.count) { k in
            let (w, seed) = jobs[k]
            let r = flyOnce(worlds[w], seed: seed)
            lock.lock(); results[k] = r; lock.unlock()
        }
        var total = 0
        for (w, id) in ids.enumerated() {
            let mine = jobs.indices.filter { jobs[$0].0 == w }.map { results[$0] }
            let ok = mine.filter(\.cleared).count
            total += ok
            let fails = mine.filter { $0.failZ != nil }.map { "\(Int($0.failZ!))\($0.reason)" }.joined(separator: " ")
            print(String(format: "RATE %-12@ %2d/%d  fails at z: %@", id as NSString, ok, Self.runs, fails as NSString))
        }
        print("RATE total \(total)/\(ids.count * Self.runs)")
    }
}

/// どこで止まってしまうかを調べる(チェックポイントからやり直す自動操縦が, 同じ所で何度も失敗するとき).
///     STUCK_REPORT=1 DIFFICULTY_WORLDS=coast swift test --filter StuckTests
final class StuckTests: XCTestCase {
    func testWhereStuck() throws {
        guard ProcessInfo.processInfo.environment["STUCK_REPORT"] != nil else { throw XCTSkip("STUCK_REPORT=1 のときだけ") }
        let ids = ProcessInfo.processInfo.environment["DIFFICULTY_WORLDS"]?.split(separator: ",").map(String.init) ?? allCourseIDs
        for id in ids {
            let world = try loadWorld(id)
            var session = GameSession(spec: .carpet, world: world, tuning: FlightTuning(difficulty: .hard, autoAltitude: true))
            _ = session.launch(power: 0.8)
            let pilot = Autopilot()
            var t: Float = 0, fails = 0
            var log: [String] = []
            while !session.isCleared && t < 900 && fails < 4 {
                if session.isFailed {
                    let p = session.state.position
                    var what = "\(session.phase)"
                    if let i = world.obstacleHit(at: p, scale: 1, time: session.time) {
                        let o = world.data.obstacles[i]
                        what = "\(o.model ?? "fixed") #\(i) at \(o.p.map { Int($0) })"
                    }
                    log.append("z=\(Int(p.z)) x=\(Int(p.x)) y=\(Int(p.y)) path=\(Int(world.pathPoint(z: p.z).x)) \(what)")
                    fails += 1
                    session.respawn()
                }
                _ = session.advance(by: 1.0 / 60, input: pilot.input(for: session))
                t += 1.0 / 60
            }
            print("STUCK \(id): " + log.joined(separator: " | "))
        }
    }
}
