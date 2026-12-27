import Foundation
import Observation
import OSLog
import UIKit
import SingCore

private let log = Logger(subsystem: "com.singrise.app", category: "alarms")

/// A singing screen that's open, or should be.
struct RingNow: Identifiable, Equatable {
    var id: UUID
    var song: Song
    var effort: Effort
    /// nil when it's only practice.
    var alarmID: UUID?
    var date: Date?
    var isPractice: Bool { alarmID == nil }
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var songs: [Song] = []
    private(set) var alarms: [SingAlarm] = []
    var ringing: RingNow?
    /// Set when iOS refused an alarm, in words for the person.
    var problem: String?

    @ObservationIgnored private var lastSeen: Date?
    private let calendar = Calendar.autoupdatingCurrent

    private struct Saved: Codable {
        var songs: [Song]
        var alarms: [SingAlarm]
    }

    private init() {
        load()
    }

    // MARK: Songs

    var ownSongs: [Song] { songs.filter { !$0.isBuiltin } }
    var builtinSongs: [Song] { songs.filter(\.isBuiltin) }

    func song(_ id: UUID?) -> Song? { songs.first { $0.id == id } }

    /// The alarm's song, or a built-in one if its song is gone: an alarm must always have something to play.
    func song(for alarm: SingAlarm) -> Song? {
        if let s = song(alarm.songID), s.isReady, FileManager.default.fileExists(atPath: Files.audio(s).path) { return s }
        return builtinSongs.first
    }

    func save(song: Song) {
        let old = self.song(song.id)
        if let i = songs.firstIndex(where: { $0.id == song.id }) { songs[i] = song } else { songs.insert(song, at: 0) }
        // iOS holds the old sound under the old ids.
        if let old, old.start != song.start || old.title != song.title || old.isReady != song.isReady {
            for i in alarms.indices where alarms[i].songID == song.id { alarms[i].armedAt = .now }
        }
        changed()
    }

    func delete(song: Song) {
        guard !song.isBuiltin else { return }
        songs.removeAll { $0.id == song.id }
        for i in alarms.indices where alarms[i].songID == song.id {
            alarms[i].songID = builtinSongs.first?.id ?? alarms[i].songID
            alarms[i].armedAt = .now
        }
        try? FileManager.default.removeItem(at: Files.audio(song))
        changed()
    }

    // MARK: Alarms

    var sortedAlarms: [SingAlarm] { alarms.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) } }

    func next(_ alarm: SingAlarm, now: Date = .now) -> Date? { AlarmPlan.upcoming(alarm, now: now, calendar: calendar) }

    func nextAlarm(now: Date = .now) -> (alarm: SingAlarm, date: Date)? {
        alarms.compactMap { a in next(a, now: now).map { (a, $0) } }.min { $0.1 < $1.1 }
    }

    func save(alarm: SingAlarm) {
        var alarm = alarm
        alarm.armedAt = .now
        alarm.sungRing = nil
        if let i = alarms.firstIndex(where: { $0.id == alarm.id }) { alarms[i] = alarm } else { alarms.append(alarm) }
        changed()
    }

    func delete(alarm: SingAlarm) {
        alarms.removeAll { $0.id == alarm.id }
        changed()
    }

    // MARK: Ringing

    /// Opens the singing screen if an alarm still has to be sung off, however the app was opened.
    func checkRinging() {
        // iOS also tells the app about a ring while it's in the background. Opening the singing
        // screen there would silence an alarm nobody has heard.
        guard UIApplication.shared.applicationState != .background else { return }
        guard ringing == nil || ringing?.isPractice == true else { return }
        let now = Date.now
        for alarm in alarms {
            guard let date = AlarmPlan.unsung(alarm, now: now, calendar: calendar), let song = song(for: alarm) else { continue }
            ringing = RingNow(id: UUID(), song: song, effort: alarm.effort, alarmID: alarm.id, date: date)
            log.notice("Singing screen opened")
            stillHere()
            return
        }
        tidy(now)
    }

    /// Someone is on the singing screen: quiet the system's alarm and push its follow-ups back.
    func stillHere() {
        lastSeen = .now
        Alarms.shared.quiet()
        Alarms.shared.sync()
    }

    func practice(_ song: Song, effort: Effort = .normal) {
        ringing = RingNow(id: UUID(), song: song, effort: effort)
    }

    func sung(_ ring: RingNow) {
        if let i = alarms.firstIndex(where: { $0.id == ring.alarmID }) {
            alarms[i].sungRing = AlarmPlan.latest(alarms[i], now: .now, calendar: calendar) ?? ring.date
            if alarms[i].weekdays.isEmpty { alarms[i].isOn = false }
            log.notice("Sung off")
        }
        Alarms.shared.quiet()
        changed()
    }

    /// A one-time alarm that's over switches itself off.
    private func tidy(_ now: Date) {
        var did = false
        for i in alarms.indices where alarms[i].isOn && alarms[i].weekdays.isEmpty {
            if AlarmPlan.upcoming(alarms[i], now: now, calendar: calendar) == nil,
               AlarmPlan.unsung(alarms[i], now: now, calendar: calendar) == nil {
                alarms[i].isOn = false
                did = true
            }
        }
        if did { changed() }
    }

    func rings() -> [AlarmPlan.Ring] {
        AlarmPlan.rings(alarms, now: .now, lastSeen: lastSeen, calendar: calendar)
    }

    // MARK: Saving

    private func changed() {
        do {
            try JSONEncoder().encode(Saved(songs: songs, alarms: alarms)).write(to: Files.state, options: .atomic)
        } catch {
            problem = "Couldn't save your changes: \(error.localizedDescription)"
        }
        Alarms.shared.sync()
    }

    private func load() {
        if let data = try? Data(contentsOf: Files.state) {
            if let saved = try? JSONDecoder().decode(Saved.self, from: data) {
                songs = saved.songs
                alarms = saved.alarms
            } else {
                // Keep what we couldn't read instead of writing over it.
                try? FileManager.default.moveItem(at: Files.state, to: Files.state.appendingPathExtension("unreadable-\(Int(Date.now.timeIntervalSince1970))"))
            }
        }
        for song in Builtin.songs where !songs.contains(where: { $0.id == song.id }) { songs.append(song) }
    }
}

enum Files {
    static let home: URL = make(URL.applicationSupportDirectory.appending(path: "Singrise"))
    static let songs = make(home.appending(path: "Songs"))
    /// iOS looks for alarm sounds here.
    static let sounds = make(URL.libraryDirectory.appending(path: "Sounds"))
    static let state = home.appending(path: "state.json")

    static func audio(_ song: Song) -> URL {
        song.isBuiltin ? Bundle.main.bundleURL.appending(path: song.fileName) : songs.appending(path: song.fileName)
    }

    private static func make(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum Builtin {
    private struct Entry: Decodable {
        struct Line: Decodable { var text: String; var time: Double }
        var slug: String, title: String, artist: String, duration: Double, partCount: Int, lines: [Line]
        /// Only for recordings that were added, which start at the part picked for them.
        var file: String?, partStart: Int?
    }

    static let songs: [Song] = {
        // New ones go at the end of added.json: a song's id is its place in the list.
        let entries = ["songs", "added"].flatMap { name -> [Entry] in
            guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
            return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
        }
        return entries.enumerated().map { i, e in
            var s = Song(title: e.title, artist: e.artist, fileName: e.file ?? e.slug + ".m4a", duration: e.duration)
            s.id = UUID(uuidString: "51A6815E-0000-4000-8000-00000000000\(i + 1)")!
            s.isBuiltin = true
            s.setLyrics(e.lines.map { LyricLine($0.text, time: $0.time) })
            s.partCount = e.partCount
            if let start = e.partStart { s.partStart = start } else { s.pickedStart = 0 }
            return s
        }
    }()
}
