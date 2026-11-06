import CoreMotion
import Foundation
import UIKit

/// iPad を傾けて操縦する(設定で「iPad を傾ける」を選んだとき).
///
/// 投げる瞬間の持ち方を「まっすぐ」として覚え, そこからの傾きを操縦にする.
/// 画面は横向き専用なので, 横向きの左右どちらかで軸の向きを変える.
@MainActor
final class MotionInput {
    private let manager = CMMotionManager()
    private var reference: (roll: Double, pitch: Double)?
    private(set) var isAvailable: Bool

    init() {
        isAvailable = manager.isDeviceMotionAvailable
        manager.deviceMotionUpdateInterval = 1.0 / 60.0
    }

    func start() {
        guard isAvailable, !manager.isDeviceMotionActive else { return }
        manager.startDeviceMotionUpdates()
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        reference = nil
    }

    /// 今の持ち方を「まっすぐ」とする.
    func calibrate() {
        reference = currentAngles()
    }

    /// 操縦の入力(-1〜1). 傾き約 25° で最大.
    func input(sensitivity: Float) -> FlightInput {
        guard let now = currentAngles() else { return .neutral }
        if reference == nil { reference = now }
        let ref = reference ?? now
        let maxAngle = 25.0 * .pi / 180
        let turn = Float((now.roll - ref.roll) / maxAngle) * sensitivity
        let pitch = Float((now.pitch - ref.pitch) / maxAngle) * sensitivity
        return FlightInput(turn: clamp(turn, -1, 1), pitch: clamp(pitch, -1, 1))
    }

    /// 重力の向きから, 横向きの画面での「左右の傾き」と「手前・奥の傾き」を出す.
    private func currentAngles() -> (roll: Double, pitch: Double)? {
        guard let g = manager.deviceMotion?.gravity else { return nil }
        let orientation = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation ?? .landscapeRight
        // 横向き: 画面の横方向 = 本体の y 軸. landscapeLeft と Right で向きが逆.
        let sign: Double = orientation == .landscapeLeft ? -1 : 1
        let roll = atan2(g.y * sign, -g.z)       // 左右に傾ける(ハンドル)
        let pitch = atan2(-g.x * sign, -g.z)     // 手前に倒すと機首上げ
        return (roll, pitch)
    }
}
