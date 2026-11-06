import Foundation
import Observation

/// アプリ全体の状態. 画面はこれを読むだけで, 処理はここ(とサービス)にまとめる.
@MainActor
@Observable
final class AppModel {
    enum Screen: Equatable { case title, hangar, game, ranking, settings }

    enum SubmitStatus: Equatable {
        case idle
        case sending
        case done(String)
    }

    var screen: Screen = .title
    var selectedPlane: PlaneKind {
        didSet { UserDefaults.standard.set(selectedPlane.rawValue, forKey: "PaperPlane.plane") }
    }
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
    private(set) var lastResult: FlightResult?
    private(set) var lastResultIsBest = false
    private(set) var submitStatus: SubmitStatus = .idle

    let records = LocalRecords()
    let account = SchoolMessageAccount()
    let leaderboard = LeaderboardService()
    let sound = SoundEngine()

    init() {
        selectedPlane = PlaneKind(rawValue: UserDefaults.standard.string(forKey: "PaperPlane.plane") ?? "") ?? .glider
        selectedCourseID = UserDefaults.standard.string(forKey: "PaperPlane.course") ?? AppConstants.courseOrder[0]
        settings = GameSettings.load()
        courses = CourseCatalog.load()
        if !courses.contains(where: { $0.id == selectedCourseID }), let first = courses.first {
            selectedCourseID = first.id
        }
        sound.volume = Float(settings.soundVolume)
    }

    var selectedCourse: CourseInfo? { courses.first { $0.id == selectedCourseID } }

    func onLaunch() async {
        await account.refresh()
    }

    // MARK: - ゲーム

    func startGame() {
        guard let course = selectedCourse else { return }
        game?.tearDown()
        let controller = FlightController(course: course, plane: selectedPlane, settings: settings, sound: sound)
        controller.onFinished = { [weak self] result in self?.flightFinished(result) }
        game = controller
        lastResult = nil
        submitStatus = .idle
        screen = .game
    }

    func retry() {
        lastResult = nil
        submitStatus = .idle
        game?.restart()
    }

    func leaveGame(to next: Screen) {
        game?.tearDown()
        game = nil
        sound.stop()
        screen = next
    }

    private func flightFinished(_ result: FlightResult) {
        lastResult = result
        lastResultIsBest = records.record(result)
        guard let course = courses.first(where: { $0.id == result.courseID }) else { return }
        guard account.profile != nil else {
            submitStatus = .done("SchoolMessage にログインすると, ランキングに載ります")
            return
        }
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
