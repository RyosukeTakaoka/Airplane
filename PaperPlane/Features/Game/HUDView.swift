import SwiftUI

/// 飛んでいる間の数字:
/// 左上 = 区間(何番目・名前・どこまで進んだか), 右上 = リングと宝石,
/// 右下 = 点とミスの回数. 下のまん中 = 強風・ボスのゲートの知らせ.
/// (速さ・高さ・タイムは, 自動で決まって遊ぶ人には変えられないので出さない. 画面のまん中から目をはなさずに済むように.)
struct HUDView: View {
    let hud: FlightController.HUD
    let course: CourseInfo

    var body: some View {
        VStack {
            HStack(alignment: .top) {
                SectionPanel(hud: hud)
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    RingCounter(rings: hud.rings, total: hud.ringTotal, combo: hud.combo)
                    if hud.gemTotal > 0 {
                        GemCounter(gems: hud.gems, total: hud.gemTotal)
                    }
                    LocationTag(place: course.place ?? course.title)
                }
                .padding(.trailing, 88)
            }
            Spacer()
            HStack(alignment: .bottom) {
                // 右下のパネルと同じはばを左にあけて, 知らせが画面のまん中に来るようにする.
                Color.clear.frame(width: 170, height: 1)
                Spacer()
                // 知らせ(強風・ボスのゲート)は, 画面の下のまん中にまとめる.
                // 上は区間の名前や「チェックポイント!」などが出るので, 重ならないように.
                VStack(spacing: 8) {
                    if let n = hud.ringsNeeded { RingsNeeded(count: n) }
                    if let d = hud.chaser { ChaserWarning(distance: d) }
                    if let w = hud.wind { WindArrow(strength: w) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    NumberPanel(label: "点", value: "\(hud.score)")
                    MissCounter(misses: hud.misses)
                }
            }
        }
        .padding(24)
    }

    static func time(_ t: Float) -> String {
        let m = Int(t) / 60, s = Int(t) % 60, cs = Int((t - Float(Int(t))) * 100)
        return String(format: "%ld:%02ld.%02ld", m, s, cs)
    }
}

/// 区間: 「2/3 倒れた木のトンネル」と, 3 つに分かれた進みぐあいの帯.
struct SectionPanel: View {
    let hud: FlightController.HUD

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(hud.boss != nil ? "BOSS" : "\(hud.section + 1)/\(hud.sectionCount)")
                    .font(Theme.font(18))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .background(Capsule().fill(hud.boss != nil ? Color(red: 0.55, green: 0.18, blue: 0.62) : Theme.ink))
                Text(hud.sectionTitle).font(Theme.font(17)).lineLimit(1)
            }
            HStack(spacing: 4) {
                ForEach(0..<hud.sectionCount, id: \.self) { i in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.paperShade)
                        GeometryReader { geo in
                            let p: CGFloat = i < hud.section ? 1 : i == hud.section ? CGFloat(hud.sectionProgress) : 0
                            Capsule().fill(i < hud.section ? Theme.leaf : Theme.sky).frame(width: geo.size.width * p)
                        }
                    }
                    .frame(width: 74, height: 12)
                    .overlay(Capsule().stroke(Theme.ink, lineWidth: 1.5))
                }
                Image(systemName: "sparkles").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.coral)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.paper.opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.ink, lineWidth: 2.5))
    }
}

/// タブつきの数字のパネル.
struct NumberPanel: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: -6) {
            LabelTab(text: label)
                .offset(x: -6, y: -6)
                .zIndex(1)
            Text(value)
                .font(Theme.font(32))
                .monospacedDigit()
                .foregroundStyle(Color(red: 0.62, green: 0.50, blue: 0.30))
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(minWidth: 170, alignment: .trailing)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.paper))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.ink, lineWidth: 3))
        }
    }
}

struct RingCounter: View {
    let rings: Int
    let total: Int
    let combo: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.circle.fill")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Theme.gold)
            Text("\(rings)")
                .font(Theme.font(30))
                .monospacedDigit()
            Text("/ \(total)").font(Theme.font(16, .bold)).opacity(0.6)
            if combo >= 2 {
                Text("×\(combo)")
                    .font(Theme.font(20))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .background(Capsule().fill(Theme.coral))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.paper))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 3))
    }
}

struct GemCounter: View {
    let gems: Int
    let total: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "diamond.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.sky)
            Text("\(gems)").font(Theme.font(24)).monospacedDigit()
            Text("/ \(total)").font(Theme.font(14, .bold)).opacity(0.6)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.paper))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2.5))
    }
}

/// いまいる場所(「フランス・パリ」など).
struct LocationTag: View {
    let place: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.coral)
            Text(place).font(Theme.font(15, .bold)).lineLimit(1)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.paper.opacity(0.95)))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
    }
}

/// 雪崩までの距離(近いほど赤く).
struct ChaserWarning: View {
    let distance: Float

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 20, weight: .bold))
            Text("雪崩まで \(max(Int(distance), 0)) m").font(Theme.font(20)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Capsule().fill(distance < 25 ? Theme.coral : Color(red: 0.45, green: 0.55, blue: 0.75)))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
    }
}

/// ボスの区間: あと何個ゲートをくぐればいいか.
struct RingsNeeded: View {
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: count == 0 ? "checkmark.circle.fill" : "circle.circle.fill")
                .font(.system(size: 20, weight: .bold))
            Text(count == 0 ? "ゲート OK!" : "ゲート あと \(count) こ").font(Theme.font(20)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Capsule().fill(count == 0 ? Theme.leaf : Color(red: 0.55, green: 0.18, blue: 0.62)))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
    }
}

/// 強風の知らせ(風の向きと強さ). 強いほど大きく, 点めつして目立つ.
struct WindArrow: View {
    let strength: Float
    @State private var blink = false

    var body: some View {
        let big = CGFloat(abs(strength))
        HStack(spacing: 10) {
            if strength < 0 { arrows("arrow.left") }
            Image(systemName: "wind").font(.system(size: 26, weight: .black))
            Text("強風").font(Theme.font(26 + big * 8))
            if strength >= 0 { arrows("arrow.right") }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Capsule().fill(Color(red: 0.95, green: 0.45, blue: 0.1).opacity(blink ? 0.95 : 0.75)))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 3))
        .scaleEffect(blink ? 1.06 : 1.0)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.35).repeatForever(autoreverses: true)) { blink = true }
        }
    }

    private func arrows(_ name: String) -> some View {
        HStack(spacing: -10) {
            ForEach(0..<3, id: \.self) { _ in
                Image(systemName: name).font(.system(size: 26, weight: .black))
            }
        }
    }
}

/// 失敗した回数(1 回ごとに -300 点).
struct MissCounter: View {
    let misses: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: misses == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(misses == 0 ? Theme.leaf : Theme.coral)
            Text(misses == 0 ? "ノーミス" : "ミス \(misses)").font(Theme.font(20)).monospacedDigit()
            if misses > 0 {
                Text("-\(misses * ScoreBreakdown.pointsPerMiss)").font(Theme.font(14, .bold)).opacity(0.6)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.paper.opacity(0.95)))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2.5))
    }
}
