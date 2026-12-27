import AVFoundation
import SwiftUI
import SingCore

struct SingView: View {
    var ring: RingNow
    @Environment(AppModel.self) private var model
    @State private var session: SingSession
    @State private var holding = false
    @State private var hold = 0.0

    init(ring: RingNow) {
        self.ring = ring
        #if DEBUG
        let ears: Listening = Demo.isFakeSinging ? FakeEars() : Ears()
        #else
        let ears: Listening = Ears()
        #endif
        _session = State(initialValue: SingSession(ring: ring, ears: ears))
    }

    var body: some View {
        ZStack {
            backdrop
            if let video = session.video {
                ShareView(video: video) { model.ringing = nil }.transition(.move(edge: .bottom))
            } else if session.phase == .won { won } else { singing }
        }
        .background(Theme.night)
        .foregroundStyle(Theme.cream)
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    // MARK: Behind

    private var backdrop: some View {
        let hour = Calendar.current.component(.hour, from: .now)
        return ZStack {
            SkyScene(hour: Double(min(9, max(6, hour))), x: 0.5, size: 0.5)
            if let camera = session.camera { CameraView(camera: camera) }
            LinearGradient(stops: [.init(color: Theme.night.opacity(0.6), location: 0),
                                   .init(color: Theme.night.opacity(0.1), location: 0.25),
                                   .init(color: Theme.night.opacity(0.35), location: 0.45),
                                   .init(color: Theme.night.opacity(0.94), location: 0.85)], startPoint: .top, endPoint: .bottom)
            // The edge of the screen glows with your voice.
            RoundedRectangle(cornerRadius: 54)
                .strokeBorder(Theme.sun, lineWidth: session.phase == .turn ? 4 + 22 * CGFloat(session.level) : 0)
                .blur(radius: 6)
                .animation(.easeOut(duration: 0.15), value: session.level)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: Singing

    private var singing: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(.now, style: .time).font(Theme.poster(30)).monospacedDigit()
                    Text(ring.song.title).font(.headline).opacity(0.85).lineLimit(1)
                }
                Spacer()
                if ring.isPractice {
                    Button("Close", systemImage: "xmark") { model.ringing = nil }.buttonStyle(RoundButton())
                }
            }
            .shadow(color: .black.opacity(0.4), radius: 8)
            Spacer(minLength: 20)
            if case .countdown(let n) = session.phase {
                Text("\(n)").font(Theme.poster(150)).foregroundStyle(Theme.sun)
                    .contentTransition(.numericText(countsDown: true)).animation(.snappy, value: n)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 20)
            }
            words
            footer.padding(.top, 22)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }

    private var words: some View {
        let lines = session.matcher.lines
        let focus = session.phase == .song ? (session.musicLine ?? session.matcher.current) : session.matcher.current
        // Five lines at most, around the one that matters.
        let from = max(0, min((focus ?? 0) - 1, lines.count - 5))
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(lines.enumerated()).filter { $0.offset >= from && $0.offset < from + 5 }, id: \.offset) { i, line in
                Text(lit(line, focused: i == focus))
                    .font(Theme.poster(i == focus ? 30 : 19, i == focus ? .black : .bold))
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(line.text.isRightToLeft ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: line.text.isRightToLeft ? .trailing : .leading)
            }
        }
        .animation(.spring(duration: 0.35), value: focus)
        .shadow(color: .black.opacity(0.5), radius: 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lyrics")
    }

    private func lit(_ line: SingMatcher.Line, focused: Bool) -> AttributedString {
        var out = AttributedString(line.text)
        out.foregroundColor = line.done ? Theme.sun : Theme.cream.opacity(focused ? 1 : 0.6)
        guard !line.done else { return out }
        for word in line.words where word.lit {
            if let range = Range(word.range, in: out) { out[range].foregroundColor = Theme.sun }
        }
        return out
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 14) {
            if session.isDark, session.phase != .turn {
                Label("It's too dark. Light up the room before filming.", systemImage: "lightbulb.fill")
                    .font(.headline).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cream, in: .rect(cornerRadius: 18))
                    .accessibilityIdentifier("too-dark")
            }
            if let hint = session.hint, session.phase == .song {
                Text(hint).font(.headline).foregroundStyle(Theme.sun)
            }
            GeometryReader { geo in
                Capsule().fill(Theme.cream.opacity(0.18))
                Capsule().fill(LinearGradient(colors: [Theme.coral, Theme.sun], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, geo.size.width * session.matcher.progress))
                    .opacity(session.matcher.progress > 0 ? 1 : 0)
                    .animation(.spring(duration: 0.4), value: session.matcher.progress)
            }
            .frame(height: 8)
            .accessibilityElement()
            .accessibilityLabel("How much you've sung")
            .accessibilityValue("\(Int(session.matcher.progress * 100)) percent")
            switch session.phase {
            case .song:
                Button { session.singNow() } label: { Label("Sing now", systemImage: "music.mic") }
                    .buttonStyle(SunButton())
                    .accessibilityIdentifier("sing-now")
            case .countdown:
                Text("Get ready").font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            case .turn:
                HStack(spacing: 14) {
                    VoiceBars(level: Double(session.level))
                    Text("Your turn, sing!").font(Theme.poster(20)).foregroundStyle(Theme.sun).lineLimit(1).minimumScaleFactor(0.7)
                    VoiceBars(level: Double(session.level), isMirrored: true)
                }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("your-turn")
            case .won:
                EmptyView()
            }
            if session.canGiveUp { giveUp }
        }
    }

    /// A way out for a lost voice or a phone that can't hear: ten seconds of holding.
    private var giveUp: some View {
        Text(holding ? "Keep holding… \(max(1, 10 - Int(hold * 10)))" : "Can't sing? Hold for 10 seconds")
            .font(.subheadline.bold()).monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(alignment: .leading) {
                GeometryReader { geo in Theme.coral.opacity(0.7).frame(width: geo.size.width * hold) }
            }
            .background(Theme.cream.opacity(0.12))
            .clipShape(.capsule)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in holding = true }.onEnded { _ in holding = false })
            .task(id: holding) {
                hold = 0
                guard holding else { return }
                let start = Date.now
                while !Task.isCancelled, hold < 1 {
                    hold = min(1, Date.now.timeIntervalSince(start) / 10)
                    try? await Task.sleep(for: .milliseconds(50))
                }
                if !Task.isCancelled { session.giveUp() }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.giveUp() }
    }

    // MARK: Won

    private var won: some View {
        ZStack {
            if !session.gaveUp { Confetti() }
            VStack(alignment: .leading, spacing: 10) {
                Spacer()
                Text(session.gaveUp ? "Alarm\noff" : ring.isPractice ? "Nailed\nit" : "Good\nmorning").font(Theme.poster(56))
                Text(session.gaveUp ? "No singing today. Rest that voice." : ring.isPractice ? "That's all it takes to stop the alarm." : "The alarm is off. That was your first gig of the day.")
                    .font(.headline)
                if session.isMakingVideo {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.cream)
                        Text("Getting your video ready").font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56).padding(.top, 16)
                } else {
                    Button("Done") { model.ringing = nil }.buttonStyle(SunButton()).padding(.top, 16).accessibilityIdentifier("done")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

private struct Confetti: View {
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if !still {
            TimelineView(.animation) { time in
                Canvas { context, size in
                    let t = time.date.timeIntervalSince(start)
                    guard t < 5 else { return }
                    let colors = [Theme.sun, Theme.coral, Theme.cream, Color(red: 0.45, green: 0.76, blue: 0.88)]
                    for i in 0..<110 {
                        func r(_ k: Double) -> Double { let x = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453; return x - x.rounded(.down) }
                        let x = size.width * (0.5 + (r(1) - 0.5) * min(1.4, t * 1.6))
                        let y = size.height * (0.55 - (0.5 + r(2) * 0.5) * t * 0.9 + 0.42 * t * t)
                        var c = context
                        c.translateBy(x: x, y: y)
                        c.rotate(by: .radians(t * (2 + r(3) * 6)))
                        c.fill(Path(CGRect(x: -5, y: -8, width: 10, height: 6 + 10 * r(4))), with: .color(colors[i % colors.count]))
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
