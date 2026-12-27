#if DEBUG
import AVFoundation
import UIKit
import SingCore

/// Start-up options for the automated tests. Not in the version people get.
@MainActor
enum Demo {
    private static let args = ProcessInfo.processInfo.arguments
    static var isFakeSinging: Bool { args.contains("-fake-singer") }
    /// Never gets the last line right, but sings on.
    static var isMumbling: Bool { args.contains("-mumble") }
    static var isDark: Bool { args.contains("-dark") }

    static func prepare() {
        if args.contains("-fresh") {
            try? FileManager.default.removeItem(at: Files.state)
        }
        let model = AppModel.shared
        if args.contains("-ring-soon") {
            // The next whole minute that's at least 25 seconds away.
            let c = Calendar.current.dateComponents([.hour, .minute], from: .now.addingTimeInterval(85))
            model.save(alarm: SingAlarm(hour: c.hour!, minute: c.minute!, songID: model.builtinSongs[0].id, armedAt: .now))
        }
        if args.contains("-night") {
            model.save(alarm: SingAlarm(hour: 1, minute: 30, songID: model.builtinSongs[0].id, armedAt: .now))
        }
        guard args.contains("-demo") else { return }
        for alarm in model.alarms { model.delete(alarm: alarm) }
        let songs = model.builtinSongs
        func add(_ hour: Int, _ minute: Int, _ days: Set<Int>, _ song: Int, on: Bool = true) {
            var a = SingAlarm(hour: hour, minute: minute, songID: songs[song].id, armedAt: .now)
            a.weekdays = days
            a.isOn = on
            model.save(alarm: a)
        }
        add(6, 40, [2, 3, 4, 5, 6], 1)
        add(9, 15, [1, 7], 3)
        add(5, 20, [], 0, on: false)
    }

    /// The simulator has no camera, so this films a moving test picture with a tone.
    static func film(into recorder: Recorder) {
        Task.detached {
            let clock = CMClockGetHostTimeClock()
            for i in 0..<900 {
                if let frame = picture(i) { recorder.add(frame: frame, at: clock.time) }
                if let (sound, time) = tone(i) { recorder.add(sound: sound, at: time) }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    nonisolated static func picture(_ i: Int) -> CVPixelBuffer? {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 720, 1280, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        guard let out else { return nil }
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(out), width: 720, height: 1280, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(out), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.setFillColor(CGColor(red: 0.25, green: 0.45, blue: 0.6, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 720, height: 1280))
        c.setFillColor(CGColor(red: 0.95, green: 0.78, blue: 0.62, alpha: 1))
        c.fillEllipse(in: CGRect(x: 190 + 40 * sin(Double(i) / 12), y: 600, width: 340, height: 430))
        return out
    }

    nonisolated static func tone(_ i: Int) -> (AVAudioPCMBuffer, AVAudioTime)? {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1455) else { return nil }
        b.frameLength = 1455
        for n in 0..<1455 { b.floatChannelData![0][n] = 0.3 * sin(Float((i * 1455 + n) % 44_100) * 2 * .pi * 440 / 44_100) }
        return (b, AVAudioTime(hostTime: mach_absolute_time()))
    }
}

/// Sings the lyrics one word at a time.
final class FakeEars: Listening {
    var onHeard: (@MainActor (String) -> Void)?
    var onLevel: (@MainActor (Float) -> Void)?
    var onFailed: (@MainActor () -> Void)?
    var onSound: (@Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void)?
    private var singing: Task<Void, Never>?

    private(set) var isOpen = false

    var isAlive: Bool { isOpen }

    func open() throws { isOpen = true }
    func close() { endTurn(); isOpen = false }
    func measureSong(_ on: Bool) {}

    func startTurn(lines: [String], withSong: Bool) -> Float {
        singing = Task { @MainActor [weak self] in
            var text = ""
            let sung = Demo.isMumbling ? lines.dropLast() + [String](repeating: "hmblr brmhl", count: 8) : lines
            for word in sung.joined(separator: " ").split(separator: " ") {
                try? await Task.sleep(for: .milliseconds(350))
                if Task.isCancelled { return }
                text += " " + word
                self?.onLevel?(Float.random(in: 0.4...0.9))
                self?.onHeard?(text)
            }
        }
        return withSong ? 0.1 : 0
    }

    func endTurn() { singing?.cancel() }
}
#endif
