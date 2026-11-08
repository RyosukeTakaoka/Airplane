import Foundation

/// アプリ全体で使う定数.
enum AppConstants {
    /// SchoolMessage と共有する CloudKit コンテナ.
    ///
    /// SchoolMessage(`SchoolMessage/App/AppConstants.swift`)と同じ値にすること.
    /// 同じコンテナを使うと, 同じ iCloud アカウントの人は両方のアプリで
    /// 同じ「ユーザ ID」になる. それを使って SchoolMessage の名前を表示し,
    /// ランキングを作る(詳しくは docs/SCHOOLMESSAGE.md).
    static let cloudKitContainerIdentifier = "iCloud.com.schoolmessage.app"

    /// ステージのむずかしさ(★の数). 並び順は `Campaign.stageIDs`.
    static let courseDifficulty: [String: Int] = [
        "countryside": 1, "sunset": 1, "jungle": 2, "nightforest": 2, "coast": 2, "savanna": 2,
        "snowhills": 2, "stonemeadow": 3, "valley": 3, "icecanyon": 3, "clouds": 3, "soarin": 3,
    ]

    /// 最後の映像のステージ(ソアリン)を流す速さ(1 = ふつう). 声や音楽の高さは変えない.
    /// ルールは映像の時刻で進むので, 速さを変えても輪の位置とずれない.
    static let videoStageRate: Float = 1.4

    /// ランキングに表示する人数.
    static let leaderboardLimit = 50

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
