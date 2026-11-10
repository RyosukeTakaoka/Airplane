import SwiftUI

/// ゲーム画面: 3D の景色 + 数字の表示 + 操作 + 一時停止 + 失敗のパネル.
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
                if controller.hud.splash > 0.01 {
                    WaterSplashOverlay(amount: controller.hud.splash).allowsHitTesting(false)
                }
                HUDView(hud: controller.hud, course: controller.course)
                    .allowsHitTesting(false)
                if controller.phase == .aiming, !controller.isPaused {
                    LaunchPrompt(controlMode: model.settings.controlMode)
                        .allowsHitTesting(false)
                }
                if let banner = controller.banner, controller.phase == .flying {
                    SectionBanner(title: banner.title, hint: banner.hint)
                        .transition(.move(edge: .top).combined(with: .opacity))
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
               model.settings.controlMode == .drag, !controller.isPaused {
                StickIndicator(origin: stick, point: point)
                    .allowsHitTesting(false)
            }

            if controller.showsFailurePanel, case .failed(let reason) = controller.phase, !controller.isPaused {
                FailurePanel(reason: reason, controller: controller)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }

            loadingLayer

            if controller.isPaused, controller.loadState == .ready {
                if let n = controller.countdown {
                    CountdownView(number: n)
                } else {
                    PauseMenu(controller: controller)
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: controller.toast)
        .animation(.easeInOut(duration: 0.3), value: controller.showsFailurePanel)
        .animation(.easeInOut(duration: 0.35), value: controller.banner?.title)
    }

    // MARK: - 操作

    /// 画面全体で指を受け取る. スタート前は「タップ(上へはじく)」, 飛んでいる間は「なぞる」.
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
                        // 上へはじいた速さで, 走り出す強さを決める. 軽く触っただけでも走り出す.
                        let up = -value.velocity.height
                        let power = up > 200 ? Float(min(1, up / 2200)) : 0.8
                        controller.launch(power: power)
                    }
            )
    }

    private var pauseButton: some View {
        VStack {
            HStack {
                Spacer()
                Button {
                    controller.pause()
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
                    Text("じゅうたんを広げています…").font(Theme.font(15, .bold)).opacity(0.6)
                }
                .foregroundStyle(Theme.ink)
                .paperPanel(padding: 30, corner: 26)
            }
            .transition(.opacity)
        case .failed(let message):
            ZStack {
                SkyBackground(imageName: controller.course.imageName)
                VStack(spacing: 14) {
                    Text("ワールドを読み込めませんでした").font(Theme.font(26))
                    Text(message).font(Theme.font(15, .bold)).multilineTextAlignment(.center)
                    Button("もどる") { model.leaveGame(to: .worlds) }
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

/// 指を置いた所からの, 左右のずれの目印. 操作は左右だけなので, 横の帯の上をつまみが動く.
struct StickIndicator: View {
    let origin: CGPoint
    let point: CGPoint

    var body: some View {
        let dx = max(-130, min(130, point.x - origin.x))
        return ZStack {
            Capsule().stroke(.white.opacity(0.55), lineWidth: 3).frame(width: 290, height: 46).position(origin)
            Circle().fill(.white.opacity(0.25)).frame(width: 14, height: 14).position(origin)
            Circle().fill(.white.opacity(0.8)).overlay(Circle().stroke(Theme.ink.opacity(0.5), lineWidth: 2))
                .frame(width: 40, height: 40).position(x: origin.x + dx, y: origin.y)
        }
    }
}

/// スタート前の案内.
struct LaunchPrompt: View {
    let controlMode: GameSettings.ControlMode
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "hand.tap.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white)
                .shadow(radius: 4)
                .offset(y: bounce ? -14 : 6)
                .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: bounce)
            VStack(spacing: 6) {
                Text("タップして, 飛びたとう!").font(Theme.font(26))
                Text(controlMode == .drag ? "飛んだら, 指を左右になぞって操縦(はなすと, まっすぐ)" : "飛んだら, iPad を左右に傾けて操縦")
                    .font(Theme.font(16, .bold))
                    .opacity(0.75)
                Text("光るゲートをくぐって進もう. 宝石も集めてね")
                    .font(Theme.font(14, .bold))
                    .opacity(0.6)
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 18)
            .padding(.bottom, 60)
        }
        .onAppear { bounce = true }
    }
}

/// 区間の始まりの案内(上に出る).
struct SectionBanner: View {
    let title: String
    let hint: String?

    var body: some View {
        VStack {
            VStack(spacing: 4) {
                Text(title).font(Theme.font(26))
                if let hint { Text(hint).font(Theme.font(15, .bold)).opacity(0.75) }
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 14, corner: 18)
            .padding(.top, 96)
            Spacer()
        }
    }
}

/// 画面の中央に少しだけ出る言葉.
struct ToastView: View {
    let toast: FlightController.Toast

    var body: some View {
        VStack {
            VStack(spacing: 4) {
                Text(toast.text)
                    .font(Theme.font(34))
                    .foregroundStyle(.white)
                if let stars = toast.stars {
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            Image(systemName: i < stars ? "star.fill" : "star")
                                .font(.system(size: 26, weight: .black))
                                .foregroundStyle(i < stars ? Theme.gold : .white.opacity(0.6))
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 10)
            .background(Capsule().fill(color))
            .overlay(Capsule().stroke(Theme.ink, lineWidth: 3))
            .shadow(radius: 6, y: 3)
            .padding(.top, 190)
            Spacer()
        }
    }

    private var color: Color {
        switch toast.style {
        case .gold: return Theme.gold
        case .blue: return Theme.sky
        case .warning: return Theme.coral
        case .info: return Theme.leaf
        case .green: return Color(red: 0.2, green: 0.72, blue: 0.6)
        case .boss: return Color(red: 0.55, green: 0.18, blue: 0.62)
        }
    }
}

/// 失敗したとき: 何があったか + 「チェックポイントからやり直す」.
struct FailurePanel: View {
    @Environment(AppModel.self) private var model
    let reason: GameSession.EndReason
    let controller: FlightController

    var body: some View {
        ZStack {
            // パネルの外のどこをタップしても, すぐチェックポイントから(何度も挑戦しやすいように).
            Color.black.opacity(0.25).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { controller.retryFromCheckpoint() }
            VStack(spacing: 14) {
                Text(reason.message).font(Theme.font(36)).foregroundStyle(Theme.coral)
                Text(reason.tip).font(Theme.font(16, .bold)).opacity(0.75)
                if controller.hud.misses > 0 {
                    Text("ミス \(controller.hud.misses) 回目(-\(ScoreBreakdown.pointsPerMiss) 点)")
                        .font(Theme.font(15, .bold)).foregroundStyle(Theme.coral.opacity(0.9))
                }
                Button { controller.retryFromCheckpoint() } label: {
                    Label("チェックポイントから", systemImage: "flag.fill")
                }
                .buttonStyle(PaperButtonStyle(color: Theme.leaf, size: 26))
                Button("ひとやすみ") { controller.pause() }
                    .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 18))
                Text("画面のどこかをタップしても やり直せます").font(Theme.font(12, .bold)).opacity(0.6)
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 30, corner: 26)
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
            VStack(spacing: 14) {
                Text("ひとやすみ").font(Theme.font(34)).foregroundStyle(Theme.ink)
                Text(controller.course.title + "  " + "\(controller.hud.section + 1)/\(controller.hud.sectionCount)  "
                     + controller.hud.sectionTitle)
                    .font(Theme.font(15, .bold)).foregroundStyle(Theme.ink.opacity(0.7))
                Button { controller.resume() } label: { Label("つづける", systemImage: "play.fill") }
                    .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 26))
                if case .failed = controller.phase {
                    Button { controller.retryFromCheckpoint() } label: { Label("チェックポイントから", systemImage: "flag.fill") }
                        .buttonStyle(PaperButtonStyle(color: Theme.leaf, size: 20))
                }
                Button { model.restartStage() } label: { Label("ワールドの最初から", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(PaperButtonStyle(color: Theme.gold, size: 18))
                Button { model.leaveGame(to: .worlds) } label: { Label("ワールドをえらぶ", systemImage: "map.fill") }
                    .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 18))
                Text("このまま アプリを閉じても, 次に開くと ここから続けられます")
                    .font(Theme.font(12, .bold)).foregroundStyle(Theme.ink.opacity(0.6))
            }
            .paperPanel(padding: 30, corner: 26)
        }
    }
}

/// 3・2・1.
struct CountdownView: View {
    let number: Int

    var body: some View {
        ZStack {
            Color.black.opacity(0.15).ignoresSafeArea()
            Text("\(number)")
                .font(Theme.font(140))
                .foregroundStyle(.white)
                .shadow(color: Theme.ink.opacity(0.6), radius: 0, x: 4, y: 4)
                .id(number)
                .transition(.scale(scale: 1.6).combined(with: .opacity))
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: number)
        .allowsHitTesting(true)
    }
}


/// 滝の水しぶき: 画面のまわりから白い水が流れ, まん中もかすむ(滝に入ると前が見えにくい).
struct WaterSplashOverlay: View {
    let amount: Float

    var body: some View {
        let a = Double(amount)
        ZStack {
            Color(red: 0.86, green: 0.93, blue: 1.0).opacity(0.55 * a)
            RadialGradient(colors: [.white.opacity(0.35 * a), .white.opacity(0.95 * a)],
                           center: .center, startRadius: 80, endRadius: 700)
            // 水のすじ(上から流れ落ちる白い線).
            GeometryReader { geo in
                ForEach(0..<14, id: \.self) { i in
                    let x = geo.size.width * CGFloat((Double(i) * 0.137).truncatingRemainder(dividingBy: 1.0))
                    Capsule()
                        .fill(Color.white.opacity(0.7 * a))
                        .frame(width: 6 + CGFloat(i % 3) * 4, height: geo.size.height * 0.6)
                        .position(x: x, y: geo.size.height * (0.3 + 0.05 * Double(i % 4)))
                }
            }
        }
        .ignoresSafeArea()
    }
}
