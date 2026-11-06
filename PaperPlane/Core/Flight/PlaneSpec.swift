import Foundation

/// 紙飛行機の種類.
enum PlaneKind: String, CaseIterable, Codable, Identifiable {
    case dart
    case glider
    case stunt

    var id: String { rawValue }
}

/// 紙飛行機 1 機ぶんの性能.
///
/// 力の計算は「質量 1 あたり」の値(=加速度)で行う. たとえば揚力は
/// `liftFactor × 速さ² × 揚力係数` [m/s²].
///
/// ## 数値の決め方
/// まっすぐ滑空しているとき, 揚力と重力がつり合う速さ(巡航速度)は
/// `√(重力 ÷ (liftFactor × 揚力係数))`. 落ちていく速さ(沈下率)は
/// `巡航速度 ÷ 滑空比`. 滑空比 = 揚力 ÷ 抗力. 3 機はこの 2 つが
/// 違うように決めてある(`FlightModelTests` で確かめている).
struct PlaneSpec: Equatable {
    let kind: PlaneKind
    /// 画面に出す名前と説明.
    let displayName: String
    let tagline: String
    /// USDZ のファイル名(拡張子なし).
    let modelName: String

    // 空気の力
    let liftFactor: Float          // 揚力の大きさ
    let liftSlope: Float           // 迎え角 1 ラジアンあたりの揚力係数の増え方
    let zeroLiftLift: Float        // 迎え角 0 のときの揚力係数(紙の反り)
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
    let launchSpeed: Float         // 投げたときの速さ(力いっぱい)
    let minSpeed: Float            // これより遅いと失速
    let maxSpeed: Float
    let ringBoost: Float           // リングで増える速さ
    let windSensitivity: Float     // 風に流されやすさ(軽い紙ほど大きい)

    // 画面表示用(0〜1)
    let statSpeed: Float
    let statGlide: Float
    let statTurn: Float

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

    static func spec(for kind: PlaneKind) -> PlaneSpec {
        switch kind {
        case .dart: return .dart
        case .glider: return .glider
        case .stunt: return .stunt
        }
    }

    /// 細い後退翼. 速く, まっすぐ伸びる. 曲がるのは苦手.
    static let dart = PlaneSpec(
        kind: .dart, displayName: "ダート", tagline: "スピード自慢. まっすぐ遠くへ", modelName: "PlaneDart",
        liftFactor: 0.040, liftSlope: 3.2, zeroLiftLift: 0.05, stallAngle: 0.24,
        parasiticDrag: 0.0011, inducedDrag: 0.0052, trimAngle: 0.085,
        pitchRange: 0.15, pitchResponse: 3.8, maxBank: 1.0, rollResponse: 3.2,
        yawAssist: 0.45, turnLiftAssist: 0.6,
        launchSpeed: 25, minSpeed: 8.5, maxSpeed: 34, ringBoost: 3.2, windSensitivity: 0.75,
        statSpeed: 1.0, statGlide: 0.55, statTurn: 0.45)

    /// 幅広の翼. ゆっくりだが長く浮いていられる. 上昇気流に乗りやすい.
    static let glider = PlaneSpec(
        kind: .glider, displayName: "グライダー", tagline: "ふわっと長く飛ぶ. 上昇気流が得意", modelName: "PlaneGlider",
        liftFactor: 0.052, liftSlope: 3.6, zeroLiftLift: 0.12, stallAngle: 0.27,
        parasiticDrag: 0.0016, inducedDrag: 0.0042, trimAngle: 0.1,
        pitchRange: 0.17, pitchResponse: 3.0, maxBank: 0.9, rollResponse: 2.2,
        yawAssist: 0.38, turnLiftAssist: 0.65,
        launchSpeed: 19, minSpeed: 6.5, maxSpeed: 28, ringBoost: 2.8, windSensitivity: 1.25,
        statSpeed: 0.45, statGlide: 1.0, statTurn: 0.6)

    /// 小さなデルタ翼と小翼. くるっとよく曲がる. ちょっと落ちやすい.
    static let stunt = PlaneSpec(
        kind: .stunt, displayName: "スタント", tagline: "くるっと曲がる. リングを全部ねらえ", modelName: "PlaneStunt",
        liftFactor: 0.047, liftSlope: 3.4, zeroLiftLift: 0.08, stallAngle: 0.3,
        parasiticDrag: 0.0018, inducedDrag: 0.0050, trimAngle: 0.1,
        pitchRange: 0.22, pitchResponse: 5.0, maxBank: 1.2, rollResponse: 4.5,
        yawAssist: 0.6, turnLiftAssist: 0.75,
        launchSpeed: 21, minSpeed: 7.0, maxSpeed: 30, ringBoost: 3.0, windSensitivity: 1.0,
        statSpeed: 0.65, statGlide: 0.6, statTurn: 1.0)
}
