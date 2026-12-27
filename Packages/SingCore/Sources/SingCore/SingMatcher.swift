import Foundation

/// Follows what the phone heard and lights up the words that were sung.
public struct SingMatcher: Sendable {
    public struct Word: Hashable, Sendable {
        public var range: Range<String.Index>
        public var key: String
        /// "ooh", "la la" and anything in brackets lights up but isn't asked for: speech
        /// recognition often leaves those out.
        public var optional: Bool
        public var lit = false
        /// The line has this word earlier on. Speech recognition often runs repeats together
        /// ("ding ding dong ding ding dong" comes out as "ding ding dong"), so they count for a third.
        var isRepeat = false
        /// Little words like "is" and "a" turn up in any talk, so they count for less.
        var weight: Double { Double(min(4, key.count)) / (isRepeat ? 3 : 1) }
    }

    public struct Line: Hashable, Sendable {
        public var text: String
        public var words: [Word]
        public var done = false

        /// How much of what's asked for was heard, 0 to 1.
        var heard: Double {
            let asked = words.filter { !$0.optional }
            let all = asked.reduce(0.0) { $0 + $1.weight }
            return all == 0 ? 0 : asked.filter(\.lit).reduce(0.0) { $0 + $1.weight } / all
        }
    }

    public private(set) var lines: [Line]
    private let share: Double
    private var turn: [Int] = []
    private var kept: [String] = []
    private var last: [String] = []

    public init(lines texts: [String], effort: Effort) {
        share = effort.share
        lines = texts.map { Line(text: $0, words: Self.words(in: $0)) }
        if lines.allSatisfy({ $0.words.allSatisfy(\.optional) }) {
            for i in lines.indices { for j in lines[i].words.indices { lines[i].words[j].optional = false } }
        }
        for i in lines.indices where lines[i].words.allSatisfy(\.optional) { lines[i].done = true }
        beginTurn()
    }

    public var isFinished: Bool { lines.allSatisfy(\.done) }
    /// The line to sing now.
    public var current: Int? { lines.firstIndex { !$0.done } }
    /// Everything but the odd line was heard. Someone who gets this far and sings on to the end is
    /// done, whatever the phone made of that line.
    public var isNearlyDone: Bool {
        !isFinished && progress >= max(0.7, share) && lines.filter { !$0.done }.count <= max(1, lines.count / 4)
    }
    public var progress: Double {
        guard !lines.isEmpty else { return 0 }
        let total = lines.reduce(0.0) { sum, line in
            if line.done { return sum + 1 }
            return sum + min(1, line.heard / share)
        }
        return total / Double(lines.count)
    }

    /// Finished lines stay finished; a half-sung line starts over.
    public mutating func beginTurn() {
        turn = lines.indices.filter { !lines[$0].done }
        kept = []
        last = []
        for i in turn { for j in lines[i].words.indices { lines[i].words[j].lit = false } }
    }

    /// Takes everything heard so far this turn. Returns true when it lit something new.
    @discardableResult
    public mutating func hear(_ transcript: String) -> Bool {
        let now = Self.words(in: transcript).map(\.key)
        // After a breath the recogniser sometimes starts its text from scratch.
        if last.count >= 2, now.count * 2 < last.count { kept += last }
        last = now
        let heard = Array((kept + now).suffix(400))

        let targets = turn.flatMap { i in lines[i].words.indices.map { (i, $0) } }
        let hits = Self.align(targets.map { lines[$0.0].words[$0.1].key }, heard)
        let before = lines
        for (n, spot) in targets.enumerated() where !lines[spot.0].done {
            lines[spot.0].words[spot.1].lit = hits[n]
        }
        for i in turn where !lines[i].done && lines[i].heard >= share - 1e-9 { lines[i].done = true }
        return zip(before, lines).contains { old, new in
            (new.done && !old.done) || zip(old.words, new.words).contains { !$0.lit && $1.lit }
        }
    }

    // MARK: Words

    private static let sounds: Set<String> = ["oh", "ooh", "oooh", "o", "ah", "aah", "uh", "huh", "la", "na", "da", "doo",
                                              "hey", "yeah", "yea", "mm", "mmm", "hmm", "whoa", "woah", "woo"]

    static func words(in text: String) -> [Word] {
        var out: [Word] = []
        var open = 0
        var seenTo = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { sub, range, _, _ in
            for c in text[seenTo..<range.lowerBound] {
                if c == "(" { open += 1 }
                if c == ")" { open = max(0, open - 1) }
            }
            seenTo = range.lowerBound
            let key = key(sub ?? "")
            guard !key.isEmpty else { return }
            out.append(Word(range: range, key: key, optional: open > 0 || sounds.contains(key), isRepeat: out.contains { $0.key == key }))
        }
        return out
    }

    static func key(_ word: String) -> String {
        let plain = String(word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber })
        if let number = Int(plain), let spelled = Self.spell(number) { return spelled }
        return plain
    }

    private static func spell(_ n: Int) -> String? {
        let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        return small.indices.contains(n) ? small[n] : nil
    }

    /// Lines up the song's words with the heard ones in order, allowing for small mishearings, and
    /// says which of the song's words were heard. Prefers the earliest, so a repeated line lights
    /// from its first time.
    static func align(_ song: [String], _ heard: [String]) -> [Bool] {
        var hits = [Bool](repeating: false, count: song.count)
        guard !song.isEmpty, !heard.isEmpty else { return hits }
        let same = song.map { s in heard.map { close(s, $0) } }
        var best = [[Int]](repeating: [Int](repeating: 0, count: heard.count + 1), count: song.count + 1)
        for i in stride(from: song.count - 1, through: 0, by: -1) {
            for j in stride(from: heard.count - 1, through: 0, by: -1) {
                best[i][j] = max(best[i + 1][j], best[i][j + 1], same[i][j] ? best[i + 1][j + 1] + 1 : 0)
            }
        }
        var i = 0, j = 0
        while i < song.count, j < heard.count {
            if same[i][j], best[i][j] == best[i + 1][j + 1] + 1 {
                hits[i] = true
                i += 1
                j += 1
            } else if best[i][j + 1] == best[i][j] {
                j += 1
            } else {
                i += 1
            }
        }
        return hits
    }

    static func close(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b)
        let longest = max(x.count, y.count)
        guard min(x.count, y.count) >= 3, longest >= 4 else { return false }
        let allowed = longest / 3 >= 2 ? 2 : 1
        guard abs(x.count - y.count) <= allowed else { return false }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var corner = row[0]
            row[0] = i
            for j in 1...y.count {
                let up = row[j]
                row[j] = min(up + 1, row[j - 1] + 1, corner + (x[i - 1] == y[j - 1] ? 0 : 1))
                corner = up
            }
        }
        return row[y.count] <= allowed
    }
}
