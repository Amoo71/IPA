import SwiftUI

struct LibraryView: View {
    enum Tab: String, CaseIterable { case playlists = "Playlists", albums = "Alben", songs = "Songs" }

    @Environment(SpotifyAPI.self) private var api
    @Environment(AuthManager.self) private var auth
    @Environment(PlayerStore.self) private var player

    @State private var tab: Tab = .playlists
    @State private var playlists: [SPlaylist] = []
    @State private var albums: [SAlbum] = []
    @State private var songs: [STrack] = []
    @State private var songsNext: String?
    @State private var user: SUser?
    @State private var loading = false

    var body: some View {
        List {
            Picker("Ansicht", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)

            switch tab {
            case .playlists:
                ForEach(playlists, id: \.id) { p in
                    NavigationLink(value: Route.playlist(p)) {
                        MediaRow(title: p.name, subtitle: "Playlist · \(p.owner?.displayName ?? "")", images: p.images)
                    }
                }
            case .albums:
                ForEach(albums, id: \.id) { a in
                    NavigationLink(value: Route.album(id: a.id, name: a.name)) {
                        MediaRow(title: a.name, subtitle: "Album · \(a.artists?.first?.name ?? "")", images: a.images)
                    }
                }
            case .songs:
                ForEach(Array(songs.enumerated()), id: \.offset) { i, t in
                    Button {
                        // Liked Songs has no public context URI, so queue the loaded songs from here.
                        let slice = Array(songs[i...].prefix(100)).map(\.uri)
                        Task { await player.play(uris: slice) }
                    } label: { TrackRow(track: t) }
                    .buttonStyle(.plain)
                    .onAppear { if i == songs.count - 1 { Task { await loadMoreSongs() } } }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Bibliothek")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let name = user?.displayName { Text(name) }
                    Button { player.openDevices() } label: { Label("Gerät wählen", systemImage: "hifispeaker.2") }
                    Button { player.openSpotifyApp() } label: { Label("Spotify-App öffnen", systemImage: "arrow.up.forward.app") }
                    Divider()
                    Button(role: .destructive) { player.stopPolling(); auth.logout() } label: {
                        Label("Abmelden", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Artwork(url: art(user?.images, small: true), size: 30, circle: true)
                }
            }
        }
        .refreshable { await load(force: true) }
        .task(id: tab) { await load(force: false) }
        .task { if user == nil { user = try? await api.me() } }
        .overlay { if loading && isEmpty { ProgressView() } }
    }

    private var isEmpty: Bool {
        switch tab {
        case .playlists: return playlists.isEmpty
        case .albums: return albums.isEmpty
        case .songs: return songs.isEmpty
        }
    }

    private func load(force: Bool) async {
        guard force || isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            switch tab {
            case .playlists: playlists = try await api.myPlaylists().items
            case .albums: albums = try await api.savedAlbums().items.map(\.album)
            case .songs:
                let page = try await api.savedTracks()
                songs = page.items.map(\.track)
                songsNext = page.next
            }
        } catch {
            player.lastError = error.localizedDescription
        }
    }

    private func loadMoreSongs() async {
        guard let next = songsNext, let url = URL(string: next) else { return }
        songsNext = nil
        if let page: Paging<SavedTrack> = try? await api.get(url: url) {
            songs += page.items.map(\.track)
            songsNext = page.next
        }
    }
}
