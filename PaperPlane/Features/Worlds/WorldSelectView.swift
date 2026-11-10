import SwiftUI

/// ワールドをえらぶ画面: 旅の順に 12 のステージが並ぶ. クリアすると次が選べる.
/// 右がわで, じゅうたんの柄(宝石を集めると増える)をえらぶ.
struct WorldSelectView: View {
    @Environment(AppModel.self) private var model
    @State private var askTurnFeel = false

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 12)]

    var body: some View {
        ZStack {
            SkyBackground(imageName: model.selectedCourse?.imageName ?? "Course_countryside")
                .blur(radius: 6)
            VStack(spacing: 14) {
                HStack {
                    BackButton { model.screen = .title }
                    Spacer()
                    HStack(spacing: 14) {
                        Label("\(model.progress.totalStars)", systemImage: "star.fill").foregroundStyle(Theme.gold)
                        Label("\(model.progress.totalGems) / \(model.totalGemsInGame)", systemImage: "diamond.fill")
                            .foregroundStyle(Theme.sky)
                    }
                    .font(Theme.font(18))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(Theme.paper))
                    .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        LabelTab(text: "ワールドをえらぶ")
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(Array(model.courses.enumerated()), id: \.element.id) { i, course in
                                    WorldCard(number: i + 1, course: course,
                                              unlocked: model.isUnlocked(course.id),
                                              stars: model.progress.stars[course.id] ?? [],
                                              gems: model.progress.gems[course.id]?.count ?? 0,
                                              cleared: model.progress.cleared.contains(course.id),
                                              best: model.progress.bestScore[course.id],
                                              selected: model.selectedCourseID == course.id)
                                        .onTapGesture {
                                            guard model.isUnlocked(course.id) else { return }
                                            model.selectedCourseID = course.id
                                            model.sound.play(.tap)
                                        }
                                }
                            }
                            .padding(4)
                        }
                    }
                    side.frame(width: 290)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .sheet(isPresented: $askTurnFeel) {
            TurnFeelSheet { feel in
                model.settings.turnFeel = feel
                model.settings.hasChosenTurnFeel = true
                askTurnFeel = false
                start()
            }
        }
    }

    private var side: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 上の情報は, 高さが足りないときはスクロールする(ボタンはいつも下に見える).
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let c = model.selectedCourse {
                        LabelTab(text: c.isVideo ? "さいごのステージ" : "えらんだワールド")
                        VStack(alignment: .leading, spacing: 6) {
                            Text(c.title).font(Theme.font(24)).lineLimit(1).minimumScaleFactor(0.7)
                            Text(c.subtitle).font(Theme.font(13, .bold)).opacity(0.7)
                            ForEach(Array(c.sectionTitles.enumerated()), id: \.offset) { i, t in
                                HStack(spacing: 6) {
                                    Text("\(i + 1)").font(Theme.font(13)).frame(width: 18)
                                    Text(t).font(Theme.font(13, .bold)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Stars(count: sectionStars(c.id, i))
                                }
                            }
                        }
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .paperPanel(padding: 12, corner: 16)
                        if !c.isVideo {
                            Text("★ = クリア・輪を 8 割・ノーミス(区間ごと). ミスは 1 回 -\(ScoreBreakdown.pointsPerMiss) 点")
                                .font(Theme.font(11, .bold)).foregroundStyle(Theme.ink.opacity(0.75))
                                .padding(.horizontal, 4)
                        }
                    }
                    LabelTab(text: "じゅうたんの柄")
                    CarpetPicker()
                }
                .padding(4)
            }
            Button { tryStart() } label: {
                Label("飛びたつ!", systemImage: "wind")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 24))
            .disabled(model.selectedCourse == nil)
        }
    }

    private func sectionStars(_ id: String, _ i: Int) -> Int {
        let list = model.progress.stars[id] ?? []
        return list.indices.contains(i) ? list[i] : 0
    }

    private func tryStart() {
        if !model.settings.hasChosenTurnFeel, model.selectedCourse?.isVideo == false {
            askTurnFeel = true
        } else {
            start()
        }
    }

    private func start() {
        model.startFresh(model.selectedCourseID)
    }
}

/// ワールド 1 つのカード.
struct WorldCard: View {
    let number: Int
    let course: CourseInfo
    let unlocked: Bool
    let stars: [Int]
    let gems: Int
    let cleared: Bool
    let best: Int?
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(height: 110)
                    .frame(maxWidth: .infinity)
                    .overlay(Image(course.imageName).resizable().scaledToFill())
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .saturation(unlocked ? 1 : 0)
                    .opacity(unlocked ? 1 : 0.55)
                Text("\(number)")
                    .font(Theme.font(18))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(course.isVideo ? Theme.coral : Theme.ink))
                    .padding(6)
                if !unlocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: 110)
                }
                if cleared {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.leaf, .white)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(6)
                }
            }
            HStack {
                Text(course.title).font(Theme.font(16)).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                // むずかしさ(★はクリアの記録に使うので, ここは炎の数).
                DifficultyFlames(count: course.difficulty)
            }
            HStack(spacing: 10) {
                Label("\(stars.reduce(0, +))/\(course.sectionTitles.count * 3)", systemImage: "star.fill")
                    .foregroundStyle(Theme.gold)
                if course.gemCount > 0 {
                    Label("\(gems)/\(course.gemCount)", systemImage: "diamond.fill").foregroundStyle(Theme.sky)
                }
                if let best {
                    Spacer(minLength: 2)
                    Text("最高 \(best)").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .font(Theme.font(13))
        }
        .foregroundStyle(Theme.ink)
        .paperPanel(padding: 8, corner: 16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(selected ? Theme.coral : .clear, lineWidth: 5))
        .scaleEffect(selected ? 1.0 : 0.97)
        .animation(.spring(response: 0.3), value: selected)
    }
}

/// じゅうたんの柄をえらぶ. 宝石を集めると, 柄が増える.
struct CarpetPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let available = model.progress.availablePatterns(totalGemsInGame: model.totalGemsInGame)
        HStack(spacing: 6) {
            ForEach(CarpetPattern.allCases) { p in
                let open = available.contains(p)
                VStack(spacing: 4) {
                    ZStack {
                        Image("CarpetCard_\(p.rawValue)")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 40)
                            .opacity(open ? 1 : 0.35)
                        if !open { Image(systemName: "lock.fill").foregroundStyle(Theme.ink) }
                    }
                    Text(open ? p.label : "宝石 \(Int(p.requiredRatio * 100))%")
                        .font(Theme.font(11, .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .padding(.horizontal, 2)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.paper))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(model.progress.pattern == p ? Theme.coral : Theme.ink.opacity(0.3), lineWidth: model.progress.pattern == p ? 4 : 1.5))
                .onTapGesture {
                    guard open else { return }
                    model.choosePattern(p)
                    model.sound.play(.tap)
                }
            }
        }
        .foregroundStyle(Theme.ink)
    }
}

/// はじめて飛ぶ前に, 曲がる強さをえらんでもらう(あとで「せってい」で変えられる).
struct TurnFeelSheet: View {
    let choose: (TurnFeel) -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text("曲がる強さを えらんでね").font(Theme.font(30))
            Text("あとで「せってい」から いつでも変えられます").font(Theme.font(15, .bold)).opacity(0.7)
            HStack(spacing: 14) {
                ForEach(TurnFeel.allCases) { f in
                    Button { choose(f) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: f == .gentle ? "tortoise.fill" : f == .normal ? "wind" : "hare.fill")
                                .font(.system(size: 36))
                            Text(f.label).font(Theme.font(22))
                            Text(f == .gentle ? "ゆっくり大きく曲がる" : f == .normal ? "まずはこれ" : "くるっと鋭く曲がる")
                                .font(Theme.font(12, .bold)).opacity(0.75)
                        }
                        .frame(width: 170, height: 150)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.ink)
                    .paperPanel(padding: 8, corner: 18)
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(30)
        .presentationDetents([.medium])
    }
}

/// ワールドのむずかしさ(炎の数. 1〜3).
struct DifficultyFlames: View {
    let count: Int
    var max: Int = 3

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<max, id: \.self) { i in
                Image(systemName: "flame.fill")
                    .foregroundStyle(i < count ? Theme.coral : Theme.ink.opacity(0.2))
            }
        }
        .font(.system(size: 12, weight: .bold))
        .accessibilityLabel("むずかしさ \(count)")
    }
}
