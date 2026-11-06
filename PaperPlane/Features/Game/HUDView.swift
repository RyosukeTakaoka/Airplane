import SwiftUI

/// 飛んでいる間の数字: 飛距離(左上), リング(右上), 速さと高さ(左下), タイム(右下).
struct HUDView: View {
    let hud: FlightController.HUD
    let course: CourseInfo

    var body: some View {
        VStack {
            HStack(alignment: .top) {
                NumberPanel(label: "飛距離", value: String(format: "%.1fm", hud.distance))
                Spacer()
                RingCounter(rings: hud.rings, total: hud.ringTotal, combo: hud.combo)
                    .padding(.trailing, 88)
            }
            Spacer()
            HStack(alignment: .bottom) {
                SpeedGauge(speed01: hud.speed01, altitude: hud.altitude, stalled: hud.stalled, updraft: hud.inUpdraft)
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    ProgressStrip(progress: min(hud.distance / course.length, 1))
                    NumberPanel(label: "タイム", value: Self.time(hud.time))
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

/// 参考画像のような「タブつきの数字のパネル」.
struct NumberPanel: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: -6) {
            LabelTab(text: label)
                .offset(x: -6, y: -6)
                .zIndex(1)
            Text(value)
                .font(Theme.font(40))
                .monospacedDigit()
                .foregroundStyle(Color(red: 0.62, green: 0.50, blue: 0.30))
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .frame(minWidth: 200, alignment: .trailing)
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
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.gold)
            Text("\(rings)")
                .font(Theme.font(34))
                .monospacedDigit()
            Text("/ \(total)").font(Theme.font(18, .bold)).opacity(0.6)
            if combo >= 2 {
                Text("×\(combo)")
                    .font(Theme.font(22))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .background(Capsule().fill(Theme.coral))
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.paper))
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 3))
    }
}

/// 速さ(弧のメーター)と地面からの高さ.
struct SpeedGauge: View {
    let speed01: Float
    let altitude: Float
    let stalled: Bool
    let updraft: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().trim(from: 0.15, to: 0.85).stroke(Theme.paperShade, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                Circle().trim(from: 0.15, to: 0.15 + 0.7 * CGFloat(speed01))
                    .stroke(stalled ? Theme.coral : Theme.sky, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                Image(systemName: stalled ? "exclamationmark.triangle.fill" : "wind")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(stalled ? Theme.coral : Theme.ink)
            }
            .rotationEffect(.degrees(90))
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text("高さ").font(Theme.font(12, .bold)).opacity(0.6)
                Text(String(format: "%.0fm", max(altitude, 0))).font(Theme.font(24)).monospacedDigit()
                if updraft {
                    Label("上昇中", systemImage: "arrow.up").font(Theme.font(12, .bold)).foregroundStyle(Theme.leaf)
                }
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.paper.opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.ink, lineWidth: 2.5))
    }
}

/// コースのどこまで来たか.
struct ProgressStrip: View {
    let progress: Float

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.paper)
            Capsule().fill(Theme.leaf).frame(width: 220 * CGFloat(progress))
            Image(systemName: "paperplane.fill")
                .font(.system(size: 14))
                .foregroundStyle(Theme.ink)
                .offset(x: max(0, 220 * CGFloat(progress) - 16))
            HStack { Spacer(); Image(systemName: "flag.checkered").font(.system(size: 13)).padding(.trailing, 6) }
        }
        .frame(width: 220, height: 20)
        .overlay(Capsule().stroke(Theme.ink, lineWidth: 2))
    }
}
