import SwiftUI

/// ワールドをえらぶ画面: 旅の順に 12 のステージが並ぶ. クリアすると次が選べる.
/// 右がわで, じゅうたんの柄(宝石を集めると増える)をえらぶ.
struct WorldSelectView: View {
    @Environment(AppModel.self) private var model
    @State private var askTurnFeel = false

    private let columns = [GridItem(.adaptive(minimum: 230, maximum: 300), spacing: 14)]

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
                                              unlocked: model.progress.isUnlocked(course.id),
                                              stars: model.progress.stars[course.id] ?? [],
                                              gems: model.progress.gems[course.id]?.count ?? 0,
                                              cleared: model.progress.cleared.contains(course.id),
                                              selected: model.selectedCourseID == course.id)
                                        .onTapGesture {
                                            guard model.progress.isUnlocked(course.id) else { return }
                                            model.selectedCourseID = course.id
                                            model.sound.play(.tap)
                                        }
                                }
                            }
                            .padding(4)
                        }
                    }
                    side.frame(width: 300)
                }
            }
            .padding(24)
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
            if let c = model.selectedCourse {
                LabelTab(text: c.isVideo ? "さいごのステージ" : "えらんだワールド")
                VStack(alignment: .leading, spacing: 6) {
                    Text(c.title).font(Theme.font(26))
                    Text(c.subtitle).font(Theme.font(14, .bold)).opacity(0.7)
                    ForEach(Array(c.sectionTitles.enumerated()), id: \.offset) { i, t in
                        HStack(spacing: 6) {
                            Text("\(i + 1)").font(Theme.font(13)).frame(width: 20)
                            Text(t).font(Theme.font(14, .bold)).lineLimit(1)
                            Spacer()
                            Stars(count: (model.progress.stars[c.id] ?? []).indices.contains(i)
                                  ? model.progress.stars[c.id]![i] : 0)
                        }
                    }
                }
                .foregroundStyle(Theme.ink)
                .paperPanel(padding: 12, corner: 16)
            }
            LabelTab(text: "じゅうたんの柄")
            CarpetPicker()
            Spacer()
            Button { tryStart() } label: {
                Label("飛びたつ!", systemImage: "wind")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 26))
            .disabled(model.selectedCourse == nil)
        }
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
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Image(course.imageName)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 118)
                    .frame(maxWidth: .infinity)
                    .clipped()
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
                        .frame(maxWidth: .infinity, maxHeight: 118)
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
                Text(course.title).font(Theme.font(17)).lineLimit(1)
                Spacer()
                Stars(count: course.difficulty)
            }
            HStack(spacing: 10) {
                Label("\(stars.reduce(0, +))/\(course.sectionTitles.count * 3)", systemImage: "star.fill")
                    .foregroundStyle(Theme.gold)
                if course.gemCount > 0 {
                    Label("\(gems)/\(course.gemCount)", systemImage: "diamond.fill").foregroundStyle(Theme.sky)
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
        HStack(spacing: 8) {
            ForEach(CarpetPattern.allCases) { p in
                let open = available.contains(p)
                VStack(spacing: 4) {
                    ZStack {
                        Image("CarpetCard_\(p.rawValue)")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 54)
                            .opacity(open ? 1 : 0.35)
                        if !open { Image(systemName: "lock.fill").foregroundStyle(Theme.ink) }
                    }
                    Text(open ? p.label : "宝石 \(Int(p.requiredRatio * 100))%")
                        .font(Theme.font(11, .bold))
                }
                .padding(6)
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
