import SwiftUI

/// タイトル画面.
struct TitleView: View {
    @Environment(AppModel.self) private var model
    @State private var drift = false

    var body: some View {
        ZStack {
            SkyBackground(imageName: "Course_countryside")
            // じゅうたんが, ゆっくり空を横切る.
            Image("CarpetCard_\(model.progress.pattern.rawValue)")
                .resizable()
                .scaledToFit()
                .frame(width: 170)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 5)
                .rotationEffect(.degrees(drift ? -8 : 6))
                .offset(x: drift ? 470 : -470, y: drift ? -250 : -170)
                .animation(.easeInOut(duration: 10).repeatForever(autoreverses: true), value: drift)

            VStack(spacing: 26) {
                VStack(spacing: 6) {
                    Text("石油王の旅")
                        .font(Theme.font(58))
                    Text("魔法のじゅうたんで 世界をめぐる")
                        .font(Theme.font(32))
                        .foregroundStyle(Theme.coral)
                    Text("11 の空と, さいごはソアリンの世界へ")
                        .font(Theme.font(17, .bold))
                        .foregroundStyle(Theme.ink.opacity(0.7))
                }
                .foregroundStyle(Theme.ink)
                .paperPanel(padding: 28, corner: 28)
                .rotationEffect(.degrees(-1.5))

                VStack(spacing: 14) {
                    if model.hasSuspended {
                        Button { model.continueSuspended() } label: {
                            Label("つづきから", systemImage: "play.fill")
                        }
                        .buttonStyle(PaperButtonStyle(color: Theme.leaf, size: 30))
                    }
                    Button { model.screen = .worlds } label: {
                        Label(model.progress.cleared.isEmpty ? "旅に出る" : "ワールドをえらぶ", systemImage: "map.fill")
                    }
                    .buttonStyle(PaperButtonStyle(color: Theme.coral, size: model.hasSuspended ? 24 : 30))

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
                HStack(spacing: 18) {
                    Label("\(model.progress.totalStars)", systemImage: "star.fill").foregroundStyle(Theme.gold)
                    Label("\(model.progress.totalGems) / \(model.totalGemsInGame)", systemImage: "diamond.fill")
                        .foregroundStyle(Theme.sky)
                }
                .font(Theme.font(18))
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(Capsule().fill(Theme.paper.opacity(0.95)))
                .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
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
