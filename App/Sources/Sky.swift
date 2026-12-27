import SwiftUI

/// The sky at an hour of the day: a striped sun and clouds, or a cratered moon and stars, over hills.
/// The hour can be animated, and may run past 24 or below 0 so it can take the short way round.
struct SkyScene: View, Animatable {
    var hour: Double
    /// Across the width, for the middle of the sun and moon.
    var x: CGFloat = 0.76
    /// The size of the sun and moon, as a share of the width.
    var size: CGFloat = 0.38
    /// Down the height, for the middle of the sun and moon. They follow the hour if there's none.
    var y: CGFloat? = nil
    var hasLand = true

    var animatableData: Double {
        get { hour }
        set { hour = newValue }
    }

    var body: some View {
        let h = hour - (hour / 24).rounded(.down) * 24
        ZStack {
            LinearGradient(colors: Theme.sky(at: h), startPoint: .top, endPoint: .bottom)
            Canvas { context, area in paint(&context, area, h) }
        }
        .accessibilityHidden(true)
    }

    // MARK: Painting

    private static let white = Color(red: 1, green: 0.985, blue: 0.94)
    private static let dust = Color(red: 0.56, green: 0.57, blue: 0.66)

    /// 0 before `a`, 1 after `b`, and an even slide between.
    private func slide(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// The same "random" number every time, so the stars stay where they are.
    private func chance(_ i: Int, _ k: Double) -> Double {
        let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }

    private func disc(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }

    private func paint(_ c: inout GraphicsContext, _ area: CGSize, _ h: Double) {
        let stars = h < 12 ? 1 - slide(4, 6.3, h) : slide(18.8, 20.8, h)
        let moon = h < 12 ? 1 - slide(4.8, 5.4, h) : slide(19.6, 20.2, h)
        let r = area.width * size / 2
        // Each rises while the other sinks.
        let sunHigh = max(0, sin((h - 5.5) / 14 * .pi))
        let sunAt = CGPoint(x: area.width * x, y: area.height * ((y ?? 0.42 - 0.17 * sunHigh) + 0.35 * moon))
        let through = (h >= 12 ? h - 20 : h + 4) / 9
        let moonAt = CGPoint(x: area.width * x, y: area.height * ((y ?? 0.36 - 0.08 * sin(min(1, max(0, through)) * .pi)) + 0.35 * (1 - moon)))

        if stars > 0 { paintStars(c, area, stars, clearOf: moonAt, r) }
        if moon < 1 { paintSun(c, sunAt, r, 1 - moon) }
        if moon > 0 { paintMoon(c, moonAt, r, moon) }
        paintClouds(c, area, 0.34 - 0.24 * stars)
        if hasLand { paintLand(c, area) }
    }

    private func paintStars(_ c: GraphicsContext, _ area: CGSize, _ show: Double, clearOf moon: CGPoint, _ r: CGFloat) {
        for i in 0..<90 {
            let p = CGPoint(x: area.width * chance(i, 1), y: area.height * 0.8 * chance(i, 2))
            guard hypot(p.x - moon.x, p.y - moon.y) > r * 1.12 else { continue }
            let big = chance(i, 3) > 0.9
            let glow = show * (0.25 + 0.7 * chance(i, 4))
            c.fill(disc(p, big ? 1.5 : 0.4 + 0.7 * chance(i, 5)), with: .color(Self.white.opacity(glow)))
            if big {
                var cross = Path()
                cross.move(to: CGPoint(x: p.x - 5, y: p.y)); cross.addLine(to: CGPoint(x: p.x + 5, y: p.y))
                cross.move(to: CGPoint(x: p.x, y: p.y - 5)); cross.addLine(to: CGPoint(x: p.x, y: p.y + 5))
                c.stroke(cross, with: .color(Self.white.opacity(glow * 0.6)), lineWidth: 0.7)
            }
        }
        // A shooting star.
        let from = CGPoint(x: area.width * 0.36, y: area.height * 0.09), to = CGPoint(x: area.width * 0.2, y: area.height * 0.2)
        var trail = Path()
        trail.move(to: from)
        trail.addLine(to: to)
        c.stroke(trail, with: .linearGradient(Gradient(colors: [Self.white.opacity(0), Self.white.opacity(0.8 * show)]), startPoint: from, endPoint: to),
                 style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }

    private func paintSun(_ c: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ show: Double) {
        var c = c
        c.opacity = show
        c.fill(disc(p, r * 2.6), with: .radialGradient(Gradient(colors: [Theme.sun.opacity(0.6), Theme.sun.opacity(0)]), center: p, startRadius: r * 0.8, endRadius: r * 2.6))
        c.stroke(disc(p, r * 1.24), with: .color(Theme.cream.opacity(0.22)), lineWidth: 1.5)
        c.stroke(disc(p, r * 1.52), with: .color(Theme.cream.opacity(0.12)), lineWidth: 1.5)
        c.drawLayer { sun in
            sun.clip(to: disc(p, r))
            sun.fill(disc(p, r), with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.91, blue: 0.58), Theme.sun, Color(red: 1, green: 0.67, blue: 0.3)]),
                                                       startPoint: CGPoint(x: p.x, y: p.y - r), endPoint: CGPoint(x: p.x, y: p.y + r)))
            var y = p.y - r * 0.365
            for i in 0..<5 {
                let tall = r * 2 * (0.025 + 0.012 * Double(i))
                sun.fill(Path(CGRect(x: p.x - r, y: y, width: 2 * r, height: tall)), with: .color(Theme.coral))
                y += tall + r * 0.2
            }
        }
    }

    private func paintMoon(_ c: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ show: Double) {
        var c = c
        c.opacity = show
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: p.x + r * x, y: p.y + r * y) }
        c.fill(disc(p, r * 2.7), with: .radialGradient(Gradient(colors: [Theme.cream.opacity(0.34), Theme.cream.opacity(0.08), Theme.cream.opacity(0)]), center: p, startRadius: r * 0.9, endRadius: r * 2.7))
        c.stroke(disc(p, r * 1.24), with: .color(Theme.cream.opacity(0.14)), lineWidth: 1.5)
        c.stroke(disc(p, r * 1.52), with: .color(Theme.cream.opacity(0.07)), lineWidth: 1.5)
        c.drawLayer { moon in
            moon.clip(to: disc(p, r))
            moon.fill(disc(p, r), with: .radialGradient(Gradient(colors: [Self.white, Color(red: 0.93, green: 0.91, blue: 0.87), Color(red: 0.76, green: 0.76, blue: 0.8)]),
                                                        center: at(-0.3, -0.35), startRadius: 0, endRadius: r * 1.6))
            // The dark seas.
            for (x, y, w, h) in [(-0.38, -0.3, 0.62, 0.5), (0.02, -0.46, 0.5, 0.34), (-0.52, 0.14, 0.46, 0.56), (0.3, -0.12, 0.44, 0.36), (-0.12, 0.02, 0.36, 0.26)] {
                let q = at(x, y)
                moon.fill(Path(ellipseIn: CGRect(x: q.x - r * w / 2, y: q.y - r * h / 2, width: r * w, height: r * h)), with: .color(Self.dust.opacity(0.26)))
            }
            // Craters: a lit rim, and a shaded bowl a little towards the light.
            for (x, y, s) in [(0.14, 0.56, 0.15), (-0.3, 0.64, 0.09), (0.5, 0.26, 0.12), (-0.62, -0.32, 0.08), (0.22, 0.2, 0.07), (0.56, -0.42, 0.09),
                              (-0.1, 0.36, 0.06), (-0.22, -0.66, 0.08), (0.4, 0.64, 0.05), (-0.66, 0.36, 0.06), (0.1, -0.2, 0.05), (0.74, -0.04, 0.06)] {
                moon.fill(disc(at(x + s * 0.14, y + s * 0.14), r * s * 1.12), with: .color(Self.white.opacity(0.75)))
                moon.fill(disc(at(x, y), r * s), with: .linearGradient(Gradient(colors: [Self.dust.opacity(0.95), Self.dust.opacity(0.45)]),
                                                                       startPoint: at(x - s, y - s), endPoint: at(x + s, y + s)))
            }
            // Its night side.
            moon.fill(disc(p, r), with: .radialGradient(Gradient(colors: [Theme.night.opacity(0), Theme.night.opacity(0.72)]), center: at(-0.42, -0.36), startRadius: r * 0.95, endRadius: r * 1.62))
        }
    }

    private func paintClouds(_ c: GraphicsContext, _ area: CGSize, _ show: Double) {
        let w = area.width
        for (x, y, s, fade) in [(0.93, 0.47, 0.34, 1.0), (0.24, 0.17, 0.26, 0.75), (0.55, 0.33, 0.18, 0.55)] {
            let long = w * s, p = CGPoint(x: w * x, y: area.height * y)
            var cloud = Path(roundedRect: CGRect(x: p.x - long / 2, y: p.y, width: long, height: long * 0.2), cornerRadius: long * 0.1)
            for (dx, dy, k) in [(-0.2, 0.02, 0.13), (0.02, -0.04, 0.19), (0.24, 0.03, 0.12)] {
                cloud.addPath(disc(CGPoint(x: p.x + long * dx, y: p.y + long * dy), long * k))
            }
            c.fill(cloud, with: .linearGradient(Gradient(colors: [Self.white.opacity(show * fade), Self.white.opacity(show * fade * 0.25)]),
                                                startPoint: CGPoint(x: p.x, y: p.y - long * 0.22), endPoint: CGPoint(x: p.x, y: p.y + long * 0.2)))
        }
    }

    private func paintLand(_ c: GraphicsContext, _ area: CGSize) {
        func ridge(_ x: CGFloat, _ base: Double, _ k: Double) -> CGFloat {
            let t = Double(x / area.width)
            return area.height * (base + 0.045 * sin(t * 5.2 + k) + 0.018 * sin(t * 13 + k * 2.3))
        }
        for (base, k, dark) in [(0.7, 0.6, 0.3), (0.82, 3.4, 0.5)] {
            var land = Path()
            land.move(to: CGPoint(x: 0, y: area.height))
            for x in stride(from: 0, through: area.width + 6, by: 6) { land.addLine(to: CGPoint(x: x, y: ridge(x, base, k))) }
            land.addLine(to: CGPoint(x: area.width + 6, y: area.height))
            land.closeSubpath()
            // Pines along the ridge.
            for i in 0..<16 {
                let x = area.width * chance(i, k), y = ridge(x, base, k), tall = area.height * (0.03 + 0.035 * chance(i, k + 1))
                land.move(to: CGPoint(x: x - tall * 0.24, y: y + 2))
                land.addLine(to: CGPoint(x: x, y: y - tall))
                land.addLine(to: CGPoint(x: x + tall * 0.24, y: y + 2))
                land.closeSubpath()
            }
            c.fill(land, with: .color(Theme.night.opacity(dark)))
        }
    }
}
