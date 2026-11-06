import XCTest
@testable import PaperPlaneCore

/// 実際のコースを自動操縦で飛ばして, 遊びとして成り立つかを確かめる.
///
/// - 何もしないと, ある程度で落ちる(上手に飛ぶほど遠くへ行ける余地がある).
/// - 自動操縦でリングをねらうと, 何もしないより遠くへ行ける.
/// - スコアが「理論上の最高点」を超えない(ランキングの確認に使う値が正しい).
final class CourseBalanceTests: XCTestCase {
    func testCoursesArePlayable() throws {
        for id in allCourseIDs {
            let world = try loadWorld(id)
            for kind in PlaneKind.allCases {
                let idle = fly(kind, in: world, pilot: nil)
                let piloted = fly(kind, in: world)
                let s = piloted.score
                print(String(format: "%-12@ %-7@ idle=%5dm  autopilot=%5dm rings=%2d/%2d combo=%2d finished=%@ time=%5.1fs score=%5d",
                             id as NSString, kind.rawValue as NSString, Int(idle.distance), Int(piloted.distance),
                             s.rings, world.data.rings.count, s.bestCombo, s.finished ? "yes" : "no", s.flightTime, s.total))
                XCTAssertTrue(piloted.isOver, "\(id) \(kind) should end")
                XCTAssertGreaterThan(piloted.distance, 250, "\(id) \(kind)")
                XCTAssertGreaterThan(piloted.distance, idle.distance * 0.9, "\(id) \(kind) autopilot should not be worse")
                XCTAssertGreaterThan(s.rings, 2, "\(id) \(kind)")
                XCTAssertLessThan(s.total, ScoreBreakdown.maximumPossible(courseLength: world.data.length,
                                                                          ringCount: world.data.rings.count))
            }
        }
    }
}
