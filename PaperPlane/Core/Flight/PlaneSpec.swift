import Foundation

/// 乗り物の種類. 今は「魔法のじゅうたん」1 つだけ
/// (前の紙飛行機 3 機のいいところを 1 つにまとめた).
enum PlaneKind: String, CaseIterable, Codable, Identifiable {
    case carpet

    var id: String { rawValue }
}

/// 乗り物 1 つぶんの性能.
///
/// 力の計算は「質量 1 あたり」の値(=加速度)で行う. たとえば揚力は
/// `liftFactor × 速さ² × 揚力係数` [m/s²].
///
/// ## 数値の決め方
/// まっすぐ滑空しているとき, 揚力と重力がつり合う速さ(巡航速度)は
/// `√(重力 ÷ (liftFactor × 揚力係数))`. 落ちていく速さ(沈下率)は
/// `巡航速度 ÷ 滑空比`. 滑空比 = 揚力 ÷ 抗力(`FlightModelTests` で確かめている).
struct PlaneSpec: Equatable {
    let kind: PlaneKind
    /// 画面に出す名前と説明.
    let displayName: String
    let tagline: String

    // 空気の力
    let liftFactor: Float          // 揚力の大きさ
    let liftSlope: Float           // 迎え角 1 ラジアンあたりの揚力係数の増え方
    let zeroLiftLift: Float        // 迎え角 0 のときの揚力係数
    let stallAngle: Float          // これを超える迎え角で失速する(ラジアン)
    let parasiticDrag: Float       // 形による抵抗
    let inducedDrag: Float         // 揚力を出すことで生まれる抵抗
    let trimAngle: Float           // 手を離したときに落ち着く迎え角

    // 操縦
    let pitchRange: Float          // 操縦で変えられる迎え角の幅
    let pitchResponse: Float       // 機首が目標の向きへ向く速さ
    let maxBank: Float             // 最大の傾き
    let rollResponse: Float        // 傾きの変わる速さ
    let yawAssist: Float           // 傾けたときに機首を曲がる方へ向ける助け
    let turnLiftAssist: Float      // 旋回中に高度が落ちすぎないよう揚力を補う割合(0〜1)

    // 速さ
    let launchSpeed: Float         // スタートの速さ
    let minSpeed: Float            // これより遅いと失速
    let maxSpeed: Float
    let ringBoost: Float           // リングで増える速さ
    let windSensitivity: Float     // 風に流されやすさ

    /// じゅうたんの横幅の半分(飛行機雲を出す角の位置. 描画用).
    let halfSpan: Float

    /// まっすぐ滑空するときの速さの目安.
    var cruiseSpeed: Float {
        let cl = zeroLiftLift + liftSlope * trimAngle
        return (FlightModel.gravity / (liftFactor * cl)).squareRoot()
    }

    /// 滑空比(揚力 ÷ 抗力)の目安.
    var glideRatio: Float {
        let cl = zeroLiftLift + liftSlope * trimAngle
        return liftFactor * cl / (parasiticDrag + inducedDrag * cl * cl)
    }

    static func spec(for kind: PlaneKind) -> PlaneSpec { .carpet }

    /// 魔法のじゅうたん.
    ///
    /// 前の 3 機のいいところを合わせた性能:
    /// - 速い(巡航 約 26m/s. 前の紙飛行機より 3 割ほど速い)
    /// - 長く浮く力はグライダー以上(滑空比 約 10.5)
    /// - 曲がりやすさはスタントと同じくらい
    /// - 失速する迎え角は一番大きく, 失速する速さは一番低い
    static let carpet = PlaneSpec(
        kind: .carpet, displayName: "魔法のじゅうたん", tagline: "速く, 長く, よく曲がる",
        liftFactor: 0.0222, liftSlope: 3.4, zeroLiftLift: 0.10, stallAngle: 0.30,
        parasiticDrag: 0.00047, inducedDrag: 0.00236, trimAngle: 0.09,
        pitchRange: 0.20, pitchResponse: 4.8, maxBank: 1.15, rollResponse: 4.6,
        yawAssist: 0.75, turnLiftAssist: 1.0,
        launchSpeed: 28, minSpeed: 9.0, maxSpeed: 37, ringBoost: 3.4, windSensitivity: 0.85,
        halfSpan: 0.6)
}

/// むずかしさ. 失速の助け・地面すれすれの助け・ぶつかったときの判定を変える.
enum Difficulty: String, Codable, CaseIterable, Identifiable {
    case easy, normal, hard
    var id: String { rawValue }
    var label: String {
        switch self {
        case .easy: return "やさしい"
        case .normal: return "ふつう"
        case .hard: return "むずかしい"
        }
    }
}

/// 曲がる強さ(遊ぶ人の好みで選ぶ).
enum TurnFeel: String, Codable, CaseIterable, Identifiable {
    case gentle, normal, sharp
    var id: String { rawValue }
    var label: String {
        switch self {
        case .gentle: return "おだやか"
        case .normal: return "ふつう"
        case .sharp: return "するどい"
        }
    }
}

/// 物理の「やさしさ」の調整. むずかしさと曲がる強さから決まる.
///
/// 失速そのもの(機首が下がる・操縦が効きにくくなる・知らせが出る)は残したまま,
/// 「失速 → 立て直せずに墜落」になりにくくする仕組みの強さを決める.
struct FlightTuning: Equatable, Codable {
    /// 失速の手前で機首が上がりすぎないようにする強さ(0 = なし, 1 = 強い).
    var stallGuard: Float
    /// 失速から抜ける速さの条件(最低速度の何倍まで戻れば抜けるか).
    var recoverySpeedRatio: Float
    /// 失速しているあいだに増える抵抗.
    var stallDrag: Float
    /// 地面すれすれでふわっと浮く力の強さ(0〜1).
    var groundCushion: Float
    /// 地面に軽く触れたときに, すべって飛び続けられるか.
    var canSkid: Bool
    /// これより速く下へ落ちながら地面に当たると「衝突」(m/s).
    var crashSinkSpeed: Float
    /// 障害物の当たる大きさ(見た目に対する割合. 小さいほどやさしい).
    var obstacleScale: Float
    /// 魔法の押す力の最大(m/s²). 遅くなったときだけ働き, まっすぐ飛び続けられる.
    /// 上り続けられるほどは強くない(上がるには, 輪のブーストか上昇気流がいる).
    var magicThrust: Float
    /// 曲がる強さの倍率.
    var bankScale: Float
    var rollScale: Float
    var yawScale: Float
    /// 高さは自動(左右だけの操作). true のとき, 上下の入力は使わず, コースの道すじの高さを飛ぶ.
    var autoAltitude: Bool
    /// ワールドごとの速さの倍率(`CourseData.speed`. 最初のワールドは少しゆっくり). 無いときは 1.
    var worldSpeed: Float?
    /// 速さの倍率. 左右だけの操作のときは, 上下を考えなくていいぶん速くする(疾走感).
    var speedScale: Float { (autoAltitude ? 1.3 : 1) * (worldSpeed ?? 1) }

    init(difficulty: Difficulty = .normal, turn: TurnFeel = .normal, autoAltitude: Bool = false) {
        self.autoAltitude = autoAltitude
        switch difficulty {
        case .easy:
            stallGuard = 1.0; recoverySpeedRatio = 1.0; stallDrag = 0.0008
            groundCushion = 1.0; canSkid = true; crashSinkSpeed = 11.0; obstacleScale = 0.72; magicThrust = 1.2
        case .normal:
            stallGuard = 0.75; recoverySpeedRatio = 1.05; stallDrag = 0.0012
            groundCushion = 0.8; canSkid = true; crashSinkSpeed = 9.0; obstacleScale = 0.82; magicThrust = 0.9
        case .hard:
            // 前の紙飛行機と同じきびしさ.
            stallGuard = 0; recoverySpeedRatio = 1.15; stallDrag = 0.0025
            groundCushion = 0.25; canSkid = false; crashSinkSpeed = 6.0; obstacleScale = 0.95; magicThrust = 0
        }
        switch turn {
        case .gentle: bankScale = 0.75; rollScale = 0.7; yawScale = 0.75
        case .normal: bankScale = 1; rollScale = 1; yawScale = 1
        case .sharp: bankScale = 1.2; rollScale = 1.3; yawScale = 1.25
        }
    }

    static let standard = FlightTuning()
}
