import SwiftUI
import SingCore

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: SingAlarm?
    @State private var showSongs = false
    @State private var showSetup = false
    @State private var ready = Readiness.allOK
    @State private var saved = false

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { time in
                ScrollView {
                    VStack(spacing: 14) {
                        Hero(next: model.nextAlarm(now: time.date), now: time.date) { open($0) }
                        if !ready { setupCard }
                        ForEach(model.sortedAlarms) { alarm in
                            AlarmRow(alarm: alarm) { open(alarm) }
                                .contextMenu {
                                    Button("Delete alarm", systemImage: "trash", role: .destructive) { model.delete(alarm: alarm) }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 110)
                }
            }
            .background(Theme.night)
            .safeAreaInset(edge: .bottom) { bar }
            .navigationTitle("Singrise")
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
        .sheet(item: $editing, onDismiss: check) { AlarmEditor(alarm: $0) { saved = true } }
        .sheet(isPresented: $showSongs) { SongsView() }
        .sheet(isPresented: $showSetup, onDismiss: { ready = Readiness.allOK }) { SetupView() }
        .onChange(of: model.ringing) { _, ring in
            if ring?.isPractice == false { editing = nil; showSongs = false; showSetup = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in ready = Readiness.allOK }
    }

    private func open(_ alarm: SingAlarm) { editing = alarm }

    private func add() {
        guard let song = model.ownSongs.first(where: \.isReady) ?? model.builtinSongs.first else { return }
        editing = SingAlarm(hour: 7, minute: 0, songID: song.id, armedAt: .now)
    }

    private func check() {
        ready = Readiness.allOK
        // Only after saving an alarm: backing out shouldn't bring up questions.
        if saved, !ready, Readiness.anyUnasked { showSetup = true }
        saved = false
    }

    private var setupCard: some View {
        Button { showSetup = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "checklist").font(.title2).foregroundStyle(Theme.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Finish setting up").font(.headline)
                    Text("Your alarm needs a few permissions to ring and hear you.").font(.subheadline).opacity(0.75)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.bold())
            }
            .foregroundStyle(Theme.ink)
            .multilineTextAlignment(.leading)
            .padding(18)
            .background(Theme.sun, in: .rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("setup")
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Button { showSongs = true } label: {
                Label("Songs", systemImage: "music.note.list").font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            }
            .foregroundStyle(Theme.cream)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityIdentifier("songs")
            Button(action: add) { Label("New alarm", systemImage: "plus") }
                .buttonStyle(SunButton())
                .accessibilityIdentifier("new-alarm")
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 6)
        // Alarms fade out behind the buttons.
        .background {
            LinearGradient(colors: [Theme.night.opacity(0), Theme.night.opacity(0.92), Theme.night], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
        }
    }
}

/// The next alarm, under the sky it will ring in.
private struct Hero: View {
    var next: (alarm: SingAlarm, date: Date)?
    var now: Date
    var open: (SingAlarm) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let next {
                SkyScene(hour: Double(next.alarm.hour) + Double(next.alarm.minute) / 60)
            } else {
                // Small and high: there are more words here.
                SkyScene(hour: 6.5, x: 0.79, size: 0.27, y: 0.2)
            }
            LinearGradient(colors: [.clear, Theme.night.opacity(0.6)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                if let next {
                    Text(left(until: next.date)).font(.headline).opacity(0.9)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(next.alarm.timeParts.time).font(Theme.poster(76)).monospacedDigit()
                        Text(next.alarm.timeParts.half).font(Theme.poster(22, .bold))
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    Label(model.song(for: next.alarm)?.title ?? "", systemImage: "music.mic").font(.headline).lineLimit(1)
                } else {
                    Text("Sing your\nway out\nof bed").font(Theme.poster(38)).lineSpacing(-2)
                    Text("Your song wakes you up. It stops when you sing it back.").font(.headline).opacity(0.9).padding(.top, 6)
                }
            }
            .foregroundStyle(Theme.cream)
            .padding(24)
        }
        .frame(height: 340)
        .clipShape(.rect(cornerRadius: 36))
        .contentShape(.rect)
        .onTapGesture { if let next { open(next.alarm) } }
        .accessibilityElement(children: .combine)
    }

    private func left(until date: Date) -> String {
        let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        let d = minutes / 1440, h = minutes / 60 % 24, m = minutes % 60
        if d > 0 { return "Rings in \(d) d \(h) h" }
        return h > 0 ? "Rings in \(h) h \(m) min" : "Rings in \(m) min"
    }
}

private struct AlarmRow: View {
    var alarm: SingAlarm
    var open: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            Button(action: open) {
                HStack(spacing: 16) {
                    SkyScene(hour: Double(alarm.hour) + Double(alarm.minute) / 60, x: 0.5, size: 0.52, hasLand: false)
                        .frame(width: 46, height: 58)
                        .clipShape(.rect(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(alarm.timeParts.time).font(Theme.poster(32)).monospacedDigit()
                            Text(alarm.timeParts.half).font(Theme.poster(13, .bold))
                        }
                        Text("\(alarm.daysText) · \(model.song(for: alarm)?.title ?? "")")
                            .font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Toggle("On", isOn: .init(get: { alarm.isOn }, set: { on in
                var a = alarm
                a.isOn = on
                model.save(alarm: a)
            }))
            .labelsHidden()
            .tint(Theme.coral)
        }
        .foregroundStyle(Theme.cream.opacity(alarm.isOn ? 1 : 0.45))
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Theme.panel, in: .rect(cornerRadius: 24))
    }
}
