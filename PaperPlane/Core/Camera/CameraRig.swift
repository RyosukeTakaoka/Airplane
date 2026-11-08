import Foundation

/// 追いかけカメラ. 紙飛行機の少し後ろ・少し上から, 先の景色が広く見えるように映す.
///
/// - 機体は画面の中央より少し下(注視点を機体より前・やや下に置く).
/// - 位置も向きも「目標へなめらかに近づく」だけにして, 急に動かない.
/// - 旋回では機体の傾きの一部だけカメラも傾ける(酔いにくく, 気持ちいい).
/// - 状態(投げる前・投げた直後・飛行中・着地後)ごとに距離や画角を変える.
struct CameraRig {
    enum Mode: Equatable {
        case aiming      // 投げる前: 手元に近く, 低い
        case launch      // 投げた直後: 少しずつ離れる
        case flight
        case landed      // 着地後: ゆっくり回り込む
    }

    struct Pose: Equatable {
        var position: Vec3
        var target: Vec3
        /// 画面の傾き(ラジアン. 正で右へ傾く).
        var roll: Float
        /// 縦の画角(ラジアン).
        var verticalFOV: Float
    }

    // 飛行中の基本の位置(`preview_course.py` と同じ値).
    static let back: Float = 3.5
    /// じゅうたんの上の高さ. 乗っている人(高さ 0.8 m)の頭が, 画面のまん中より少し下に来る高さ.
    static let height: Float = 1.5
    static let lookAhead: Float = 12
    static let lookDown: Float = 0.3

    private(set) var pose: Pose
    private var smoothedForward: Vec3
    private var smoothedRoll: Float = 0
    private var orbit: Float = 0
    private var shakeTime: Float = 0
    private let noise = SmoothNoise(seed: 77)
    var mode: Mode = .aiming

    init(plane: FlightState) {
        let f = plane.basis.forward.horizontal.normalized()
        smoothedForward = f
        let pos = plane.position - f * 2.2 + Vec3(0, 0.45, 0)
        pose = Pose(position: pos, target: plane.position + f * 10, roll: 0, verticalFOV: 0.78)
    }

    /// 1 コマぶん進める. speed01 は 0〜1(速いほど引いて画角を広げる).
    mutating func update(plane: FlightState, spec: PlaneSpec, dt: Float, shakeStrength: Float) {
        let flatForward = plane.basis.forward.horizontal.normalized(or: smoothedForward)
        // 向きはゆっくり追う(機体のこまかい揺れでカメラが振られないように).
        smoothedForward = mix(smoothedForward, flatForward, approach(mode == .flight ? 3.2 : 2.0, dt)).normalized()
        let speed01 = clamp((plane.speed - spec.minSpeed) / (spec.maxSpeed - spec.minSpeed), 0, 1)

        var desiredPos: Vec3
        var desiredTarget: Vec3
        var desiredFOV: Float
        var desiredRoll: Float
        var followRate: Float

        switch mode {
        case .aiming:
            desiredPos = plane.position - smoothedForward * 2.2 + Vec3(0, 0.45, 0)
            desiredTarget = plane.position + smoothedForward * 10 + Vec3(0, 0.2, 0)
            desiredFOV = 0.74
            desiredRoll = 0
            followRate = 6
        case .launch, .flight:
            // 機体の上下の向き(上昇・下降)は半分だけ反映する.
            let climb = clamp(plane.basis.forward.y, -0.6, 0.6) * 0.5
            let back = Self.back + speed01 * 1.1
            desiredPos = plane.position - smoothedForward * back + Vec3(0, Self.height - climb * back * 0.6, 0)
            desiredTarget = plane.position + smoothedForward * Self.lookAhead
                + Vec3(0, -Self.lookDown + climb * Self.lookAhead * 0.8, 0)
            desiredFOV = 0.80 + speed01 * 0.22
            desiredRoll = plane.bank * 0.32
            followRate = mode == .launch ? 3.5 : 7
        case .landed:
            orbit += dt * 0.25
            let side = Vec3(cos(orbit), 0, sin(orbit))
            desiredPos = plane.position + (side * 0.6 - smoothedForward * 0.8).normalized() * 5.5 + Vec3(0, 1.8, 0)
            desiredTarget = plane.position + Vec3(0, 0.2, 0)
            desiredFOV = 0.70
            desiredRoll = 0
            followRate = 1.6
        }

        let t = approach(followRate, dt)
        pose.position = mix(pose.position, desiredPos, t)
        pose.target = mix(pose.target, desiredTarget, approach(followRate * 1.4, dt))
        smoothedRoll = mix(smoothedRoll, desiredRoll, approach(3.0, dt))
        pose.roll = smoothedRoll
        pose.verticalFOV = mix(pose.verticalFOV, desiredFOV, approach(2.0, dt))

        // ごくわずかな揺れ(速さ・失速・風). 見ている人が酔わない大きさにとどめる.
        shakeTime += dt
        let amp = clamp(shakeStrength, 0, 1) * 0.045
        if amp > 0.0005 {
            let jitter = Vec3(noise.fractal(shakeTime * 7.1), noise.fractal(shakeTime * 6.3 + 30), 0) * amp
            pose.position += jitter
            pose.roll += noise.fractal(shakeTime * 5.7 + 60) * amp * 0.5
        }
    }

    /// 地面より下に潜らないようにする(崖のそばで).
    mutating func keepAbove(floor: Float, margin: Float = 0.6) {
        if pose.position.y < floor + margin { pose.position.y = floor + margin }
    }
}
