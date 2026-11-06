import CloudKit
import Foundation

/// ランキング(CloudKit の Public Database に置く `PaperPlaneScore`).
///
/// - 1 人 1 コース 1 件(recordName を決め打ち). 自己ベストを更新したときだけ書き換える.
/// - Public Database は「作った本人しか書き換えられない」ので, 他人の記録は消せない.
/// - 読むときは, 名前が「作成者から決まる形」になっているかを確かめ, 名前の控えではなく
///   SchoolMessage のプロフィールから表示名を読み直す(なりすまし対策).
/// - スコアが理論上の最高点を超えるもの(改造したアプリからの送信)は表示しない.
///   ただし, これで不正を完全に防げるわけではない(docs/SCHOOLMESSAGE.md).
@MainActor
final class LeaderboardService {
    struct Entry: Identifiable, Equatable {
        let id: String              // ユーザ ID
        let rank: Int
        let displayName: String
        let handle: String
        let score: Int
        let distance: Double
        let rings: Int
        let plane: PlaneKind?
        let achievedAt: Date
        let isMe: Bool
    }

    enum LoadError: Error, Equatable {
        /// まだ誰も記録していない(CloudKit にレコードの種類が無い).
        case empty
        /// CloudKit の設定(インデックス)が足りない.
        case needsSetup
        case network(String)

        var message: String {
            switch self {
            case .empty: return "まだ記録がありません. 最初の 1 人になろう!"
            case .needsSetup: return "ランキングの準備がまだです(管理者は docs/SCHOOLMESSAGE.md の手順で設定してください)"
            case .network(let m): return m
            }
        }
    }

    private let database: CKDatabase

    init(containerIdentifier: String = AppConstants.cloudKitContainerIdentifier) {
        database = CKContainer(identifier: containerIdentifier).publicCloudDatabase
    }

    // MARK: - 送る

    enum SubmitOutcome: Equatable {
        case saved
        case notBest     // ランキングの記録の方が良かった
        case skipped(String)
    }

    func submit(_ result: FlightResult, course: CourseInfo, account: SchoolMessageAccount) async -> SubmitOutcome {
        guard let profile = account.profile else {
            return .skipped("SchoolMessage にログインすると, ランキングに載ります")
        }
        guard result.total <= ScoreBreakdown.maximumPossible(courseLength: course.length, ringCount: course.ringCount, gemCount: course.gemCount) else {
            return .skipped("記録を確かめられませんでした")
        }
        let id = CKRecord.ID(recordName: PPSchema.Score.recordName(course: result.courseID, user: profile.userRecordName))
        for attempt in 0..<2 {
            do {
                let record: CKRecord
                do {
                    record = try await database.record(for: id)
                    if let old = record[PPSchema.Score.score] as? Int64, old >= Int64(result.total) { return .notBest }
                } catch let e as CKError where e.code == .unknownItem {
                    record = CKRecord(recordType: PPSchema.Score.recordType, recordID: id)
                }
                fill(record, with: result, profile: profile)
                _ = try await database.save(record)
                return .saved
            } catch let e as CKError where e.code == .serverRecordChanged && attempt == 0 {
                continue  // 別の iPad から同時に書いた. もう一度読み直す.
            } catch let e as CKError {
                return .skipped(SchoolMessageAccount.message(for: e))
            } catch {
                return .skipped("送れませんでした")
            }
        }
        return .skipped("送れませんでした")
    }

    private func fill(_ r: CKRecord, with result: FlightResult, profile: SchoolMessageAccount.Profile) {
        r[PPSchema.Score.ownerID] = profile.userRecordName as CKRecordValue
        r[PPSchema.Score.courseID] = result.courseID as CKRecordValue
        r[PPSchema.Score.score] = Int64(result.total) as CKRecordValue
        r[PPSchema.Score.distance] = Double(result.score.distance) as CKRecordValue
        r[PPSchema.Score.rings] = Int64(result.score.rings) as CKRecordValue
        r[PPSchema.Score.flightTime] = Double(result.score.flightTime) as CKRecordValue
        r[PPSchema.Score.plane] = result.plane.rawValue as CKRecordValue
        r[PPSchema.Score.displayName] = profile.displayName as CKRecordValue
        r[PPSchema.Score.achievedAt] = result.date as CKRecordValue
        r[PPSchema.Score.appVersion] = AppConstants.appVersion as CKRecordValue
    }

    // MARK: - 読む

    func top(course: CourseInfo, me: String?) async -> Result<[Entry], LoadError> {
        let query = CKQuery(recordType: PPSchema.Score.recordType,
                            predicate: NSPredicate(format: "%K == %@", PPSchema.Score.courseID, course.id))
        query.sortDescriptors = [NSSortDescriptor(key: PPSchema.Score.score, ascending: false)]
        let records: [CKRecord]
        do {
            let page = try await database.records(matching: query, resultsLimit: AppConstants.leaderboardLimit * 2)
            records = page.matchResults.compactMap { try? $0.1.get() }
        } catch let e as CKError {
            switch e.code {
            case .unknownItem: return .failure(.empty)
            case .invalidArguments, .serverRejectedRequest: return .failure(.needsSetup)
            default: return .failure(.network(SchoolMessageAccount.message(for: e)))
            }
        } catch {
            return .failure(.network("読み込めませんでした"))
        }

        let maxScore = ScoreBreakdown.maximumPossible(courseLength: course.length, ringCount: course.ringCount, gemCount: course.gemCount)
        var valid: [(owner: String, record: CKRecord)] = []
        for r in records {
            guard var creator = r.creatorUserRecordID?.recordName else { continue }
            if creator == PPSchema.currentUserPlaceholder, let me { creator = me }
            // 名前が「作成者から決まる形」でないもの(偽物)は捨てる.
            guard r.recordID.recordName == PPSchema.Score.recordName(course: course.id, user: creator) else { continue }
            guard let score = r[PPSchema.Score.score] as? Int64, score <= Int64(maxScore) else { continue }
            valid.append((creator, r))
        }
        if valid.isEmpty { return .failure(.empty) }
        valid = Array(valid.prefix(AppConstants.leaderboardLimit))

        // 表示名は SchoolMessage のプロフィールから読み直す.
        let ids = valid.map { CKRecord.ID(recordName: PPSchema.UserProfile.recordName(forUser: $0.owner)) }
        var names: [String: (String, String)] = [:]
        if let results = try? await database.records(for: ids) {
            for (rid, res) in results {
                guard let rec = try? res.get() else { continue }
                let owner = String(rid.recordName.dropFirst("userprofile-".count))
                names[owner] = (rec[PPSchema.UserProfile.displayName] as? String ?? "",
                                rec[PPSchema.UserProfile.handle] as? String ?? "")
            }
        }

        let entries = valid.enumerated().map { i, item in
            let r = item.record
            let name = names[item.owner]
            return Entry(id: item.owner, rank: i + 1,
                         displayName: name?.0.isEmpty == false ? name!.0 : (r[PPSchema.Score.displayName] as? String ?? "???"),
                         handle: name?.1 ?? "",
                         score: Int(r[PPSchema.Score.score] as? Int64 ?? 0),
                         distance: r[PPSchema.Score.distance] as? Double ?? 0,
                         rings: Int(r[PPSchema.Score.rings] as? Int64 ?? 0),
                         plane: PlaneKind(rawValue: r[PPSchema.Score.plane] as? String ?? ""),
                         achievedAt: r[PPSchema.Score.achievedAt] as? Date ?? r.modificationDate ?? .now,
                         isMe: item.owner == me)
        }
        return .success(entries)
    }
}
