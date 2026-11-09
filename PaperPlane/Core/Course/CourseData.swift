import Foundation

/// コースの JSON(`Tools/blender/build_courses.py` が書き出す)をそのまま表す型.
///
/// 座標の配列 `[x, y, z]` は `Vec3` に変換して使う(`vec(_:)`).
struct CourseData: Codable, Equatable {
    struct Placement: Codable, Equatable {
        /// 位置 [x, y, z]
        var p: [Float]
        /// 進む向き [x, y, z](リングの穴が向く方向)
        var f: [Float]?
    }

    /// 動き方. kind で 3 とおり:
    /// - 無い(または "sine"): 基準の位置から d の向きに, amp m だけ往復する(sin).
    /// - "saw": d の向きに -amp から +amp まで まっすぐ進み, 端に着いたら最初へ戻る(落石・火山弾).
    /// - "spin": 基準の位置(p)を中心に, d を軸として回る(風車の羽根). amp は使わない.
    /// - "swing": 真上 length m の点からつるされたふりこ. 横(d の向き)へ最大 amp m ゆれ, はしでは少し上がる.
    /// phase はラジアン(1 周 = 2π).
    struct Motion: Codable, Equatable {
        var d: [Float]
        var amp: Float
        var period: Float
        var phase: Float
        var kind: String?
        /// ふりこ(swing)の糸の長さ.
        var length: Float?

        /// ふりこ(swing)の, その時刻の傾き(ラジアン. d の向きへ傾くと +).
        func swingAngle(at time: Float) -> Float {
            let l = Swift.max(length ?? 20, amp + 0.1)
            let maxAngle = asin(Swift.min(amp / l, 0.99))
            return maxAngle * sin(time * 2 * Float.pi / Swift.max(period, 0.1) + phase)
        }

        /// その時刻の, 基準の位置からのずれ(spin は 0).
        func offset(at time: Float) -> Vec3 {
            let turns = time / Swift.max(period, 0.1) + phase / (2 * Float.pi)
            let k: Float
            switch kind {
            case "spin": return .zero
            case "swing":
                let l = Swift.max(length ?? 20, amp + 0.1), a = swingAngle(at: time)
                return vec(d).normalized() * (l * sin(a)) + Vec3(0, l * (1 - cos(a)), 0)
            case "saw": k = amp * (2 * (turns - turns.rounded(.down)) - 1)
            default: k = amp * sin(turns * 2 * Float.pi)
            }
            return vec(d).normalized() * k
        }

        /// spin の回った角度(ラジアン).
        func angle(at time: Float) -> Float { time * 2 * Float.pi / Swift.max(period, 0.1) + phase }
    }

    /// ときどきだけ危ない(稲妻など): period 秒ごとに, 始めの on の割合だけ当たる. phase は 0〜1 のずらし.
    struct Pulse: Codable, Equatable {
        var period: Float
        var on: Float
        var phase: Float

        /// 今が「当たる時間」か.
        func isActive(at time: Float) -> Bool { cycle(at: time) < on }

        /// 1 周のうちの今の位置(0〜1).
        func cycle(at time: Float) -> Float {
            let u = time / Swift.max(period, 0.1) + phase
            return u - u.rounded(.down)
        }
    }

    struct Ring: Codable, Equatable {
        var p: [Float]
        var f: [Float]
        var r: Float
        var kind: String
        /// 形: "ring"(丸い輪) / "hex"(六角形のゲート) / "diamond"(ひし形のゲート). 無いときは丸.
        var shape: String?
        /// 動くゲート(無いときは止まっている).
        var move: Motion?
        /// 分かれ道の番号. 同じ区間で番号のちがう輪は, どちらか一方しか通れない.
        var branch: Int?
        /// かならずくぐる輪(ボスの動くゲートなど). 外を通ると失敗.
        var required: Bool?

        var position: Vec3 { vec(p) }
        var facing: Vec3 { vec(f).normalized() }
        var isBoost: Bool { kind == "boost" }

        /// その時刻の位置(動くゲートは往復する).
        func position(at time: Float) -> Vec3 {
            guard let m = move else { return position }
            return position + m.offset(at: time)
        }
    }

    /// 区間(チェックポイントからチェックポイントまで).
    struct Section: Codable, Equatable {
        var title: String
        /// 区間の始まりと終わり(z. 紙飛行機は -Z へ進むので zStart > zEnd).
        var zStart: Float
        var zEnd: Float
        /// やり直すときに戻る場所と向き.
        var checkpoint: Placement
        /// ★3 になるタイム(秒).
        var targetTime: Float
        /// 区間の始まりに出す短い案内.
        var hint: String?
        /// ボスの区間なら, その中身.
        var boss: Boss?
    }

    /// 景色の中のキャラクター. model は Models の USDZ の名前(顔は -Z を向いた形). yaw は Y のまわりの回転.
    struct Character: Codable, Equatable {
        var model: String
        var p: [Float]
        var yaw: Float
        var scale: Float
    }

    /// 集めるもの(宝石・灯り). クリアとは関係ない.
    struct Collectible: Codable, Equatable {
        var p: [Float]
        var kind: String
        var position: Vec3 { vec(p) }
    }

    /// 横風の吹く場所(z の範囲). v は風の速さ(m/s).
    /// center があるときは「つむじ風(うず)」: 中心のまわりを spin(m/s)でまわる風. radius の外は無風.
    struct WindZone: Codable, Equatable {
        var z0: Float
        var z1: Float
        var v: [Float]
        var center: [Float]?
        var radius: Float?
        var spin: Float?
    }

    /// ボスの区間(3 ワールドごとの山場).
    struct Boss: Codable, Equatable {
        var title: String
        /// "waterfall"(大瀑布) / "gates"(動くゲートとつむじ風) / "avalanche"(雪崩) / "storm"(嵐の大渦)
        var kind: String
        /// 後ろから追いかけてくるもの(雪崩): 区間に入って delay 秒たつと, gap m 後ろから speed m/s で迫る.
        var chaser: Chaser?
    }

    struct Chaser: Codable, Equatable {
        var delay: Float
        var speed: Float
        var gap: Float
        /// あるときは, じゅうたんのふつうの速さ × relative で迫る(speed は使わない).
        /// 1 より少し大きいと, よけて ふらふらすると追いつかれ, 輪で加速すると引きはなせる.
        var relative: Float?
    }

    struct Finish: Codable, Equatable {
        var p: [Float]
        var f: [Float]
        var r: Float
    }

    /// 上昇気流. strength がマイナスなら, 下へ押しつける流れ(滝: kind = "waterfall").
    struct Updraft: Codable, Equatable {
        var p: [Float]
        var r: Float
        var top: Float
        var strength: Float
        var kind: String?
        var base: Vec3 { vec(p) }
    }

    struct Cloud: Codable, Equatable {
        var p: [Float]
        var w: Float
        var v: Int
    }

    /// 障害物. 形は 3 つ:
    /// - "cylinder"(無いときもこれ): 地面から立つ柱. 中心 p(y は無視), 半径 r, 下 bottom(無いときは地面の下から)〜上 top.
    /// - "capsule": a と b を結ぶ太さ r の棒(倒れた木・枝・石のアーチの上の石).
    /// - "sphere": 中心 p, 半径 r の玉(浮いている石).
    struct Obstacle: Codable, Equatable {
        var p: [Float]
        var r: Float
        var top: Float
        var shape: String?
        var a: [Float]?
        var b: [Float]?
        var bottom: Float?
        /// 動く障害物(鳥・転がる雪玉など)の動き方. 無いときは止まっている.
        var move: Motion?
        /// 見た目の種類: "bird"(鳥) / "snowball"(雪玉) / ゲームらしい仕掛け(docs/ARCHITECTURE.md).
        /// 無いときは, 地面の小物(木・岩など)が見た目.
        var model: String?
        /// ときどきだけ当たる(稲妻). 無いときは, いつも当たる.
        var pulse: Pulse?
        /// 同じ仕掛けの部品をまとめる番号(風車の 3 枚の羽根・気球と綱など). 見た目を 1 つにまとめるのに使う.
        var group: Int?

        /// その時刻に, 基準の位置からどれだけずれているか(動く障害物).
        func offset(at time: Float) -> Vec3 { move?.offset(at: time) ?? .zero }

        /// その時刻の中心(見た目を置く位置).
        func position(at time: Float) -> Vec3 { vec(p) + offset(at: time) }

        /// その時刻の点を, 止まっているときの形の上の点に直す(動き・回転を元に戻す).
        func localPoint(_ point: Vec3, time: Float) -> Vec3 {
            guard let m = move else { return point }
            if m.kind == "spin" {
                // 中心 p のまわりに, 軸 d で -角度 回す(ロドリゲスの回転の式).
                let k = vec(m.d).normalized(), c = vec(p), v = point - c
                let t = -m.angle(at: time)
                let rotated = v * cos(t) + k.cross(v) * sin(t) + k * (k.dot(v) * (1 - cos(t)))
                return c + rotated
            }
            return point - m.offset(at: time)
        }

        /// その点が障害物の中か(scale で当たる大きさを変える). 動く障害物は, その時刻の位置で調べる.
        func contains(_ point: Vec3, scale: Float, margin: Float = 0, time: Float = 0) -> Bool {
            if let pulse, !pulse.isActive(at: time) { return false }
            let q = localPoint(point, time: time)
            let rr = r * scale + margin
            switch shape ?? "cylinder" {
            case "sphere":
                return (q - vec(p)).lengthSquared < rr * rr
            case "capsule":
                let pa = vec(a ?? p), pb = vec(b ?? p)
                let ab = pb - pa
                let t = clamp((q - pa).dot(ab) / max(ab.lengthSquared, 1e-6), 0, 1)
                return (q - (pa + ab * t)).lengthSquared < rr * rr
            case "box":
                // 建物: 横に回した箱. a = [横の半分, 奥行の半分], b = 横の向き [x, z].
                // やさしいほど, まわりを少しだけ小さくする(最大でも数十 cm. 見た目と大きくずれない).
                let hw = a?[0] ?? r, hd = (a?.count ?? 0) > 1 ? a![1] : r
                let dx = q.x - p[0], dz = q.z - p[2]
                let cx = b?[0] ?? 1, cz = (b?.count ?? 0) > 1 ? b![1] : 0
                let u = dx * cx + dz * cz, w = -dx * cz + dz * cx
                let shrink = (1 - scale) * 4 - margin
                guard abs(u) < hw - shrink, abs(w) < hd - shrink else { return false }
                return q.y < top + margin && q.y > (bottom ?? -10_000)
            default:
                let dx = q.x - p[0], dz = q.z - p[2]
                guard dx * dx + dz * dz < rr * rr else { return false }
                return q.y < top + margin && q.y > (bottom ?? -10_000)
            }
        }
    }

    struct Chunk: Codable, Equatable {
        var texture: String
        var zMax: Float
        var zMin: Float
        /// 小物: [種類, 形の番号, x, y, z, 向き, 大きさ x, y, z]
        var props: [PropInstance]
    }

    struct Sun: Codable, Equatable {
        var azimuth: Float
        var elevation: Float
        var color: [Float]
        var intensity: Float

        /// 太陽のある方向(長さ 1).
        var direction: Vec3 {
            let az = azimuth * .pi / 180, el = elevation * .pi / 180
            return Vec3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
        }
    }

    struct Fog: Codable, Equatable {
        var color: [Float]
        var start: Float
        var end: Float

        /// 空のドームの半径(m). ドームより遠い地形は見えないので, 霧がうすい(遠くまで見える)ワールドでは大きくする
        /// (富士山・マッターホルンなど, 遠くの名所が見えるように).
        var skyRadius: Float { Swift.max(2600, end * 1.1) }
    }

    struct Water: Codable, Equatable {
        var color: [Float]
        /// "river"(川の帯) / "flat"(海・湖. 高さ 0) / "none"
        var kind: String
    }

    var id: String
    var title: String
    var subtitle: String
    /// 画面の右上に出す「いまいる場所」(例: 「フランス・パリ」). 無いときは title.
    var place: String?
    var version: Int
    var length: Float
    var kind: String
    var start: Placement
    var rings: [Ring]
    var finish: Finish
    var updrafts: [Updraft]
    var clouds: [Cloud]
    /// 飛ぶ道の中心(川の中心)を 20m ごとに. y は川の水面の高さ.
    var path: [[Float]]
    var chunks: [Chunk]
    var far: String
    var obstacles: [Obstacle]
    var sky: String
    var rock: String
    var sun: Sun
    var ambient: Float
    var fog: Fog
    var water: Water
    var heightfield: String
    var farHeightfield: String
    var farZ: [Float]
    /// 区間(無いコースは, 全体で 1 区間).
    var sections: [Section]?
    /// 区間の境目のチェックポイントのゲート. くぐると次の区間へ. 外を通ると失敗(`GameSession`).
    var gates: [Finish]?
    var collectibles: [Collectible]?
    var winds: [WindZone]?
    /// 景色の中に立つキャラクター(石油王など). 当たり判定はない.
    var characters: [Character]?
    /// じゅうたんの速さの倍率(最初のワールドは少しゆっくり). 無いときは 1.
    var speed: Float?
    /// 道の中心から左右に出られる幅(m). これより外へは, 見えない(近づくと光る)かべで出られない.
    /// 無いときは, かべなし(テスト用の平らなコースなど).
    var laneHalfWidth: Float?
    /// 曲がり角の矢印の看板: [x, y, z, 向き(+1 = 右へ曲がる / -1 = 左)]. 見た目だけ(当たり判定なし).
    var arrows: [[Float]]?
    /// 地面すれすれを飛ぶと点が増えるコース.
    var lowBonus: Bool?
    /// 空気の粒の種類(花びら・雪・ほたる など). 無いときは地形の種類で決まる.
    var ambientFX: String?

    /// 区間の一覧(無ければ全体を 1 区間にする).
    var sectionList: [Section] {
        if let sections, !sections.isEmpty { return sections }
        return [Section(title: title, zStart: start.p[2] + 1, zEnd: finish.p[2], checkpoint: start,
                        targetTime: length / 16, hint: nil, boss: nil)]
    }

    static func decode(from data: Data) throws -> CourseData {
        try JSONDecoder().decode(CourseData.self, from: data)
    }
}

/// 小物 1 つぶん. JSON では配列 `[名前, 番号, x, y, z, 向き, sx, sy, sz]`.
struct PropInstance: Codable, Equatable {
    var name: String
    var variant: Int
    var position: Vec3
    var yaw: Float
    var scale: Vec3

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        name = try c.decode(String.self)
        variant = try c.decode(Int.self)
        let x = try c.decode(Float.self), y = try c.decode(Float.self), z = try c.decode(Float.self)
        position = Vec3(x, y, z)
        yaw = try c.decode(Float.self)
        let sx = try c.decode(Float.self), sy = try c.decode(Float.self), sz = try c.decode(Float.self)
        scale = Vec3(sx, sy, sz)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(name)
        try c.encode(variant)
        try c.encode(position.x)
        try c.encode(position.y)
        try c.encode(position.z)
        try c.encode(yaw)
        try c.encode(scale.x)
        try c.encode(scale.y)
        try c.encode(scale.z)
    }
}

/// `[x, y, z]` → Vec3. 足りない要素は 0.
func vec(_ a: [Float]) -> Vec3 {
    Vec3(a.count > 0 ? a[0] : 0, a.count > 1 ? a[1] : 0, a.count > 2 ? a[2] : 0)
}
