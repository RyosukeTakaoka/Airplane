import SwiftUI

/// フライトの結果.
struct ResultView: View {
    @Environment(AppModel.self) private var model
    let result: FlightResult

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Text(result.score.finished ? "ゴール!" : "着地!")
                        .font(Theme.font(40))
                        .foregroundStyle(result.score.finished ? Theme.coral : Theme.ink)
                    if model.lastResultIsBest {
                        Text("自己ベスト!")
                            .font(Theme.font(18))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.gold))
                            .rotationEffect(.degrees(-6))
                    }
                }
                Text("\(result.total)")
                    .font(Theme.font(72))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                Text("点").font(Theme.font(20)).foregroundStyle(Theme.ink).offset(y: -14)

                VStack(spacing: 6) {
                    row("飛距離", String(format: "%.1f m", result.score.distance), "+\(result.score.distancePoints)")
                    row("リング", "\(result.score.rings) 個(パーフェクト \(result.score.perfectRings))", "+\(result.score.ringPoints)")
                    row("れんぞく", "最大 \(result.score.bestCombo)", "+\(result.score.comboPoints)")
                    if result.score.finished {
                        row("ゴール", HUDView.time(result.score.flightTime), "+\(ScoreBreakdown.finishBonus + result.score.timeBonus)")
                    }
                }
                .frame(width: 420)

                submitStatus

                HStack(spacing: 12) {
                    Button { model.retry() } label: { Label("もう一度", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 22))
                    Button { model.leaveGame(to: .hangar) } label: { Label("えらびなおす", systemImage: "square.grid.2x2") }
                        .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 18))
                    Button {
                        model.rankingCourseID = result.courseID
                        model.leaveGame(to: .ranking)
                    } label: { Label("ランキング", systemImage: "trophy.fill") }
                        .buttonStyle(PaperButtonStyle(color: Theme.gold, size: 18))
                }
            }
            .paperPanel(padding: 28, corner: 28)
        }
    }

    private func row(_ label: String, _ detail: String, _ points: String) -> some View {
        HStack {
            Text(label).font(Theme.font(17)).frame(width: 90, alignment: .leading)
            Text(detail).font(Theme.font(16, .bold)).opacity(0.75)
            Spacer()
            Text(points).font(Theme.font(17)).monospacedDigit()
        }
        .foregroundStyle(Theme.ink)
    }

    @ViewBuilder private var submitStatus: some View {
        switch model.submitStatus {
        case .idle: EmptyView()
        case .sending:
            HStack(spacing: 8) { ProgressView(); Text("ランキングに送っています…") }
                .font(Theme.font(14, .bold)).foregroundStyle(Theme.ink)
        case .done(let text):
            Label(text, systemImage: "paperplane.circle")
                .font(Theme.font(14, .bold)).foregroundStyle(Theme.ink.opacity(0.8))
        }
    }
}
