import Foundation

/// Decides when the phone rings. iOS always lets people slide an alarm to stop, so each ring has
/// follow-up rings lined up in advance, and only singing takes them away.
public enum AlarmPlan {
    public static let gap: TimeInterval = 2 * 60
    public static let followUps = 8
    /// Opening the app this long after a ring still asks for the song.
    public static let window: TimeInterval = 20 * 60
    public static let mostFollowUps = 40
    /// No follow-up goes off this soon after someone was on the singing screen, which reports in
    /// more often than this.
    public static let grace: TimeInterval = 75

    public struct Ring: Hashable, Sendable {
        public enum When: Hashable, Sendable {
            case clock(hour: Int, minute: Int, weekdays: Set<Int>)
            case date(Date)
        }
        public var id: UUID
        public var alarmID: UUID
        public var when: When
    }

    // MARK: Times

    public static func next(_ alarm: SingAlarm, after date: Date, calendar: Calendar) -> Date? {
        times(alarm).compactMap {
            calendar.nextDate(after: date, matching: $0, matchingPolicy: .nextTime)
        }.min()
    }

    /// The next time it will ring, or nil if it's off or its one ring has passed.
    public static func upcoming(_ alarm: SingAlarm, now: Date, calendar: Calendar) -> Date? {
        guard alarm.isOn else { return nil }
        if alarm.weekdays.isEmpty {
            guard let only = next(alarm, after: alarm.armedAt, calendar: calendar), only > now else { return nil }
            return only
        }
        return next(alarm, after: now, calendar: calendar)
    }

    /// The latest ring at or before now that belongs to this alarm as it's set today.
    public static func latest(_ alarm: SingAlarm, now: Date, calendar: Calendar) -> Date? {
        guard alarm.isOn else { return nil }
        if alarm.weekdays.isEmpty {
            guard let only = next(alarm, after: alarm.armedAt, calendar: calendar), only <= now else { return nil }
            return only
        }
        let last = times(alarm).compactMap {
            calendar.nextDate(after: now.addingTimeInterval(1), matching: $0, matchingPolicy: .nextTime, direction: .backward)
        }.max()
        guard let last, last > alarm.armedAt, last <= now else { return nil }
        return last
    }

    /// The ring that still has to be sung off, if there is one.
    public static func unsung(_ alarm: SingAlarm, now: Date, calendar: Calendar) -> Date? {
        guard let ring = latest(alarm, now: now, calendar: calendar),
              now.timeIntervalSince(ring) < window else { return nil }
        if let sung = alarm.sungRing, sung >= ring { return nil }
        return ring
    }

    // MARK: What to hand to iOS

    /// Every ring iOS should hold right now. `lastSeen` is when somebody was last on the singing
    /// screen: follow-ups wait from there, so they don't go off mid-song.
    public static func rings(_ alarms: [SingAlarm], now: Date, lastSeen: Date?, calendar: Calendar) -> [Ring] {
        var main: [Ring] = []
        var extra: [(Date, Ring)] = []
        for alarm in alarms where alarm.isOn {
            if upcoming(alarm, now: now, calendar: calendar) != nil {
                main.append(Ring(id: id(alarm, 0), alarmID: alarm.id,
                                 when: .clock(hour: alarm.hour, minute: alarm.minute, weekdays: alarm.weekdays)))
            }
            // Follow-ups keep to the same times, so iOS has little to change: alarms that are often
            // set and cancelled have been seen ringing late.
            var starts: [(Date, ClosedRange<Int>)] = []
            var quietUntil = now.addingTimeInterval(2)
            if let ring = unsung(alarm, now: now, calendar: calendar) {
                var first = 1
                if let lastSeen, lastSeen >= ring {
                    quietUntil = max(quietUntil, lastSeen.addingTimeInterval(grace))
                    first = Int((quietUntil.timeIntervalSince(ring) / gap).rounded(.down)) + 1
                }
                starts.append((ring, first...(first + followUps - 1)))
            }
            if let ring = upcoming(alarm, now: now, calendar: calendar) { starts.append((ring, 1...followUps)) }
            for (start, range) in starts {
                for k in range {
                    let date = start.addingTimeInterval(gap * Double(k))
                    guard date > quietUntil else { continue }
                    extra.append((date, Ring(id: id(alarm, Int64(date.timeIntervalSince1970)),
                                             alarmID: alarm.id, when: .date(date))))
                }
            }
        }
        var seen = Set<UUID>()
        let followUp = extra.sorted { $0.0 < $1.0 }.map(\.1).filter { seen.insert($0.id).inserted }
        return main + followUp.prefix(mostFollowUps)
    }

    /// The same ring always gets the same id, and changing the alarm changes it, so what iOS holds
    /// can be compared with what it should hold.
    static func id(_ alarm: SingAlarm, _ slot: Int64) -> UUID {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ value: Int64) {
            for shift in stride(from: 0, to: 64, by: 8) {
                hash ^= UInt64(truncatingIfNeeded: value >> Int64(shift)) & 0xff
                hash = hash &* 0x100_0000_01b3
            }
        }
        mix(Int64(alarm.armedAt.timeIntervalSince1970 * 1000))
        mix(slot)
        var bytes = alarm.id.uuid
        withUnsafeMutableBytes(of: &bytes) { raw in
            for i in 0..<8 { raw[8 + i] ^= UInt8(truncatingIfNeeded: hash >> UInt64(8 * i)) }
        }
        return UUID(uuid: bytes)
    }

    private static func times(_ alarm: SingAlarm) -> [DateComponents] {
        let base = DateComponents(hour: alarm.hour, minute: alarm.minute, second: 0)
        guard !alarm.weekdays.isEmpty else { return [base] }
        return alarm.weekdays.map { day in
            var c = base
            c.weekday = day
            return c
        }
    }
}
