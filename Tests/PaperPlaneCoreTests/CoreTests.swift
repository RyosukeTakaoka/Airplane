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
            XCTAssertGreaterThan(d.rings.count, 15, id)
            XCTAssertEqual(d.chunks.count, 10, id)
            // スタート地点は地面より十分上.
            let start = vec(d.start.p)
            XCTAssertGreaterThan(start.y - world.collisionHeight(x: start.x, z: start.z), 8, id)
            // リングは地面より上にある(半径ぶん以上).
            for (i, r) in d.rings.enumerated() {
                let floor = world.collisionHeight(x: r.p[0], z: r.p[2])
                XCTAssertGreaterThan(r.p[1] - floor, r.r, "\(id) ring \(i)")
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
        // 川の中心は両岸より低い.
        let z: Float = -400
        let center = world.pathPoint(z: z).x
        XCTAssertLessThan(hf.height(x: center, z: z), hf.height(x: center + 60, z: z))
        XCTAssertLessThan(hf.height(x: center, z: z), hf.height(x: center - 60, z: z))
        // 法線は上を向く.
        XCTAssertGreaterThan(hf.normal(col: 100, row: 300).y, 0.1)
    }

    func testRiverWaterFollowsPath() throws {
        let world = try loadWorld("countryside")
        // 下流ほど水面が低い.
        XCTAssertLessThan(world.waterHeight(z: -1500), world.waterHeight(z: -100))
        // 川の中心では水面が地面より上(=水がある).
        let z: Float = -800
        let x = world.pathPoint(z: z).x
        XCTAssertGreaterThan(world.waterHeight(z: z), world.groundHeight(x: x, z: z))
        XCTAssertEqual(world.surface(at: Vec3(x, 0, z)), .water)
    }
}

final class FlightModelTests: XCTestCase {
    func testPlanesHaveDistinctCharacter() {
        let d = PlaneSpec.dart, g = PlaneSpec.glider, s = PlaneSpec.stunt
        XCTAssertGreaterThan(d.cruiseSpeed, s.cruiseSpeed)
        XCTAssertGreaterThan(s.cruiseSpeed, g.cruiseSpeed)
        XCTAssertGreaterThan(g.glideRatio, d.glideRatio)
        XCTAssertGreaterThan(s.rollResponse, d.rollResponse)
        XCTAssertGreaterThan(s.maxBank, g.maxBank)
    }

    /// 何もしないで投げたとき, グライダーが一番遠くまで, ダートが一番速く飛ぶ.
    func testHandsOffGlide() {
        let world = flatWorld(startHeight: 40)
        var results: [PlaneKind: GameSession] = [:]
        for kind in PlaneKind.allCases {
            results[kind] = fly(kind, in: world, pilot: nil)
        }
        let dart = results[.dart]!, glider = results[.glider]!, stunt = results[.stunt]!
        for (kind, r) in results {
            print("hands-off \(kind): distance=\(Int(r.distance))m time=\(String(format: "%.1f", r.time))s")
            XCTAssertTrue(r.isOver, "\(kind) should land")
            XCTAssertGreaterThan(r.distance, 150, "\(kind)")
        }
        XCTAssertGreaterThan(glider.distance, dart.distance)
        XCTAssertGreaterThan(glider.distance, stunt.distance)
        XCTAssertGreaterThan(dart.distance / dart.time, glider.distance / glider.time)
    }

    func testStallAndRecovery() {
        let world = flatWorld(startHeight: 120)
        var s = GameSession(spec: .glider, world: world)
        _ = s.launch(power: 0.6)
        var stalled = false
        var events: [GameSession.Event] = []
        for _ in 0..<(60 * 6) {
            events += s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: 1))
            if s.state.isStalled { stalled = true }
        }
        XCTAssertTrue(stalled, "full pull-up should stall")
        XCTAssertTrue(events.contains(.stallStarted))
        for _ in 0..<(60 * 5) { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 0, pitch: -0.3)) }
        XCTAssertFalse(s.state.isStalled, "pushing the nose down should recover")
    }

    func testTurnRight() {
        let world = flatWorld(startHeight: 80)
        for kind in PlaneKind.allCases {
            var s = GameSession(spec: .spec(for: kind), world: world)
            _ = s.launch(power: 1)
            for _ in 0..<(60 * 3) { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 1, pitch: 0.3)) }
            XCTAssertGreaterThan(s.state.position.x, 5, "\(kind) should move right")
            XCTAssertGreaterThan(s.state.bank, 0.3)
        }
        // スタントが一番よく曲がる.
        func headingAfterTurn(_ kind: PlaneKind) -> Float {
            var s = GameSession(spec: .spec(for: kind), world: world)
            _ = s.launch(power: 1)
            for _ in 0..<(60 * 2) { _ = s.advance(by: 1 / 60, input: FlightInput(turn: 1, pitch: 0.4)) }
            return s.state.heading
        }
        XCTAssertGreaterThan(headingAfterTurn(.stunt), headingAfterTurn(.dart))
    }

    func testNoNaNWithWildInput() {
        let world = flatWorld(startHeight: 200)
        for kind in PlaneKind.allCases {
            var s = GameSession(spec: .spec(for: kind), world: world)
            _ = s.launch(power: 1)
            var t: Float = 0
            while !s.isOver && t < 120 {
                let input = FlightInput(turn: sin(t * 3.1) > 0 ? 1 : -1, pitch: cos(t * 1.7) > 0 ? 1 : -1)
                _ = s.advance(by: 1 / 30, input: input)
                t += 1 / 30
                XCTAssertFalse(s.state.position.x.isNaN || s.state.velocity.y.isNaN, "\(kind)")
            }
            XCTAssertLessThanOrEqual(s.state.speed, PlaneSpec.spec(for: kind).maxSpeed * 1.3)
        }
    }

    func testUpdraftLifts() {
        let updraft = CourseData.Updraft(p: [0, 0, -150], r: 10, top: 80, strength: 7)
        let calm = fly(.glider, in: flatWorld(startHeight: 30), pilot: nil)
        let windy = fly(.glider, in: flatWorld(startHeight: 30, updrafts: [updraft]), pilot: nil)
        XCTAssertGreaterThan(windy.distance, calm.distance + 20)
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
    }
}

final class CameraRigTests: XCTestCase {
    /// 飛行中, 機体は画面の中央より少し下(3°〜16°)に見える.
    func testPlaneSitsBelowCenter() {
        let state = FlightState.launched(from: Vec3(0, 20, 0), direction: .forward, speed: 16)
        var rig = CameraRig(plane: state)
        rig.mode = .flight
        for _ in 0..<600 { rig.update(plane: state, spec: .glider, dt: 1 / 60, shakeStrength: 0) }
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
        for _ in 0..<120 { rig.update(plane: state, spec: .glider, dt: 1 / 60, shakeStrength: 0) }
        // 機体が急に 90° 向きを変えても, カメラは 1 コマで大きく動かない.
        state.heading = .pi / 2
        let before = rig.pose.position
        rig.update(plane: state, spec: .glider, dt: 1 / 60, shakeStrength: 0)
        XCTAssertLessThan((rig.pose.position - before).length, 0.6)
    }
}
