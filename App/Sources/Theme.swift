import SwiftUI
import SingCore

enum Theme {
    static let night = Color(red: 0.031, green: 0.071, blue: 0.129)
    static let panel = Color(red: 0.071, green: 0.125, blue: 0.204)
    static let cream = Color(red: 1, green: 0.965, blue: 0.902)
    static let sun = Color(red: 1, green: 0.827, blue: 0.361)
    static let coral = Color(red: 1, green: 0.42, blue: 0.29)
    static let ink = Color(red: 0.047, green: 0.094, blue: 0.173)

    /// Heavy, wide letters, like a concert poster.
    static func poster(_ size: CGFloat, _ weight: Font.Weight = .black) -> Font {
        .system(size: size, weight: weight).width(.expanded)
    }

    /// The sky at a time of day, top to bottom.
    static func sky(hour: Int, minute: Int = 0) -> [Color] { sky(at: Double(hour) + Double(minute) / 60) }

    static func sky(at t: Double) -> [Color] {
        typealias Stop = (at: Double, top: (Double, Double, Double), low: (Double, Double, Double))
        let day: [Stop] = [
            (0, (0.03, 0.07, 0.14), (0.09, 0.16, 0.32)),
            (5, (0.05, 0.12, 0.25), (0.33, 0.27, 0.45)),
            (6.5, (0.12, 0.24, 0.43), (1.00, 0.46, 0.31)),
            (8, (0.18, 0.45, 0.66), (1.00, 0.72, 0.36)),
            (9.5, (0.15, 0.47, 0.74), (0.98, 0.80, 0.60)),
            (11, (0.10, 0.45, 0.74), (0.45, 0.76, 0.88)),
            (16, (0.13, 0.44, 0.70), (0.93, 0.74, 0.47)),
            (19, (0.16, 0.20, 0.42), (0.94, 0.38, 0.33)),
            (21, (0.05, 0.10, 0.22), (0.20, 0.22, 0.42)),
            (24, (0.03, 0.07, 0.14), (0.09, 0.16, 0.32)),
        ]
        let i = max(0, (day.lastIndex { $0.at <= t } ?? 0))
        let a = day[i], b = day[min(i + 1, day.count - 1)]
        let k = b.at > a.at ? (t - a.at) / (b.at - a.at) : 0
        func mix(_ x: (Double, Double, Double), _ y: (Double, Double, Double)) -> Color {
            Color(red: x.0 + (y.0 - x.0) * k, green: x.1 + (y.1 - x.1) * k, blue: x.2 + (y.2 - x.2) * k)
        }
        return [mix(a.top, b.top), mix(a.low, b.low)]
    }
}

/// The big button.
struct SunButton: ButtonStyle {
    var color = Theme.sun
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(color.opacity(isEnabled ? 1 : 0.35), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: .rect(cornerRadius: 24))
    }
}

struct PanelTitle: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.headline).foregroundStyle(Theme.cream) }
}

func clock(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded()))
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

extension SingAlarm {
    /// "7:00" and, where the phone uses it, "AM".
    var timeParts: (time: String, half: String) {
        let date = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: hour, minute: minute)) ?? .now
        let uses12 = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        let f = DateFormatter()
        f.locale = .current
        f.dateFormat = uses12 ? "h:mm" : "H:mm"
        let time = f.string(from: date)
        f.dateFormat = "a"
        return (time, uses12 ? f.string(from: date) : "")
    }

    var daysText: String {
        if weekdays.isEmpty { return "Once" }
        if weekdays.count == 7 { return "Every day" }
        if weekdays == [2, 3, 4, 5, 6] { return "Weekdays" }
        let names = Calendar.current.shortWeekdaySymbols, first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 }.filter { weekdays.contains($0 + 1) }.map { names[$0] }.joined(separator: ", ")
    }
}

extension Effort {
    var name: String {
        switch self {
        case .easy: "Easy"
        case .normal: "Normal"
        case .hard: "Hard"
        }
    }
    var note: String {
        switch self {
        case .easy: "Mumbling along is fine. About 4 words in 10."
        case .normal: "Get most of the words. About 6 in 10."
        case .hard: "Know your lyrics. About 8 words in 10."
        }
    }
}

/// A round glass button. The whole circle takes the tap, not only the picture in it.
struct RoundButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.labelStyle(.iconOnly).font(.headline)
            .frame(width: 48, height: 48).contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}
