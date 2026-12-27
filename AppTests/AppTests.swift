import AVFoundation
import SingCore
import Testing
import XCTest
@testable import Singrise

@MainActor
struct AppTests {
    private final class Here {}
    private var mp3: URL { Bundle(for: Here.self).url(forResource: "Test Band - Wake Up", withExtension: "mp3")! }

    @Test func addsAnMP3WithItsOwnLyrics() async throws {
        let song = try await SongImport.add(mp3)
        defer { try? FileManager.default.removeItem(at: Files.audio(song)) }
        #expect(song.title == "Wake Up")
        #expect(song.artist == "Test Band")
        #expect(abs(song.duration - 39.6) < 0.5)
        #expect(song.lines.map(\.text) == ["Are you sleeping, are you sleeping", "Brother John, Brother John"])
        #expect(song.isSynced && abs(song.start - 2.07) < 0.01)
    }

    @Test func cutsTheLockScreenSound() async throws {
        var song = try await SongImport.add(mp3)
        defer { try? FileManager.default.removeItem(at: Files.audio(song)) }
        song.pickedStart = 5
        let name = try #require(await Clip.make(for: song))
        let url = Files.sounds.appending(path: name)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        #expect(seconds > 27.5 && seconds < 30)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 44100))
        try file.read(into: buffer)
        let peak = (0..<Int(buffer.frameLength)).map { abs(buffer.floatChannelData![0][$0]) }.max() ?? 0
        #expect(peak > 0.2)
    }

    @Test func refusesWhatItCannotPlay() async throws {
        let junk = FileManager.default.temporaryDirectory.appending(path: "junk.mp3")
        try Data("not a song".utf8).write(to: junk)
        await #expect(throws: (any Error).self) { try await SongImport.add(junk) }
    }

    @Test func builtInSongsAreReady() {
        #expect(Builtin.songs.count == 5)
        #expect(Builtin.songs.last?.title == "עמק הפרחים")
        #expect(Builtin.songs.last?.partStart == 13)
        #expect(Set(Builtin.songs.map(\.id)).count == 5)
        for song in Builtin.songs {
            #expect(song.isSynced && song.part.count >= 4)
            #expect(FileManager.default.fileExists(atPath: Files.audio(song).path))
        }
    }
}

/// Films two turns with a gap between them, and looks at the file that comes out.
final class RecorderTests: XCTestCase {
    @MainActor func testTwoTurnsBecomeOneVideo() async throws {
        let recorder = Recorder()
        var words = SingMatcher(lines: ["השמש עולה לאט מעל הבית שלי", "Good morning to you"], effort: .normal)
        words.hear("השמש עולה")
        recorder.show(VideoWords.draw(words.lines, current: words.current, title: "עמק הפרחים"))
        for turn in 0..<2 {
            recorder.beginTurn()
            for i in 0..<45 {
                recorder.add(frame: try XCTUnwrap(Demo.picture(i + turn * 45)), at: CMClockGetHostTimeClock().time)
                let (sound, time) = try XCTUnwrap(Demo.tone(i))
                recorder.add(sound: sound, at: time)
                try await Task.sleep(for: .milliseconds(33))
            }
            recorder.endTurn()
            try await Task.sleep(for: .seconds(1))
        }
        let made = await recorder.finish()
        let url = try XCTUnwrap(made)
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        XCTAssert(seconds > 2.5 && seconds < 5, "The pause must be cut out, but it's \(seconds) s")
        let video = try await asset.loadTracks(withMediaType: .video), audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        XCTAssertEqual(audio.count, 1)
        let size = try await video[0].load(.naturalSize)
        XCTAssertEqual(size, Recorder.size)
        let maker = AVAssetImageGenerator(asset: asset)
        let frame = try await maker.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
        let picture = XCTAttachment(image: UIImage(cgImage: frame))
        picture.name = "video-frame"
        picture.lifetime = .keepAlways
        add(picture)
        let file = XCTAttachment(contentsOfFile: url)
        file.name = "video"
        file.lifetime = .keepAlways
        add(file)
        Recorder.deleteAll()
    }

    /// The song has to be in the video, in the right place, and quiet.
    @MainActor func testTheSongPlaysUnderTheVoice() async throws {
        let song = try XCTUnwrap(Builtin.songs.first)
        let backing = Backing(file: Files.audio(song), from: 4, to: 12)
        let original = try backing.samples(rate: 48_000)
        XCTAssertEqual(Double(original.count) / 48_000, 8, accuracy: 0.1)

        let recorder = Recorder()
        recorder.load(backing)
        try await Task.sleep(for: .seconds(2))
        let clock = CMClockGetHostTimeClock(), start = clock.time
        // The song started a second before the first picture.
        recorder.beginTurn(songStart: start - CMTime(seconds: 1, preferredTimescale: 48_000), songAt: 0)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        for i in 0..<90 {
            recorder.add(frame: try XCTUnwrap(Demo.picture(i)), at: start + CMTime(value: CMTimeValue(i), timescale: 30))
            let silence = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
            silence.frameLength = 1600
            for n in 0..<1600 { silence.floatChannelData![0][n] = 0 }
            let at = start + CMTime(value: CMTimeValue(i), timescale: 30)
            recorder.add(sound: silence, at: AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(at)))
            try await Task.sleep(for: .milliseconds(33))
        }
        recorder.endTurn()
        let made = await recorder.finish()
        let sound = try await Self.sound(of: try XCTUnwrap(made))
        Recorder.deleteAll()

        XCTAssertGreaterThan(sound.count, 110_000)
        // From 1.5 s, once it has faded in.
        let piece = Array(sound[72_000..<96_000])
        let loudness = sqrt(piece.reduce(0) { $0 + $1 * $1 } / Float(piece.count))
        XCTAssert(loudness > 0.005 && loudness < 0.12, "Loudness \(loudness)")
        var best = (lag: 0, score: -Float.infinity)
        for lag in stride(from: -7200, through: 7200, by: 8) {
            var score: Float = 0
            for n in stride(from: 0, to: piece.count, by: 6) { score += piece[n] * original[48_000 + 72_000 + lag + n] }
            if score > best.score { best = (lag, score) }
        }
        print("SONG UNDER VOICE: loudness \(loudness), off by \(Double(best.lag) / 48) ms")
        XCTAssertLessThan(abs(best.lag), 48 * 60, "The song is \(best.lag / 48) ms out of place")
    }

    private static func sound(of url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        XCTAssert(reader.startReading())
        var out: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var part = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: part.count * 4, destination: &part)
            out += part
        }
        return out
    }

    @MainActor func testKnowsADarkPicture() throws {
        func frame(_ shade: Int32) throws -> CVPixelBuffer {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 720, 1280, kCVPixelFormatType_32BGRA, nil, &made)
            let out = try XCTUnwrap(made)
            CVPixelBufferLockBaseAddress(out, [])
            memset(CVPixelBufferGetBaseAddress(out), shade, CVPixelBufferGetDataSize(out))
            CVPixelBufferUnlockBaseAddress(out, [])
            return out
        }
        XCTAssertLessThan(Camera.brightness(try frame(15)), 0.1)
        XCTAssertEqual(Camera.brightness(try frame(128)), 0.5, accuracy: 0.02)
        XCTAssertGreaterThan(Camera.brightness(try XCTUnwrap(Demo.picture(0))), 0.32)
    }
}
