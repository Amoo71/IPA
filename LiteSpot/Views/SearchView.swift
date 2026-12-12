import SwiftUI

struct SearchView: View {
    @Environment(PlayerStore.self) private var player
    @State private var query = ""
    @State private var tracks: [ATrack] = []
    @State private var artists: [AUser] = []
    @State private var playlists: [APlaylist] = []
    @State private var localResults: [LocalTrack] = []
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            // Search field above nav bar
            GlassSearchField(text: $query, placeholder: "Songs, Künstler, Playlists …")
                .padding(.horizontal)
                .padding(.bottom, 8)
                .onChange(of: query) { _, newValue in
                    searchTask?.cancel()
                    searchTask = Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        guard !Task.isCancelled else { return }
                        await search(newValue)
                    }
                }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if query.isEmpty {
                        genreGrid
                    } else {
                        // Local results
                        if !localResults.isEmpty {
                            sectionHeader("Deine Dateien")
                            ForEach(localResults) { track in
                                localRow(track)
                            }
                            .padding(.horizontal)
                        }

                        // Audius tracks
                        if !tracks.isEmpty {
                            sectionHeader("Songs (Audius)")
                            ForEach(tracks) { track in
                                AudiusTrackRow(track: track) {
                                    player.play(tracks: tracks.map { $0.toNowTrack() },
                                               at: tracks.firstIndex(of: track) ?? 0)
                                }
                            }
                            .padding(.horizontal)
                        }

                        // Audius artists
                        if !artists.isEmpty {
                            sectionHeader("Künstler (Audius)")
                            ForEach(artists) { artist in
                                artistRow(artist)
                            }
                            .padding(.horizontal)
                        }

                        // Audius playlists
                        if !playlists.isEmpty {
                            sectionHeader("Playlists (Audius)")
                            ForEach(playlists) { pl in
                                playlistRow(pl)
                            }
                            .padding(.horizontal)
                        }
                    }
                    Spacer(minLength: 120)
                }
                .padding(.top, 8)
            }
        }
        .screenBackground()
    }

    // MARK: Genre grid

    private var genreGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("Genre durchstöbern")
            LazyVGrid(columns: [.init(.flexible()), .init(.flexible())], spacing: 10) {
                ForEach(AudiusAPI.genres, id: \.self) { genre in
                    Button {
                        query = genre
                    } label: {
                        Text(genre)
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    // MARK: Search

    private func search(_ q: String) async {
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty else {
            tracks = []; artists = []; playlists = []; localResults = []
            return
        }

        // Local search
        let lowQ = q.lowercased()
        localResults = LocalFileManager.shared.tracks.filter {
            $0.title.lowercased().contains(lowQ) ||
            $0.artist.lowercased().contains(lowQ) ||
            $0.album.lowercased().contains(lowQ)
        }

        // Audius search (parallel)
        async let t = AudiusAPI.shared.searchTracks(q)
        async let a = AudiusAPI.shared.searchUsers(q)
        async let p = AudiusAPI.shared.searchPlaylists(q)

        tracks = (try? await t) ?? []
        artists = (try? await a) ?? []
        playlists = (try? await p) ?? []
    }

    // MARK: Rows

    private func localRow(_ track: LocalTrack) -> some View {
        Button {
            let all = localResults.map { $0.toNowTrack() }
            let idx = localResults.firstIndex(of: track) ?? 0
            player.play(tracks: all, at: idx)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "music.note")
                    .frame(width: 48, height: 48)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline).lineLimit(1)
                    Text("\(track.artist) · Lokal").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(track.durationMs.mmss).font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func artistRow(_ artist: AUser) -> some View {
        NavigationLink(value: Route.audiusArtist(artist.id)) {
            HStack(spacing: 12) {
                AsyncImage(url: artist.profilePicture?.small) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(.ultraThinMaterial)
                }
                .frame(width: 48, height: 48)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(artist.name).font(.subheadline).lineLimit(1)
                        if artist.isVerified == true {
                            Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(.blue)
                        }
                    }
                    if let count = artist.trackCount {
                        Text("\(count) Songs").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func playlistRow(_ pl: APlaylist) -> some View {
        NavigationLink(value: Route.audiusPlaylist(pl.id)) {
            HStack(spacing: 12) {
                AsyncImage(url: pl.artwork?.small) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 6).fill(.ultraThinMaterial)
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    Text(pl.playlistName).font(.subheadline).lineLimit(1)
                    Text(pl.user.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal)
    }
}

struct GlassSearchField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
