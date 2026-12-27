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
    /// Gets ready for one turn, with the song that will play behind it.
    func open(playing backing: Backing) throws
    func close()
    /// Starts listening, and the song at `seconds`. Returns when the song starts on the phone's
    /// clock, or nil if it can't play behind the singer.
    func startTurn(lines: [String], songAt seconds: Double) -> CMTime?
    func endTurn()
    func fadeSong()
}

/// The microphone and Apple's speech recognition. The song plays through the same engine as the
/// microphone, so iOS can take it out of what the microphone hears, as it does in phone calls.
/// Otherwise the singer on the recording would sing the alarm off.
final class Ears: Listening, @unchecked Sendable {
    var onHeard: (@MainActor (String) -> Void)?
    var onLevel: (@MainActor (Float) -> Void)?
    var onFailed: (@MainActor () -> Void)?
    var onSound: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)?

    private var engine: AVAudioEngine?
    private var backing: Backing?
    private var songFile: AVAudioFile?
    private var songNode: AVAudioPlayerNode?
    private static let songVolume: Float = 0.35
    /// Whatever is left of the song after iOS removed it is quieter than this, and isn't listened to.
    private static let echoFloor: Float = -50
    private var gated = false
    private var lastVoice = Date.distantPast
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var turn = 0

    var isOpen: Bool { engine?.isRunning ?? false }

    func open(playing backing: Backing) throws {
        do { try open(backing) } catch { try open(nil) }
    }

    /// Without echo removal the song stays silent while someone sings.
    private func open(_ backing: Backing?) throws {
        close()
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        if let backing {
            // Has to come before anything else touches the engine.
            try input.setVoiceProcessingEnabled(true)
            let file = try AVAudioFile(forReading: backing.file), node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
            (self.backing, songFile, songNode) = (backing, file, node)
        }
        gated = backing != nil
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw SongImport.Failure(errorDescription: "The microphone isn't available.")
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, time in
            guard let self, let voice = Self.mono(buffer) else { return }
            onSound?(voice, time)
            take(voice)
        }
        engine.prepare()
        try engine.start()
    }

    func close() {
        endTurn()
        songNode?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        (engine, backing, songFile, songNode) = (nil, nil, nil, nil)
    }

    /// Echo removal can hand over several channels; the first one is the voice.
    private static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format.channelCount == 1 { return buffer }
        guard let from = buffer.floatChannelData?[0], buffer.frameLength > 0, !buffer.format.isInterleaved,
              let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return nil }
        out.frameLength = buffer.frameLength
        out.floatChannelData![0].update(from: from, count: Int(buffer.frameLength))
        return out
    }

    private func startSong(at seconds: Double) -> CMTime? {
        guard let backing, let songFile, let songNode, isOpen else { return nil }
        let rate = songFile.processingFormat.sampleRate
        func frame(_ s: Double) -> AVAudioFramePosition { min(max(0, AVAudioFramePosition(s * rate)), songFile.length) }
        let start = frame(backing.from), end = frame(backing.to)
        guard end - start > AVAudioFramePosition(rate) else { return nil }
        // Round and round for longer than a turn can last.
        var from = min(max(start, frame(seconds)), end - 1), queued = 0.0
        while queued < 60 {
            songNode.scheduleSegment(songFile, startingFrame: from, frameCount: AVAudioFrameCount(end - from), at: nil, completionHandler: nil)
            queued += Double(end - from) / rate
            from = start
        }
        let at = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.15)
        songNode.volume = Self.songVolume
        songNode.play(at: AVAudioTime(hostTime: at))
        return CMClockMakeHostTimeFromSystemUnits(at)
    }

    func fadeSong() {
        guard let node = songNode else { return }
        Task { @MainActor in
            for step in (0..<15).reversed() {
                node.volume = Self.songVolume * Float(step) / 15
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let request = request
        lock.unlock()
        guard let request, let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let db = 10 * log10(max(sum / Float(buffer.frameLength), 1e-9))
        if gated {
            if db > Self.echoFloor { lastVoice = .now }
            if Date.now.timeIntervalSince(lastVoice) > 0.7 {
                // The video keeps its own copy, so this only silences what's listened to.
                for i in 0..<Int(buffer.frameLength) { data[i] = 0 }
            }
        }
        request.append(buffer)
        // -55 dB is a quiet room, -15 dB is belting it out.
        let level = min(1, max(0, (db + 55) / 40))
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onLevel?(level) } }
    }

    func startTurn(lines: [String], songAt seconds: Double) -> CMTime? {
        endTurn()
        listen(for: lines)
        return startSong(at: seconds)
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
