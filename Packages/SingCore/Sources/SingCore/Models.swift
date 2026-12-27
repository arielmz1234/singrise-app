import Foundation

public struct LyricLine: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var text: String
    /// Seconds into the song where the line starts; nil when the lyrics aren't synced.
    public var time: Double?

    public init(_ text: String, time: Double? = nil) {
        self.text = text
        self.time = time
    }
}

public struct Song: Codable, Hashable, Identifiable, Sendable {
    public static let ringLength = 28.0
    public static let leadIn = 2.0

    public var id = UUID()
    public var title: String
    public var artist: String
    public var fileName: String
    public var isBuiltin = false
    public var duration: Double
    public var lines: [LyricLine] = []
    /// The part you have to sing.
    public var partStart = 0
    public var partCount = 4
    /// Where the part ends in the music, when it was tapped in by hand.
    public var partEnd: Double?
    /// Where the music starts, when picked by hand; otherwise it follows the synced lyrics.
    public var pickedStart: Double?
    /// Added to every line's time, for lyrics that run early or late.
    public var nudge = 0.0

    public init(title: String, artist: String, fileName: String, duration: Double) {
        self.title = title
        self.artist = artist
        self.fileName = fileName
        self.duration = duration
    }

    public var partRange: Range<Int> {
        guard !lines.isEmpty else { return 0..<0 }
        let start = min(max(partStart, 0), lines.count - 1)
        return start..<min(lines.count, start + max(1, partCount))
    }

    public var part: [LyricLine] { Array(lines[partRange]) }
    public var isReady: Bool { !lines.isEmpty }
    public var isSynced: Bool { !part.isEmpty && part.allSatisfy { $0.time != nil } }

    public func time(of line: LyricLine) -> Double? { line.time.map { max(0, $0 + nudge) } }

    /// Where the music starts when the alarm rings.
    public var start: Double {
        let latest = max(0, duration - 5)
        if let pickedStart { return min(max(0, pickedStart), latest) }
        guard let first = part.first, let t = time(of: first) else { return 0 }
        return min(max(0, t - Self.leadIn), latest)
    }

    /// Where the music goes back to `start`.
    public var loopEnd: Double {
        let from = start
        var end = from + Self.ringLength
        if isSynced {
            if let partEnd, partEnd + nudge > from {
                end = partEnd + nudge
            } else if partRange.upperBound < lines.count, let next = time(of: lines[partRange.upperBound]) {
                end = next
            }
        }
        if end - from < 6 { end = from + 6 }
        return min(end, duration)
    }

    /// Which line of the part the music is on, for synced lyrics.
    public func partIndex(at seconds: Double) -> Int? {
        guard isSynced else { return nil }
        return part.lastIndex { (time(of: $0) ?? .infinity) <= seconds }
    }

    /// Replaces the lyrics, and starts on the first four lines.
    public mutating func setLyrics(_ new: [LyricLine]) {
        lines = new
        partStart = 0
        partCount = min(4, max(1, new.count))
        partEnd = nil
        pickedStart = nil
        nudge = 0
    }
}

public enum Effort: String, Codable, CaseIterable, Sendable {
    case easy, normal, hard

    /// How much of each line has to be heard.
    public var share: Double {
        switch self {
        case .easy: 0.4
        case .normal: 0.6
        case .hard: 0.8
        }
    }
}

public struct SingAlarm: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var hour: Int
    public var minute: Int
    /// 1 is Sunday, as in Calendar. Empty rings once.
    public var weekdays: Set<Int> = []
    public var songID: UUID
    public var effort = Effort.normal
    public var isOn = true
    /// When it was last switched on or changed. Rings before this don't count.
    public var armedAt: Date
    /// The last ring that was sung off.
    public var sungRing: Date?

    public init(hour: Int, minute: Int, songID: UUID, armedAt: Date) {
        self.hour = hour
        self.minute = minute
        self.songID = songID
        self.armedAt = armedAt
    }
}
