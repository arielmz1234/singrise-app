import AVFoundation
import SingCore

/// The piece of the song that plays quietly behind the singer, and goes under the voice in the video.
struct Backing: Sendable {
    var file: URL
    var from: Double
    /// Where it goes back to `from`.
    var to: Double

    init(file: URL, from: Double, to: Double) {
        (self.file, self.from, self.to) = (file, from, to)
    }

    init(_ song: Song) {
        self.init(file: Files.audio(song), from: song.start, to: min(song.loopEnd, song.start + 120))
    }

    /// The whole piece as one channel of sound.
    func samples(rate: Double) throws -> [Float] {
        let input = try AVAudioFile(forReading: file)
        let format = input.processingFormat
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: mono) else { throw CocoaError(.fileReadUnknown) }
        converter.downmix = true
        input.framePosition = min(max(0, AVAudioFramePosition(from * format.sampleRate)), input.length)
        var left = AVAudioFrameCount(min(max(0, to - from) * format.sampleRate, Double(input.length - input.framePosition)))
        var out: [Float] = []
        while true {
            guard let piece = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 16384) else { throw CocoaError(.fileReadUnknown) }
            let status = converter.convert(to: piece, error: nil) { count, status in
                let size = min(count, left)
                guard size > 0, let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size),
                      (try? input.read(into: chunk, frameCount: size)) != nil, chunk.frameLength > 0 else {
                    status.pointee = .endOfStream
                    return nil
                }
                left -= min(left, chunk.frameLength)
                status.pointee = .haveData
                return chunk
            }
            out.append(contentsOf: UnsafeBufferPointer(start: piece.floatChannelData![0], count: Int(piece.frameLength)))
            if status != .haveData { return out }
        }
    }
}
