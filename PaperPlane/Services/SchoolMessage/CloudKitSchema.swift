import CloudKit
import Foundation

/// SchoolMessage と共有する CloudKit の名前の置き場.
///
/// - `UserProfile` は SchoolMessage が作るレコード. このアプリは **読むだけ**.
///   名前と形は SchoolMessage の `CloudKitSchema.swift` / `docs/CLOUDKIT_SCHEMA.md` と同じ.
/// - `PaperPlaneScore` はこのアプリが新しく足すレコード. SchoolMessage の
///   既存のレコードには一切触らない(docs/SCHOOLMESSAGE.md).
enum PPSchema {
    enum UserProfile {
        static let recordType = "UserProfile"
        static let handle = "handle"
        static let displayName = "displayName"
        static let avatar = "avatar"

        /// SchoolMessage と同じ決め方: "userprofile-<userRecordID>".
        static func recordName(forUser userRecordName: String) -> String {
            "userprofile-\(userRecordName)"
        }
    }

    enum Score {
        static let recordType = "PaperPlaneScore"
        static let ownerID = "ownerID"            // QUERYABLE
        static let courseID = "courseID"          // QUERYABLE
        static let score = "score"                // QUERYABLE, SORTABLE
        static let distance = "distance"
        static let rings = "rings"
        static let flightTime = "flightTime"
        static let plane = "plane"
        static let displayName = "displayName"    // 表示用の控え(本物の名前は UserProfile から読み直す)
        static let achievedAt = "achievedAt"
        static let appVersion = "appVersion"

        /// 1 人 1 コース 1 件に決め打ち. 同じ人が何件も作れないようにする.
        static func recordName(course: String, user userRecordName: String) -> String {
            "paperplane-\(course)-\(userRecordName)"
        }
    }

    /// 自分が作ったレコードの作成者は, 名前の代わりにこの文字が入っている.
    static let currentUserPlaceholder = CKCurrentUserDefaultName
}
