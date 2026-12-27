import Foundation

public enum Lyrics {
    /// Reads pasted lyrics or a lyrics file, with or without [01:23.45] times.
    public static func parse(_ raw: String) -> [LyricLine] {
        let stamp = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var timed: [LyricLine] = []
        var plain: [LyricLine] = []
        var offset = 0.0
        for row in text.components(separatedBy: "\n") {
            if let m = row.firstMatch(of: /^\s*\[offset:\s*([+-]?\d+)\s*\]/) {
                offset = (Double(m.1) ?? 0) / 1000
                continue
            }
            // [ar:Name] and friends, and section names such as [Chorus].
            if row.firstMatch(of: /^\s*\[[a-zA-Z#]+:.*\]\s*$/) != nil { continue }
            let times = row.matches(of: stamp).map { m -> Double in
                let fraction = m.3.map { Double("0." + $0) ?? 0 } ?? 0
                return (Double(m.1) ?? 0) * 60 + (Double(m.2) ?? 0) + fraction
            }
            let words = row.replacing(stamp, with: "")
                .replacing(/<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/, with: "")
                .replacing(/^\s*\[[^\]]*\]\s*$/, with: "")
                .replacing(/\s+/, with: " ")
                .trimmingCharacters(in: .whitespaces)
            guard words.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if times.isEmpty { plain.append(LyricLine(words)) }
            for t in times { timed.append(LyricLine(words, time: max(0, t - offset))) }
        }
        guard !timed.isEmpty else { return plain }
        return timed.enumerated()
            .sorted { ($0.element.time!, $0.offset) < ($1.element.time!, $1.offset) }
            .map(\.element)
    }

    /// "03 - Artist - Song (Official Video).mp3" → the artist and the song.
    public static func guess(fileName: String) -> (title: String, artist: String) {
        var name = fileName
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 { name = String(name[..<dot]) }
        name = name.replacingOccurrences(of: "_", with: " ")
            .replacing(/(?i)[\(\[][^\)\]]*(official|video|audio|lyric|remaster|hd|hq|4k|kbps)[^\)\]]*[\)\]]/, with: "")
            .replacing(/(?i)^y2mate\.\w+\s*-\s*/, with: "")
            .replacing(/^\s*\d{1,2}\s*[-.]\s+/, with: "")
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: .whitespaces)
        let parts = name.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if parts.count >= 2 { return (parts[1...].joined(separator: " - "), parts[0]) }
        return (name.isEmpty ? "Song" : name, "")
    }
}

/// One answer from the online lyrics search.
public struct LyricsMatch: Decodable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var trackName: String?
    public var artistName: String?
    public var albumName: String?
    public var duration: Double?
    public var plainLyrics: String?
    public var syncedLyrics: String?

    public var isSynced: Bool { !(syncedLyrics ?? "").isEmpty }
    public var lines: [LyricLine] { Lyrics.parse(isSynced ? syncedLyrics! : plainLyrics ?? "") }

    /// Closest in length first, since only the same recording lines up with the music. Within two
    /// seconds counts as the same recording, and there synced lyrics win.
    public static func ranked(_ all: [LyricsMatch], duration: Double) -> [LyricsMatch] {
        func score(_ m: LyricsMatch) -> Double {
            let off = m.duration.map { abs($0 - duration) } ?? 60
            return (off <= 2 ? 0 : off) + (m.isSynced ? 0 : 15)
        }
        return all.filter { m in (m.plainLyrics ?? "").isEmpty == false || m.isSynced }
            .enumerated()
            .sorted { (score($0.element), $0.offset) < (score($1.element), $1.offset) }
            .map(\.element)
    }
}
