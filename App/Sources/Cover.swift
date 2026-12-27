import SwiftUI

/// A made-up record sleeve for a song. The same title always gets the same one.
struct Cover: View {
    var title: String
    var size: CGFloat = 54

    private static let looks: [(Color, Color, Color)] = [
        (Color(red: 0.98, green: 0.45, blue: 0.32), Color(red: 0.55, green: 0.16, blue: 0.36), Theme.sun),
        (Color(red: 0.22, green: 0.62, blue: 0.78), Color(red: 0.09, green: 0.24, blue: 0.46), Theme.cream),
        (Color(red: 1.00, green: 0.78, blue: 0.36), Color(red: 0.90, green: 0.38, blue: 0.26), Color(red: 0.55, green: 0.16, blue: 0.36)),
        (Color(red: 0.36, green: 0.70, blue: 0.58), Color(red: 0.07, green: 0.30, blue: 0.36), Theme.sun),
        (Color(red: 0.60, green: 0.46, blue: 0.80), Color(red: 0.22, green: 0.16, blue: 0.42), Theme.coral),
    ]

    var body: some View {
        let seed = title.unicodeScalars.reduce(7) { ($0 * 31 + Int($1.value)) % 100_003 }
        let look = Self.looks[seed % Self.looks.count]
        Canvas { c, area in
            let w = area.width
            func disc(_ x: Double, _ y: Double, _ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: w * (x - r), y: w * (y - r), width: w * 2 * r, height: w * 2 * r))
            }
            c.fill(Path(CGRect(origin: .zero, size: area)), with: .linearGradient(Gradient(colors: [look.0, look.1]), startPoint: .zero, endPoint: CGPoint(x: w, y: w)))
            // Rays from a corner.
            let turn = Double(seed % 4) * 0.09
            for i in 0..<5 {
                let a = (Double(i) * 0.36 + turn), b = a + 0.17
                var ray = Path()
                ray.move(to: .zero)
                ray.addLine(to: CGPoint(x: cos(a) * w * 2, y: sin(a) * w * 2))
                ray.addLine(to: CGPoint(x: cos(b) * w * 2, y: sin(b) * w * 2))
                ray.closeSubpath()
                c.fill(ray, with: .color(.white.opacity(0.1)))
            }
            // The record.
            let x = 0.6, y = 0.6
            c.fill(disc(x, y, 0.36), with: .color(Theme.night))
            for r in [0.31, 0.26, 0.21] { c.stroke(disc(x, y, r), with: .color(.white.opacity(0.16)), lineWidth: 0.8) }
            c.fill(disc(x, y, 0.15), with: .color(look.2))
            c.fill(disc(x, y, 0.035), with: .color(Theme.night))
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: size * 0.24))
        .accessibilityHidden(true)
    }
}

/// Bars that jump with your voice.
struct VoiceBars: View {
    var level: Double
    var isMirrored = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { time in
            let t = time.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { n in
                    let i = Double(isMirrored ? 6 - n : n)
                    let wave = still ? 0.6 : 0.55 + 0.45 * sin(t * (5 + i * 0.9) + i * 1.7)
                    Capsule().frame(width: 4, height: 5 + 34 * min(1, max(0.08, level)) * wave * (0.45 + i * 0.09))
                }
            }
            .frame(height: 40)
        }
        .foregroundStyle(Theme.sun)
        .accessibilityHidden(true)
    }
}
