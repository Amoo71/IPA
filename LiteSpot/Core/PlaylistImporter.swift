import Foundation
import Observation

/// Imports Spotify playlists and matches songs to local files and Audius.
@MainActor
@Observable
final class PlaylistImporter {
    struct MatchResult: Identifiable {
        let id = UUID()
        let spotifyTrack: STrack
        var matched: NowTrack?       // nil = not found
        var source: TrackSource?
    }

    struct ImportedPlaylist: Identifiable {
        let id = UUID()
        let name: String
        let imageURL: URL?
        var results: [MatchResult]

        var matchedCount: Int { results.filter { $0.matched != nil }.count }
        var totalCount: Int { results.count }
    }

    var isImporting = false
    var progress: String = ""
    var importedPlaylists: [ImportedPlaylist] = []

    private let api: SpotifyAPI

    init(api: SpotifyAPI) {
        self.api = api
    }

    /// Fetch the user's Spotify playlists.
    func fetchPlaylists() async throws -> [SPlaylist] {
        try await api.myPlaylists().items
    }

    /// Import a Spotify playlist: fetch tracks, then match each one.
    func importPlaylist(_ playlist: SPlaylist) async {
        isImporting = true
        progress = "Lade \(playlist.name) …"

        do {
            let entries = try await api.playlistItems(playlist.id)
            let tracks = entries.items.compactMap(\.track)
            var results: [MatchResult] = []

            for (i, sTrack) in tracks.enumerated() {
                progress = "Matche \(i + 1)/\(tracks.count) …"
                let match = await matchTrack(name: sTrack.name, artist: sTrack.artistLine)
                results.append(MatchResult(
                    spotifyTrack: sTrack,
                    matched: match?.track,
                    source: match?.source
                ))
            }

            let imported = ImportedPlaylist(
                name: playlist.name,
                imageURL: art(playlist.images),
                results: results
            )
            importedPlaylists.append(imported)
        } catch {
            progress = "Fehler: \(error.localizedDescription)"
        }

        isImporting = false
        progress = ""
    }

    /// Try to match a song by name + artist across sources.
    private func matchTrack(name: String, artist: String) async -> (track: NowTrack, source: TrackSource)? {
        // 1. Check local files first (fastest, no network)
        let locals = LocalFileManager.shared.tracks
        let normalName = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let normalArtist = artist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        if let local = locals.first(where: {
            $0.title.lowercased().contains(normalName) ||
            normalName.contains($0.title.lowercased())
        }) {
            // Fuzzy: title matches and artist somewhat matches
            if local.artist.lowercased().contains(normalArtist.components(separatedBy: ",").first ?? "") ||
               normalArtist.contains(local.artist.lowercased()) ||
               local.artist == "Unbekannt" {
                return (local.toNowTrack(), .local)
            }
        }

        // 2. Search on Audius
        do {
            let query = "\(artist) \(name)"
            let audiusTracks = try await AudiusAPI.shared.searchTracks(query, limit: 5)

            // Find best match by comparing title + artist
            for aTrack in audiusTracks {
                let aTitle = aTrack.title.lowercased()
                let aArtist = aTrack.user.name.lowercased()

                let titleMatch = aTitle.contains(normalName) || normalName.contains(aTitle) ||
                    levenshteinSimilarity(aTitle, normalName) > 0.7
                let artistMatch = aArtist.contains(normalArtist.components(separatedBy: ",").first ?? "") ||
                    normalArtist.contains(aArtist)

                if titleMatch && artistMatch {
                    return (aTrack.toNowTrack(), .audius)
                }
            }
        } catch {
            // Audius search failed, skip
        }

        return nil
    }

    /// Create a local playlist from matched results.
    func createLocalPlaylist(from imported: ImportedPlaylist) {
        let matchedTracks = imported.results.compactMap(\.matched)
        guard !matchedTracks.isEmpty else { return }
        // We don't have a unified playlist store yet, so just play them
    }

    /// Simple Levenshtein-based similarity (0..1).
    private func levenshteinSimilarity(_ a: String, _ b: String) -> Double {
        let aChars = Array(a)
        let bChars = Array(b)
        let m = aChars.count, n = bChars.count
        guard m > 0 && n > 0 else { return 0 }

        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)

        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                curr[j] = aChars[i-1] == bChars[j-1]
                    ? prev[j-1]
                    : 1 + min(prev[j], curr[j-1], prev[j-1])
            }
            swap(&prev, &curr)
        }

        let dist = prev[n]
        return 1.0 - Double(dist) / Double(max(m, n))
    }
}
