import SwiftUI
import UniformTypeIdentifiers
import SingCore

struct SongsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Song?

    var body: some View {
        NavigationStack {
            SongList { editing = $0 }
                .navigationTitle("Songs")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
                .navigationDestination(item: $editing) { SongEditor(song: $0) }
        }
        .practiceOnTop()
    }
}

/// Your songs, the built-in ones, and a way to add more. Used to browse and to pick.
struct SongList: View {
    var pick: (Song) -> Void
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var busy = false
    @State private var fresh: Song?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Button { importing = true } label: {
                    Label(busy ? "Adding…" : "Add an MP3", systemImage: "plus")
                }
                .buttonStyle(SunButton())
                .disabled(busy)
                .accessibilityIdentifier("add-song")
                if model.ownSongs.isEmpty {
                    Text("Save a song to the Files app, or share it from WhatsApp or a browser and choose Singrise.")
                        .font(.subheadline).foregroundStyle(Theme.cream.opacity(0.7)).padding(.vertical, 6)
                } else {
                    header("Your songs")
                    ForEach(model.ownSongs) { row($0) }
                }
                header("Built in")
                ForEach(model.builtinSongs) { row($0) }
            }
            .padding(16)
        }
        .background(Theme.night)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            busy = true
            Task {
                do {
                    let song = try await SongImport.add(url)
                    model.save(song: song)
                    fresh = song
                } catch { model.problem = error.localizedDescription }
                busy = false
            }
        }
        .navigationDestination(item: $fresh) { SongEditor(song: $0) }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.headline).foregroundStyle(Theme.cream.opacity(0.7)).padding(.top, 14)
    }

    private func row(_ song: Song) -> some View {
        Button { if song.isReady { pick(song) } else { fresh = song } } label: {
            HStack(spacing: 14) {
                Cover(title: song.title)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).font(.system(size: 18, weight: .bold)).lineLimit(1)
                    Text(song.isReady ? (song.isBuiltin || song.artist.isEmpty ? clock(song.duration) : song.artist) : "Needs lyrics")
                        .font(.subheadline).foregroundStyle(song.isReady ? Theme.cream.opacity(0.65) : Theme.coral).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.cream.opacity(0.5))
            }
            .foregroundStyle(Theme.cream)
            .padding(12)
            .padding(.trailing, 6)
            .background(Theme.panel, in: .rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
    }
}
