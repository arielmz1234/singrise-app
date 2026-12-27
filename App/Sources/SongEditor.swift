import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import SingCore

/// Plays bits of a song while setting it up.
@MainActor @Observable
final class Preview {
    private(set) var isPlaying = false
    private(set) var time = 0.0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var loop: Task<Void, Never>?

    func play(_ song: Song, from: Double) {
        if player == nil { player = try? AVAudioPlayer(contentsOf: Files.audio(song)) }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.currentTime = from
        player?.play()
        isPlaying = player?.isPlaying ?? false
        time = from
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled, let self, self.isPlaying {
                self.now()
                if self.player?.isPlaying != true { self.isPlaying = false }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    @discardableResult
    func now() -> Double {
        time = player?.currentTime ?? 0
        return time
    }

    func skip(_ seconds: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, player.currentTime + seconds), max(0, player.duration - 1))
        now()
    }

    func stop() {
        loop?.cancel()
        player?.pause()
        isPlaying = false
    }
}

struct SongEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var song: Song
    /// Opened straight from another app, so there's no Back button.
    var isNew = false
    @State private var preview = Preview()
    @State private var searching = false
    @State private var pasting = false
    @State private var opening = false
    @State private var syncing = false
    @State private var deleting = false
    @State private var showAll = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !song.isBuiltin { names }
                if song.lines.isEmpty { noLyrics } else {
                    Button { preview.stop(); model.practice(song) } label: { Label("Try singing it", systemImage: "music.mic") }
                        .buttonStyle(SunButton())
                        .accessibilityIdentifier("try-song")
                    part
                    timing
                }
                if !song.isBuiltin {
                    Button("Delete song", role: .destructive) { deleting = true }.font(.headline).padding(.vertical, 10)
                }
            }
            .padding(16)
        }
        .background(Theme.night)
        .navigationTitle(song.isBuiltin ? song.title : "Song")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if isNew { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
        .onAppear { if isNew { model.save(song: song) } }
        .onDisappear { preview.stop(); keep() }
        .onChange(of: song.lines) { keep() }
        .sheet(isPresented: $searching) { LyricsSearchView(song: song) { song.setLyrics($0) } }
        .sheet(isPresented: $pasting) { PasteLyrics(song: song) { song.setLyrics($0) } }
        .sheet(isPresented: $syncing) { TapSync(song: song) { song = $0 } }
        .fileImporter(isPresented: $opening, allowedContentTypes: [.plainText, UTType(filenameExtension: "lrc") ?? .text, .text]) { open($0) }
        .confirmationDialog("Delete this song? Alarms using it switch to a built-in one.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete song", role: .destructive) {
                preview.stop()
                model.delete(song: song)
                dismiss()
            }
        }
    }

    /// Saves what's on screen, unless the song has just been deleted.
    private func keep() {
        if let old = model.song(song.id), old != song { model.save(song: song) }
    }

    private func open(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var used = String.Encoding.utf8
        guard let text = try? String(contentsOf: url, usedEncoding: &used) else {
            model.problem = "Couldn't read that file."
            return
        }
        let lines = Lyrics.parse(text)
        if lines.isEmpty { model.problem = "There are no lyrics in that file." } else { song.setLyrics(lines) }
    }

    private var names: some View {
        Panel {
            TextField("Song name", text: $song.title).font(Theme.poster(22)).submitLabel(.done)
            TextField("Artist", text: $song.artist).font(.headline).submitLabel(.done)
        }
        .foregroundStyle(Theme.cream)
    }

    private var noLyrics: some View {
        Panel {
            PanelTitle("Add the lyrics")
            Text("You'll sing these to stop the alarm.").font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7))
            Button { searching = true } label: { Label("Find them online", systemImage: "magnifyingglass") }
                .buttonStyle(SunButton())
                .accessibilityIdentifier("find-lyrics")
            Button { pasting = true } label: { Label("Paste them", systemImage: "doc.on.clipboard") }
                .buttonStyle(SunButton(color: Theme.cream))
                .accessibilityIdentifier("paste-lyrics")
            Button("Open a lyrics file") { opening = true }.font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var part: some View {
        Panel {
            HStack {
                PanelTitle("What you'll sing")
                Spacer()
                if !song.isBuiltin {
                    Menu {
                        Button("Find lyrics online", systemImage: "magnifyingglass") { searching = true }
                        Button("Edit or paste lyrics", systemImage: "square.and.pencil") { pasting = true }
                        Button("Open a lyrics file", systemImage: "folder") { opening = true }
                    } label: { Text("Change lyrics").font(.subheadline.bold()) }
                }
            }
            if showAll { Text("Tap the line to start from.").font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7)) }
            Stepper("\(song.part.count) \(song.part.count == 1 ? "line" : "lines")", value: $song.partCount, in: 1...min(12, max(1, song.lines.count)))
                .font(.headline)
                .onChange(of: song.partCount) { song.partEnd = nil }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(song.lines.enumerated()).filter { showAll || song.partRange.contains($0.offset) }, id: \.element.id) { i, line in
                    let on = song.partRange.contains(i)
                    Button {
                        song.partStart = i
                        song.partEnd = nil
                        song.pickedStart = song.isBuiltin && i == 0 ? 0 : nil
                    } label: {
                        Text(line.text)
                            .font(.system(size: 17, weight: on ? .bold : .regular))
                            .foregroundStyle(on ? Theme.ink : Theme.cream.opacity(0.75))
                            .multilineTextAlignment(line.text.isRightToLeft ? .trailing : .leading)
                            .frame(maxWidth: .infinity, alignment: line.text.isRightToLeft ? .trailing : .leading)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(on ? Theme.sun : .clear, in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    // Not disabled(), which would dim the lines.
                    .allowsHitTesting(showAll)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if song.lines.count > song.part.count {
                Button(showAll ? "Show only your part" : "Pick other lines") { withAnimation { showAll.toggle() } }
                    .font(.headline).frame(minHeight: 44)
                    .accessibilityIdentifier("pick-lines")
            }
        }
        .foregroundStyle(Theme.cream)
    }

    private var timing: some View {
        Panel {
            PanelTitle("Music")
            HStack {
                Text("Starts at \(clock(song.start))").font(.headline).monospacedDigit()
                Spacer()
                Button {
                    if preview.isPlaying { preview.stop() } else { preview.play(song, from: song.start) }
                } label: {
                    Label(preview.isPlaying ? "Stop" : "Listen", systemImage: preview.isPlaying ? "stop.fill" : "play.fill").font(.headline)
                }
            }
            Slider(value: .init(get: { song.start }, set: { song.pickedStart = $0; preview.stop() }), in: 0...max(1, song.duration - 5))
                .accessibilityLabel("Where the music starts")
            if preview.isPlaying, let i = song.partIndex(at: preview.time) {
                Text(song.part[i].text).font(Theme.poster(18)).foregroundStyle(Theme.sun)
            }
            if !song.isBuiltin {
                Text(song.isSynced
                     ? "The words follow the music. If they run early or late, nudge them while it plays."
                     : "Want the words to follow the music? Play the song and tap as each line starts. You can skip this; singing works either way.")
                    .font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7))
                if song.isSynced {
                    Stepper("Words \(song.nudge == 0 ? "on time" : String(format: "%+.1f s", song.nudge))", value: $song.nudge, in: -30...30, step: 0.2)
                        .font(.headline).monospacedDigit()
                }
                Button { preview.stop(); syncing = true } label: {
                    Label(song.isSynced ? "Sync again by tapping" : "Sync by tapping", systemImage: "hand.tap.fill").font(.headline)
                }
                .accessibilityIdentifier("tap-sync")
            }
        }
        .foregroundStyle(Theme.cream)
    }
}

private struct PasteLyrics: View {
    var song: Song
    var done: ([LyricLine]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.system(size: 18, weight: .medium))
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Theme.panel, in: .rect(cornerRadius: 22))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Paste or type the lyrics, one line per row").foregroundStyle(Theme.cream.opacity(0.5)).padding(20).allowsHitTesting(false)
                    }
                }
                .padding(16)
                .background(Theme.night)
                .focused($focused)
                .accessibilityIdentifier("lyrics-text")
                .navigationTitle("Lyrics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            var lines = Lyrics.parse(text)
                            // Lines that weren't touched keep their timing.
                            var old = song.lines
                            for i in lines.indices where lines[i].time == nil {
                                if let j = old.firstIndex(where: { $0.text == lines[i].text }) { lines[i].time = old.remove(at: j).time }
                            }
                            done(lines)
                            dismiss()
                        }
                        .fontWeight(.bold)
                        .disabled(Lyrics.parse(text).isEmpty)
                    }
                }
        }
        .onAppear {
            text = song.lines.map(\.text).joined(separator: "\n")
            focused = true
        }
    }
}

private struct LyricsSearchView: View {
    var song: Song
    var done: ([LyricLine]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var found: [LyricsMatch]?
    @State private var failure: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Panel {
                        TextField("Song name", text: $title).font(.headline)
                        Divider()
                        TextField("Artist", text: $artist).font(.headline)
                    }
                    .foregroundStyle(Theme.cream)
                    .submitLabel(.search)
                    .onSubmit(search)
                    Button(busy ? "Searching…" : "Search", action: search)
                        .buttonStyle(SunButton())
                        .disabled(busy || title.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let failure { Text(failure).foregroundStyle(Theme.coral) }
                    if let found {
                        if found.isEmpty {
                            Text("Nothing found. Check the spelling, or leave the artist empty.").foregroundStyle(Theme.cream.opacity(0.75))
                        } else {
                            Text("Your song is \(clock(song.duration)) long. The closest matches come first.")
                                .font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7))
                        }
                        ForEach(found.prefix(25)) { row($0) }
                    }
                    Text("Lyrics come from lrclib.net. Only the song and artist name are sent.")
                        .font(.footnote).foregroundStyle(Theme.cream.opacity(0.6)).padding(.top, 8)
                }
                .padding(16)
            }
            .background(Theme.night)
            .navigationTitle("Find lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            title = song.title
            artist = song.artist
        }
    }

    private func row(_ match: LyricsMatch) -> some View {
        Button {
            done(match.lines)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(match.trackName ?? "").font(.system(size: 18, weight: .bold))
                Text([match.artistName, match.duration.map(clock), match.isSynced ? "follows the music" : "words only"].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(match.isSynced ? Theme.sun : Theme.cream.opacity(0.65))
                Text(match.lines.prefix(2).map(\.text).joined(separator: " / ")).font(.subheadline).foregroundStyle(Theme.cream.opacity(0.65)).lineLimit(2)
            }
            .foregroundStyle(Theme.cream)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.panel, in: .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .disabled(match.lines.isEmpty)
    }

    private func search() {
        guard !busy else { return }
        busy = true
        failure = nil
        Task {
            do {
                found = try await LyricsSearch.find(title: title.trimmingCharacters(in: .whitespaces),
                                                    artist: artist.trimmingCharacters(in: .whitespaces), duration: song.duration)
            } catch let error as URLError where error.code == .notConnectedToInternet {
                failure = "You're offline. Connect to the internet, or paste the words."
            } catch { failure = error.localizedDescription }
            busy = false
        }
    }
}

/// Play the song and tap as each line starts; one more tap marks where the part ends.
private struct TapSync: View {
    var song: Song
    var done: (Song) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preview = Preview()
    @State private var taps: [Double] = []

    var body: some View {
        let part = song.part, n = taps.count
        VStack(spacing: 18) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Text(clock(preview.time)).monospacedDigit()
            }
            .font(.headline)
            Spacer()
            if n > part.count {
                Text("Synced").font(Theme.poster(40)).foregroundStyle(Theme.sun)
            } else {
                Text(n < part.count ? "Tap when this line starts" : "Tap when that line is over").font(.headline).foregroundStyle(Theme.cream.opacity(0.7))
                Text(part[min(n, part.count - 1)].text).font(Theme.poster(30)).foregroundStyle(Theme.cream)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.5)
                if n + 1 < part.count { Text(part[n + 1].text).font(.title3).foregroundStyle(Theme.cream.opacity(0.45)).multilineTextAlignment(.center) }
            }
            Spacer()
            HStack(spacing: 22) {
                Button("Back 10 s", systemImage: "gobackward.10") { preview.skip(-10) }
                Button(preview.isPlaying ? "Pause" : "Play", systemImage: preview.isPlaying ? "pause.fill" : "play.fill") {
                    if preview.isPlaying { preview.stop() } else { preview.play(song, from: preview.time) }
                }
                Button("Forward 10 s", systemImage: "goforward.10") { preview.skip(10) }
                Button("Undo tap", systemImage: "arrow.uturn.backward") { if !taps.isEmpty { taps.removeLast() } }.disabled(taps.isEmpty)
            }
            .labelStyle(.iconOnly).font(.title2).frame(minHeight: 44)
            if n > part.count {
                Button("Use these times", action: save).buttonStyle(SunButton())
            } else {
                Button { tap() } label: {
                    Text("Tap").font(Theme.poster(34)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 170)
                        .background(Theme.sun, in: .rect(cornerRadius: 36))
                }
                .buttonStyle(.plain)
                .disabled(!preview.isPlaying)
                .opacity(preview.isPlaying ? 1 : 0.4)
            }
        }
        .padding(22)
        .background(Theme.night)
        .onAppear { preview.play(song, from: max(0, song.start - 3)) }
        .onDisappear { preview.stop() }
    }

    private func tap() {
        let now = preview.now()
        // Going back in the song and tapping again replaces the later taps.
        taps.removeAll { $0 >= now }
        taps.append(now)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if taps.count > song.part.count { preview.stop() }
    }

    private func save() {
        var new = song
        for i in new.lines.indices where !new.partRange.contains(i) { new.lines[i].time = nil }
        for (k, i) in new.partRange.enumerated() { new.lines[i].time = taps[k] }
        new.partEnd = taps.last
        new.nudge = 0
        new.pickedStart = nil
        done(new)
        dismiss()
    }
}
