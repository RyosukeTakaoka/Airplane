import AVFoundation
import Foundation
import Observation
import RealityKit
import UIKit

/// ソアリンの映像のステージの司会役.
///
/// 映像(AVPlayer)の時刻を「正しい時刻」として, ルール(`VideoStageSession`)を進める.
/// 区間で輪が足りなかったら失敗のパネルを出し, 「チェックポイントから」で映像をその区間の
/// 最初へ戻す. ランプの場面(見るだけの区間)では, じゅうたんは消えて映像だけになる.
///
/// 映像のファイル(`Soarin.mp4`)は大きいので Git には入れない. `PaperPlane/Resources/Video/` に
/// 置くとアプリに入る(手順は docs/SOARIN.md). 無いときは, 映像の代わりに空の色の板で遊べる.
@MainActor
@Observable
final class VideoStageController {
    enum LoadState: Equatable { case loading, ready, failed(String) }

    struct HUD: Equatable {
        var sectionTitle = ""
        var place: String?
        var section = 0
        var sectionCount = 8
        var playable = true
        var hits = 0
        var total = 0
        var need = 0
        var score = 0
        var combo = 0
    }

    private(set) var loadState: LoadState = .loading
    private(set) var hud = HUD()
    private(set) var isPaused = false
    private(set) var countdown: Int?
    private(set) var failedSection: Int?
    private(set) var cleared = false
    /// 映像が終わった(エンディングを出す).
    private(set) var finished = false
    private(set) var hasVideo = false
    private(set) var started = false
    private(set) var banner: (title: String, hint: String?)?
    private(set) var results: [VideoStageSession.SectionResult] = []

    @ObservationIgnored var dragStick: SIMD2<Float> = .zero
    @ObservationIgnored var onSnapshot: ((SuspendedGame) -> Void)?
    @ObservationIgnored var onSectionCleared: ((VideoStageSession.SectionResult) -> Void)?
    @ObservationIgnored var onCleared: ((Int) -> Void)?

    let course: CourseInfo
    let settings: GameSettings
    let sound: SoundEngine
    let pattern: CarpetPattern

    @ObservationIgnored private let assets = AssetLibrary()
    @ObservationIgnored private let motion = MotionInput()
    @ObservationIgnored private var director: VideoStageDirector?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var session: VideoStageSession?
    @ObservationIgnored private var restoring: VideoStageSession.Snapshot?
    @ObservationIgnored private var smoothed = FlightInput.neutral
    @ObservationIgnored private var carpetVisible: Float = 1
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var hudTimer: Float = 0
    @ObservationIgnored private var saveTimer: Float = 0

    init(course: CourseInfo, settings: GameSettings, sound: SoundEngine, pattern: CarpetPattern,
         restoring: VideoStageSession.Snapshot? = nil) {
        self.course = course
        self.settings = settings
        self.sound = sound
        self.pattern = pattern
        self.restoring = restoring
    }

    func makeView() -> ARView {
        if let director { return director.view }
        let d = VideoStageDirector()
        director = d
        d.onUpdate = { [weak self] dt in self?.frame(dt) }
        load()
        return d.view
    }

    private func load() {
        do {
            let data = try CourseCatalog.videoStage()
            if let url = Bundle.main.url(forResource: data.video, withExtension: data.videoExt) {
                let item = AVPlayerItem(url: url)
                // 速く流しても, 声や音楽の高さが変わらないように.
                item.audioTimePitchAlgorithm = .spectral
                let p = AVPlayer(playerItem: item)
                p.actionAtItemEnd = .pause
                // play() はこの速さで流す(AppConstants.videoStageRate).
                p.defaultRate = AppConstants.videoStageRate
                player = p
                hasVideo = true
            }
            try director?.install(player: player, assets: assets, pattern: pattern)
            var s = VideoStageSession(data: data, difficulty: settings.difficulty)
            if let snap = restoring {
                s = VideoStageSession(data: data, difficulty: settings.difficulty, restoring: snap)
                restoring = nil
                isPaused = true
                started = s.phase != .ready
                if case .failed(let sec) = s.phase { failedSection = sec }
            }
            session = s
            results = s.results
            seek(to: s.time, play: false)
            loadState = .ready
            sound.start()
            if settings.controlMode == .tilt { motion.start() }
            updateHUD(s)
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    // MARK: - 操作

    func start() {
        guard loadState == .ready, !started, var s = session else { return }
        let events = s.start()
        session = s
        started = true
        handle(events)
        player?.play()
        if settings.controlMode == .tilt { motion.calibrate() }
    }

    func retrySection() {
        guard var s = session, s.isFailed else { return }
        s.respawn()
        session = s
        failedSection = nil
        sound.play(.go, gain: 0.7)
        seek(to: s.time, play: true)
        showBanner(s)
        save()
    }

    func pause() {
        guard loadState == .ready, !isPaused else { return }
        isPaused = true
        countdown = nil
        player?.pause()
        save()
    }

    func resume() {
        guard isPaused, countdown == nil else { return }
        if !started || failedSection != nil || cleared {
            isPaused = false
            return
        }
        countdown = 3
        sound.play(.countdown)
        Task { [weak self] in
            for n in [2, 1] {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let self, self.countdown != nil else { return }
                self.countdown = n
                self.sound.play(.countdown)
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, self.countdown != nil else { return }
            self.countdown = nil
            self.isPaused = false
            self.sound.play(.go, gain: 0.8)
            if let s = self.session { self.seek(to: s.time, play: true) }
        }
    }

    func tearDown() {
        player?.pause()
        motion.stop()
        director?.tearDown()
    }

    var suspendedGame: SuspendedGame? {
        guard let s = session, started, !cleared else { return nil }
        return SuspendedGame(stageID: course.id, flight: nil, video: s.snapshot, savedAt: .now)
    }

    private func save() {
        if let g = suspendedGame { onSnapshot?(g) }
    }

    private func seek(to seconds: Float, play: Bool) {
        guard let player else { return }
        seeking = true
        player.pause()
        player.seek(to: CMTime(seconds: Double(seconds), preferredTimescale: 600), toleranceBefore: .zero,
                    toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.seeking = false
                if play { self?.player?.play() }
            }
        }
    }

    // MARK: - 毎コマ

    private func frame(_ rawDT: Float) {
        guard loadState == .ready, var s = session else { return }
        let dt = min(rawDT, 1.0 / 20.0)
        let input = currentInput()
        smoothed.turn = mix(smoothed.turn, input.turn, approach(12, dt))
        smoothed.pitch = mix(smoothed.pitch, input.pitch, approach(12, dt))

        // 見るだけの区間(ランプの場面)では, じゅうたんを消す.
        let want: Float = (s.currentSection.playable || !started) && !cleared ? 1 : 0
        carpetVisible = mix(carpetVisible, want, approach(3, dt))

        if !isPaused, started, s.phase == .playing, !seeking {
            // 映像の時刻に合わせて進める(映像が無いときは, 画面の時間で).
            var step = dt * AppConstants.videoStageRate
            if let player, player.timeControlStatus == .playing {
                let t = Float(player.currentTime().seconds)
                step = clamp(t - s.time, 0, 0.1 * AppConstants.videoStageRate)
            } else if player != nil {
                step = 0
            }
            let events = s.advance(by: step, input: smoothed)
            session = s
            handle(events)
        }
        if cleared, !finished, let player {
            // 最後の区間のあとは, 映像の終わり(スペシャルサンクス)まで流してからエンディングへ.
            let end = player.currentItem?.duration.seconds ?? 0
            if end.isFinite, player.currentTime().seconds >= end - 0.2 || player.timeControlStatus == .paused {
                finished = true
            }
        } else if cleared, !finished, player == nil {
            finished = true
        }
        director?.render(session: s, carpetVisible: carpetVisible, dt: isPaused ? 0 : dt)

        hudTimer += dt
        if hudTimer > 1.0 / 15.0 {
            hudTimer = 0
            updateHUD(s)
        }
        saveTimer += dt
        if saveTimer > 5, started, !isPaused {
            saveTimer = 0
            save()
        }
    }

    private func updateHUD(_ s: VideoStageSession) {
        let sec = s.currentSection
        let ids = s.data.targets(inSection: s.section)
        hud.sectionTitle = sec.title
        hud.place = sec.place
        hud.section = s.section
        hud.sectionCount = s.data.sections.count
        hud.playable = sec.playable
        hud.hits = s.hitCount(inSection: s.section)
        hud.total = ids.count
        hud.need = Int((Float(ids.count) * s.clearRatio(sec)).rounded(.up))
        hud.score = s.score
        hud.combo = s.combo.current
    }

    private func currentInput() -> FlightInput {
        var raw: FlightInput
        switch settings.controlMode {
        case .drag: raw = FlightInput(turn: dragStick.x, pitch: -dragStick.y)
        case .tilt: raw = motion.input(sensitivity: 1)
        }
        let k = Float(settings.sensitivity)
        raw.turn = clamp(raw.turn * k, -1, 1)
        // 上下は自動(VideoStageSession.autoVertical)なので, 上下の入力は使わない.
        raw.pitch = 0
        return raw
    }

    private func handle(_ events: [VideoStageSession.Event]) {
        guard let s = session else { return }
        for e in events {
            switch e {
            case .hit(let index, let boost, let combo):
                director?.hitBurst(at: s.data.targets[index])
                sound.play(boost ? .ringPerfect : .ring)
                if combo >= 3 { sound.play(.combo, gain: 0.6) }
            case .miss:
                break
            case .sectionStarted:
                showBanner(s)
            case .sectionCleared(let r):
                results.removeAll { $0.index == r.index }
                results.append(r)
                onSectionCleared?(r)
                if s.data.sections[r.index].playable { sound.play(.checkpoint, gain: 0.7) }
                save()
            case .failed(let sec):
                failedSection = sec
                player?.pause()
                sound.play(.fail)
                save()
            case .cleared:
                cleared = true
                sound.play(.finish)
                onCleared?(s.score)
            }
        }
    }

    private func showBanner(_ s: VideoStageSession) {
        let sec = s.currentSection
        banner = ("\(s.section + 1)/\(s.data.sections.count)  \(sec.title)", sec.hint)
        let current = banner?.title
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self?.banner?.title == current { self?.banner = nil }
        }
    }
}
