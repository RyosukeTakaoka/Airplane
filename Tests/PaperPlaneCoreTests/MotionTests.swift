import XCTest
@testable import PaperPlaneCore

/// ワールドの仕掛けの動き方(回る・落ちる・ふりこ・ときどき光る)が, 当たり判定と合っているか.
final class MotionTests: XCTestCase {
    private func obstacle(_ json: String) -> CourseData.Obstacle {
        try! JSONDecoder().decode(CourseData.Obstacle.self, from: Data(json.utf8))
    }

    /// 風車の羽根: 回ると, 羽根の先が円をえがいて動く.
    func testSpinningBlade() {
        // 中心 (0,10,0), 右(+x)へのびる長さ 10 の羽根. 前(-z)を軸に 4 秒で 1 回転.
        let o = obstacle(#"{"p":[0,10,0],"r":1,"top":0,"shape":"capsule","a":[0,10,0],"b":[10,10,0],"move":{"d":[0,0,-1],"amp":0,"period":4,"phase":0,"kind":"spin"}}"#)
        XCTAssertTrue(o.contains(Vec3(9, 10, 0), scale: 1, time: 0))
        XCTAssertFalse(o.contains(Vec3(9, 10, 0), scale: 1, time: 1))
        // 1/4 回転したあと, 羽根は上か下のどちらかを向いている(先は中心から 9 m の所).
        let up = o.contains(Vec3(0, 19, 0), scale: 1, time: 1), down = o.contains(Vec3(0, 1, 0), scale: 1, time: 1)
        XCTAssertTrue(up != down)
        XCTAssertTrue(o.contains(Vec3(9, 10, 0), scale: 1, time: 4))
    }

    /// 落ちる岩(saw): 上から下へまっすぐ進み, 下に着いたら上へ戻る.
    func testSawFalls() {
        let m = CourseData.Motion(d: [0, -1, 0], amp: 10, period: 2, phase: 0, kind: "saw")
        XCTAssertEqual(m.offset(at: 0).y, 10, accuracy: 1e-4)      // 上のはし
        XCTAssertEqual(m.offset(at: 1).y, 0, accuracy: 1e-4)       // まん中
        XCTAssertEqual(m.offset(at: 1.9).y, -9, accuracy: 1e-3)    // ほぼ下
        XCTAssertEqual(m.offset(at: 2).y, 10, accuracy: 1e-3)      // 上へ戻る
    }

    /// ふりこ: 横にゆれ, はしでは少し上がる. まん中では一番低い.
    func testSwing() {
        let m = CourseData.Motion(d: [1, 0, 0], amp: 10, period: 4, phase: 0, kind: "swing", length: 25)
        XCTAssertEqual(m.offset(at: 0).length, 0, accuracy: 1e-4)
        let edge = m.offset(at: 1)
        XCTAssertEqual(edge.x, 10, accuracy: 1e-3)
        XCTAssertGreaterThan(edge.y, 1.5)
        XCTAssertLessThan(edge.y, 2.5)
    }

    /// 稲妻: 光っている間だけ当たる.
    func testPulse() {
        let o = obstacle(#"{"p":[0,10,0],"r":2,"top":30,"bottom":-10,"pulse":{"period":3,"on":0.3,"phase":0}}"#)
        XCTAssertTrue(o.contains(Vec3(0, 10, 0), scale: 1, time: 0.5))
        XCTAssertFalse(o.contains(Vec3(0, 10, 0), scale: 1, time: 1.5))
        XCTAssertTrue(o.contains(Vec3(0, 10, 0), scale: 1, time: 3.2))
    }

    /// ワールドごとの仕掛けが, ちゃんと置かれている(道の曲がり角や, ほかの障害物で消えていない).
    func testThemedObstaclesExist() throws {
        let expected: [String: String] = ["sunset": "blade", "jungle": "swinglog", "nightforest": "mine",
                                          "coast": "balloon", "snowhills": "lavaball", "stonemeadow": "crane",
                                          "valley": "gondola", "icecanyon": "fallrock", "clouds": "lightning"]
        for (id, model) in expected {
            let world = try loadWorld(id)
            XCTAssertTrue(world.data.obstacles.contains { $0.model == model }, "\(id) should have \(model)")
        }
    }
}
