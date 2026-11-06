import CloudKit
import Foundation
import Observation
import UIKit

/// SchoolMessage のアカウント(=この iPad の iCloud)でログインする.
///
/// ## しくみ
/// SchoolMessage は CloudKit コンテナ `iCloud.com.schoolmessage.app` を使い,
/// ユーザを iCloud のユーザ ID(userRecordID)で見分けている. このアプリも
/// 同じコンテナを使うので, 同じ iPad・同じ iCloud なら同じユーザ ID になる.
/// そのユーザ ID から SchoolMessage のプロフィール(`userprofile-<ID>`)を読み,
/// 表示名を使う. パスワードの入力は要らない.
///
/// SchoolMessage にまだ登録していない人や, iCloud にサインインしていない人は
/// 「ゲスト」として遊べる(記録はこの iPad の中だけ).
@MainActor
@Observable
final class SchoolMessageAccount {
    struct Profile: Equatable {
        let userRecordName: String
        let handle: String
        let displayName: String
        let avatar: UIImage?
    }

    enum Status: Equatable {
        case checking
        /// iCloud にサインインしていない(設定アプリでサインインが必要).
        case noICloud
        /// iCloud はあるが, SchoolMessage にまだ登録していない.
        case notRegistered(userRecordName: String)
        case signedIn(Profile)
        /// 通信できないなど. ゲストとして遊べる.
        case unavailable(String)
    }

    private(set) var status: Status = .checking
    private let container: CKContainer

    init(containerIdentifier: String = AppConstants.cloudKitContainerIdentifier) {
        container = CKContainer(identifier: containerIdentifier)
    }

    var profile: Profile? {
        if case .signedIn(let p) = status { return p }
        return nil
    }

    var userRecordName: String? {
        switch status {
        case .signedIn(let p): return p.userRecordName
        case .notRegistered(let id): return id
        default: return nil
        }
    }

    /// 画面に出す短い説明.
    var statusText: String {
        switch status {
        case .checking: return "SchoolMessage を確認中…"
        case .noICloud: return "ゲスト(iCloud にサインインすると SchoolMessage と連携できます)"
        case .notRegistered: return "ゲスト(SchoolMessage で登録すると名前でランキングに載ります)"
        case .signedIn(let p): return "\(p.displayName) さん(@\(p.handle))"
        case .unavailable(let reason): return "ゲスト(\(reason))"
        }
    }

    func refresh() async {
        status = .checking
        do {
            let account = try await container.accountStatus()
            guard account == .available else {
                status = .noICloud
                return
            }
            let userID = try await container.userRecordID()
            let profileID = CKRecord.ID(recordName: PPSchema.UserProfile.recordName(forUser: userID.recordName))
            do {
                let record = try await container.publicCloudDatabase.record(for: profileID)
                status = .signedIn(Self.profile(from: record, userRecordName: userID.recordName))
            } catch let error as CKError where error.code == .unknownItem {
                status = .notRegistered(userRecordName: userID.recordName)
            }
        } catch let error as CKError {
            status = .unavailable(Self.message(for: error))
        } catch {
            status = .unavailable("通信できませんでした")
        }
    }

    static func profile(from record: CKRecord, userRecordName: String) -> Profile {
        var avatar: UIImage?
        if let asset = record[PPSchema.UserProfile.avatar] as? CKAsset, let url = asset.fileURL,
           let data = try? Data(contentsOf: url) {
            avatar = UIImage(data: data)
        }
        return Profile(userRecordName: userRecordName,
                       handle: record[PPSchema.UserProfile.handle] as? String ?? "",
                       displayName: record[PPSchema.UserProfile.displayName] as? String ?? "なまえなし",
                       avatar: avatar)
    }

    static func message(for error: CKError) -> String {
        switch error.code {
        case .networkUnavailable, .networkFailure: return "ネットワークにつながっていません"
        case .notAuthenticated: return "iCloud にサインインしていません"
        case .badContainer, .missingEntitlement, .permissionFailure:
            return "このアプリはまだ SchoolMessage と同じ iCloud を使う設定になっていません"
        default: return "SchoolMessage につながりませんでした"
        }
    }
}
