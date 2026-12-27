import ActivityKit
import AlarmKit
import AppIntents
import OSLog
import SwiftUI
import SingCore

private let log = Logger(subsystem: "com.singrise.app", category: "alarms")

nonisolated struct SongMeta: AlarmMetadata {
    var title: String
}

/// Keeps iOS's own alarms the same as what the app wants.
@MainActor
final class Alarms {
    static let shared = Alarms()
    private let manager = AlarmManager.shared
    private var working: Task<Void, Never>?

    var isAllowed: Bool { manager.authorizationState == .authorized }
    var isDenied: Bool { manager.authorizationState == .denied }

    func ask() async -> Bool {
        (try? await manager.requestAuthorization()) == .authorized
    }

    /// Tells the app whenever an alarm starts, so it can open the singing screen.
    func watch() async {
        for await alarms in manager.alarmUpdates {
            log.notice("iOS holds \(alarms.count), ringing \(alarms.filter { $0.state == .alerting }.count)")
            AppModel.shared.checkRinging()
        }
    }

    func quiet() {
        for alarm in (try? manager.alarms) ?? [] where alarm.state == .alerting {
            log.notice("Quieting \(alarm.id)")
            try? manager.stop(id: alarm.id)
        }
    }

    func sync() {
        let before = working
        working = Task {
            await before?.value
            await self.apply()
        }
    }

    func syncNow() async {
        sync()
        await working?.value
    }

    private func apply() async {
        guard isAllowed else { return log.notice("Not allowed to set alarms") }
        let model = AppModel.shared
        let want = model.rings()
        let wanted = Set(want.map(\.id))
        let held = (try? manager.alarms) ?? []
        for alarm in held where !wanted.contains(alarm.id) && alarm.state != .alerting { try? manager.cancel(id: alarm.id) }
        let have = Set(held.map(\.id))
        var clips: [UUID: String?] = [:]
        for ring in want where !have.contains(ring.id) {
            guard let alarm = model.alarms.first(where: { $0.id == ring.alarmID }), let song = model.song(for: alarm) else { continue }
            if clips[song.id] == nil { clips[song.id] = await Clip.make(for: song) }
            do {
                _ = try await manager.schedule(id: ring.id, configuration: configuration(ring, song: song, sound: clips[song.id] ?? nil))
                log.notice("Set \(String(describing: ring.when), privacy: .public), sound \((clips[song.id] ?? nil) ?? "standard", privacy: .public)")
            } catch AlarmManager.AlarmError.maximumLimitReached {
                // The real alarms come first in the list, so only follow-ups are ever left out.
                if case .clock = ring.when { model.problem = "iPhone won't hold any more alarms. Switch one off to make room." }
                break
            } catch {
                log.error("Refused \(String(describing: ring.when), privacy: .public): \(String(describing: error), privacy: .public)")
                model.problem = "iPhone didn't accept the alarm: \(error.localizedDescription)"
                break
            }
        }
        Clip.tidy(keeping: model.alarms.compactMap { model.song(for: $0) })
    }

    private func configuration(_ ring: AlarmPlan.Ring, song: Song, sound: String?) -> AlarmManager.AlarmConfiguration<SongMeta> {
        let schedule: Alarm.Schedule = switch ring.when {
        case .date(let date): .fixed(date)
        case .clock(let hour, let minute, let days):
            .relative(.init(time: .init(hour: hour, minute: minute),
                            repeats: days.isEmpty ? .never : .weekly(days.sorted().compactMap(Self.weekday))))
        }
        let alert = AlarmPresentation.Alert(
            title: "Sing “\(song.title)” to stop",
            secondaryButton: AlarmButton(text: "Sing", textColor: .black, systemImageName: "music.mic"),
            secondaryButtonBehavior: .custom)
        return .alarm(
            schedule: schedule,
            attributes: AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                                        metadata: SongMeta(title: song.title), tintColor: Theme.sun),
            stopIntent: SingIntent(),
            secondaryIntent: SingIntent(),
            sound: sound.map { .named($0) } ?? .default)
    }

    private static func weekday(_ n: Int) -> Locale.Weekday? {
        let all: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        return all.indices.contains(n - 1) ? all[n - 1] : nil
    }
}

/// Both buttons on the ringing alarm lead here: into the app, to sing.
struct SingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Sing to stop the alarm"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.checkRinging()
        await Alarms.shared.syncNow()
        return .result()
    }
}
