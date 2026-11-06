import Foundation
@testable import PaperPlaneCore

/// リポジトリの場所(このファイルから 3 つ上).
let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

func coursesDirectory() -> URL {
    repoRoot.appendingPathComponent("PaperPlane/Resources/Courses")
}

/// 3D のワールド(映像のステージをのぞく)全部.
let allCourseIDs = Campaign.stageIDs.filter { $0 != Campaign.videoStageID }

/// 本物のコースを読み込む.
func loadWorld(_ id: String) throws -> CourseWorld {
    let dir = coursesDirectory()
    let data = try CourseData.decode(from: Data(contentsOf: dir.appendingPathComponent("\(id).json")))
    let hf = try Heightfield(data: Data(contentsOf: dir.appendingPathComponent("\(data.heightfield).height")))
    let far = try Heightfield(data: Data(contentsOf: dir.appendingPathComponent("\(data.farHeightfield).height")))
    return CourseWorld(data: data, ground: hf, far: far)
}

/// 平らで何もないテスト用のコース(高さ 0 の地面だけ).
func flatWorld(length: Float = 3000, startHeight: Float = 40, rings: [CourseData.Ring] = [],
               updrafts: [CourseData.Updraft] = [], sections: [CourseData.Section]? = nil,
               obstacles: [CourseData.Obstacle] = [], collectibles: [CourseData.Collectible]? = nil,
               winds: [CourseData.WindZone]? = nil, water: String = "none") -> CourseWorld {
    let json = """
    {"id":"flat","title":"t","subtitle":"s","version":1,"length":\(length),"kind":"lake",
     "start":{"p":[0,\(startHeight),0],"f":[0,0,-1]},"rings":[],"finish":{"p":[0,10,\(-length)],"f":[0,0,-1],"r":7.5},
     "updrafts":[],"clouds":[],"path":[[0,0,40],[0,0,\(-length - 200)]],"chunks":[],"far":"f","obstacles":[],
     "sky":"s","rock":"r","sun":{"azimuth":0,"elevation":40,"color":[1,1,1],"intensity":1},"ambient":1,
     "fog":{"color":[1,1,1],"start":1,"end":2},"water":{"color":[0,0,0],"kind":"\(water)"},
     "heightfield":"h","farHeightfield":"h","farZ":[0,0]}
    """
    var data = try! CourseData.decode(from: Data(json.utf8))
    data.rings = rings
    data.updrafts = updrafts
    data.sections = sections
    data.obstacles = obstacles
    data.collectibles = collectibles
    data.winds = winds
    // path は 20m おきという約束なので作り直す.
    data.path = stride(from: Float(40), through: -length - 200, by: -20).map { [0, 0, $0] }
    let cols = 21, rows = Int((length + 300) / 10)
    let hf = Heightfield(cols: cols, rows: rows, originX: -100, originZ: 40, cell: 10,
                         heights: [Float](repeating: 0, count: cols * rows))
    return CourseWorld(data: data, ground: hf)
}

/// 次のリング(なければ道の先)へ向かって飛ぶ, 簡単な自動操縦.
///
/// 人が遊ぶときの「そこそこ上手な人」の代わり. リングの真上ではなく,
/// リングの手前の「進入する線」をねらい, 速さが落ちたら機首を下げる.
struct Autopilot {
    var aggressiveness: Float = 1

    func input(for session: GameSession) -> FlightInput {
        let s = session.state
        let world = session.world
        let spec = session.spec
        var target: Vec3
        if let i = session.rings.nextRingIndex(after: s.position, time: session.time) {
            let ring = session.world.data.rings[i]
            let rp = ring.position(at: session.time)
            let dist = (rp - s.position).length
            // リングの手前(進入の線の上)をねらう. 近づくほどリングそのものへ.
            target = rp - ring.facing * clamp(dist * 0.45, 0, 28)
        } else {
            let ahead = s.position.z - 60
            let p = world.pathPoint(z: ahead)
            target = Vec3(p.x, s.position.y, ahead)
        }
        let to = target - s.position
        let desiredHeading = atan2(to.x, -to.z)
        let headingError = wrapAngle(desiredHeading - s.heading)
        var turn = clamp(headingError * 2.6 * aggressiveness, -1, 1)
        let horizontalDistance = max(to.horizontal.length, 1)
        let desiredClimb = clamp(to.y / horizontalDistance, -0.35, 0.25)
        let climbNow = s.velocity.y / max(s.speed, 1)
        var pitch = clamp((desiredClimb - climbNow) * 4.0, -1, 0.8)
        // 遅くなったら機首を下げて速さを取り戻す(失速しないように).
        let slow = clamp((spec.cruiseSpeed * 0.85 - s.airspeed) / 3, 0, 1)
        pitch -= slow * 1.2
        if session.altitude < 3 { pitch = max(pitch, 0.6); turn *= 0.3 }
        if s.isStalled { pitch = -0.6 }
        return FlightInput(turn: turn, pitch: clamp(pitch, -1, 1))
    }
}

/// 1 回飛ばして結果を返す(失敗したら, そこで終わり).
func fly(in world: CourseWorld, pilot: Autopilot? = Autopilot(), power: Float = 1,
         tuning: FlightTuning = .standard, maxTime: Float = 400) -> GameSession {
    var session = GameSession(spec: .carpet, world: world, tuning: tuning)
    _ = session.launch(power: power)
    let frame: Float = 1.0 / 60.0
    var t: Float = 0
    while !session.isOver && t < maxTime {
        let input = pilot?.input(for: session) ?? .neutral
        _ = session.advance(by: frame, input: input)
        t += frame
    }
    return session
}

/// チェックポイントからやり直しながら, ワールドの最後まで飛ぶ. (セッション, 失敗した回数).
func flyWorld(_ world: CourseWorld, pilot: Autopilot = Autopilot(), tuning: FlightTuning = .standard,
              maxTime: Float = 900) -> (GameSession, Int) {
    var session = GameSession(spec: .carpet, world: world, tuning: tuning)
    _ = session.launch(power: 0.8)
    let frame: Float = 1.0 / 60.0
    var t: Float = 0
    var fails = 0
    while !session.isCleared && t < maxTime && fails < 30 {
        if session.isFailed {
            fails += 1
            session.respawn()
        }
        _ = session.advance(by: frame, input: pilot.input(for: session))
        t += frame
    }
    return (session, fails)
}
