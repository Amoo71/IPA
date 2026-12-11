import SwiftUI

// MARK: - Shared header

struct DetailHeader: View {
    let images: [SImage]?
    let title: String
    let subtitle: String
    var circle = false
    let contextURI: String

    var body: some View {
        VStack(spacing: 14) {
            Artwork(url: art(images), size: 230, radius: 10, circle: circle)
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
            Text(title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            PlayButtons(contextURI: contextURI)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

// MARK: - Playlist

struct PlaylistView: View {
    let playlist: SPlaylist
    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player

    @State private var tracks: [STrack] = []
    @State private var next: String?
    @State private var restricted = false
    @State private var loaded = false

    var body: some View {
        List {
            DetailHeader(
                images: playlist.images,
                title: playlist.name,
                subtitle: [plainText(playlist.description), playlist.owner?.displayName ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"),
                contextURI: playlist.uri
            )
            if restricted {
                Text("Spotify zeigt Titellisten über die API nur noch für deine eigenen Playlists. Abspielen funktioniert trotzdem.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in
                Button {
                    Task { await player.play(context: playlist.uri, offsetURI: t.uri) }
                } label: { TrackRow(track: t) }
                .buttonStyle(.plain)
                .onAppear { if i == tracks.count - 1 { Task { await loadMore() } } }
            }
        }
        .listStyle(.plain)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if !loaded { await load() } }
    }

    private func load() async {
        do {
            let page = try await api.playlistItems(playlist.id)
            tracks = page.items.compactMap(\.track)
            next = page.next
        } catch let e as APIError where e.status == 403 || e.status == 404 {
            restricted = true
        } catch {
            player.lastError = error.localizedDescription
        }
        loaded = true
    }

    private func loadMore() async {
        guard let n = next, let url = URL(string: n) else { return }
        next = nil
        if let page: Paging<PlaylistEntry> = try? await api.get(url: url) {
            tracks += page.items.compactMap(\.track)
            next = page.next
        }
    }
}

// MARK: - Album

struct AlbumView: View {
    let id: String
    let name: String
    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @State private var album: FullAlbum?

    var body: some View {
        List {
            if let album {
                DetailHeader(
                    images: album.images,
                    title: album.name,
                    subtitle: [album.artists?.map(\.name).joined(separator: ", ") ?? "", String((album.releaseDate ?? "").prefix(4))]
                        .filter { !$0.isEmpty }.joined(separator: " · "),
                    contextURI: album.uri
                )
                if let artist = album.artists?.first, let aid = artist.id {
                    NavigationLink(value: Route.artist(id: aid, name: artist.name)) {
                        Label(artist.name, systemImage: "person.circle")
                    }
                }
                ForEach(Array((album.tracks?.items ?? []).enumerated()), id: \.offset) { i, t in
                    Button {
                        Task { await player.play(context: album.uri, offsetURI: t.uri) }
                    } label: { TrackRow(track: t, index: i + 1, showArt: false) }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if album == nil { ProgressView() } }
        .task {
            if album == nil {
                do { album = try await api.album(id) } catch { player.lastError = error.localizedDescription }
            }
        }
    }
}

// MARK: - Artist

struct ArtistView: View {
    let id: String
    let name: String
    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @State private var artist: SArtist?
    @State private var albums: [SAlbum] = []

    var body: some View {
        List {
            DetailHeader(
                images: artist?.images,
                title: name,
                subtitle: (artist?.genres ?? []).prefix(3).joined(separator: " · "),
                circle: true,
                contextURI: "spotify:artist:\(id)"
            )
            if !albums.isEmpty {
                Section("Releases") {
                    ForEach(albums, id: \.id) { a in
                        NavigationLink(value: Route.album(id: a.id, name: a.name)) {
                            MediaRow(title: a.name, subtitle: [a.year, (a.albumType ?? "").capitalized].filter { !$0.isEmpty }.joined(separator: " · "), images: a.images)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard artist == nil else { return }
            async let a = api.artist(id)
            async let al = api.artistAlbums(id)
            artist = try? await a
            albums = (try? await al.items) ?? []
        }
    }
}
