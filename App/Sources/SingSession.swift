import AVFoundation
import Observation
import SwiftUI
import UIKit
import SingCore

/// Runs the singing screen. First the song plays out loud and nobody is listening. On your turn it
/// starts again, quietly behind you, while the app listens.
@MainActor @Observable
final class SingSession {
    enum Phase: Equatable { case song, countdown(Int), turn, won }

    let ring: RingNow
    private(set) var phase = Phase.song
    private(set) var matcher: SingMatcher
    private(set) var level: Float = 0
    private(set) var musicLine: Int?
    private(set) var hint: String?
    /// Shown after a few tries, or straight away if the phone can't listen.
    private(set) var canGiveUp = false
    private(set) var gaveUp = false
    /// The finished performance, once it's ready to share.
    private(set) var video: URL?
    private(set) var isMakingVideo = false
    private(set) var isDark = false

    let camera: Camera?
    @ObservationIgnored private let recorder: Recorder?

    @ObservationIgnored private let ears: Listening
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var watchers: [NSObjectProtocol] = []
    @ObservationIgnored private var phaseStart = Date.now
    @ObservationIgnored private var lastWord = Date.now
    @ObservationIgnored private var lastBeat = Date.distantPast
    @ObservationIgnored private var loudest: Float = 0
    @ObservationIgnored private var turns = 0
    /// How long someone has sung since the last word the phone understood.
    @ObservationIgnored private var sungSince: TimeInterval = 0
    @ObservationIgnored private var lastLevel = Date.distantPast
    @ObservationIgnored private var deaf = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var running = false

    private let songTime: TimeInterval
    /// Time to find the light switch.
    private static let darkTime: TimeInterval = 30
    /// How long nobody has to sing before the turn is over; longer for songs with long gaps.
    private let quietLimit: TimeInterval
    private let backing: Backing
    /// Apple stops listening after a minute.
    private static let turnLimit: TimeInterval = 50

    init(ring: RingNow, ears: Listening) {
        self.ring = ring
        self.ears = ears
        matcher = SingMatcher(lines: ring.song.part.map(\.text), effort: ring.effort)
        songTime = ring.isPractice ? 6 : 12
        let song = ring.song
        backing = Backing(song)
        let times = [song.start] + (song.isSynced ? song.part.compactMap { song.time(of: $0) } : [])
        quietLimit = min(20, max(8, (zip(times, times.dropFirst()).map { $1 - $0 }.max() ?? 0) + 5))
        let hasCamera = Camera.isAvailable
        #if DEBUG
        let films = hasCamera || Demo.isFakeSinging
        #else
        let films = hasCamera
        #endif
        let recorder = films ? Recorder() : nil
        self.recorder = recorder
        camera = hasCamera ? recorder.map(Camera.init) : nil
    }

    // MARK: Start and stop

    func start() {
        guard !running else { return }
        running = true
        UIApplication.shared.isIdleTimerDisabled = true
        ears.onLevel = { [weak self] in self?.heardLevel($0) }
        ears.onHeard = { [weak self] in self?.heard($0) }
        ears.onFailed = { [weak self] in self?.cannotListen() }
        if let recorder {
            ears.onSound = { recorder.add(sound: $0, at: $1) }
            recorder.load(backing)
        }
        camera?.onDark = { [weak self] in self?.isDark = $0 }
        #if DEBUG
        isDark = Demo.isDark
        #endif
        openAudio()
        playSong()
        let center = NotificationCenter.default
        watchers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
                MainActor.assumeIsolated { if ended { self?.recover() } }
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.soundChanged() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.player = nil; self?.recover() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.leftApp() }
            },
        ]
        clock = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        clock?.cancel()
        watchers.forEach(NotificationCenter.default.removeObserver)
        watchers = []
        ears.close()
        camera?.stop()
        recorder?.cancel()
        player?.stop()
        player = nil
        if let video { try? FileManager.default.removeItem(at: video) }
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func openAudio() {
        let session = AVAudioSession.sharedInstance()
        do {
            // The speaker, even with the silent switch on.
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
        } catch {
            // Without the microphone there can still be music.
            try? session.setCategory(.playback)
            try? session.setActive(true)
        }
        if ears is Ears, !Access.micOK || !Access.speechOK { cannotListen() }
    }

    /// Headphones going in or out can stop the microphone in the middle of a turn.
    private func soundChanged() {
        guard running, phase == .turn, !ears.isOpen else { return }
        failures += 1
        if failures >= 3 { cannotListen() } else { playSong() }
    }

    private func recover() {
        guard running, phase != .won else { return }
        deaf = false
        openAudio()
        playSong()
    }

    /// The song carries on if someone leaves without singing.
    private func leftApp() {
        guard phase != .won else { return }
        if ring.isPractice { return stop() }
        playSong()
    }

    // MARK: Turns

    private func enter(_ new: Phase) {
        phase = new
        phaseStart = .now
    }

    private func playSong() {
        guard running else { return }
        ears.close()
        recorder?.endTurn()
        level = 0
        if player == nil {
            player = try? AVAudioPlayer(contentsOf: Files.audio(ring.song))
            player?.currentTime = ring.song.start
        }
        player?.volume = 1
        player?.play()
        enter(.song)
    }

    func singNow() {
        guard phase == .song, !deaf else { return }
        hint = nil
        enter(.countdown(3))
        player?.setVolume(0, fadeDuration: 1.8)
        tap(.light)
    }

    /// Switches from loud music to listening while the countdown is still on.
    private func openEars() {
        player?.pause()
        player?.currentTime = ring.song.start
        do { try ears.open(playing: backing) } catch { cannotListen() }
    }

    /// From the top, or from the line you got stuck on.
    private var turnStart: Double {
        let song = ring.song
        guard song.isSynced, let i = matcher.current, i > 0, song.part.indices.contains(i), let time = song.time(of: song.part[i]) else { return song.start }
        return min(max(song.start, time - 1.5), max(song.start, song.loopEnd - 2))
    }

    private func startTurn() {
        turns += 1
        loudest = 0
        sungSince = 0
        lastWord = .now
        matcher.beginTurn()
        enter(.turn)
        drawWords()
        camera?.levelVideo()
        let from = turnStart
        let songStart = ears.startTurn(lines: matcher.lines.filter { !$0.done }.map(\.text), songAt: from)
        recorder?.beginTurn(songStart: songStart, songAt: from - backing.from)
        #if DEBUG
        if camera == nil, let recorder { Demo.film(into: recorder) }
        #endif
    }

    private func endTurn() {
        hint = loudest < 0.35 ? "I can barely hear you. Louder!" : "Keep going, you're not done yet."
        if turns >= 4 { canGiveUp = true }
        playSong()
    }

    private func tick() {
        let now = Date.now
        if !ring.isPractice, now.timeIntervalSince(lastBeat) > 45 {
            lastBeat = now
            AppModel.shared.stillHere()
        }
        let inPhase = now.timeIntervalSince(phaseStart)
        switch phase {
        case .song:
            if let player {
                if !player.isPlaying || player.currentTime >= ring.song.loopEnd {
                    player.currentTime = ring.song.start
                    player.play()
                }
                musicLine = ring.song.partIndex(at: player.currentTime)
            }
            if inPhase >= (isDark ? max(songTime, Self.darkTime) : songTime), !deaf, UIApplication.shared.applicationState == .active { singNow() }
        case .countdown(let n):
            let left = 3 - Int(inPhase)
            if left <= 0 { startTurn() } else if left != n {
                phase = .countdown(left)
                tap(.light)
                if left == 1 { openEars() }
            }
        case .turn:
            level *= 0.93
            // They sang to the end and the phone missed a line: that's not theirs to fix.
            if matcher.isNearlyDone, now.timeIntervalSince(lastWord) > 2.5, sungSince > 2 || matcher.lines.last?.done == true { return win() }
            if now.timeIntervalSince(lastWord) > quietLimit || inPhase > Self.turnLimit { endTurn() }
        case .won:
            break
        }
    }

    private func heardLevel(_ new: Float) {
        guard phase == .turn else { return }
        level = max(level, new)
        loudest = max(loudest, new)
        if new > 0.35 { sungSince += min(0.4, Date.now.timeIntervalSince(lastLevel)) }
        lastLevel = .now
    }

    private func heard(_ text: String) {
        guard phase == .turn else { return }
        failures = 0
        let done = matcher.lines.filter(\.done).count
        if matcher.hear(text) {
            lastWord = .now
            sungSince = 0
            drawWords()
        }
        if matcher.isFinished { return win() }
        if matcher.lines.filter(\.done).count > done { tap(.medium) }
    }

    private func cannotListen() {
        guard running, phase != .won else { return }
        failures += 1
        if failures < 3 {
            if phase == .turn { return endTurn() }
            if case .countdown = phase { return playSong() }
        }
        deaf = true
        canGiveUp = true
        hint = Access.micOK && Access.speechOK
            ? "I can't listen right now. Hold the button below to stop."
            : "I'm not allowed to listen. Turn on Microphone and Speech Recognition in Settings, or hold the button below."
        if phase != .song { playSong() }
    }

    private func win() {
        ears.endTurn()
        player?.stop()
        ears.fadeSong()
        recorder?.fadeSong()
        withAnimation(.spring(duration: 0.6)) { enter(.won) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if !ring.isPractice { AppModel.shared.sung(ring) }
        makeVideo()
    }

    /// Lets the camera run a moment longer, for the smile at the end.
    private func makeVideo() {
        guard let recorder, !gaveUp else { return ears.close() }
        isMakingVideo = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            recorder.endTurn()
            let made = await recorder.finish()
            camera?.stop()
            ears.close()
            guard running else {
                if let made { try? FileManager.default.removeItem(at: made) }
                return
            }
            // The microphone is off now, so the video plays at full volume.
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            // Long enough to read "Good morning" before the video takes over.
            try? await Task.sleep(for: .seconds(1.3))
            withAnimation { video = made; isMakingVideo = false }
        }
    }

    private func drawWords() {
        guard let recorder else { return }
        recorder.show(VideoWords.draw(matcher.lines, current: matcher.current, title: ring.song.title))
    }

    func giveUp() {
        guard canGiveUp, phase != .won else { return }
        gaveUp = true
        win()
    }

    private func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
