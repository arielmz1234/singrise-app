import AVFoundation
import SingCore

/// Cuts the bit of the song that iOS plays on the lock screen. Alarm sounds have to be short and
/// uncompressed, so the MP3 itself can't be used.
enum Clip {
    static func name(_ song: Song) -> String { "\(song.id.uuidString)-\(Int(song.start * 10)).caf" }

    /// The clip's file name, or nil if the song can't be read; then the alarm uses the standard sound.
    static func make(for song: Song) async -> String? {
        let name = name(song), from = Files.audio(song), to = Files.sounds.appending(path: name)
        let start = song.start
        if FileManager.default.fileExists(atPath: to.path) { return name }
        return await Task.detached(priority: .userInitiated) {
            do {
                try cut(from, to: to, start: start, length: Song.ringLength)
                return name
            } catch {
                return nil
            }
        }.value
    }

    nonisolated static func cut(_ from: URL, to: URL, start: Double, length: Double) throws {
        let part = to.deletingPathExtension().appendingPathExtension("part.caf")
        try? FileManager.default.removeItem(at: part)
        do {
            let input = try AVAudioFile(forReading: from)
            let format = input.processingFormat
            let output = try AVAudioFile(forWriting: part, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            input.framePosition = min(max(0, AVAudioFramePosition(start * format.sampleRate)), max(0, input.length - 1))
            var left = AVAudioFrameCount(min(length * format.sampleRate, Double(input.length - input.framePosition)))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32768) else { throw CocoaError(.fileReadUnknown) }
            var wrote = false
            while left > 0 {
                try input.read(into: buffer, frameCount: min(left, buffer.frameCapacity))
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
                wrote = true
                left -= min(left, buffer.frameLength)
            }
            guard wrote else { throw CocoaError(.fileReadCorruptFile) }
        }
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: part, to: to)
    }

    static func tidy(keeping songs: [Song]) {
        let keep = Set(songs.map(name))
        for file in (try? FileManager.default.contentsOfDirectory(atPath: Files.sounds.path)) ?? []
        where file.hasSuffix(".caf") && !keep.contains(file) {
            try? FileManager.default.removeItem(at: Files.sounds.appending(path: file))
        }
    }
}
