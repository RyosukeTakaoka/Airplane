import Foundation

/// ワールドの並び(旅の順番)と, 遊んだ記録.
///
/// 11 のワールドを順に飛び, 最後にソアリンの映像のステージへ.
/// 前のワールドをクリアすると, 次のワールドが選べるようになる.
enum Campaign {
    /// 旅の順番. 最後の "soarin" は映像のステージ.
    static let stageIDs = [
        "countryside", "sunset", "jungle", "nightforest", "coast", "savanna",
        "snowhills", "stonemeadow", "valley", "icecanyon", "clouds", "soarin",
    ]
    static let videoStageID = "soarin"

    static func index(of id: String) -> Int? { stageIDs.firstIndex(of: id) }

    static func next(after id: String) -> String? {
        guard let i = index(of: id), i + 1 < stageIDs.count else { return nil }
        return stageIDs[i + 1]
    }
}

/// じゅうたんの柄. 宝石を集めると増える.
enum CarpetPattern: String, Codable, CaseIterable, Identifiable {
    case akane      // 茜色(はじめから)
    case ruri       // 瑠璃色
    case kogane     // こがね色(宝石を全部集めると)

    var id: String { rawValue }
    var label: String {
        switch self {
        case .akane: return "あかね"
        case .ruri: return "るり"
        case .kogane: return "こがね"
        }
    }

    /// この柄が使えるようになる宝石の割合(0〜1).
    var requiredRatio: Float {
        switch self {
        case .akane: return 0
        case .ruri: return 0.4
        case .kogane: return 1.0
        }
    }
}

/// 遊んだ記録(この iPad に保存する).
struct CampaignProgress: Codable, Equatable {
    /// 選べるワールドの数(1 = 最初のワールドだけ).
    var unlocked = 1
    /// ワールドごと・区間ごとの, いちばんよかった★の数.
    var stars: [String: [Int]] = [:]
    /// ワールドごとの, 集めたものの番号.
    var gems: [String: Set<Int>] = [:]
    /// ワールドごとの最高点.
    var bestScore: [String: Int] = [:]
    /// クリアしたワールド.
    var cleared: Set<String> = []
    var pattern: CarpetPattern = .akane

    func isUnlocked(_ id: String) -> Bool {
        guard let i = Campaign.index(of: id) else { return false }
        return i < unlocked
    }

    func stars(for id: String) -> Int { stars[id]?.reduce(0, +) ?? 0 }

    var totalStars: Int { stars.values.flatMap { $0 }.reduce(0, +) }
    var totalGems: Int { gems.values.reduce(0) { $0 + $1.count } }

    /// 区間の結果を記録する(★は, よかった方を残す).
    mutating func record(stage id: String, section result: GameSession.SectionResult, sectionCount: Int) {
        var list = stars[id] ?? Array(repeating: 0, count: sectionCount)
        if list.count < sectionCount { list += Array(repeating: 0, count: sectionCount - list.count) }
        if result.index < list.count { list[result.index] = max(list[result.index], result.stars) }
        stars[id] = list
    }

    /// 集めたものを記録する(一度集めたものは, ずっと集めたまま).
    mutating func record(stage id: String, gems collected: Set<Int>) {
        gems[id, default: []].formUnion(collected)
    }

    /// ワールドをクリアした. 次のワールドを選べるようにする.
    mutating func clear(stage id: String, score: Int) {
        cleared.insert(id)
        bestScore[id] = max(bestScore[id] ?? 0, score)
        if let i = Campaign.index(of: id) { unlocked = max(unlocked, min(i + 2, Campaign.stageIDs.count)) }
    }

    /// 使える柄(宝石の全体の数 total から決まる).
    func availablePatterns(totalGemsInGame total: Int) -> [CarpetPattern] {
        let ratio = total > 0 ? Float(totalGems) / Float(total) : 0
        return CarpetPattern.allCases.filter { ratio >= $0.requiredRatio - 0.0001 }
    }
}

/// 遊んでいる途中で閉じたときの「その瞬間」.
///
/// アプリを開き直すと, ここから一時停止の状態で始まる(マリオカート 8 デラックスのように).
struct SuspendedGame: Codable, Equatable {
    var stageID: String
    /// 3D のワールドのとき.
    var flight: GameSession.Snapshot?
    /// 映像のステージのとき.
    var video: VideoStageSession.Snapshot?
    var savedAt: Date
}
