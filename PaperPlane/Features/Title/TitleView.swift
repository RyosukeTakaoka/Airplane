import SwiftUI

/// タイトル画面.
struct TitleView: View {
    @Environment(AppModel.self) private var model
    @State private var drift = false

    var body: some View {
        ZStack {
            SkyBackground(imageName: "Course_countryside")
            // 紙飛行機がゆっくり横切る.
            Image(systemName: "paperplane.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 3)
                .rotationEffect(.degrees(-18))
                .offset(x: drift ? 520 : -520, y: drift ? -230 : -150)
                .animation(.easeInOut(duration: 9).repeatForever(autoreverses: true), value: drift)

            VStack(spacing: 28) {
                VStack(spacing: 6) {
                    Text("かみひこうき")
                        .font(Theme.font(64))
                    Text("チャレンジ")
                        .font(Theme.font(40))
                        .foregroundStyle(Theme.coral)
                    Text("休み時間に, ひと飛び.")
                        .font(Theme.font(18, .bold))
                        .foregroundStyle(Theme.ink.opacity(0.7))
                }
                .foregroundStyle(Theme.ink)
                .paperPanel(padding: 28, corner: 28)
                .rotationEffect(.degrees(-1.5))

                VStack(spacing: 14) {
                    Button { model.screen = .hangar } label: {
                        Label("あそぶ", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 30))

                    HStack(spacing: 14) {
                        Button { model.rankingCourseID = nil; model.screen = .ranking } label: {
                            Label("ランキング", systemImage: "trophy.fill")
                        }
                        .buttonStyle(PaperButtonStyle(color: Theme.gold, size: 20))
                        Button { model.screen = .settings } label: {
                            Label("せってい", systemImage: "gearshape.fill")
                        }
                        .buttonStyle(PaperButtonStyle(color: Theme.sky, size: 20))
                    }
                }
            }

            VStack {
                Spacer()
                AccountChip()
                    .padding(.bottom, 24)
            }
        }
        .onAppear { drift = true }
    }
}

/// SchoolMessage の連携状態(だれとしてログインしているか).
struct AccountChip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            avatar
            Text(model.account.statusText)
                .font(Theme.font(15, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            Button {
                Task { await model.account.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.ink.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Theme.paper.opacity(0.95)))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
    }

    @ViewBuilder private var avatar: some View {
        if let image = model.account.profile?.avatar {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 30, height: 30).clipShape(Circle())
        } else {
            Image(systemName: model.account.profile == nil ? "person.crop.circle.badge.questionmark" : "person.crop.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(model.account.profile == nil ? Theme.ink.opacity(0.5) : Theme.sky)
        }
    }
}
