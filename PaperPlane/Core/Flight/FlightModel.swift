import Foundation

/// 操縦の入力. どちらも -1〜1.
struct FlightInput: Equatable, Codable {
    /// 左右(正で右へ曲がる).
    var turn: Float = 0
    /// 上下(正で機首上げ).
    var pitch: Float = 0

    static let neutral = FlightInput()
}

/// 風を教えてくれるもの(コース). テストでは自由に作れるようにプロトコルにしておく.
protocol WindField {
    /// その場所・その時刻の風(m/s). 上昇気流も含む.
    func wind(at position: Vec3, time: Float) -> Vec3
    /// これより高く上がると揚力が弱まる高さ(上昇気流で無限に上がらないように).
    func ceiling(at position: Vec3) -> Float
    /// 真下の地面(水面)の高さ. 地面すれすれでふわっと浮く力に使う.
    func floorHeight(at position: Vec3) -> Float
    /// 横風(風の場所だけ). 機体をその向きへ流す.
    func crosswind(at position: Vec3, time: Float) -> Vec3
}

extension WindField {
    func floorHeight(at position: Vec3) -> Float { -.infinity }
    func crosswind(at position: Vec3, time: Float) -> Vec3 { .zero }
}

/// 無風(テスト用).
struct CalmAir: WindField {
    func wind(at position: Vec3, time: Float) -> Vec3 { .zero }
    func ceiling(at position: Vec3) -> Float { 10_000 }
}

/// 紙飛行機の今の状態.
struct FlightState: Equatable, Codable {
    var position: Vec3
    var velocity: Vec3
    /// 方位(0 で -Z, 正で右). 機首の上下(正で上). 傾き(正で右翼が下).
    var heading: Float
    var pitch: Float
    var bank: Float
    /// 迎え角(空気の流れと機首の角度).
    var angleOfAttack: Float = 0
    var airspeed: Float = 0
    var isStalled = false
    /// 今受けている風の強さ(カメラの揺れ・効果音に使う).
    var turbulence: Float = 0
    /// 上昇気流の中にいるか.
    var verticalWind: Float = 0

    var basis: Basis { Basis(heading: heading, pitch: pitch, bank: bank) }
    var speed: Float { velocity.length }

    static func launched(from position: Vec3, direction: Vec3, speed: Float, upAngle: Float = 0.07) -> FlightState {
        let flat = direction.horizontal.normalized()
        let heading = atan2(flat.x, -flat.z)
        let basis = Basis(heading: heading, pitch: upAngle, bank: 0)
        return FlightState(position: position, velocity: basis.forward * speed,
                           heading: heading, pitch: upAngle, bank: 0, airspeed: speed)
    }
}

/// アーケード向けの空力モデル.
///
/// 汎用の剛体物理には頼らず, 紙飛行機らしさに必要な力だけを計算する:
/// - 揚力: 空気の流れに垂直. 迎え角に比例し, 失速角を超えると急に弱まる.
/// - 抗力: 流れと反対. 形による抵抗 + 揚力を出すことによる抵抗.
/// - 重力: 実際より弱め(ゆったり飛ばすため).
/// - 風: 機体ではなく「空気」が動く. 機体から見た空気の速さで力が決まる.
/// - 機首は空気の流れの向きへ自然に向き直る(風見鶏の安定). 操縦はその
///   「落ち着く迎え角」をずらすことで行う.
///
/// 描画(RealityKit)とは切り離してあり, 同じ入力なら必ず同じ結果になる.
struct FlightModel {
    /// 重力加速度(本物の 62%. 紙飛行機をゆったり飛ばすための値).
    static let gravity: Float = 6.1
    /// 物理の 1 コマの長さ. 画面のコマとは別に, この間隔で細かく進める.
    static let fixedStep: Float = 1.0 / 120.0

    let spec: PlaneSpec
    let tuning: FlightTuning

    init(spec: PlaneSpec, tuning: FlightTuning = .standard) {
        self.spec = spec
        self.tuning = tuning
    }

    /// 地面すれすれの助けが効きはじめる高さ(m).
    static let cushionHeight: Float = 4.0

    func step(_ s: inout FlightState, input: FlightInput, wind field: WindField, time: Float, dt: Float) {
        let spec = self.spec
        let rawWind = field.wind(at: s.position, time: time)
        let wind = rawWind * spec.windSensitivity
        let air = s.velocity - wind
        let airspeed = max(air.length, 0.01)
        let flow = air / airspeed

        // 操縦の効き: 遅いほど効かない.
        let authority = clamp((airspeed - spec.minSpeed * 0.6) / (spec.minSpeed * 0.8), 0.25, 1)

        // --- 機首の上げ下げ: 「飛んでいく向き + 目標の迎え角」へ近づける ---
        let pathAngle = asin(clamp(flow.y, -1, 1))
        var pitchInput = clamp(input.pitch, -1, 1)
        let guardStrength = tuning.stallGuard
        if guardStrength > 0, pitchInput > 0 {
            // 失速の手前の助け: 遅くなるほど, 機首上げの効きを弱める.
            // (上へなぞりっぱなしでも, 速さを失いきる前に機首が上がらなくなる.)
            let speedRoom = smoothstep(spec.minSpeed * 1.15, spec.cruiseSpeed * 0.82, airspeed)
            pitchInput *= mix(1, speedRoom, guardStrength)
        }
        if guardStrength > 0 {
            // 速さの助け: 遅くなりすぎたら, 機首を少しだけ下げて速さを取り戻す
            // (上へなぞりっぱなしで, ゆっくり地面へ沈んでしまうのを防ぐ).
            let floorSpeed = spec.cruiseSpeed * 0.7
            if airspeed < floorSpeed {
                let k = clamp((floorSpeed - airspeed) / (spec.cruiseSpeed * 0.25), 0, 1)
                pitchInput = min(pitchInput, 1 - k) - k * 0.5 * guardStrength
            }
        }
        var targetAoA = spec.trimAngle + pitchInput * spec.pitchRange * authority
        if guardStrength > 0 {
            // 迎え角も失速角の少し手前までにおさえる.
            targetAoA = min(targetAoA, spec.stallAngle * (1 - 0.18 * guardStrength))
        }
        if s.isStalled {
            // 失速中は機首が下がる(操縦で上げようとしても上がりにくい).
            targetAoA = min(targetAoA, spec.trimAngle * 0.2) - 0.06
        }
        let targetPitch = clamp(pathAngle + targetAoA, -1.25, 1.25)
        s.pitch += (targetPitch - s.pitch) * approach(spec.pitchResponse, dt)

        // --- 傾き ---
        var bankLimit = spec.maxBank * tuning.bankScale * (s.isStalled ? 0.5 : 1)
        if guardStrength > 0 {
            // 遅いときは, 深く傾けすぎない(傾けすぎると速さを失って沈むため).
            let speedRoom = smoothstep(spec.minSpeed * 1.3, spec.cruiseSpeed * 0.95, airspeed)
            bankLimit *= mix(1, 0.5 + 0.5 * speedRoom, guardStrength)
        }
        let targetBank = clamp(input.turn, -1, 1) * bankLimit
        s.bank += (targetBank - s.bank) * approach(spec.rollResponse * tuning.rollScale * (0.5 + 0.5 * authority), dt)

        // --- 方位: 飛んでいく向きへ向き直る + 傾けた方へ機首を振る助け ---
        let flatFlow = flow.horizontal
        if flatFlow.lengthSquared > 1e-4 {
            let flowHeading = atan2(flatFlow.x, -flatFlow.z)
            s.heading += wrapAngle(flowHeading - s.heading) * approach(4.0, dt)
        }
        s.heading = wrapAngle(s.heading + sin(s.bank) * spec.yawAssist * tuning.yawScale * authority * dt)

        let basis = s.basis

        // --- 迎え角と揚力係数 ---
        let aoa = atan2(-air.dot(basis.up), air.dot(basis.forward))
        var cl = spec.zeroLiftLift + spec.liftSlope * aoa
        var stalled = false
        if aoa > spec.stallAngle {
            let peak = spec.zeroLiftLift + spec.liftSlope * spec.stallAngle
            cl = max(peak * (1 - (aoa - spec.stallAngle) * 2.8), peak * 0.35)
            stalled = true
        }
        if airspeed < spec.minSpeed { stalled = true }
        cl = clamp(cl, -0.6, 1.6)

        // 旋回中は, 傾いたぶん減る「上向きの揚力」を少し補う(アーケードらしい操作感).
        let bankCos = max(cos(s.bank), 0.35)
        let turnAssist = 1 + spec.turnLiftAssist * (1 / bankCos - 1)

        // 上がりすぎ防止: 天井より上では揚力が弱まる.
        let ceiling = field.ceiling(at: s.position)
        let ceilingFade = 1 - smoothstep(ceiling - 2, ceiling + 3, s.position.y) * 0.95

        let q = airspeed * airspeed
        let liftMagnitude = spec.liftFactor * q * cl * turnAssist * ceilingFade
        let liftDir = (basis.up - flow * basis.up.dot(flow)).normalized(or: .up)
        var dragMagnitude = (spec.parasiticDrag + spec.inducedDrag * cl * cl) * q
        if stalled { dragMagnitude += tuning.stallDrag * q }
        let maxSpeed = spec.maxSpeed * tuning.speedScale
        if airspeed > maxSpeed { dragMagnitude += (airspeed - maxSpeed) * 0.6 }

        var accel = liftDir * liftMagnitude - flow * dragMagnitude + Vec3(0, -Self.gravity, 0)
        // 天井より上: 上へ進んでいるぶんを, やさしく押しもどす(勢いで天井をつきぬけないように).
        let over = s.position.y - ceiling
        if over > 0, s.velocity.y > 0 { accel.y -= min(over * 3, 12) + s.velocity.y * 1.5 }

        // 曲がるときのグリップ: 傾けた方へ, 横に少し引っぱる(速くても曲がりきれるように. アーケードらしい操作感).
        let side = basis.right.horizontal.normalized(or: .right)
        // (速いときは, 同じ大きさの円で曲がれるように, 速さの倍率の 2 乗だけ強くする.)
        accel += side * (sin(s.bank) * Self.gravity * 0.6 * authority * tuning.speedScale * tuning.speedScale)

        // 左右だけの操作: いつも速く飛べるように, 前へ押しつづける(上下で速さを調整できないので).
        if tuning.autoAltitude {
            let want = maxSpeed * 0.93
            if airspeed < want { accel += basis.forward * min((want - airspeed) * 0.6, 5) }
        }

        // 魔法の押す力: 巡航より遅いときだけ, 前へ少し押す(やさしいほど強い).
        if tuning.magicThrust > 0 {
            let want = spec.cruiseSpeed * 0.92
            if airspeed < want {
                // とても遅いときは, 立て直せるように強めに押す.
                let rescue = 1 + 2 * smoothstep(spec.cruiseSpeed * 0.65, spec.minSpeed * 1.1, airspeed)
                accel += basis.forward * min((want - airspeed) * 0.3, tuning.magicThrust * rescue)
            }
        }

        // 横風: 風の向きの速さが風に追いつくまで, じわじわ流される(空気ごと動く感じ).
        let cross = field.crosswind(at: s.position, time: time).horizontal
        let crossSpeed = cross.length
        if crossSpeed > 0.1 {
            let dir = cross / crossSpeed
            // 押す強さは「風の速さ」まで(風に向かって飛んでも, 急ブレーキにはならない).
            let lag = clamp(crossSpeed - s.velocity.dot(dir), 0, crossSpeed)
            accel += dir * (lag * 0.45 * spec.windSensitivity)
        }

        // 地面すれすれでは, 空気のクッションでふわっと持ち上がる(下がっているときだけ).
        if tuning.groundCushion > 0, s.velocity.y < 1.0 {
            let h = s.position.y - field.floorHeight(at: s.position)
            if h < Self.cushionHeight, h > -1 {
                let k = 1 - clamp(h / Self.cushionHeight, 0, 1)
                accel.y += Self.gravity * 0.55 * k * k * tuning.groundCushion
            }
        }
        s.velocity += accel * dt
        s.position += s.velocity * dt

        // 失速からは, 十分速くなり迎え角も戻ったら抜ける.
        if s.isStalled {
            s.isStalled = !(airspeed > spec.minSpeed * tuning.recoverySpeedRatio && aoa < spec.stallAngle * 0.85)
        } else {
            s.isStalled = stalled
        }
        s.angleOfAttack = aoa
        s.airspeed = airspeed
        s.turbulence = rawWind.horizontal.length * 0.15 + abs(rawWind.y) * 0.08
        s.verticalWind = rawWind.y
    }

    /// リングを通ったときの加速. 機首の向きに足す.
    func applyBoost(_ s: inout FlightState, amount: Float) {
        s.velocity += s.basis.forward * amount
        let speed = s.velocity.length
        let cap = spec.maxSpeed * tuning.speedScale * 1.05
        if speed > cap { s.velocity *= cap / speed }
        s.isStalled = false
    }
}
