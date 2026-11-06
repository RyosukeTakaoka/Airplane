import SwiftUI

/// 機体とコースを選ぶ画面.
struct HangarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            SkyBackground(imageName: model.selectedCourse?.imageName ?? "Course_countryside")
                .blur(radius: 6)
            VStack(spacing: 16) {
                HStack {
                    BackButton { model.screen = .title }
                    Spacer()
                    AccountChip()
                }
                HStack(alignment: .top, spacing: 18) {
                    planes
                    courses
                }
                Button { model.startGame() } label: {
                    Label("とばす!", systemImage: "paperplane.fill")
                }
                .buttonStyle(PaperButtonStyle(color: Theme.coral, size: 28))
                .disabled(model.selectedCourse == nil)
            }
            .padding(24)
        }
    }

    private var planes: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabelTab(text: "紙飛行機をえらぶ")
            ForEach(PlaneKind.allCases) { kind in
                PlaneCard(spec: .spec(for: kind), selected: model.selectedPlane == kind)
                    .onTapGesture {
                        model.selectedPlane = kind
                        model.sound.play(.tap)
                    }
            }
        }
        .frame(maxWidth: 400)
    }

    private var courses: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabelTab(text: "コースをえらぶ")
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(model.courses) { course in
                        CourseCard(course: course, best: model.records.best(for: course.id)?.total,
                                   selected: model.selectedCourseID == course.id)
                            .onTapGesture {
                                model.selectedCourseID = course.id
                                model.sound.play(.tap)
                            }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct PlaneCard: View {
    let spec: PlaneSpec
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image("Plane_\(spec.kind.rawValue)")
                .resizable()
                .scaledToFill()
                .frame(width: 120, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.ink.opacity(0.4), lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 4) {
                Text(spec.displayName).font(Theme.font(22))
                Text(spec.tagline).font(Theme.font(12, .bold)).foregroundStyle(Theme.ink.opacity(0.7))
                StatBar(label: "はやさ", value: spec.statSpeed, color: Theme.coral)
                StatBar(label: "ながく飛ぶ", value: spec.statGlide, color: Theme.sky)
                StatBar(label: "まがる", value: spec.statTurn, color: Theme.leaf)
            }
            .foregroundStyle(Theme.ink)
        }
        .paperPanel(padding: 10, corner: 16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(selected ? Theme.coral : .clear, lineWidth: 5))
        .scaleEffect(selected ? 1.0 : 0.97)
        .animation(.spring(response: 0.3), value: selected)
    }
}

struct StatBar: View {
    let label: String
    let value: Float
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(Theme.font(11, .bold)).frame(width: 62, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.paperShade)
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(value))
                }
            }
            .frame(height: 8)
        }
    }
}

struct CourseCard: View {
    let course: CourseInfo
    let best: Int?
    let selected: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(course.imageName)
                .resizable()
                .scaledToFill()
                .frame(width: 190, height: 106)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(course.title).font(Theme.font(22))
                    Stars(count: course.difficulty)
                }
                Text(course.subtitle).font(Theme.font(13, .bold)).foregroundStyle(Theme.ink.opacity(0.7))
                Text("\(Int(course.length))m ・ リング \(course.ringCount) 個").font(Theme.font(13, .semibold))
                if let best {
                    Label("自己ベスト \(best) 点", systemImage: "crown.fill")
                        .font(Theme.font(13, .bold))
                        .foregroundStyle(Theme.coral)
                }
            }
            .foregroundStyle(Theme.ink)
            Spacer()
        }
        .paperPanel(padding: 10, corner: 16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(selected ? Theme.coral : .clear, lineWidth: 5))
    }
}
