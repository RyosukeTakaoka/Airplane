import SwiftUI

/// コースごとのランキング(SchoolMessage のみんなと競う).
struct RankingView: View {
    @Environment(AppModel.self) private var model
    @State private var courseID: String = ""
    @State private var state: LoadState = .loading

    enum LoadState: Equatable {
        case loading
        case loaded([LeaderboardService.Entry])
        case message(String)
    }

    var body: some View {
        ZStack {
            SkyBackground(imageName: "Course_\(courseID.isEmpty ? "countryside" : courseID)").blur(radius: 8)
            VStack(spacing: 14) {
                HStack {
                    BackButton { model.screen = .title }
                    Spacer()
                    Text("ランキング").font(Theme.font(34)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 20).padding(.vertical, 6)
                        .background(Capsule().fill(Theme.paper)).overlay(Capsule().stroke(Theme.ink, lineWidth: 2.5))
                    Spacer()
                    AccountChip()
                }
                coursePicker
                HStack(alignment: .top, spacing: 16) {
                    list
                    myBest.frame(width: 300)
                }
            }
            .padding(24)
        }
        .task(id: courseID) { await reload() }
        .onAppear {
            courseID = model.rankingCourseID ?? model.selectedCourseID
        }
    }

    private var coursePicker: some View {
        HStack(spacing: 8) {
            ForEach(model.courses.filter { !$0.isVideo }) { course in
                Button {
                    courseID = course.id
                } label: {
                    Text(course.title)
                        .font(Theme.font(17))
                        .foregroundStyle(courseID == course.id ? .white : Theme.ink)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(courseID == course.id ? Theme.coral : Theme.paper))
                        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                LabelTab(text: "みんなの記録(SchoolMessage)")
                Spacer()
                Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.ink)
            }
            switch state {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            case .message(let text):
                Text(text).font(Theme.font(17, .bold)).foregroundStyle(Theme.ink.opacity(0.8))
                    .frame(maxWidth: .infinity, minHeight: 200)
            case .loaded(let entries):
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(entries) { e in EntryRow(entry: e) }
                    }
                }
            }
        }
        .paperPanel(padding: 14)
        .frame(maxWidth: .infinity)
    }

    private var myBest: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabelTab(text: "この iPad の自己ベスト")
            if let best = model.records.best(for: courseID) {
                Text("\(best.total) 点").font(Theme.font(36)).monospacedDigit()
                Text(String(format: "飛距離 %.1fm ・ リング %ld 個", best.score.distance, best.score.rings))
                    .font(Theme.font(14, .bold)).opacity(0.75)
                Text(PlaneSpec.spec(for: best.plane).displayName + " で").font(Theme.font(14, .bold)).opacity(0.75)
            } else {
                Text("まだ飛んでいません").font(Theme.font(17, .bold)).opacity(0.7)
            }
            if model.account.profile == nil {
                Text("SchoolMessage に登録している iPad なら, 名前つきでランキングに載ります.")
                    .font(Theme.font(13, .bold)).opacity(0.7)
                    .padding(.top, 6)
            }
        }
        .foregroundStyle(Theme.ink)
        .paperPanel(padding: 14)
    }

    private func reload() async {
        guard let course = model.courses.first(where: { $0.id == courseID }) else { return }
        state = .loading
        switch await model.leaderboard.top(course: course, me: model.account.userRecordName) {
        case .success(let entries): state = .loaded(entries)
        case .failure(let error): state = .message(error.message)
        }
    }
}

struct EntryRow: View {
    let entry: LeaderboardService.Entry

    var body: some View {
        HStack(spacing: 12) {
            Text("\(entry.rank)")
                .font(Theme.font(entry.rank <= 3 ? 26 : 20))
                .foregroundStyle(entry.rank <= 3 ? medal : Theme.ink)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.displayName).font(Theme.font(19))
                if !entry.handle.isEmpty {
                    Text("@\(entry.handle)").font(Theme.font(12, .bold)).opacity(0.55)
                }
            }
            Spacer()
            if let plane = entry.plane {
                Text(PlaneSpec.spec(for: plane).displayName).font(Theme.font(13, .bold)).opacity(0.6)
            }
            Text(String(format: "%.0fm", entry.distance)).font(Theme.font(15, .bold)).opacity(0.7).frame(width: 70)
            Text("\(entry.score)").font(Theme.font(22)).monospacedDigit().frame(width: 90, alignment: .trailing)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(entry.isMe ? Theme.gold.opacity(0.35) : .clear))
    }

    private var medal: Color {
        switch entry.rank {
        case 1: return Theme.gold
        case 2: return Color(white: 0.6)
        default: return Color(red: 0.75, green: 0.5, blue: 0.3)
        }
    }
}
