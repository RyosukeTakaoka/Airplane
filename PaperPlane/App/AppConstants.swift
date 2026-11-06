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

    /// コースの並び(やさしい順).
    static let courseOrder = ["sunset", "countryside", "valley", "clouds", "coast"]

    /// コースのむずかしさ(★の数).
    static let courseDifficulty: [String: Int] = [
        "sunset": 1, "countryside": 2, "valley": 2, "clouds": 3, "coast": 3,
    ]

    /// ランキングに表示する人数.
    static let leaderboardLimit = 50

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
