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
    /// Whether the song plays behind the singer; off once it seems to be in the way.
    @ObservationIgnored private var playsBehind = true
    @ObservationIgnored private var heardWords = false
    @ObservationIgnored private var songMoved = Date.now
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
        guard !(ears is Ears) || (Access.micOK && Access.speechOK) else { return cannotListen() }
        do { try ears.open() } catch { cannotListen() }
    }

    /// iOS switches the microphone off when headphones go in or out, for one.
    private func soundChanged() {
        guard running, phase != .won, !deaf, !ears.isOpen else { return }
        if phase == .turn { return micDied() }
        try? ears.open()
        if phase == .song { ears.measureSong(true) }
    }

    private func micDied() {
        failures += 1
        if failures >= 3 { cannotListen() } else { recover() }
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
        ears.endTurn()
        recorder?.endTurn()
        level = 0
        if player == nil {
            player = try? AVAudioPlayer(contentsOf: Files.audio(ring.song))
            player?.currentTime = ring.song.start
        }
        player?.setVolume(1, fadeDuration: 0)
        player?.play()
        ears.measureSong(true)
        enter(.song)
    }

    func singNow() {
        guard phase == .song, !deaf else { return }
        hint = nil
        enter(.countdown(3))
        ears.measureSong(false)
        player?.setVolume(0, fadeDuration: 2.2)
        tap(.light)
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
        heardWords = false
        let from = turnStart
        let volume = ears.startTurn(lines: matcher.lines.filter { !$0.done }.map(\.text), withSong: playsBehind)
        // The video always gets the song, also when it has to be silent in the room.
        recorder?.beginTurn(songStart: playBehind(from: from, volume: volume), songAt: from - backing.from)
        #if DEBUG
        if camera == nil, let recorder { Demo.film(into: recorder) }
        #endif
    }

    /// Plays the song quietly from `seconds`, and returns when that is heard on the phone's clock.
    private func playBehind(from seconds: Double, volume: Float) -> CMTime {
        songMoved = .now
        var delay = 0.0
        if let player {
            player.pause()
            player.currentTime = seconds
            player.setVolume(volume, fadeDuration: 0)
            if volume > 0 {
                delay = 0.1
                player.play(atTime: player.deviceCurrentTime + delay)
                delay += AVAudioSession.sharedInstance().outputLatency
            }
        }
        return CMClockGetHostTimeClock().time + CMTime(seconds: delay, preferredTimescale: 48_000)
    }

    private func endTurn() {
        // Not a single word: maybe the song is in the way, so the next turn is without it.
        if !heardWords { playsBehind = false }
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
            }
        case .turn:
            level *= 0.93
            if inPhase > 1.5, !ears.isAlive { return micDied() }
            if playsBehind, let player, now.timeIntervalSince(songMoved) > 1, !player.isPlaying || player.currentTime >= backing.to {
                recorder?.songRestarted(at: playBehind(from: backing.from, volume: player.volume))
            }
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
        heardWords = true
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
        player?.setVolume(0, fadeDuration: 0.9)
        recorder?.fadeSong()
        withAnimation(.spring(duration: 0.6)) { enter(.won) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if !ring.isPractice { AppModel.shared.sung(ring) }
        makeVideo()
    }

    /// Lets the camera run a moment longer, for the smile at the end.
    private func makeVideo() {
        guard let recorder, !gaveUp else {
            player?.stop()
            return ears.close()
        }
        isMakingVideo = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            recorder.endTurn()
            let made = await recorder.finish()
            camera?.stop()
            player?.stop()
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
