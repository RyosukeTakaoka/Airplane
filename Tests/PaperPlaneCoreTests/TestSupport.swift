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
    /// 輪をねらうか. false のときは, ゴールをめざす人のように飛ぶ: 道にそって, 障害物をよけるだけ
    /// (輪はマリオのコインのようなおまけ. かならずくぐるゲートと, かべのすき間だけはねらう).
    var chaseRings = true

    func input(for session: GameSession) -> FlightInput {
        let s = session.state
        let world = session.world
        let spec = session.spec
        var target: Vec3
        _ = spec
        // 次の輪. 近いのに横に大きくずれている輪は, あきらめて次の輪へ(人もそうする).
        var next = session.rings.nextRingIndex(after: s.position, time: session.time)
        let heading = Vec3(sin(s.heading), 0, -cos(s.heading))
        while let i = next {
            let rp = session.world.data.rings[i].position(at: session.time)
            let to = (rp - s.position).horizontal
            let dist = to.length
            let off = acos(clamp(to.normalized().dot(heading), -1, 1))
            // 分かれ道では, 安全な方(番号 2)をえらぶ. 近道(番号 1)は上級者向け.
            let risky = session.world.data.rings[i].branch == 1
            // かべのすき間の輪・かならずくぐるゲートは, あきらめない(そこしか通れない).
            let gapRing = session.world.data.rings[i].required == true
                || session.world.data.obstacles.contains { isGapRing(session.world.data.rings[i], of: $0) }
            if ((dist < 45 && off > 0.7) && !gapRing) || risky, i + 1 < session.world.data.rings.count {
                next = i + 1
            } else { break }
        }
        if !chaseRings {
            // 次の「かならずくぐるゲート」が近くにあるときだけ, それをねらう. ふつうの輪は無視.
            let req = world.data.rings.indices.first { i in
                let r = world.data.rings[i]
                return r.required == true && r.p[2] < s.position.z && s.position.z - r.p[2] < 160
            }
            next = req
        }
        // 区間の終わりのゲート(またはワープの輪)が, 次の輪より手前なら, ゲートをねらう.
        let gate: CourseData.Finish? = session.section < session.sections.count - 1
            ? session.gate(after: session.section) : world.data.finish
        let ringZ = next.map { session.world.data.rings[$0].p[2] } ?? -.infinity
        if let g = gate, g.p[2] > ringZ, s.position.z > g.p[2], chaseRings || s.position.z - g.p[2] < 150 {
            let gp = vec(g.p)
            let dist = (gp - s.position).length
            target = gp - vec(g.f).normalized() * clamp(dist * 0.45, 0, 28)
        } else if let i = next {
            let ring = session.world.data.rings[i]
            // 動くゲートは, 着くころの位置をねらう.
            let arrive = session.time + (ring.position(at: session.time) - s.position).length / max(s.speed, 1)
            let rp = ring.position(at: arrive)
            let dist = (rp - s.position).length
            // リングの手前(進入の線の上)をねらう. 近づくほどリングそのものへ.
            // 大きなゲート(かならずくぐる)は, ななめに入っても通れるので, ほぼまっすぐゲートへ.
            let lead: Float = ring.required == true ? 8 : 28
            target = rp - ring.facing * clamp(dist * 0.45, 0, lead)
        } else {
            let ahead = s.position.z - 60
            let p = world.pathPoint(z: ahead)
            target = Vec3(p.x, s.position.y, ahead)
        }
        // 上の輪へは, 近くの上昇気流に寄ってから向かう(人も緑の柱を見て寄る).
        if target.y > s.position.y + 5 {
            let ahead = world.data.updrafts.filter { u in
                let d = s.position.z - u.p[2]
                return d > 10 && d < 120 && s.position.y < u.top - 6
            }
            if let u = ahead.first { target = Vec3(u.p[0], max(target.y, s.position.y + 4), u.p[2]) }
        }
        var to = target - s.position
        // 障害物・崖をよける: 進む先を少しずつ調べ, ぶつかりそうなら横(または上下)へ.
        let dir = s.velocity.normalized()
        let right = dir.cross(.up).normalized(or: .right)
        var dodgeTurn: Float = 0, dodgePitch: Float = 0
        var aimGap: Vec3?
        for d in stride(from: Float(5), through: max(40, s.speed * 1.9), by: 3) {
            let q = s.position + dir * d
            let tq = session.time + d / max(s.speed, 1)
            if let i = world.obstacleHit(at: q, scale: 1.25, time: tq) {
                let o = world.data.obstacles[i]
                // 仕掛けのそばの「通れる所」を示す輪(気球の列のすき間など)が見えていれば, そこへ(人もそうする).
                let marked: Set<String> = ["mine", "balloon", "tether", "lavaball", "fallrock", "lightning", "gondola",
                                           "swinglog", "crane", "crusher", "blade", "windmill"]
                if let m = o.model, marked.contains(m),
                   let r = world.data.rings.first(where: { abs($0.p[2] - o.p[2]) < 14 && world.obstacleHit(at: $0.position(at: tq), scale: 1.25, time: tq) == nil }) {
                    aimGap = r.position(at: tq)
                    break
                }
                if o.model == "wall" {
                    // 魔法のかべ: すき間(すき間の輪)の方へ.
                    let gapRing = world.data.rings.first { isGapRing($0, of: o) }
                    let gp = gapRing?.position(at: tq) ?? o.position(at: tq)
                    if gapRing != nil {
                        // すき間の輪が分かっているときは, そこへまっすぐ(大回りしない).
                        aimGap = gp
                    } else {
                        dodgeTurn = (gp - s.position).dot(right) > 0 ? 1 : -1
                    }
                } else if o.model == "crusher" {
                    // 上下するブロック: ブロックのない側へ.
                    dodgeTurn = (s.position - o.position(at: tq)).dot(right) > 0 ? 1 : -1
                } else if o.shape == "box", let bottom = o.bottom,
                          bottom > world.surfaceHeight(x: o.p[0], z: o.p[2]) + 3, s.position.y > bottom - 2 {
                    // 頭の上の横木(門の上の石など)に当たりそう: 横へ回りこむ.
                    dodgeTurn = (s.position - o.position(at: tq)).dot(right) > 0 ? 1 : -1
                } else if o.shape == "box" {
                    // 建物: 道のまん中の方へ戻る(人もそうする). ただし道のまん中に立つ建物(時計台など)は, よける.
                    let mid = world.pathPoint(z: q.z)
                    let op = o.position(at: tq)
                    if abs(op.x - mid.x) < (o.a?.first ?? o.r) + 2 {
                        dodgeTurn = (s.position - op).dot(right) > 0 ? 1 : -1
                    } else {
                        dodgeTurn = (Vec3(mid.x, 0, q.z) - s.position).dot(right) > 0 ? 1 : -1
                    }
                } else if o.shape == "capsule", session.tuning.autoAltitude {
                    // 左右だけのとき: 倒れた木の, 短い方のはしへ(木のない側へ)よける.
                    let a = vec(o.a ?? o.p), b = vec(o.b ?? o.p)
                    let mid = (a + b) * 0.5
                    dodgeTurn = (s.position - mid).dot(right) > 0 ? 1 : -1
                } else if o.shape == "capsule" {
                    // 倒れた木・アーチの上の石: 上か下へ.
                    dodgePitch = s.position.y > o.p[1] ? 0.9 : -0.7
                } else {
                    let op = o.position(at: tq)
                    let c = o.shape == "sphere" ? op : Vec3(op.x, q.y, op.z)
                    dodgeTurn = (s.position - c).dot(right) > 0 ? 1 : -1
                }
                break
            }
            if let fall = world.data.updrafts.first(where: { u in
                u.strength < 0 && (Vec3(u.p[0], 0, u.p[2]) - q.horizontal).length < u.r * 1.3
            }) {
                // 滝: 滝のない側へ.
                dodgeTurn = (s.position.x - fall.p[0]) * right.x + (s.position.z - fall.p[2]) * right.z > 0 ? 1 : -1
                break
            }
            let ahead = world.surfaceHeight(x: q.x, z: q.z)
            if ahead > q.y - 1.5 {
                // 崖・岩の柱: 左右のうち低い方へ曲がる. 少しだけ越えればいいなら上がる.
                let l = q - right * 10, r = q + right * 10
                let hl = world.surfaceHeight(x: l.x, z: l.z), hr = world.surfaceHeight(x: r.x, z: r.z)
                dodgeTurn = hr < hl ? 1 : -1
                // 高さが自動のとき: 道から外れていたら, 道のまん中へ戻る(低い方へ逃げると, 曲がり角の外の崖へ行ってしまう).
                let mid = world.pathPoint(z: q.z)
                let off = (Vec3(mid.x, 0, q.z) - s.position).dot(right)
                if session.tuning.autoAltitude, abs(off) > 6 { dodgeTurn = off > 0 ? 1 : -1 }
                if ahead - q.y < 6 { dodgePitch = 0.6 }
                break
            }
        }
        if aimGap == nil, dodgeTurn == 0 {
            // 魔法のかべは遠くから見えるので, 160 m 手前から すき間(すき間の輪)へ向かう(人もそうする).
            let ahead = world.data.obstacles.filter { $0.model == "wall" && s.position.z - $0.p[2] > 10 && s.position.z - $0.p[2] < 160 }
            // (かべまでのあいだに, ほかの仕掛けがあるときは, まずそれをよける.)
            if let w = ahead.max(by: { $0.p[2] < $1.p[2] }),
               !world.data.obstacles.contains(where: { o in
                   guard let m = o.model, m != "wall", m != "bird" else { return false }
                   return o.p[2] < s.position.z + 5 && o.p[2] > w.p[2] + 8
               }),
               let r = world.data.rings.first(where: { isGapRing($0, of: w) }) {
                let arrive = session.time + (r.position(at: session.time) - s.position).length / max(s.speed, 1)
                aimGap = r.position(at: arrive)
            }
        }
        if let g = aimGap {
            to = g - s.position
        } else if dodgeTurn != 0 || dodgePitch != 0 {
            // 速いほど, 少しの横の向きで大きくそれるので, 押し出しは控えめに.
            to = to + right * (dodgeTurn * 25 * clamp(40 / max(s.speed, 1), 0.6, 1))
        }
        let desiredHeading = atan2(to.x, -to.z)
        let headingError = wrapAngle(desiredHeading - s.heading)
        // 速いほど, 同じ向きのずれでも大きく切る(速いと, 向きを直すあいだに遠くまで流されるため).
        var turn = clamp(headingError * 2.6 * max(1, s.speed / 34) * aggressiveness, -1, 1)
        let horizontalDistance = max(to.horizontal.length, 1)
        let desiredClimb = clamp(to.y / horizontalDistance, -0.35, 0.25)
        let climbNow = s.velocity.y / max(s.speed, 1)
        var pitch = clamp((desiredClimb - climbNow) * 4.0, -1, 0.8)
        // 遅くなったら機首を下げて速さを取り戻す(失速しないように).
        let slow = clamp((spec.cruiseSpeed * 0.85 - s.airspeed) / 3, 0, 1)
        pitch -= slow * 1.2
        if dodgeTurn != 0 { turn = clamp(turn + dodgeTurn * 0.8, -1, 1) }
        if dodgePitch != 0 { pitch = dodgePitch }
        // 上下も操作するときだけ: 地面が近いと, 機首を上げ, 深く傾けない(高さが自動のときは, 曲がり続ける).
        if session.altitude < 3, !session.tuning.autoAltitude { pitch = max(pitch, 0.6); turn *= 0.3 }
        if s.isStalled { pitch = -0.6 }
        return FlightInput(turn: turn, pitch: clamp(pitch, -1, 1))
    }
}

/// かべ(model = wall)のすき間の輪か: かべの面から 3 m 以内で, かべの横はばの中にある輪.
func isGapRing(_ r: CourseData.Ring, of o: CourseData.Obstacle) -> Bool {
    guard o.model == "wall", let b = o.b, b.count > 1, let a = o.a else { return false }
    let dx = r.p[0] - o.p[0], dz = r.p[2] - o.p[2]
    let along = dx * b[0] + dz * b[1]            // かべの横の向き
    let across = -dx * b[1] + dz * b[0]          // かべの面からの距離
    return abs(across) < 3 && abs(along) < a[0] + 14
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
func flyWorld(_ world: CourseWorld, pilot: Autopilot = Autopilot(), tuning: FlightTuning = FlightTuning(autoAltitude: true),
              maxTime: Float = 900) -> (GameSession, Int) {
    var session = GameSession(spec: .carpet, world: world, tuning: tuning)
    _ = session.launch(power: 0.8)
    let frame: Float = 1.0 / 60.0
    var t: Float = 0
    var fails = 0
    // 人は, やり直すたびに少しずつちがう飛び方をする(動く仕掛けとの合い方も変わる).
    // 失敗したら, その区間は「人に近い自動操縦」(毎回ちがう seed)で飛びなおす.
    var retry: HumanPilot?
    var retrySection = -1
    while !session.isCleared && t < maxTime && fails < 30 {
        if session.isFailed {
            fails += 1
            session.respawn()
            retry = HumanPilot(seed: UInt32(fails * 7 + 3))
            retrySection = session.section
        }
        if retry != nil, session.section != retrySection { retry = nil }
        let input = retry != nil ? retry!.input(for: session) : pilot.input(for: session)
        _ = session.advance(by: frame, input: input)
        t += frame
    }
    return (session, fails)
}
