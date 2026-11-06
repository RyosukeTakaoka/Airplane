import Foundation

/// 旅の記録(どこまで進んだか・★・宝石)と, 遊んでいる途中で閉じたときの「その瞬間」を保存する.
///
/// iPad は, ホーム画面に戻ったアプリを裏で終わらせることがある. そのときも続きから
/// 遊べるように, メモリだけでなくファイル(アプリの書類のフォルダ)に書く.
/// 書くときは一度べつのファイルに書いてから入れかえるので, 途中で電池が切れても壊れない.
@MainActor
final class CampaignStore {
    private(set) var progress: CampaignProgress
    private(set) var suspended: SuspendedGame?

    private let folder: URL
    private var progressURL: URL { folder.appendingPathComponent("campaign.json") }
    private var suspendedURL: URL { folder.appendingPathComponent("suspended.json") }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        folder = base.appendingPathComponent("PaperPlane", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        progress = (try? JSONDecoder().decode(CampaignProgress.self, from: Data(contentsOf: folder.appendingPathComponent("campaign.json"))))
            ?? CampaignProgress()
        suspended = try? JSONDecoder().decode(SuspendedGame.self, from: Data(contentsOf: folder.appendingPathComponent("suspended.json")))
    }

    func update(_ change: (inout CampaignProgress) -> Void) {
        change(&progress)
        write(progress, to: progressURL)
    }

    /// その瞬間を保存する(何度呼んでもよい).
    func suspend(_ game: SuspendedGame) {
        suspended = game
        write(game, to: suspendedURL)
    }

    /// 続きのデータを消す(ワールドを最後まで飛んだ・やめたとき).
    func clearSuspended() {
        suspended = nil
        try? FileManager.default.removeItem(at: suspendedURL)
    }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
