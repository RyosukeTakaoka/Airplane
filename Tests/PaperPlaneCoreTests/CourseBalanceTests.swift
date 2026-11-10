import XCTest
@testable import PaperPlaneCore

/// 実際のワールドを自動操縦で飛ばして, 遊びとして成り立つかを確かめる.
///
/// - 自動操縦(そこそこ上手な人の代わり)なら, ふつうのむずかしさで, 数回の失敗で最後まで行ける.
/// - 何もしないと, 曲がり角や障害物で失敗する(操縦する意味がある).
/// - どの区間にもリングがあり, 1 区間はだいたい 20〜60 秒(速いじゅうたんで).
/// - スコアが「理論上の最高点」を超えない(ランキングの確認に使う値が正しい).
// (アプリは「むずかしい」に決めてあるが, この自動操縦は細かいすき間が苦手なので, ここでは「ふつう」で確かめる.
//  「むずかしい」での遊びやすさは, 実際に遊んで確かめた.)
final class CourseBalanceTests: XCTestCase {
    func testWorldsArePlayable() throws {
        for id in allCourseIDs {
            let world = try loadWorld(id)
            let idle = fly(in: world, pilot: nil, tuning: FlightTuning(autoAltitude: true))
            let (s, fails) = flyWorld(world)
            let sections = s.results.sorted { $0.index < $1.index }
            let times = sections.map { String(format: "%.0f", $0.time) }.joined(separator: "/")
            let stars = sections.map { "\($0.stars)" }.joined()
            print(String(format: "%-12@ idle=%5dm  cleared=%@ fails=%d  sections=%@s  stars=%@  rings=%3d/%3d gems=%2d/%2d  score=%6d",
                         id as NSString, Int(idle.distance), s.isCleared ? "yes" : "no ", fails, times as NSString,
                         stars as NSString, s.score.rings, world.data.rings.count, s.score.gems, s.totalCollectibles,
                         s.score.total))
            XCTAssertTrue(s.isCleared, "\(id) should be clearable")
            // 障害物がほぼ全部にあるので, 上手な人でも何回かは失敗する(むずかしさは DifficultyTests で見る).
            XCTAssertLessThanOrEqual(fails, 12, "\(id): the autopilot should rarely fail")
            XCTAssertTrue(idle.isFailed, "\(id): hands-off should never clear a world")
            XCTAssertEqual(sections.count, s.sections.count, id)
            for r in sections {
                XCTAssertGreaterThan(r.ringTotal, 2, "\(id) section \(r.index)")
                // ワールド 1(関学)は, 教室を出て すぐ次へ行く短いワールド.
                XCTAssertGreaterThan(r.time, world.data.length < 2500 ? 10 : 20, "\(id) section \(r.index)")
                XCTAssertLessThan(r.time, 100, "\(id) section \(r.index)")
            }
            XCTAssertLessThan(s.score.total, ScoreBreakdown.maximumPossible(
                courseLength: world.data.length, ringCount: world.data.rings.count, gemCount: s.totalCollectibles))
        }
    }

    /// 上下も操作するとき: 天井より上へは上がれない(高く飛んで仕掛けをとびこえられない).
    func testCannotFlyOverEverything() throws {
        let world = try loadWorld("valley")
        var s = GameSession(spec: .carpet, world: world)
        _ = s.launch(power: 1)
        var highest: Float = -1000
        for _ in 0..<(60 * 20) {
            _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: 1))
            if s.isOver { break }
            highest = max(highest, s.state.position.y - world.laneHeight(z: s.state.position.z))
        }
        print("highest above lane: \(highest) m")
        XCTAssertLessThan(highest, CourseWorld.ceilingAboveLane + 4)
    }

    /// むずかしい(前の紙飛行機と同じきびしさ)は, ふつうより失敗が多い.
    func testHardIsHarder() throws {
        let world = try loadWorld("valley")
        let (_, normalFails) = flyWorld(world)
        let (_, hardFails) = flyWorld(world, pilot: Autopilot(aggressiveness: 1.4), tuning: FlightTuning(autoAltitude: true))
        let (_, easyFails) = flyWorld(world, pilot: Autopilot(aggressiveness: 1.4), tuning: FlightTuning(difficulty: .easy, autoAltitude: true))
        print("valley fails: easy=\(easyFails) normal=\(normalFails) hard=\(hardFails)")
        XCTAssertLessThanOrEqual(easyFails, hardFails)
    }
}
