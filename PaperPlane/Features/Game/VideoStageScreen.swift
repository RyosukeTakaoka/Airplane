import RealityKit
import SwiftUI

/// ソアリンの映像のステージの画面.
struct VideoStageScreen: View {
    @Environment(AppModel.self) private var model
    let controller: VideoStageController
    @State private var touchOrigin: CGPoint?
    @State private var touchPoint: CGPoint?

    var body: some View {
        ZStack {
            VideoStageView(controller: controller).ignoresSafeArea()

            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if touchOrigin == nil { touchOrigin = v.startLocation }
                            touchPoint = v.location
                            let dx = Float(v.location.x - v.startLocation.x) / 120
                            let dy = Float(v.location.y - v.startLocation.y) / 120
                            controller.dragStick = SIMD2(clamp(dx, -1, 1), clamp(dy, -1, 1))
                        }
                        .onEnded { _ in
                            touchOrigin = nil
                            touchPoint = nil
                            controller.dragStick = .zero
                            if !controller.started { controller.start() }
                        }
                )

            if controller.loadState == .ready {
                if controller.hud.playable, controller.started, !controller.cleared {
                    VideoHUD(hud: controller.hud).allowsHitTesting(false)
                }
                if let b = controller.banner {
                    SectionBanner(title: b.title, hint: b.hint).allowsHitTesting(false)
                    if controller.hud.playable, controller.hud.need > 0 {
                        RingQuotaBanner(need: controller.hud.need).allowsHitTesting(false)
                    }
                }
                if !controller.started, !controller.isPaused {
                    VStack {
                        Spacer()
                        VStack(spacing: 6) {
                            Text("世界をめぐる空の旅").font(Theme.font(30))
                            Text("映像の中を飛ぼう! 左右に動かして, 飛んでくる輪をくぐってね(上下は自動)")
                                .font(Theme.font(16, .bold)).opacity(0.75)
                            Text("場面ごとに 決まった数の輪を くぐらないと やり直し!")
                                .font(Theme.font(24)).foregroundStyle(Theme.coral)
                            Text("タップしてスタート").font(Theme.font(20)).foregroundStyle(Theme.coral)
                            if !controller.hasVideo {
                                Text("映像のファイル(Soarin.mp4)が入っていないので, 空の色だけで遊びます")
                                    .font(Theme.font(12, .bold)).foregroundStyle(Theme.coral.opacity(0.8))
                            }
                        }
                        .foregroundStyle(Theme.ink)
                        .paperPanel(padding: 18)
                        .padding(.bottom, 60)
                    }
                    .allowsHitTesting(false)
                }
                VStack {
                    HStack {
                        Spacer()
                        Button { controller.pause() } label: {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(Theme.ink)
                                .frame(width: 52, height: 52)
                                .background(Circle().fill(Theme.paper))
                                .overlay(Circle().stroke(Theme.ink, lineWidth: 2.5))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 20).padding(.trailing, 24)
                    }
                    Spacer()
                }
            }

            if let stick = touchOrigin, let point = touchPoint, controller.started, !controller.isPaused {
                StickIndicator(origin: stick, point: point).allowsHitTesting(false)
            }

            if controller.failedSection != nil, !controller.isPaused {
                ZStack {
                    Color.black.opacity(0.3).ignoresSafeArea()
                    VStack(spacing: 14) {
                        Text("輪が 足りなかった…").font(Theme.font(34)).foregroundStyle(Theme.coral)
                        Text("この場面で \(controller.hud.need) 個 くぐろう(今は \(controller.hud.hits) 個)")
                            .font(Theme.font(16, .bold)).opacity(0.75)
                        Button { controller.retrySection() } label: { Label("この場面から", systemImage: "flag.fill") }
                            .buttonStyle(PaperButtonStyle(color: Theme.leaf, size: 26))
                    }
                    .foregroundStyle(Theme.ink)
                    .paperPanel(padding: 30, corner: 26)
                }
            }

            if controller.finished {
                EndingView(results: controller.results, score: controller.hud.score)
            }

            if controller.isPaused, controller.loadState == .ready {
                if let n = controller.countdown {
                    CountdownView(number: n)
                } else {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 14) {
                            Text("ひとやすみ").font(Theme.font(34))
                            Button { controller.resume() } label: { Label("つづける", systemImage: "play.fill") }
                                .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 26))
                            Button { model.restartStage() } label: { Label("最初から", systemImage: "arrow.counterclockwise") }
                                .buttonStyle(PaperButtonStyle(color: Theme.gold, size: 18))
                            Button { model.leaveGame(to: .worlds) } label: { Label("ワールドをえらぶ", systemImage: "map.fill") }
                                .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 18))
                        }
                        .foregroundStyle(Theme.ink)
                        .paperPanel(padding: 30, corner: 26)
                    }
                }
            }
        }
    }
}

struct VideoStageView: UIViewRepresentable {
    let controller: VideoStageController
    func makeUIView(context: Context) -> ARView { controller.makeView() }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

/// 映像のステージの数字: 場面の名前と, くぐった輪(あと何個でクリアか).
struct VideoHUD: View {
    let hud: VideoStageController.HUD

    var body: some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("\(hud.section + 1)/\(hud.sectionCount)")
                            .font(Theme.font(18)).foregroundStyle(.white)
                            .padding(.horizontal, 8).background(Capsule().fill(Theme.ink))
                        Text(hud.sectionTitle).font(Theme.font(18))
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "circle.circle.fill").foregroundStyle(Theme.gold)
                        Text("\(hud.hits) / \(hud.total)").font(Theme.font(26)).monospacedDigit()
                        Text(hud.hits >= hud.need ? "クリア!" : "あと \(hud.need - hud.hits) 個 くぐれ!")
                            .font(Theme.font(26))
                            .foregroundStyle(hud.hits >= hud.need ? Theme.leaf : Theme.coral)
                    }
                }
                .foregroundStyle(Theme.ink)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.paper.opacity(0.95)))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.ink, lineWidth: 2.5))
                Spacer()
                if let place = hud.place {
                    LocationTag(place: place).padding(.trailing, 88)
                }
            }
            Spacer()
            HStack {
                Spacer()
                NumberPanel(label: "点", value: "\(hud.score)")
            }
        }
        .padding(24)
    }
}

/// エンディング: 旅のおわり.
struct EndingView: View {
    @Environment(AppModel.self) private var model
    let results: [VideoStageSession.SectionResult]
    let score: Int

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("おかえりなさい!").font(Theme.font(48)).foregroundStyle(Theme.coral)
                Text("世界をめぐる 空の旅が おわりました").font(Theme.font(18, .bold)).opacity(0.75)
                HStack(spacing: 20) {
                    Label("\(model.progress.totalStars)", systemImage: "star.fill").foregroundStyle(Theme.gold)
                    Label("\(model.progress.totalGems) / \(model.totalGemsInGame)", systemImage: "diamond.fill")
                        .foregroundStyle(Theme.sky)
                    Label("\(score) 点", systemImage: "film").foregroundStyle(Theme.ink)
                }
                .font(Theme.font(24))
                Button { model.finishEnding() } label: { Label("タイトルへ", systemImage: "house.fill") }
                    .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 24))
            }
            .foregroundStyle(Theme.ink)
            .paperPanel(padding: 34, corner: 28)
        }
        .transition(.opacity)
    }
}


/// 場面の始まりに, 大きく出す「この場面では 輪を何個くぐるか」.
struct RingQuotaBanner: View {
    let need: Int

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 4) {
                Text("輪を \(need) 個 くぐれ!").font(Theme.font(46)).foregroundStyle(Theme.coral)
                Text("足りないと, この場面のはじめから やり直し").font(Theme.font(18, .bold)).foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 22).fill(Theme.paper.opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.ink, lineWidth: 3))
            .padding(.bottom, 120)
        }
    }
}
