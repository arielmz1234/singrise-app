import AVFoundation
import NaturalLanguage
import Speech
import SingCore

/// Something that listens: the microphone, or a stand-in for tests.
protocol Listening: AnyObject {
    var onHeard: (@MainActor (String) -> Void)? { get set }
    var onLevel: (@MainActor (Float) -> Void)? { get set }
    var onFailed: (@MainActor () -> Void)? { get set }
    /// Raw sound for the video, on the audio thread.
    var onSound: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)? { get set }
    var isOpen: Bool { get }
    /// Whether the microphone is really sending sound, and not just switched on.
    var isAlive: Bool { get }
    func open() throws
    func close()
    /// While the song plays at full volume, notes how loudly the microphone picks it up.
    func measureSong(_ on: Bool)
    /// Starts listening. Returns how loud the song may play behind the singer, 0 to 1.
    func startTurn(lines: [String], withSong: Bool) -> Float
    func endTurn()
}

/// The microphone and Apple's speech recognition. The microphone is on the whole time and used
/// plainly: iOS's echo removal (voice processing) left it dead on a real iPhone. The song behind
/// the singer comes from the ordinary player instead, so quietly that anything as soft as the song
/// can be ignored. Otherwise the singer on the recording would sing the alarm off.
final class Ears: Listening, @unchecked Sendable {
    var onHeard: (@MainActor (String) -> Void)?
    var onLevel: (@MainActor (Float) -> Void)?
    var onFailed: (@MainActor () -> Void)?
    var onSound: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)?

    private var engine: AVAudioEngine?
    /// How loudly the song may reach the microphone during a turn, in dB. A voice is well above it.
    private static let songLevel: Float = -40
    private let lock = NSLock()
    // Shared with the audio thread, behind the lock.
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var floor: Float?
    private var lastVoice = Date.distantPast
    private var lastSound = Date.distantPast
    private var isMeasuring = false
    private var songLevels: [Float] = []

    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var turn = 0

    var isOpen: Bool { engine?.isRunning ?? false }
    var isAlive: Bool { isOpen && lock.withLock { Date.now.timeIntervalSince(lastSound) < 1 } }

    func open() throws {
        close()
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SongImport.Failure(errorDescription: "The microphone isn't available.")
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, time in
            self?.onSound?(buffer, time)
            self?.take(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    func close() {
        endTurn()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    func measureSong(_ on: Bool) {
        lock.withLock {
            isMeasuring = on
            if on { songLevels = [] }
        }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let db = 10 * log10(max(sum / Float(buffer.frameLength), 1e-9))
        lock.lock()
        // A dead microphone can keep sending perfect silence.
        if sum > 0 { lastSound = .now }
        if isMeasuring, songLevels.count < 600 { songLevels.append(db) }
        var isSong = false
        if let floor {
            if db > floor { lastVoice = .now }
            isSong = Date.now.timeIntervalSince(lastVoice) > 0.7
        }
        let request = request
        lock.unlock()
        guard let request else { return }
        if isSong {
            // The video took its own copy, so this only silences what's listened to.
            for c in 0..<Int(buffer.format.channelCount) {
                for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![c][i] = 0 }
            }
        }
        request.append(buffer)
        // -55 dB is a quiet room, -15 dB is belting it out.
        let level = isSong ? 0 : min(1, max(0, (db + 55) / 40))
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onLevel?(level) } }
    }

    func startTurn(lines: [String], withSong: Bool) -> Float {
        endTurn()
        var volume: Float = 0
        lock.withLock {
            floor = nil
            lastVoice = .distantPast
            guard withSong else { return }
            let levels = songLevels.sorted()
            // Nearly the loudest it got. Without enough to go by, assume the speaker is loud.
            let loud = levels.count >= 20 ? levels[levels.count * 9 / 10] : -18
            volume = min(0.3, max(0.06, pow(10, (Self.songLevel - loud) / 20)))
            floor = min(-30, max(-36, loud + 20 * log10(volume) + 4))
        }
        listen(for: lines)
        return volume
    }

    private func listen(for lines: [String]) {
        turn += 1
        let mine = turn
        if recognizer == nil { recognizer = Self.recognizer(for: lines) }
        guard let recognizer, recognizer.isAvailable else {
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onFailed?() } }
            return
        }
        let new = SFSpeechAudioBufferRecognitionRequest()
        new.shouldReportPartialResults = true
        new.taskHint = .dictation
        new.addsPunctuation = false
        new.contextualStrings = lines
        new.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        lock.lock()
        request = new
        lock.unlock()
        task = recognizer.recognitionTask(with: new) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            // 1110 and 203 only mean nobody has said anything yet; the turn's own clock handles that.
            let failed = error.map { ![1110, 203].contains(($0 as NSError).code) } ?? false
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.turn == mine else { return }
                    if let text { self.onHeard?(text) } else if failed { self.onFailed?() }
                }
            }
        }
    }

    func endTurn() {
        turn += 1
        lock.lock()
        let old = request
        request = nil
        lock.unlock()
        old?.endAudio()
        task?.cancel()
        task = nil
    }

    /// Listens in the language of the lyrics.
    private static func recognizer(for lines: [String]) -> SFSpeechRecognizer? {
        let guess = NLLanguageRecognizer()
        guess.processString(lines.joined(separator: "\n"))
        if let language = guess.dominantLanguage?.rawValue,
           (guess.languageHypotheses(withMaximum: 1).first?.value ?? 0) > 0.5 {
            // The phone's own region first, so British singers get British English.
            let own = Locale.preferredLanguages.first { $0.hasPrefix(language) }
            let all = SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted()
            let usual = ["en": "en-US", "es": "es-ES", "fr": "fr-FR", "pt": "pt-BR", "de": "de-DE", "he": "he-IL", "ar": "ar-SA"]
            let tries = [own, usual[language], all.first { $0.hasPrefix(language) }].compactMap { $0 }
            for id in tries { if let r = SFSpeechRecognizer(locale: Locale(identifier: id)) { return r } }
        }
        return SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }
}

/// Permissions the singing screen needs, asked for while setting the alarm and never at 7 in the morning.
enum Access {
    static var micOK: Bool { AVAudioApplication.shared.recordPermission == .granted }
    static var speechOK: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }
    static var cameraOK: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    static func askMic() async -> Bool { await AVAudioApplication.requestRecordPermission() }
    static func askCamera() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }
    static func askSpeech() async -> Bool {
        await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
    }
}
