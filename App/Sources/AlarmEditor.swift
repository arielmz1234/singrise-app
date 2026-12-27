import SwiftUI
import SingCore

struct AlarmEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var alarm: SingAlarm
    var onSave: () -> Void = {}
    @State private var picking = false

    private var isNew: Bool { !model.alarms.contains { $0.id == alarm.id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    TimeWheel(hour: $alarm.hour, minute: $alarm.minute)
                    days
                    song
                    effort
                    if !isNew {
                        Button("Delete alarm", role: .destructive) {
                            model.delete(alarm: alarm)
                            dismiss()
                        }
                        .font(.headline)
                        .padding(.vertical, 10)
                    }
                }
                .padding(16)
            }
            .background(Theme.night)
            .navigationTitle(isNew ? "New alarm" : "Alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        alarm.isOn = true
                        model.save(alarm: alarm)
                        onSave()
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .accessibilityIdentifier("save-alarm")
                }
            }
            .navigationDestination(isPresented: $picking) {
                SongList { alarm.songID = $0.id; picking = false }.navigationTitle("Pick a song")
            }
        }
        .practiceOnTop()
    }

    private var days: some View {
        Panel {
            HStack {
                PanelTitle("Repeat")
                Spacer()
                Text(alarm.daysText).font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7))
            }
            HStack(spacing: 6) {
                let first = Calendar.current.firstWeekday
                ForEach(0..<7, id: \.self) { n in
                    let day = (first - 1 + n) % 7 + 1
                    let on = alarm.weekdays.contains(day)
                    Button {
                        if on { alarm.weekdays.remove(day) } else { alarm.weekdays.insert(day) }
                    } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                            .font(.headline)
                            .foregroundStyle(on ? Theme.ink : Theme.cream)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? Theme.sun : Theme.cream.opacity(0.08), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private var song: some View {
        Panel {
            Button { picking = true } label: {
                HStack(spacing: 14) {
                    if let song = model.song(for: alarm) { Cover(title: song.title, size: 64) }
                    VStack(alignment: .leading, spacing: 3) {
                        PanelTitle("Song")
                        Text(model.song(for: alarm)?.title ?? "Pick a song").font(Theme.poster(20)).foregroundStyle(Theme.sun).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.cream.opacity(0.6))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pick-song")
            if let song = model.song(for: alarm) {
                let rtl = song.part.first?.text.isRightToLeft ?? false
                Text(song.part.map(\.text).joined(separator: "\n"))
                    .multilineTextAlignment(rtl ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                    .font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7)).lineLimit(5)
                Button { model.practice(song, effort: alarm.effort) } label: {
                    Label("Try it now", systemImage: "music.mic").font(.headline)
                }
                .accessibilityIdentifier("practice")
            }
        }
    }

    private var effort: some View {
        Panel {
            PanelTitle("How well you have to sing")
            Picker("How well you have to sing", selection: $alarm.effort) {
                ForEach(Effort.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(alarm.effort.note).font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7))
        }
    }
}

/// The time, on wheels, under the sky it will ring in.
private struct TimeWheel: View {
    @Binding var hour: Int
    @Binding var minute: Int
    /// The wheels' own date. Handing them a date of ours while they turn would stop them.
    @State private var picked: Date
    /// Runs on past midnight, so the sky takes the short way round.
    @State private var sky: Double

    init(hour: Binding<Int>, minute: Binding<Int>) {
        _hour = hour
        _minute = minute
        let (h, m) = (hour.wrappedValue, minute.wrappedValue)
        _picked = State(initialValue: Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: h, minute: m)) ?? .now)
        _sky = State(initialValue: Double(h) + Double(m) / 60)
    }

    var body: some View {
        DatePicker("Time", selection: $picked, displayedComponents: .hourAndMinute)
            .datePickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .background {
                ZStack {
                    SkyScene(hour: sky, x: 0.88, size: 0.2)
                    // Keeps stars and clouds from getting mixed up with the numbers.
                    LinearGradient(stops: [.init(color: Theme.night.opacity(0.55), location: 0), .init(color: Theme.night.opacity(0.5), location: 0.6),
                                           .init(color: Theme.night.opacity(0), location: 0.82)], startPoint: .leading, endPoint: .trailing)
                }
            }
            .clipShape(.rect(cornerRadius: 28))
            .onChange(of: picked) { _, new in
                let c = Calendar.current.dateComponents([.hour, .minute], from: new)
                hour = c.hour ?? 7
                minute = c.minute ?? 0
                let step = (Double(hour) + Double(minute) / 60 - sky).remainder(dividingBy: 24)
                withAnimation(.smooth(duration: 0.7)) { sky += step }
            }
    }
}
