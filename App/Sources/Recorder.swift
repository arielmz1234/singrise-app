import AVFoundation
import CoreImage
import UIKit
import SingCore

/// Films the singing: the selfie picture with the lyrics on it, and the singer's voice with the song
/// quietly under it. Only the
/// singer's turns are kept, joined together. The file stays on the phone and is deleted when the
/// singing screen closes, unless it was shared or saved.
final class Recorder: @unchecked Sendable {
    static let size = CGSize(width: 720, height: 1280)
    private static let rate = 48_000.0

    private let queue = DispatchQueue(label: "recorder", qos: .userInitiated)
    private let images = CIContext(options: [.cacheIntermediates: false])
    private let sound = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var frames: AVAssetWriterInputPixelBufferAdaptor?
    private var words: CIImage?
    private var converter: AVAudioConverter?

    private var isOn = false
    /// When this turn's first frame was taken, on the phone's clock.
    private var turnStart: CMTime?
    /// Where this turn begins in the finished video.
    private var base = CMTime.zero
    private var end = CMTime.zero
    private var hasPicture = false

    /// The song under the voice, and how loud the recording is by itself.
    private var song: [Float] = []
    private var songLoudness: Float = 0
    /// When the song started this turn on the phone's clock, and from which sample.
    private var songStart: CMTime?
    private var songFrom = 0
    private var songAt: Int?
    private var songGain: Float = 0
    private var isFading = false
    private var voice: Float = 0.1

    static var folder: URL { FileManager.default.temporaryDirectory.appending(path: "Performances") }
    static func deleteAll() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Turns

    /// Reads the song beforehand, so filming never waits for it.
    func load(_ backing: Backing) {
        Task.detached(priority: .userInitiated) { [self] in
            guard let samples = try? backing.samples(rate: Self.rate), !samples.isEmpty else { return }
            let loudness = Self.loudness(samples)
            queue.async { [self] in (song, songLoudness) = (samples, loudness) }
        }
    }

    /// `songStart` is when the song began behind the singer, at `seconds` into the loaded piece; nil if it's silent.
    func beginTurn(songStart: CMTime? = nil, songAt seconds: Double = 0) {
        queue.async { [self] in
            self.songStart = songStart
            songFrom = Int(seconds * Self.rate)
            songAt = nil
            songGain = 0
            isFading = false
            // iOS ends a recording when the app goes to the background; start a new one then.
            if writer == nil || writer?.status != .writing { open() }
            base = end
            turnStart = nil
            isOn = writer != nil
        }
    }

    /// The song went back to its start behind the singer.
    func songRestarted(at start: CMTime) {
        queue.async { [self] in (songStart, songFrom, songAt) = (start, 0, nil) }
    }

    func endTurn() {
        queue.async { [self] in isOn = false }
    }

    func fadeSong() {
        queue.async { [self] in isFading = true }
    }

    func show(_ picture: UIImage) {
        guard let cg = picture.cgImage else { return }
        queue.async { [self] in words = CIImage(cgImage: cg) }
    }

    /// The finished video, or nil if there was nothing to film.
    func finish() async -> URL? {
        await withCheckedContinuation { done in
            queue.async { [self] in
                isOn = false
                guard let writer, writer.status == .writing, hasPicture else {
                    self.writer?.cancelWriting()
                    self.writer = nil
                    return done.resume(returning: nil)
                }
                self.writer = nil
                video?.markAsFinished()
                audio?.markAsFinished()
                writer.endSession(atSourceTime: end)
                let result = Finished(writer: writer)
                writer.finishWriting { done.resume(returning: result.writer.status == .completed ? result.writer.outputURL : nil) }
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            isOn = false
            if writer?.status == .writing { writer?.cancelWriting() }
            writer = nil
        }
    }

    private struct Finished: @unchecked Sendable { var writer: AVAssetWriter }

    private func open() {
        writer = nil
        converter = nil
        hasPicture = false
        end = .zero
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let url = Self.folder.appending(path: "Singrise \(UUID().uuidString.prefix(8)).mp4")
        guard let new = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Self.size.width,
            AVVideoHeightKey: Self.size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000],
        ])
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000,
        ])
        new.shouldOptimizeForNetworkUse = true
        v.expectsMediaDataInRealTime = true
        a.expectsMediaDataInRealTime = true
        guard new.canAdd(v), new.canAdd(a) else { return }
        new.add(v)
        new.add(a)
        frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.size.width,
            kCVPixelBufferHeightKey as String: Self.size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        guard new.startWriting() else { return }
        new.startSession(atSourceTime: .zero)
        (writer, video, audio) = (new, v, a)
    }

    // MARK: Picture and sound

    private struct Frame: @unchecked Sendable { var buffer: CVPixelBuffer }

    /// A camera frame, upright and mirrored like the screen. `time` is on the phone's clock.
    func add(frame: CVPixelBuffer, at time: CMTime) {
        let frame = Frame(buffer: frame)
        queue.async { [self] in
            guard isOn, let video, let frames, let pool = frames.pixelBufferPool, writer?.status == .writing, video.isReadyForMoreMediaData else { return }
            let start = turnStart ?? time
            let at = base + (time - start)
            guard at >= end || !hasPicture else { return }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let made else { return }
            var picture = CIImage(cvPixelBuffer: frame.buffer)
            let scale = max(Self.size.width / picture.extent.width, Self.size.height / picture.extent.height)
            picture = picture.transformed(by: .init(scaleX: scale, y: scale))
            picture = picture.transformed(by: .init(translationX: (Self.size.width - picture.extent.width) / 2 - picture.extent.minX,
                                                    y: (Self.size.height - picture.extent.height) / 2 - picture.extent.minY))
            if let words { picture = words.composited(over: picture) }
            images.render(picture, to: made, bounds: CGRect(origin: .zero, size: Self.size), colorSpace: CGColorSpaceCreateDeviceRGB())
            guard frames.append(made, withPresentationTime: at) else { return }
            turnStart = start
            hasPicture = true
            end = max(end, at + CMTime(value: 1, timescale: 30))
        }
    }

    private struct Sound: @unchecked Sendable { var buffer: AVAudioPCMBuffer }

    /// What the microphone heard. Called on the audio thread, which reuses the buffer, so it's copied.
    func add(sound buffer: AVAudioPCMBuffer, at time: AVAudioTime) {
        guard time.isHostTimeValid, buffer.frameLength > 0, let from = buffer.floatChannelData?[0],
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return }
        copy.frameLength = buffer.frameLength
        copy.floatChannelData![0].update(from: from, count: Int(buffer.frameLength))
        let mine = Sound(buffer: copy), at = CMClockMakeHostTimeFromSystemUnits(time.hostTime)
        queue.async { [self] in
            guard isOn, let turnStart, at >= turnStart, let audio, writer?.status == .writing, audio.isReadyForMoreMediaData,
                  let ready = resampled(mine.buffer) else { return }
            addSong(to: ready, at: at)
            guard let sample = Self.sample(ready, at: base + (at - turnStart)) else { return }
            if audio.append(sample) { end = max(end, base + (at - turnStart) + sample.duration) }
        }
    }

    private static func loudness(_ sound: some Collection<Float>) -> Float {
        sound.isEmpty ? 0 : sqrt(sound.reduce(0) { $0 + $1 * $1 } / Float(sound.count))
    }

    /// Puts the song under the voice where the singer heard it, always a good deal quieter than them.
    private func addSong(to buffer: AVAudioPCMBuffer, at time: CMTime) {
        guard let songStart, !song.isEmpty, songLoudness > 0, let out = buffer.floatChannelData?[0] else { return }
        let count = Int(buffer.frameLength)
        let now = Self.loudness(UnsafeBufferPointer(start: out, count: count))
        if now > 0.01 { voice += (now - voice) * 0.05 }
        let goal = isFading ? 0 : min(0.08, max(0.015, voice * 0.4)) / songLoudness
        // Runs on by itself, so small wobbles in the clock can't be heard as clicks.
        let exact = songFrom + Int(((time - songStart).seconds * Self.rate).rounded())
        var at = songAt ?? exact
        if abs(at - exact) > Int(Self.rate * 0.03) { at = exact }
        for i in 0..<count {
            songGain += (goal - songGain) * 0.00007
            if at + i >= 0 { out[i] = max(-1, min(1, out[i] + song[(at + i) % song.count] * songGain)) }
        }
        songAt = at + count
    }

    private func resampled(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format.sampleRate == sound.sampleRate { return buffer }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: sound) }
        let room = AVAudioFrameCount(Double(buffer.frameLength) * sound.sampleRate / buffer.format.sampleRate) + 64
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: sound, frameCapacity: room) else { return nil }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        return out.frameLength > 0 ? out : nil
    }

    private static func sample(_ buffer: AVAudioPCMBuffer, at time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: buffer.format.formatDescription, sampleCount: CMItemCount(buffer.frameLength),
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
                             sampleBufferOut: &out)
        guard let out, CMSampleBufferSetDataBufferFromAudioBufferList(out, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                                      flags: 0, bufferList: buffer.audioBufferList) == noErr else { return nil }
        return out
    }
}

/// The lyrics as they appear on the video.
@MainActor
enum VideoWords {
    static func draw(_ lines: [SingMatcher.Line], current: Int?, title: String) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: Recorder.size, format: format).image { context in
            let size = Recorder.size, side: CGFloat = 44, width = size.width - 2 * side
            let shade = CGGradient(colorsSpace: nil, colors: [UIColor(Theme.night).withAlphaComponent(0).cgColor,
                                                              UIColor(Theme.night).withAlphaComponent(0.85).cgColor] as CFArray, locations: nil)!
            context.cgContext.drawLinearGradient(shade, start: CGPoint(x: 0, y: size.height * 0.45), end: CGPoint(x: 0, y: size.height), options: [])

            let from = max(0, min((current ?? lines.count) - 1, lines.count - 4))
            let texts = lines.indices.filter { $0 >= from && $0 < from + 4 }.map { styled(lines[$0], focused: $0 == current) }
            let heights = texts.map { ceil($0.boundingRect(with: CGSize(width: width, height: 1000), options: [.usesLineFragmentOrigin], context: nil).height) }
            var y = size.height - 120 - heights.reduce(0) { $0 + $1 + 18 }
            for (text, height) in zip(texts, heights) {
                text.draw(with: CGRect(x: side, y: y, width: width, height: height), options: [.usesLineFragmentOrigin], context: nil)
                y += height + 18
            }
            let stamp = "\(Date.now.formatted(date: .omitted, time: .shortened))  ·  \(title)  ·  Singrise"
            NSAttributedString(string: stamp, attributes: [.font: UIFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: UIColor(Theme.cream)])
                .draw(with: CGRect(x: side, y: size.height - 84, width: width, height: 40), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }

    private static func styled(_ line: SingMatcher.Line, focused: Bool) -> NSAttributedString {
        let style = NSMutableParagraphStyle(), rtl = line.text.isRightToLeft
        style.alignment = rtl ? .right : .left
        style.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 10
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.6)
        let out = NSMutableAttributedString(string: line.text, attributes: [
            .font: UIFont.systemFont(ofSize: focused ? 52 : 36, weight: focused ? .black : .bold, width: .expanded),
            .foregroundColor: line.done ? UIColor(Theme.sun) : UIColor(Theme.cream).withAlphaComponent(focused ? 1 : 0.65),
            .paragraphStyle: style, .shadow: shadow,
        ])
        for word in line.words where word.lit && !line.done {
            out.addAttribute(.foregroundColor, value: UIColor(Theme.sun), range: NSRange(word.range, in: line.text))
        }
        return out
    }
}
