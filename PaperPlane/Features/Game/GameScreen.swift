import SwiftUI

/// ゲーム画面: 3D の景色 + 数字の表示 + 操作 + ポーズ + 結果.
struct GameScreen: View {
    @Environment(AppModel.self) private var model
    let controller: FlightController

    /// 指を置いた場所(ここからのずれが操縦の量).
    @State private var touchOrigin: CGPoint?
    @State private var touchPoint: CGPoint?

    var body: some View {
        ZStack {
            GameView(controller: controller)
                .ignoresSafeArea()

            controlLayer

            if controller.loadState == .ready {
                HUDView(hud: controller.hud, course: controller.course)
                    .allowsHitTesting(false)
                if controller.phase == .aiming {
                    LaunchPrompt(controlMode: model.settings.controlMode)
                        .allowsHitTesting(false)
                }
                if let toast = controller.toast {
                    ToastView(toast: toast)
                        .id(toast.id)
                        .transition(.scale.combined(with: .opacity))
                        .allowsHitTesting(false)
                }
                pauseButton
            }

            if let stick = touchOrigin, let point = touchPoint, controller.phase == .flying,
               model.settings.controlMode == .drag {
                StickIndicator(origin: stick, point: point)
                    .allowsHitTesting(false)
            }

            loadingLayer

            if controller.isPaused {
                PauseMenu(controller: controller)
            }

            if let result = model.lastResult, controller.result != nil {
                ResultView(result: result)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: controller.toast)
        .animation(.easeInOut, value: controller.result != nil)
    }

    // MARK: - 操作

    /// 画面全体で指を受け取る. 投げる前は「上へはじく」, 飛んでいる間は「なぞる」.
    private var controlLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if touchOrigin == nil { touchOrigin = value.startLocation }
                        touchPoint = value.location
                        guard controller.phase == .flying else { return }
                        let dx = Float(value.location.x - value.startLocation.x) / 130
                        let dy = Float(value.location.y - value.startLocation.y) / 130
                        // dy は画面の下が正. FlightController で「上へなぞる = 機首上げ」に直す.
                        controller.dragStick = SIMD2(clamp(dx, -1, 1), clamp(dy, -1, 1))
                    }
                    .onEnded { value in
                        defer {
                            touchOrigin = nil
                            touchPoint = nil
                            controller.dragStick = .zero
                        }
                        guard controller.phase == .aiming, controller.loadState == .ready else { return }
                        // 上へはじいた速さで, 投げる強さを決める. 軽く触っただけでも投げられる.
                        let up = -value.velocity.height
                        let power = up > 200 ? Float(min(1, up / 2200)) : 0.7
                        controller.launch(power: power)
                    }
            )
    }

    private var pauseButton: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    controller.isPaused = true
                } label: {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Theme.paper))
                        .overlay(Circle().stroke(Theme.ink, lineWidth: 2.5))
                }
                .buttonStyle(.plain)
                .padding(.top, 20)
                .padding(.trailing, 24)
            }
            Spacer()
        }
    }

    @ViewBuilder private var loadingLayer: some View {
        switch controller.loadState {
        case .loading(let p):
            ZStack {
                SkyBackground(imageName: controller.course.imageName)
                VStack(spacing: 16) {
                    Text(controller.course.title).font(Theme.font(40))
                    Text(controller.course.subtitle).font(Theme.font(18, .bold)).opacity(0.7)
                    ProgressView(value: p)
                        .tint(Theme.coral)
                        .frame(width: 320)
                    Text("紙を折っています…").font(Theme.font(15, .bold)).opacity(0.6)
                }
                .foregroundStyle(Theme.ink)
                .paperPanel(padding: 30, corner: 26)
            }
            .transition(.opacity)
        case .failed(let message):
            ZStack {
                SkyBackground(imageName: controller.course.imageName)
                VStack(spacing: 14) {
                    Text("コースを読み込めませんでした").font(Theme.font(26))
                    Text(message).font(Theme.font(15, .bold)).multilineTextAlignment(.center)
                    Button("もどる") { model.leaveGame(to: .hangar) }
                        .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 20))
                }
                .foregroundStyle(Theme.ink)
                .paperPanel(padding: 30)
            }
        case .ready:
            EmptyView()
        }
    }
}

/// 指を置いた所と今の所を結ぶ, 操縦の目印.
struct StickIndicator: View {
    let origin: CGPoint
    let point: CGPoint

    var body: some View {
        let dx = point.x - origin.x, dy = point.y - origin.y
        let len = min(sqrt(dx * dx + dy * dy), 130)
        let angle = atan2(dy, dx)
        let knob = CGPoint(x: origin.x + cos(angle) * len, y: origin.y + sin(angle) * len)
        return ZStack {
            Circle().stroke(.white.opacity(0.55), lineWidth: 3).frame(width: 260, height: 260).position(origin)
            Circle().fill(.white.opacity(0.25)).frame(width: 30, height: 30).position(origin)
            Circle().fill(.white.opacity(0.8)).overlay(Circle().stroke(Theme.ink.opacity(0.5), lineWidth: 2))
                .frame(width: 54, height: 54).position(knob)
        }
    }
}

/// 投げる前の案内.
struct LaunchPrompt: View {
    let controlMode: GameSettings.ControlMode
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white)
                .shadow(radius: 4)
                .offset(y: bounce ? -40 : 10)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: bounce)
            VStack(spacing: 6) {
                Text("画面を上へはじいて, 投げよう!").font(Theme.font(26))
                Text(controlMode == .drag ? "飛んだら, 指でなぞって操縦(はなすと, まっすぐ)" : "飛んだら, iPad を傾けて操縦")
                    .font(Theme.font(16, .bold))
                    .opacity(0.75)
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 18)
            .padding(.bottom, 60)
        }
        .onAppear { bounce = true }
    }
}

/// 画面の中央に少しだけ出る言葉.
struct ToastView: View {
    let toast: FlightController.Toast

    var body: some View {
        VStack {
            Text(toast.text)
                .font(Theme.font(34))
                .foregroundStyle(.white)
                .padding(.horizontal, 26)
                .padding(.vertical, 10)
                .background(Capsule().fill(color))
                .overlay(Capsule().stroke(Theme.ink, lineWidth: 3))
                .shadow(radius: 6, y: 3)
                .padding(.top, 120)
            Spacer()
        }
    }

    private var color: Color {
        switch toast.style {
        case .gold: return Theme.gold
        case .blue: return Theme.sky
        case .warning: return Theme.coral
        case .info: return Theme.leaf
        }
    }
}

/// 一時停止.
struct PauseMenu: View {
    @Environment(AppModel.self) private var model
    let controller: FlightController

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("ひとやすみ").font(Theme.font(34)).foregroundStyle(Theme.ink)
                Button("つづける") { controller.isPaused = false }
                    .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 24))
                Button("さいしょから") {
                    controller.isPaused = false
                    model.retry()
                }
                .buttonStyle(PaperButtonStyle(color: Theme.gold, size: 20))
                Button("やめる") { model.leaveGame(to: .hangar) }
                    .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 20))
            }
            .paperPanel(padding: 30, corner: 26)
        }
    }
}
