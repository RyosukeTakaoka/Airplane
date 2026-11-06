import Foundation

/// 1 回のフライトの結果.
struct FlightResult: Codable, Equatable, Identifiable {
    var id = UUID()
    var courseID: String
    var plane: PlaneKind
    var score: ScoreBreakdown
    var date: Date

    var total: Int { score.total }
}

/// この iPad の中だけに保存する, コースごとの自己ベスト.
///
/// SchoolMessage にログインしていない(ゲスト)ときも記録が残るように,
/// ランキング(CloudKit)とは別に持つ.
@MainActor
final class LocalRecords {
    private static let key = "PaperPlane.bestRecords"
    private(set) var best: [String: FlightResult]

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([String: FlightResult].self, from: data) {
            best = decoded
        } else {
            best = [:]
        }
    }

    func best(for courseID: String) -> FlightResult? { best[courseID] }

    /// 記録する. 自己ベストを更新したら true.
    @discardableResult
    func record(_ result: FlightResult) -> Bool {
        if let old = best[result.courseID], old.total >= result.total { return false }
        best[result.courseID] = result
        if let data = try? JSONEncoder().encode(best) { UserDefaults.standard.set(data, forKey: Self.key) }
        return true
    }
}
