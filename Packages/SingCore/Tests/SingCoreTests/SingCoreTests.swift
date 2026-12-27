import Foundation
import Testing
@testable import SingCore

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

/// 4 Jan 2027 is a Monday.
private func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute, second: second))!
}

private func alarm(_ days: Set<Int> = [], armed: Date) -> SingAlarm {
    var a = SingAlarm(hour: 7, minute: 0, songID: UUID(), armedAt: armed)
    a.weekdays = days
    return a
}

private func dates(_ rings: [AlarmPlan.Ring]) -> [Date] {
    rings.compactMap { if case .date(let d) = $0.when { d } else { nil } }
}

struct AlarmPlanTests {
    @Test func ringsOnceThenStops() {
        let a = alarm(armed: at(4, 22, 0))
        #expect(AlarmPlan.upcoming(a, now: at(4, 23, 0), calendar: calendar) == at(5, 7, 0))
        #expect(AlarmPlan.unsung(a, now: at(5, 7, 0), calendar: calendar) == at(5, 7, 0))
        #expect(AlarmPlan.upcoming(a, now: at(5, 7, 1), calendar: calendar) == nil)
        #expect(AlarmPlan.unsung(a, now: at(5, 7, 20), calendar: calendar) == nil)
    }

    @Test func slidingToStopLeavesTheFollowUps() {
        let a = alarm(armed: at(4, 22, 0))
        let before = AlarmPlan.rings([a], now: at(5, 6, 0), lastSeen: nil, calendar: calendar)
        #expect(before.count == 1 + AlarmPlan.followUps)
        #expect(dates(before).first == at(5, 7, 2))
        let after = AlarmPlan.rings([a], now: at(5, 7, 3), lastSeen: nil, calendar: calendar)
        #expect(dates(after).first == at(5, 7, 4))
        // The one-time ring itself must not come back for tomorrow.
        #expect(after.allSatisfy { if case .date = $0.when { true } else { false } })
        // iOS already holds these, under the same ids.
        #expect(Set(after.map(\.id)).isSubset(of: Set(before.map(\.id))))
    }

    @Test func singingClearsTodayAndKeepsTomorrow() {
        var a = alarm([2, 3], armed: at(3, 12, 0))
        let now = at(4, 7, 5)
        #expect(AlarmPlan.unsung(a, now: now, calendar: calendar) == at(4, 7, 0))
        a.sungRing = at(4, 7, 0)
        #expect(AlarmPlan.unsung(a, now: now, calendar: calendar) == nil)
        let left = AlarmPlan.rings([a], now: now, lastSeen: now, calendar: calendar)
        #expect(left.count == 1 + AlarmPlan.followUps)
        #expect(dates(left).allSatisfy { $0 > at(5, 7, 0) })
    }

    @Test func followUpsWaitWhileSomeoneIsSinging() {
        let a = alarm(armed: at(4, 22, 0))
        let r = AlarmPlan.rings([a], now: at(5, 7, 5), lastSeen: at(5, 7, 5), calendar: calendar)
        #expect(dates(r).first == at(5, 7, 8))
        #expect(r.count == AlarmPlan.followUps)
        // A minute later almost all of them are still the same.
        let later = AlarmPlan.rings([a], now: at(5, 7, 6), lastSeen: at(5, 7, 6), calendar: calendar)
        #expect(Set(r.map(\.id)) == Set(later.map(\.id)))
    }

    @Test func changingAnAlarmForgetsOldRings() {
        let a = alarm([2], armed: at(4, 7, 10))
        #expect(AlarmPlan.unsung(a, now: at(4, 7, 12), calendar: calendar) == nil)
        #expect(AlarmPlan.upcoming(a, now: at(4, 7, 12), calendar: calendar) == at(11, 7, 0))
        var b = a
        b.armedAt = at(4, 7, 11)
        #expect(AlarmPlan.id(a, 0) != AlarmPlan.id(b, 0))
    }

    @Test func offMeansOff() {
        var a = alarm([1, 2, 3, 4, 5, 6, 7], armed: at(3, 0, 0))
        a.isOn = false
        #expect(AlarmPlan.rings([a], now: at(4, 7, 1), lastSeen: nil, calendar: calendar).isEmpty)
        #expect(AlarmPlan.unsung(a, now: at(4, 7, 1), calendar: calendar) == nil)
    }

    @Test func manyAlarmsStayUnderTheCap() {
        let all = (0..<12).map { i in
            var a = alarm([1, 2, 3, 4, 5, 6, 7], armed: at(3, 0, 0))
            a.hour = 6 + i
            return a
        }
        let r = AlarmPlan.rings(all, now: at(4, 1, 0), lastSeen: nil, calendar: calendar)
        #expect(r.count == 12 + AlarmPlan.mostFollowUps)
        #expect(Set(r.map(\.id)).count == r.count)
    }

    @Test func survivesTheClockChange() {
        // 14 Mar 2027, 2:30 doesn't exist in New York.
        var a = alarm(armed: calendar.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 22))!)
        a.hour = 2
        a.minute = 30
        #expect(AlarmPlan.upcoming(a, now: a.armedAt, calendar: calendar) != nil)
    }
}

struct LyricsTests {
    @Test func readsTimes() {
        let l = Lyrics.parse("[ar:Someone]\n[offset:500]\n[00:12.50]Second <00:13.00>line\r\n[00:02.00][01:02.00] First line\n[00:20.00]\n")
        #expect(l.map(\.text) == ["First line", "Second line", "First line"])
        #expect(l.map(\.time) == [1.5, 12, 61.5])
    }

    @Test func readsPlainText() {
        let l = Lyrics.parse("[Chorus]\nGood morning\n\n♪\n  to you  \n")
        #expect(l.map(\.text) == ["Good morning", "to you"])
        #expect(l.allSatisfy { $0.time == nil })
    }

    @Test func guessesNames() {
        #expect(Lyrics.guess(fileName: "Queen - Don't Stop Me Now (Official Video).mp3") == ("Don't Stop Me Now", "Queen"))
        #expect(Lyrics.guess(fileName: "03 - My_Song.m4a") == ("My Song", ""))
        #expect(Lyrics.guess(fileName: "99 Luftballons.mp3").title == "99 Luftballons")
    }

    @Test func picksTheSameRecording() {
        func m(_ id: Int, _ d: Double, synced: Bool) -> LyricsMatch {
            var m = try! JSONDecoder().decode(LyricsMatch.self, from: Data("{\"id\":\(id),\"duration\":\(d),\"plainLyrics\":\"a\"}".utf8))
            if synced { m.syncedLyrics = "[00:01.00]a" }
            return m
        }
        let r = LyricsMatch.ranked([m(1, 200, synced: true), m(2, 180, synced: false), m(3, 181, synced: true)], duration: 180)
        #expect(r.map(\.id) == [3, 2, 1])
    }

    @Test func songFollowsItsSyncedLyrics() {
        var s = Song(title: "", artist: "", fileName: "", duration: 200)
        s.setLyrics((0..<10).map { LyricLine("line \($0)", time: Double($0) * 5 + 10) })
        s.partStart = 4
        s.partCount = 3
        #expect(s.start == 28)
        #expect(s.loopEnd == 45)
        #expect(s.partIndex(at: 29) == nil)
        #expect(s.partIndex(at: 36) == 1)
        s.nudge = 1
        #expect(s.start == 29)
        s.partStart = 9
        #expect(s.part.count == 1)
        #expect(s.loopEnd > s.start)
    }
}

struct SingMatcherTests {
    private let row = ["Row, row, row your boat", "Gently down the stream", "Merrily, merrily, merrily, merrily", "Life is but a dream"]

    @Test func singingItAllFinishes() {
        var m = SingMatcher(lines: row, effort: .hard)
        m.hear("row row row your boat")
        #expect(m.lines[0].done && m.current == 1)
        m.hear("row row row your boat gently down the stream merrily merrily merrily merrily life is but a dream")
        #expect(m.isFinished && m.progress == 1)
    }

    @Test func mishearingsAreForgiven() {
        var m = SingMatcher(lines: row, effort: .normal)
        m.hear("roll row row your boat gentle down the streams merrily merely merrily merrily life is but a dream")
        #expect(m.isFinished)
    }

    @Test func talkingAboutSomethingElseDoesNothing() {
        var m = SingMatcher(lines: row, effort: .easy)
        m.hear("please stop I am awake now turn off the alarm this is a bad idea what time is it")
        #expect(!m.isFinished)
        #expect(m.lines.filter(\.done).isEmpty)
    }

    @Test func finishedLinesStayBetweenTurns() {
        var m = SingMatcher(lines: row, effort: .normal)
        m.hear("row row row your boat gently")
        m.beginTurn()
        #expect(m.lines[0].done && !m.lines[1].words[0].lit)
        m.hear("gently down the stream merrily merrily merrily merrily life is but a dream")
        #expect(m.isFinished)
    }

    @Test func textThatStartsOverIsKept() {
        var m = SingMatcher(lines: ["wake up in the morning with the sun"], effort: .hard)
        m.hear("wake up in the")
        m.hear("morning")
        m.hear("morning with the sun")
        #expect(m.isFinished)
    }

    @Test func aRepeatedLineHasToBeSungTwice() {
        var m = SingMatcher(lines: ["let it shine", "let it shine"], effort: .hard)
        m.hear("let it shine")
        #expect(m.lines.map(\.done) == [true, false])
        m.hear("let it shine let it shine")
        #expect(m.isFinished)
    }

    @Test func oohsAreNotAskedFor() {
        var m = SingMatcher(lines: ["Ooh ooh ooh", "Good morning (yeah yeah)"], effort: .hard)
        #expect(m.current == 1)
        m.hear("good morning")
        #expect(m.isFinished)
        var only = SingMatcher(lines: ["La la la"], effort: .normal)
        #expect(!only.isFinished)
        only.hear("la la la")
        #expect(only.isFinished)
    }

    @Test func repeatsThatRunTogetherStillCount() {
        let brother = ["Are you sleeping, are you sleeping", "Brother John, Brother John", "Morning bells are ringing, morning bells are ringing", "Ding, ding, dong, ding, ding, dong"]
        for end in ["ding ding dong", "ding dong ding dong", "ding ding dong ding ding dong"] {
            var m = SingMatcher(lines: brother, effort: .normal)
            m.hear("are you sleeping brother john morning bells are ringing " + end)
            #expect(m.isFinished, "\(end)")
        }
    }

    @Test func nearlyDoneNeedsMostOfTheSong() {
        var m = SingMatcher(lines: row, effort: .normal)
        #expect(!m.isNearlyDone)
        m.hear("row row row your boat gently down the stream")
        #expect(!m.isNearlyDone)
        m.hear("row row row your boat gently down the stream merrily merrily merrily merrily mumble mumble")
        #expect(m.isNearlyDone && !m.isFinished && m.current == 3)
        m.hear("row row row your boat gently down the stream merrily merrily merrily merrily life is but a dream")
        #expect(m.isFinished && !m.isNearlyDone)
    }

    @Test func hebrewLines() {
        var m = SingMatcher(lines: ["השמש עולה לאט מעל הבית שלי", "גם אם אני רוצה עוד קצת לישון", "כל בוקר איתה מתחיל עם חיוך", "קום בן אדם"], effort: .normal)
        m.hear("השמש עולה לאט מעל הבית שלי גם אני רוצה עוד קצת לישון כל בוקר איתך מתחיל עם חיוך קום בן אדם")
        #expect(m.isFinished)
        var talk = SingMatcher(lines: ["השמש עולה לאט מעל הבית שלי", "גם אם אני רוצה עוד קצת לישון"], effort: .easy)
        talk.hear("די אני כבר ער תכבה את השעון הזה בבקשה")
        #expect(talk.lines.allSatisfy { !$0.done })
        #expect("עמק הפרחים".isRightToLeft && !"Row 1".isRightToLeft && "1. שלום".isRightToLeft)
    }

    @Test func otherAlphabets() {
        var m = SingMatcher(lines: ["בוקר טוב עולם", "Café à Paris"], effort: .hard)
        m.hear("בוקר טוב עולם cafe a paris")
        #expect(m.isFinished)
    }
}
