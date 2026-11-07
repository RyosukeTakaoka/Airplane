import XCTest
@testable import PaperPlaneCore

final class VideoStageTests: XCTestCase {
    func sample() -> VideoStageData {
        VideoStageData(id: "v", title: "t", subtitle: "s", video: "v", videoExt: "mp4", duration: 30,
                       sections: [.init(title: "a", start: 10, end: 16, playable: true, clearRatio: 0.6, hint: nil),
                                  .init(title: "lamp", start: 16, end: 20, playable: false, clearRatio: 0, hint: nil),
                                  .init(title: "b", start: 20, end: 30, playable: true, clearRatio: 0.6, hint: nil)],
                       targets: [.init(t: 12, x: 2, y: 1, r: 1.1, kind: "ring"),
                                 .init(t: 14, x: -2, y: -1, r: 1.1, kind: "ring"),
                                 .init(t: 15, x: 0, y: 0, r: 1.1, kind: "boost"),
                                 .init(t: 25, x: 3, y: 0, r: 1.1, kind: "ring")])
    }

    /// 次の輪をねらう簡単な自動操縦.
    func steer(_ s: VideoStageSession) -> FlightInput {
        guard let next = s.data.targets.first(where: { $0.t > s.time }) else { return .neutral }
        let d = SIMD2(next.x, next.y) - s.position
        return FlightInput(turn: clamp(d.x * 1.2, -1, 1), pitch: clamp(d.y * 1.2, -1, 1))
    }

    func testPilotClearsAll() {
        var s = VideoStageSession(data: sample())
        _ = s.start()
        var events: [VideoStageSession.Event] = []
        while !s.isOver && s.time < 40 { events += s.advance(by: 1 / 60, input: steer(s)) }
        XCTAssertTrue(s.isOver)
        XCTAssertEqual(s.hits.count, 4)
        XCTAssertEqual(s.results.count, 3)
        XCTAssertTrue(events.contains(.cleared))
    }

    func testFailAndRewind() {
        var s = VideoStageSession(data: sample())
        _ = s.start()
        while !s.isFailed && s.time < 40 { _ = s.advance(by: 1 / 60, input: .neutral) }
        // 真ん中にいるだけだと 3 個のうち 1 個(ブースト)しか取れない → 足りない.
        XCTAssertEqual(s.phase, .failed(section: 0))
        s.respawn()
        XCTAssertEqual(s.time, 10)
        XCTAssertEqual(s.hits.count, 0)
        XCTAssertEqual(s.phase, .playing)
    }

    func testSnapshotRoundTrip() throws {
        var s = VideoStageSession(data: sample())
        _ = s.start()
        for _ in 0..<300 { _ = s.advance(by: 1 / 60, input: steer(s)) }
        let snap = try JSONDecoder().decode(VideoStageSession.Snapshot.self, from: JSONEncoder().encode(s.snapshot))
        let r = VideoStageSession(data: sample(), restoring: snap)
        XCTAssertEqual(r.snapshot, s.snapshot)
    }

    /// アプリに入っている soarin.json が正しく作られている.
    func testBundledStage() throws {
        let url = coursesDirectory().appendingPathComponent("soarin.json")
        let d = try VideoStageData.decode(from: Data(contentsOf: url))
        XCTAssertEqual(d.sections.count, 8)
        for (i, sec) in d.sections.enumerated() {
            XCTAssertLessThan(sec.start, sec.end)
            if i > 0 { XCTAssertEqual(sec.start, d.sections[i - 1].end, accuracy: 0.01) }
            if sec.playable { XCTAssertGreaterThanOrEqual(d.targets(inSection: i).count, 4, sec.title) }
        }
        for t in d.targets {
            XCTAssertLessThanOrEqual(abs(t.x), VideoStageData.fieldHalfWidth)
            XCTAssertLessThanOrEqual(abs(t.y), VideoStageData.fieldHalfHeight)
        }
        // 自動操縦なら全部の区間をクリアできる.
        var s = VideoStageSession(data: d)
        _ = s.start()
        var fails = 0
        while !s.isOver && fails < 20 {
            if s.isFailed { fails += 1; s.respawn() }
            _ = s.advance(by: 1 / 60, input: steer(s))
        }
        XCTAssertTrue(s.isOver)
        XCTAssertEqual(fails, 0)
    }
}

final class CampaignTests: XCTestCase {
    func testUnlockAndStars() {
        var p = CampaignProgress()
        XCTAssertTrue(p.isUnlocked("countryside"))
        XCTAssertFalse(p.isUnlocked("sunset"))
        p.record(stage: "countryside", section: .init(index: 1, time: 40, rings: 8, ringTotal: 9, gems: 2, stars: 2), sectionCount: 3)
        p.record(stage: "countryside", section: .init(index: 1, time: 50, rings: 3, ringTotal: 9, gems: 0, stars: 1), sectionCount: 3)
        XCTAssertEqual(p.stars["countryside"], [0, 2, 0])
        p.clear(stage: "countryside", score: 5000)
        XCTAssertTrue(p.isUnlocked("sunset"))
        XCTAssertFalse(p.isUnlocked("jungle"))
        p.record(stage: "countryside", gems: [0, 3])
        p.record(stage: "countryside", gems: [3, 4])
        XCTAssertEqual(p.totalGems, 3)
        XCTAssertEqual(p.availablePatterns(totalGemsInGame: 100), [.akane])
        XCTAssertEqual(p.availablePatterns(totalGemsInGame: 3), CarpetPattern.allCases)
        XCTAssertEqual(Campaign.stageIDs.count, 12)
        XCTAssertEqual(Campaign.next(after: "clouds"), "soarin")
    }

    func testSuspendedGameCodable() throws {
        let world = flatWorld()
        var s = GameSession(spec: .carpet, world: world)
        _ = s.launch(power: 1)
        _ = s.advance(by: 1, input: .neutral)
        let g = SuspendedGame(stageID: "flat", flight: s.snapshot, video: nil, savedAt: Date(timeIntervalSince1970: 100))
        let back = try JSONDecoder().decode(SuspendedGame.self, from: JSONEncoder().encode(g))
        XCTAssertEqual(back, g)
    }
}
