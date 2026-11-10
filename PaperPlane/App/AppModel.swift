import Foundation
import Observation

/// アプリ全体の状態. 画面はこれを読むだけで, 処理はここ(とサービス)にまとめる.
///
/// ## 旅の流れ
/// タイトル → ワールドをえらぶ(または「つづきから」) → 飛ぶ → ワープ → 次のワールド → …
/// → ソアリンの映像のステージ → エンディング.
///
/// ## 閉じても続きから
/// アプリが裏へ回ると `suspendNow()` で, その瞬間を保存する. 次に開いたとき
/// `onLaunch()` が見つけて, 同じ瞬間から一時停止の状態で始める.
@MainActor
@Observable
final class AppModel {
    enum Screen: Equatable { case title, worlds, game, ranking, settings }

    enum SubmitStatus: Equatable {
        case idle
        case sending
        case done(String)
    }

    /// ワープのあいだに出す, ワールドの結果のカード.
    struct WarpCard: Equatable {
        var clearedTitle: String
        var stars: [Int]
        var gems: Int
        var gemTotal: Int
        var nextTitle: String
        /// このワールドの点と失敗の回数. 自己ベストを更新したか.
        var score: Int = 0
        var misses: Int = 0
        var isBest = false
    }

    var screen: Screen = .title
    var selectedCourseID: String {
        didSet { UserDefaults.standard.set(selectedCourseID, forKey: "PaperPlane.course") }
    }
    var settings: GameSettings {
        didSet {
            settings.save()
            sound.volume = Float(settings.soundVolume)
        }
    }
    /// ランキング画面で最初に開くコース.
    var rankingCourseID: String?
    private(set) var courses: [CourseInfo] = []
    private(set) var game: FlightController?
    private(set) var video: VideoStageController?
    private(set) var progress: CampaignProgress
    private(set) var hasSuspended = false
    private(set) var warpCard: WarpCard?
    private(set) var submitStatus: SubmitStatus = .idle
    /// エンディング(ソアリンの映像を最後まで飛んだ).
    private(set) var showEnding = false

    let records = LocalRecords()
    let store = CampaignStore()
    let account = SchoolMessageAccount()
    let leaderboard = LeaderboardService()
    let sound = SoundEngine()

    init() {
        selectedCourseID = UserDefaults.standard.string(forKey: "PaperPlane.course") ?? Campaign.stageIDs[0]
        settings = GameSettings.load()
        courses = CourseCatalog.load()
        progress = store.progress
        hasSuspended = store.suspended != nil
        if !courses.contains(where: { $0.id == selectedCourseID }), let first = courses.first {
            selectedCourseID = first.id
        }
        sound.volume = Float(settings.soundVolume)
    }

    var selectedCourse: CourseInfo? { courses.first { $0.id == selectedCourseID } }

    /// そのステージを選べるか. 本番用: 最初から順番にクリアしないと, 次のステージは選べない
    /// (開発用の「全部のステージを選べる」は使わない).
    func isUnlocked(_ id: String) -> Bool { progress.isUnlocked(id) }

    /// ゲーム全体の宝石の数(じゅうたんの柄の条件に使う).
    var totalGemsInGame: Int { courses.reduce(0) { $0 + $1.gemCount } }

    func onLaunch() async {
        // 途中で閉じていたら, その瞬間から(一時停止の状態で)始める.
        if let s = store.suspended, game == nil, video == nil {
            startStage(s.stageID, restoring: s)
        }
        await account.refresh()
    }

    // MARK: - ゲーム

    func startStage(_ id: String, restoring: SuspendedGame? = nil, arrivedByWarp: Bool = false) {
        guard let course = courses.first(where: { $0.id == id }) else { return }
        game?.tearDown()
        video?.tearDown()
        game = nil
        video = nil
        selectedCourseID = id
        // ワープで来たときは, 前のワールドのランキングの送信の結果を, ワープのカードに出したままにする.
        if !arrivedByWarp { submitStatus = .idle }
        showEnding = false
        if course.isVideo {
            let v = VideoStageController(course: course, settings: settings, sound: sound, pattern: progress.pattern,
                                         restoring: restoring?.video)
            v.onSnapshot = { [weak self] g in self?.saveSuspended(g) }
            v.onSectionCleared = { [weak self] r in
                self?.updateProgress {
                    $0.record(stage: id, section: .init(index: r.index, time: 0, rings: r.hits, ringTotal: r.total,
                                                        gems: 0, stars: r.stars), sectionCount: course.sectionTitles.count)
                }
            }
            v.onCleared = { [weak self] score in
                self?.updateProgress { $0.clear(stage: id, score: score) }
                self?.store.clearSuspended()
                self?.hasSuspended = false
            }
            video = v
        } else {
            let c = FlightController(course: course, settings: settings, sound: sound, pattern: progress.pattern,
                                     arrivedByWarp: arrivedByWarp, restoring: restoring?.flight)
            c.onSnapshot = { [weak self] g in self?.saveSuspended(g) }
            c.onSectionCleared = { [weak self] result, gems in
                self?.updateProgress {
                    $0.record(stage: id, section: result, sectionCount: course.sectionTitles.count)
                    $0.record(stage: id, gems: gems)
                }
            }
            c.onWorldCleared = { [weak self] s in self?.worldCleared(course: course, session: s) }
            game = c
        }
        screen = .game
    }

    /// ワールドをえらぶ画面から: 続きのデータは消して, 最初から始める.
    func startFresh(_ id: String) {
        store.clearSuspended()
        hasSuspended = false
        startStage(id)
    }

    /// タイトルの「つづきから」.
    func continueSuspended() {
        if let s = store.suspended { startStage(s.stageID, restoring: s) }
    }

    /// 遊んでいるステージを, 最初からやり直す.
    func restartStage() {
        guard let id = game?.course.id ?? video?.course.id else { return }
        store.clearSuspended()
        hasSuspended = false
        startStage(id)
    }

    /// ゲームをやめて, ほかの画面へ. 遊んでいた続きは消す(閉じたときだけ続きから遊べる).
    func leaveGame(to next: Screen) {
        game?.tearDown()
        video?.tearDown()
        game = nil
        video = nil
        warpCard = nil
        showEnding = false
        store.clearSuspended()
        hasSuspended = false
        sound.stop()
        screen = next
    }

    /// アプリが裏へ回るとき: その瞬間を保存して, 一時停止にする.
    func suspendNow() {
        if let g = game {
            g.pause()
            if let s = g.suspendedGame { saveSuspended(s) }
        }
        if let v = video {
            v.pause()
            if let s = v.suspendedGame { saveSuspended(s) }
        }
    }

    private func saveSuspended(_ g: SuspendedGame) {
        store.suspend(g)
        hasSuspended = true
    }

    private func updateProgress(_ change: (inout CampaignProgress) -> Void) {
        store.update(change)
        progress = store.progress
    }

    func choosePattern(_ p: CarpetPattern) {
        updateProgress { $0.pattern = p }
    }

    /// ワールドをクリアした(ワープの輪を通った): 記録して, 次のステージへワープする.
    private func worldCleared(course: CourseInfo, session: GameSession) {
        let id = course.id
        let previousBest = progress.bestScore[id] ?? 0
        updateProgress {
            $0.record(stage: id, gems: session.collected)
            $0.clear(stage: id, score: session.score.total)
        }
        let result = FlightResult(courseID: id, plane: .carpet, score: session.score, date: .now)
        submit(result, course: course)
        store.clearSuspended()
        hasSuspended = false
        let stars = (progress.stars[id] ?? []).map { $0 }
        if let next = Campaign.next(after: id), let nextCourse = courses.first(where: { $0.id == next }) {
            warpCard = WarpCard(clearedTitle: course.title, stars: stars, gems: progress.gems[id]?.count ?? 0,
                                gemTotal: course.gemCount, nextTitle: nextCourse.title,
                                score: session.score.total, misses: session.fails,
                                isBest: session.score.total > previousBest)
            startStage(next, arrivedByWarp: true)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_500_000_000)
                self?.warpCard = nil
            }
        } else {
            leaveGame(to: .worlds)
        }
    }

    func finishEnding() {
        leaveGame(to: .title)
    }

    func endingShown() { showEnding = true }

    private func submit(_ result: FlightResult, course: CourseInfo) {
        records.record(result)
        guard account.profile != nil else { return }
        submitStatus = .sending
        Task {
            let outcome = await leaderboard.submit(result, course: course, account: account)
            switch outcome {
            case .saved: submitStatus = .done("ランキングに記録しました!")
            case .notBest: submitStatus = .done("ランキングの自己ベストはこれより上です")
            case .skipped(let why): submitStatus = .done(why)
            }
        }
    }
}
