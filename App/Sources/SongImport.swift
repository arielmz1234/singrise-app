import AVFoundation
import SingCore

enum SongImport {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    /// Copies a song into the app and reads its name, length and any lyrics stored inside it.
    static func add(_ url: URL) async throws -> Song {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension.lowercased()
        let name = UUID().uuidString + "." + ext
        let copy = Files.songs.appending(path: name)
        try await Task.detached { try FileManager.default.copyItem(at: url, to: copy) }.value
        do {
            let asset = AVURLAsset(url: copy, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            if try await asset.load(.hasProtectedContent) {
                throw Failure(errorDescription: "This song is copy-protected, so other apps can't play it. Pick a plain MP3.")
            }
            guard try await asset.load(.isPlayable), (try? AVAudioPlayer(contentsOf: copy)) != nil else {
                throw Failure(errorDescription: "iPhone can't play this file. Try an MP3 or M4A.")
            }
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds >= 5 else {
                throw Failure(errorDescription: "This file is too short to wake anyone up. Pick one longer than 5 seconds.")
            }
            let guess = Lyrics.guess(fileName: url.lastPathComponent)
            let common = (try? await asset.load(.commonMetadata)) ?? []
            func tag(_ id: AVMetadataIdentifier) async -> String? {
                guard let item = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: id).first,
                      let text = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { return nil }
                return text
            }
            let title = await tag(.commonIdentifierTitle), artist = await tag(.commonIdentifierArtist)
            var song = Song(title: title ?? guess.title, artist: artist ?? (title == nil ? guess.artist : ""),
                            fileName: name, duration: seconds)
            if let words = (try? await asset.load(.lyrics)) ?? nil { song.setLyrics(Lyrics.parse(words)) }
            return song
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }
}

enum LyricsSearch {
    static func find(title: String, artist: String, duration: Double) async throws -> [LyricsMatch] {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty { parts.queryItems?.append(URLQueryItem(name: "artist_name", value: artist)) }
        // URLComponents leaves "+" alone, which servers read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: parts.url!, timeoutInterval: 20)
        request.setValue("Singrise/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SongImport.Failure(errorDescription: "The lyrics site isn't answering right now. Try again in a minute, or paste the words.")
        }
        return LyricsMatch.ranked(try JSONDecoder().decode([LyricsMatch].self, from: data), duration: duration)
    }
}
