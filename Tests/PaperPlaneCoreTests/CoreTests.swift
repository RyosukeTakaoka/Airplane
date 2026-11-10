import XCTest
@testable import PaperPlaneCore

final class VectorTests: XCTestCase {
    func testBasisDirections() {
        let b = Basis(heading: 0, pitch: 0, bank: 0)
        XCTAssertEqual(b.forward.z, -1, accuracy: 1e-5)
        XCTAssertEqual(b.right.x, 1, accuracy: 1e-5)
        XCTAssertEqual(b.up.y, 1, accuracy: 1e-5)

        // 右を向く(heading = 90°) と前は +X.
        let r = Basis(heading: .pi / 2, pitch: 0, bank: 0)
        XCTAssertEqual(r.forward.x, 1, accuracy: 1e-5)

        // 右へ傾ける(bank 正)と, 右翼(right)が下がり, 上は右へ倒れる.
        let banked = Basis(heading: 0, pitch: 0, bank: 0.5)
        XCTAssertLessThan(banked.right.y, -0.4)
        XCTAssertGreaterThan(banked.up.x, 0.4)

        // 機首を上げると前は上を向く.
        XCTAssertGreaterThan(Basis(heading: 0, pitch: 0.3, bank: 0).forward.y, 0.29)
    }

    func testRotationKeepsLength() {
        let v = Vec3(1, 2, 3)
        let r = v.rotated(around: Vec3(0, 1, 0), by: 1.1)
        XCTAssertEqual(r.length, v.length, accuracy: 1e-4)
    }

    func testStableHashIsStable() {
        XCTAssertEqual(stableHash("countryside"), stableHash("countryside"))
        XCTAssertNotEqual(stableHash("coast"), stableHash("valley"))
    }
}

final class CourseDataTests: XCTestCase {
    func testAllCoursesLoad() throws {
        for id in allCourseIDs {
            let world = try loadWorld(id)
            let d = world.data
            XCTAssertEqual(d.id, id)
            // 輪はおまけ(コインのようなもの). 短いワールド(関学)は少なめ.
            XCTAssertGreaterThan(d.rings.count, d.length < 2500 ? 10 : 15, id)
            // 地形の区画(256 m ごと)が, ワールドの長さぶんある(関学は短い).
            XCTAssertGreaterThanOrEqual(Float(d.chunks.count) * 256, d.length, id)
            XCTAssertEqual(d.sectionList.count, 3, id)
            // スタート地点は地面より十分上.
            let start = vec(d.start.p)
            XCTAssertGreaterThan(start.y - world.collisionHeight(x: start.x, z: start.z), 8, id)
            // リングは地面より上にある(半径ぶん以上).
            for (i, r) in d.rings.enumerated() {
                let floor = world.surfaceHeight(x: r.p[0], z: r.p[2])
                XCTAssertGreaterThan(r.p[1] - floor, r.r, "\(id) ring \(i)")
                // リングの中を通る道に, 障害物は無い.
                // (かべと一緒に動く輪は, その時刻の位置で調べる.)
                XCTAssertNil(world.obstacleHit(at: r.position(at: 0), scale: 1, time: 0), "\(id) ring \(i) blocked")
                XCTAssertEqual(r.facing.length, 1, accuracy: 1e-3)
            }
            // 小物の JSON も読めている.
            XCTAssertFalse(d.chunks.flatMap(\.props).isEmpty, id)
        }
    }

    func testHeightfieldMatchesHeader() throws {
        let world = try loadWorld("countryside")
        let hf = world.ground
        XCTAssertEqual(hf.cols, 201)
        XCTAssertEqual(hf.cell, 3.2, accuracy: 1e-4)
        XCTAssertEqual(hf.minX, -320, accuracy: 0.01)
        // 川の中心は両岸より低い(ワールド 1 は, はじめがキャンパスの台地. 川は 2 つめの区間から).
        let z: Float = -1800
        let center = world.pathPoint(z: z).x
        XCTAssertLessThan(hf.height(x: center, z: z), hf.height(x: center + 60, z: z))
        XCTAssertLessThan(hf.height(x: center, z: z), hf.height(x: center - 60, z: z))
        // 法線は上を向く.
        XCTAssertGreaterThan(hf.normal(col: 100, row: 300).y, 0.1)
    }

    func testRiverWaterFollowsPath() throws {
        let world = try loadWorld("countryside")
        // 下流ほど水面が低い.
        XCTAssertLessThan(world.waterHeight(z: -2500), world.waterHeight(z: -1300))
        // 川の中心では水面が地面より上(=水がある).
        let z: Float = -1800
        let x = world.pathPoint(z: z).x
        XCTAssertGreaterThan(world.waterHeight(z: z), world.groundHeight(x: x, z: z))
        XCTAssertEqual(world.surface(at: Vec3(x, 0, z)), .water)
    }
}

final class FlightModelTests: XCTestCase {
    /// じゅうたんは, 前の 3 機のいいところを合わせた性能.
    func testCarpetIsBestOfAll() {
        let c = PlaneSpec.carpet
        print("carpet cruise=\(c.cruiseSpeed) glide=\(c.glideRatio)")
        XCTAssertEqual(c.cruiseSpeed, 26, accuracy: 1.5)        // 疾走感のある速さ(前の紙飛行機より速い)
        XCTAssertGreaterThan(c.glideRatio, 9.7)                   // グライダー以上
        XCTAssertGreaterThanOrEqual(c.maxBank, 1.1)               // スタントに近い曲がりやすさ
        XCTAssertGreaterThanOrEqual(c.rollResponse, 4.0)
    }

    /// むずかしい(紙飛行機と同じ)は, 何もしないと降りてしまう. ふつうは魔法の力で, ずっと遠くまで.
    func testHandsOffGlide() {
        let world = flatWorld(startHeight: 40)
        let hard = fly(in: world, pilot: nil, tuning: FlightTuning(difficulty: .hard))
        let normal = fly(in: world, pilot: nil, maxTime: 600)
        print("hands-off: hard=\(Int(hard.distance))m normal=\(Int(normal.distance))m")
        XCTAssertTrue(hard.isOver)
        XCTAssertGreaterThan(hard.distance, 300)
        XCTAssertGreaterThan(normal.distance, hard.distance * 2, "the magic push keeps the carpet going")
    }

    /// むずかしい: 前と同じように, 上へなぞりっぱなしで失速する. 機首を下げれば戻る.
    func testStallAndRecoveryOnHard() {
        let world = flatWorld(startHeight: 120)
        var s = GameSession(spec: .carpet, world: world, tuning: FlightTuning(difficulty: .hard))
        _ = s.launch(power: 0.6)
        var stalled = false
        var events: [GameSession.Event] = []
        for _ in 0..<(60 * 6) {
            events += s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: 1))
            if s.state.isStalled { stalled = true }
        }
        XCTAssertTrue(stalled, "full pull-up should stall on hard")
        XCTAssertTrue(events.contains(.stallStarted))
        for _ in 0..<(60 * 4) { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: -0.3)) }
        XCTAssertFalse(s.state.isStalled, "pushing the nose down should recover")
    }

    /// ふつう・やさしい: 上へなぞりっぱなしでも, ほとんど失速しない. 失速しても すぐ戻る.
    func testStallGuard() {
        for d in [Difficulty.easy, .normal] {
            let world = flatWorld(startHeight: 120)
            var s = GameSession(spec: .carpet, world: world, tuning: FlightTuning(difficulty: d))
            _ = s.launch(power: 0.6)
            var stalledTime: Float = 0
            for _ in 0..<(60 * 8) {
                _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: 1))
                if s.state.isStalled { stalledTime += 1 / 60 }
            }
            print("\(d): stalled \(stalledTime)s of 8s full pull-up")
            XCTAssertLessThan(stalledTime, d == .easy ? 0.3 : 1.5, "\(d)")
            XCTAssertFalse(s.isFailed, "\(d)")
        }
    }

    func testTurnRightAndTurnFeel() {
        let world = flatWorld(startHeight: 80)
        func headingAfterTurn(_ feel: TurnFeel) -> (Float, Float) {
            var s = GameSession(spec: .carpet, world: world, tuning: FlightTuning(turn: feel))
            _ = s.launch(power: 1)
            for _ in 0..<(60 * 2) { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 1, pitch: 0.3)) }
            return (s.state.heading, s.state.position.x)
        }
        let gentle = headingAfterTurn(.gentle), normal = headingAfterTurn(.normal), sharp = headingAfterTurn(.sharp)
        XCTAssertGreaterThan(normal.1, 5, "should move right")
        XCTAssertGreaterThan(sharp.0, normal.0)
        XCTAssertGreaterThan(normal.0, gentle.0)
    }

    func testNoNaNWithWildInput() {
        let world = flatWorld(startHeight: 200)
        for d in Difficulty.allCases {
            var s = GameSession(spec: .carpet, world: world, tuning: FlightTuning(difficulty: d))
            _ = s.launch(power: 1)
            var t: Float = 0
            while !s.isOver && t < 120 {
                let input = FlightInput(turn: sin(t * 3.1) > 0 ? 1 : -1, pitch: cos(t * 1.7) > 0 ? 1 : -1)
                _ = s.advance(by: 1 / 30, input: input)
                t += 1 / 30
                XCTAssertFalse(s.state.position.x.isNaN || s.state.velocity.y.isNaN, "\(d)")
            }
            XCTAssertLessThanOrEqual(s.state.speed, PlaneSpec.carpet.maxSpeed * 1.3)
        }
    }

    func testUpdraftLifts() {
        let updraft = CourseData.Updraft(p: [0, 0, -150], r: 10, top: 80, strength: 7)
        let hard = FlightTuning(difficulty: .hard)
        let calm = fly(in: flatWorld(startHeight: 30), pilot: nil, tuning: hard)
        let windy = fly(in: flatWorld(startHeight: 30, updrafts: [updraft]), pilot: nil, tuning: hard)
        XCTAssertGreaterThan(windy.distance, calm.distance + 20)
    }

    /// 地面に軽く触れても, ふつうならすべって飛び続ける. むずかしいでは終わり.
    func testGentleTouchSkids() {
        func touch(_ d: Difficulty) -> GameSession {
            let world = flatWorld(startHeight: 2.0)
            var s = GameSession(spec: .carpet, world: world, tuning: FlightTuning(difficulty: d))
            _ = s.launch(power: 0.6)
            var touched = false
            for _ in 0..<(60 * 4) {
                let e = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: -0.7))
                if e.contains(where: { if case .touchedGround = $0 { return true } else { return false } }) { touched = true }
                if s.isOver { break }
            }
            if d != .hard { XCTAssertTrue(touched, "\(d) should touch the ground") }
            return s
        }
        XCTAssertFalse(touch(.normal).isFailed)
        XCTAssertFalse(touch(.easy).isFailed)
        XCTAssertTrue(touch(.hard).isFailed)
    }

    /// 急降下で地面にぶつかると「衝突」.
    func testDiveCrashes() {
        let world = flatWorld(startHeight: 60)
        var s = GameSession(spec: .carpet, world: world)
        _ = s.launch(power: 1)
        var t: Float = 0
        while !s.isOver && t < 30 {
            _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: -1))
            t += 1 / 60
        }
        XCTAssertEqual(s.phase, .failed(.crashed(.ground)))
    }
}

/// 区間・チェックポイント・障害物・集めるもの・横風・保存.
final class SessionRuleTests: XCTestCase {
    /// 3 つの区間のある, まっすぐなテスト用のワールド.
    func threeSections(obstacles: [CourseData.Obstacle] = [], collectibles: [CourseData.Collectible]? = nil,
                       winds: [CourseData.WindZone]? = nil) -> CourseWorld {
        var rings: [CourseData.Ring] = []
        for k in 0..<12 {
            rings.append(CourseData.Ring(p: [0, 30 - Float(k) * 1.2, -60 - Float(k) * 60], f: [0, 0, -1], r: 2.7, kind: "normal"))
        }
        let sections = (0..<3).map { i -> CourseData.Section in
            let z0 = Float(i) * -260, z1 = Float(i + 1) * -260
            return CourseData.Section(title: "s\(i)", zStart: z0 + 1, zEnd: z1,
                                      checkpoint: .init(p: [0, 32 - Float(i) * 4, z0 - 5], f: [0, 0, -1]),
                                      targetTime: 30, hint: nil, boss: nil)
        }
        var w = flatWorld(length: 780, startHeight: 34, rings: rings, sections: sections, obstacles: obstacles,
                          collectibles: collectibles, winds: winds)
        // ゴールは 780m 先, 高さ 20m.
        var d = w.data
        d.finish = .init(p: [0, 20, -780], f: [0, 0, -1], r: 7.5)
        w = CourseWorld(data: d, ground: w.ground)
        return w
    }

    func testSectionsAndClear() {
        let (s, fails) = flyWorld(threeSections())
        XCTAssertTrue(s.isCleared)
        XCTAssertEqual(fails, 0)
        XCTAssertEqual(s.results.map(\.index).sorted(), [0, 1, 2])
        XCTAssertTrue(s.score.finished)
        XCTAssertTrue(s.results.allSatisfy { $0.stars >= 2 })
    }

    func testCheckpointRespawnResetsSection() {
        var s = GameSession(spec: .carpet, world: threeSections())
        _ = s.launch(power: 0.8)
        let pilot = Autopilot()
        var reachedSecond = false
        for _ in 0..<(60 * 30) {
            let e = s.advance(by: 1 / 60, input: pilot.input(for: s))
            if e.contains(.checkpoint(section: 1)) { reachedSecond = true; break }
        }
        XCTAssertTrue(reachedSecond)
        let scoreAtCheckpoint = s.score.total
        // 少し進んでリングを取ってから, わざと急降下で落ちる.
        for _ in 0..<(60 * 4) { _ = s.advance(by: 1 / 60, input: pilot.input(for: s)) }
        XCTAssertGreaterThan(s.ringsCollected(inSection: 1), 0)
        while !s.isOver { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: -1)) }
        XCTAssertTrue(s.isFailed)
        s.respawn()
        XCTAssertEqual(s.section, 1)
        XCTAssertEqual(s.ringsCollected(inSection: 1), 0, "rings of the section come back")
        XCTAssertEqual(s.score.total, scoreAtCheckpoint)
        XCTAssertEqual(s.state.position.z, s.sections[1].checkpoint.p[2], accuracy: 0.5)
        XCTAssertGreaterThan(s.ringsCollected(inSection: 0), 0, "earlier sections keep their rings")
    }

    func testObstacleFails() {
        let wall = CourseData.Obstacle(p: [0, 0, -120], r: 6, top: 200, shape: nil, a: nil, b: nil, bottom: -10, move: nil, model: nil)
        var t = GameSession(spec: .carpet, world: threeSections(obstacles: [wall]))
        _ = t.launch(power: 1)
        while !t.isOver { _ = t.advance(by: 1 / 60, input: .neutral) }
        XCTAssertEqual(t.phase, .failed(.hitObstacle))
    }

    func testCapsuleAndSphereShapes() {
        let log = CourseData.Obstacle(p: [0, 10, -50], r: 1, top: 0, shape: "capsule", a: [-10, 10, -50], b: [10, 10, -50], bottom: nil, move: nil, model: nil)
        XCTAssertTrue(log.contains(Vec3(4, 10.5, -50), scale: 1))
        XCTAssertFalse(log.contains(Vec3(4, 12.5, -50), scale: 1))
        let stone = CourseData.Obstacle(p: [0, 20, 0], r: 3, top: 0, shape: "sphere", a: nil, b: nil, bottom: nil, move: nil, model: nil)
        XCTAssertTrue(stone.contains(Vec3(0, 22, 0), scale: 1))
        XCTAssertFalse(stone.contains(Vec3(0, 22.8, 0), scale: 0.8))
    }

    func testCollectiblesAndResetOnRespawn() {
        // 道の上(リングの近く)に宝石を 3 つ.
        let gems = [CourseData.Collectible(p: [0, 29, -90], kind: "gem"),
                    CourseData.Collectible(p: [0, 26, -300], kind: "gem"),
                    CourseData.Collectible(p: [0, 40, -400], kind: "gem")]   // 高くて取れない
        let (s, _) = flyWorld(threeSections(collectibles: gems))
        XCTAssertTrue(s.isCleared)
        XCTAssertGreaterThanOrEqual(s.score.gems, 1)
        XCTAssertFalse(s.collected.contains(2))
    }

    func testCrosswindPushes() {
        let wind = CourseData.WindZone(z0: -50, z1: -700, v: [5, 0, 0], center: nil, radius: nil, spin: nil)
        let calm = fly(in: threeSections(), pilot: nil, maxTime: 8)
        let windy = fly(in: threeSections(winds: [wind]), pilot: nil, maxTime: 8)
        XCTAssertGreaterThan(windy.state.position.x - calm.state.position.x, 4)
    }

    func testMovingAndBranchRings() {
        let moving = CourseData.Ring(p: [0, 10, -50], f: [0, 0, -1], r: 2, kind: "normal", shape: "diamond",
                                     move: .init(d: [1, 0, 0], amp: 5, period: 4, phase: 0), branch: nil)
        XCTAssertEqual(moving.position(at: 1).x, 5, accuracy: 0.01)   // 4 秒で 1 往復: 1 秒で右の端
        var t = RingTracker(rings: [moving])
        XCTAssertEqual(t.update(from: Vec3(5, 10, -49), to: Vec3(5, 10, -51), time: 1).count, 1)
        // 分かれ道の輪は, 遠くを通っても「外した」にならない.
        let branch = CourseData.Ring(p: [30, 10, -50], f: [0, 0, -1], r: 2.5, kind: "normal", shape: "hex", move: nil, branch: 1)
        var b = RingTracker(rings: [branch])
        XCTAssertEqual(b.update(from: Vec3(0, 10, -49), to: Vec3(0, 10, -51)), [])
    }

    /// 途中で保存して続けても, 続けずに飛んだときと同じになる.
    func testSnapshotResumesExactly() throws {
        let world = threeSections()
        let pilot = Autopilot()
        var a = GameSession(spec: .carpet, world: world)
        _ = a.launch(power: 0.8)
        for _ in 0..<(60 * 17) { _ = a.advance(by: 1 / 60, input: pilot.input(for: a)) }
        let data = try JSONEncoder().encode(a.snapshot)
        let snap = try JSONDecoder().decode(GameSession.Snapshot.self, from: data)
        var b = GameSession(spec: .carpet, world: world, restoring: snap)
        XCTAssertEqual(b.snapshot, a.snapshot)
        for _ in 0..<(60 * 5) {
            _ = a.advance(by: 1 / 60, input: pilot.input(for: a))
            _ = b.advance(by: 1 / 60, input: pilot.input(for: b))
        }
        XCTAssertEqual(a.state.position.x, b.state.position.x, accuracy: 1e-4)
        XCTAssertEqual(a.state.position.z, b.state.position.z, accuracy: 1e-4)
        XCTAssertEqual(a.score, b.score)
        XCTAssertEqual(a.section, b.section)
    }
}

final class RingTrackerTests: XCTestCase {
    let ring = CourseData.Ring(p: [0, 10, -50], f: [0, 0, -1], r: 2.5, kind: "normal")

    func testPerfectPass() {
        var t = RingTracker(rings: [ring])
        let r = t.update(from: Vec3(0, 10, -49), to: Vec3(0.1, 10, -51))
        XCTAssertEqual(r, [.passed(index: 0, perfect: true, boost: false)])
        XCTAssertEqual(t.collectedCount, 1)
        // 2 回は取れない.
        XCTAssertEqual(t.update(from: Vec3(0, 10, -49), to: Vec3(0, 10, -51)), [])
    }

    func testEdgeAndMiss() {
        var t = RingTracker(rings: [ring])
        XCTAssertEqual(t.update(from: Vec3(1.8, 10, -49), to: Vec3(1.8, 10, -51)), [.passed(index: 0, perfect: false, boost: false)])
        // 輪に触れただけ(輪の外がわ)でも, くぐったことになる.
        var touch = RingTracker(rings: [ring])
        XCTAssertEqual(touch.update(from: Vec3(3.4, 10, -49), to: Vec3(3.4, 10, -51)), [.passed(index: 0, perfect: false, boost: false)])
        var m = RingTracker(rings: [ring])
        XCTAssertEqual(m.update(from: Vec3(5, 10, -49), to: Vec3(5, 10, -51)), [.missed(index: 0)])
    }

    func testBackwardsDoesNotCount() {
        var t = RingTracker(rings: [ring])
        XCTAssertEqual(t.update(from: Vec3(0, 10, -51), to: Vec3(0, 10, -49)), [])
    }

    func testFastMovementCannotSkip() {
        var t = RingTracker(rings: [ring])
        // 1 コマで 30m 進んでも, 線分で調べるので取れる.
        XCTAssertEqual(t.update(from: Vec3(0, 10, -30), to: Vec3(0, 10, -60)).count, 1)
    }
}

final class ScoreTests: XCTestCase {
    func testCombo() {
        var c = ComboCounter()
        XCTAssertEqual(c.hit(), 0)
        XCTAssertEqual(c.hit(), 0)
        XCTAssertEqual(c.hit(), 30)
        XCTAssertEqual(c.hit(), 40)
        c.miss()
        XCTAssertEqual(c.hit(), 0)
        XCTAssertEqual(c.best, 4)
    }

    func testTotal() {
        var s = ScoreBreakdown()
        s.distance = 812.7
        s.rings = 10
        s.perfectRings = 2
        s.comboPoints = 30
        XCTAssertEqual(s.total, 812 + 500 + 50 + 30)
        s.finished = true
        XCTAssertEqual(s.total, 812 + 500 + 50 + 30 + 500)
        // 失敗 1 回で 300 点減る(0 点より下にはならない).
        s.misses = 2
        XCTAssertEqual(s.total, 812 + 500 + 50 + 30 + 500 - 600)
        s.misses = 100
        XCTAssertEqual(s.total, 0)
    }

    /// 連続ボーナスは 10 連続で頭打ち.
    func testComboCap() {
        var c = ComboCounter()
        var points: [Int] = []
        for _ in 0..<14 { points.append(c.hit()) }
        XCTAssertEqual(points[9], 100)
        XCTAssertEqual(points[13], 100)
        XCTAssertEqual(c.best, 14)
    }

    /// 前の版で保存した点(misses が無い)も読める.
    func testOldScoreDecodes() throws {
        let json = #"{"distance":10,"rings":1,"perfectRings":0,"bestCombo":1,"comboPoints":0,"finished":false,"timeBonus":0,"flightTime":3,"gems":0}"#
        let s = try JSONDecoder().decode(ScoreBreakdown.self, from: Data(json.utf8))
        XCTAssertEqual(s.misses, 0)
        XCTAssertEqual(s.total, 10 + 50)
    }
}

final class CameraRigTests: XCTestCase {
    /// 飛行中, 機体は画面の中央より少し下(3°〜16°)に見える.
    func testPlaneSitsBelowCenter() {
        let state = FlightState.launched(from: Vec3(0, 20, 0), direction: .forward, speed: 16)
        var rig = CameraRig(plane: state)
        rig.mode = .flight
        for _ in 0..<600 { rig.update(plane: state, spec: .carpet, dt: 1 / 60, shakeStrength: 0) }
        let view = (rig.pose.target - rig.pose.position).normalized()
        let toPlane = (state.position - rig.pose.position).normalized()
        let viewPitch = asin(view.y), planePitch = asin(toPlane.y)
        let below = (viewPitch - planePitch) * 180 / .pi
        XCTAssertGreaterThan(below, 3)
        XCTAssertLessThan(below, 16)
        // 画角の半分(縦)より内側 = 画面に入っている.
        XCTAssertLessThan(below, rig.pose.verticalFOV * 0.5 * 180 / .pi)
    }

    func testCameraIsSmooth() {
        var state = FlightState.launched(from: Vec3(0, 20, 0), direction: .forward, speed: 16)
        var rig = CameraRig(plane: state)
        rig.mode = .flight
        for _ in 0..<120 { rig.update(plane: state, spec: .carpet, dt: 1 / 60, shakeStrength: 0) }
        // 機体が急に 90° 向きを変えても, カメラは 1 コマで大きく動かない.
        state.heading = .pi / 2
        let before = rig.pose.position
        rig.update(plane: state, spec: .carpet, dt: 1 / 60, shakeStrength: 0)
        XCTAssertLessThan((rig.pose.position - before).length, 0.6)
    }
}

/// ボスの区間の仕掛け: 動く鳥, 雪崩, つむじ風, 滝, やり直したときの時間.
final class BossMechanicTests: XCTestCase {
    func testMovingBirdIsWhereItFlies() {
        let bird = CourseData.Obstacle(p: [0, 20, -50], r: 1, top: 0, shape: "sphere", a: nil, b: nil, bottom: nil,
                                       move: .init(d: [1, 0, 0], amp: 10, period: 4, phase: 0), model: "bird")
        // 1 秒後(4 秒で 1 往復)は, 右に 10 m.
        XCTAssertTrue(bird.contains(Vec3(10, 20, -50), scale: 1, time: 1))
        XCTAssertFalse(bird.contains(Vec3(0, 20, -50), scale: 1, time: 1))
        XCTAssertTrue(bird.contains(Vec3(0, 20, -50), scale: 1, time: 0))
    }

    func testAvalancheCatchesSlowFlyer() {
        let sec = CourseData.Section(title: "雪崩", zStart: 1, zEnd: -3000, checkpoint: .init(p: [0, 40, 0], f: [0, 0, -1]),
                                     targetTime: 60, hint: nil,
                                     boss: .init(title: "雪崩", kind: "avalanche", chaser: .init(delay: 1, speed: 60, gap: 40)))
        // 雪崩が 60 m/s で迫る → じゅうたん(約 26 m/s)は追いつかれる.
        var s = GameSession(spec: .carpet, world: flatWorld(startHeight: 40, sections: [sec]))
        _ = s.launch(power: 1)
        var t: Float = 0
        while !s.isOver && t < 20 { _ = s.advance(by: 1 / 60, input: .neutral); t += 1 / 60 }
        XCTAssertEqual(s.phase, .failed(.caught))
        // ゆっくりの雪崩(15 m/s)なら, 逃げきれる(少なくとも 10 秒は).
        let slow = CourseData.Section(title: "雪崩", zStart: 1, zEnd: -3000, checkpoint: .init(p: [0, 40, 0], f: [0, 0, -1]),
                                      targetTime: 60, hint: nil,
                                      boss: .init(title: "雪崩", kind: "avalanche", chaser: .init(delay: 1, speed: 15, gap: 40)))
        var s2 = GameSession(spec: .carpet, world: flatWorld(startHeight: 40, sections: [slow]))
        _ = s2.launch(power: 1)
        for _ in 0..<600 { _ = s2.advance(by: 1 / 60, input: .neutral) }
        XCTAssertFalse(s2.isFailed)
        XCTAssertGreaterThan(s2.chaserDistance ?? 0, 20)
    }

    /// ボスの大きなゲート: くぐると「あと何こ」がへる. 外すと失敗.
    func testRequiredGate() {
        var gate = CourseData.Ring(p: [0, 40, -150], f: [0, 0, -1], r: 5, kind: "boost")
        gate.required = true
        let sec = CourseData.Section(title: "ボス", zStart: 1, zEnd: -3000, checkpoint: .init(p: [0, 40, 0], f: [0, 0, -1]),
                                     targetTime: 60, hint: nil, boss: .init(title: "ボス", kind: "gates", chaser: nil))
        var through = GameSession(spec: .carpet, world: flatWorld(startHeight: 40, rings: [gate], sections: [sec]),
                                  tuning: FlightTuning(autoAltitude: false))
        XCTAssertEqual(through.requiredGatesLeft, 1)
        _ = through.launch(power: 1)
        var t: Float = 0
        while through.state.position.z > -170 && !through.isOver && t < 20 {
            // まっすぐ, 同じ高さで飛ぶ(ゲートの真ん中を通る).
            let pitch = clamp((40 - through.state.position.y) * 0.08 - through.state.velocity.y * 0.15, -1, 1)
            _ = through.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: pitch)); t += 1 / 60
        }
        XCTAssertFalse(through.isFailed)
        XCTAssertEqual(through.requiredGatesLeft, 0)

        var off = gate
        off.p = [25, 40, -150]
        var miss = GameSession(spec: .carpet, world: flatWorld(startHeight: 40, rings: [off], sections: [sec]),
                               tuning: FlightTuning(autoAltitude: false))
        _ = miss.launch(power: 1)
        t = 0
        while !miss.isOver && t < 20 {
            let pitch = clamp((40 - miss.state.position.y) * 0.08 - miss.state.velocity.y * 0.15, -1, 1)
            _ = miss.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: pitch)); t += 1 / 60
        }
        XCTAssertEqual(miss.phase, .failed(.missedGate))
    }

    /// 建物の箱: 回した向きのとおりに当たる. 屋根より上は当たらない.
    func testBoxObstacle() {
        // 横 20 m・奥行 6 m の建物を, 横が z の向きになるように置く(長い向きが z).
        let box = CourseData.Obstacle(p: [0, 0, -100], r: 11, top: 12, shape: "box", a: [10, 3], b: [0, 1],
                                      bottom: -2, move: nil, model: nil)
        XCTAssertTrue(box.contains(Vec3(0, 5, -108), scale: 1))      // 長い向き(z)に 8 m: 中
        XCTAssertFalse(box.contains(Vec3(5, 5, -100), scale: 1))     // 横(x)に 5 m: 外(奥行の半分は 3 m)
        XCTAssertFalse(box.contains(Vec3(0, 13, -100), scale: 1))    // 屋根より上
        // やさしいと, ふちが少しだけ小さくなる(9.7 m は外, 9 m は中).
        XCTAssertFalse(box.contains(Vec3(0, 5, -109.7), scale: 0.82))
        XCTAssertTrue(box.contains(Vec3(0, 5, -109), scale: 0.82))
    }

    func testVortexSpinsAround() {
        let vortex = CourseData.WindZone(z0: 0, z1: 0, v: [0, 0, 0], center: [0, 0, -100], radius: 40, spin: 8)
        let w = flatWorld(winds: [vortex])
        // 中心の右(+x)では, 風は前後(z)の向き. 中心から遠いと無風.
        let near = w.crosswind(at: Vec3(15, 10, -100), time: 0)
        XCTAssertGreaterThan(abs(near.z), 4)
        XCTAssertEqual(w.crosswind(at: Vec3(60, 10, -100), time: 0).length, 0, accuracy: 1e-4)
    }

    func testWaterfallPushesDown() {
        let fall = CourseData.Updraft(p: [0, 0, -150], r: 10, top: 80, strength: -9, kind: "waterfall")
        let hard = FlightTuning(difficulty: .hard)
        let calm = fly(in: flatWorld(startHeight: 30), pilot: nil, tuning: hard, maxTime: 8)
        let pushed = fly(in: flatWorld(startHeight: 30, updrafts: [fall]), pilot: nil, tuning: hard, maxTime: 8)
        XCTAssertLessThan(pushed.state.position.y + (pushed.isOver ? -100 : 0), calm.state.position.y - 1)
    }

    /// チェックポイントからやり直すと, 時間も区間の始まりに戻る(動くものが毎回同じ動きになる).
    func testRespawnRewindsTime() {
        let sections = (0..<2).map { i -> CourseData.Section in
            let z0 = Float(i) * -300, z1 = Float(i + 1) * -300
            return CourseData.Section(title: "s\(i)", zStart: z0 + 1, zEnd: z1, checkpoint: .init(p: [0, 30, z0 - 5], f: [0, 0, -1]),
                                      targetTime: 30, hint: nil, boss: nil)
        }
        var s = GameSession(spec: .carpet, world: flatWorld(length: 600, startHeight: 30, sections: sections))
        _ = s.launch(power: 1)
        while s.section == 0 && !s.isOver { _ = s.advance(by: 1 / 60, input: .neutral) }
        XCTAssertEqual(s.section, 1)
        let t0 = s.time
        while !s.isOver { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: -1)) }
        XCTAssertTrue(s.isFailed)
        XCTAssertGreaterThan(s.time, t0 + 0.5)
        s.respawn()
        XCTAssertEqual(s.time, t0, accuracy: 0.02)
    }

    /// ゲートのずっと横で面を越えても, 「ゲートを通らなかった」になる(先へ進めなくならない).
    func testFarFromGateIsMissNotStuck() {
        let g = CourseData.Finish(p: [0, 20, -100], f: [0, 0, -1], r: 6.5)
        XCTAssertEqual(GameSession.cross(g, from: Vec3(120, 20, -99), to: Vec3(120, 20, -101)), .outside)
        XCTAssertEqual(GameSession.cross(g, from: Vec3(3, 22, -99), to: Vec3(3, 22, -101)), .inside)
    }
}
