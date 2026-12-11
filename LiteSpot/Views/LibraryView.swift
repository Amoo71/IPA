import SwiftUI

struct LibraryView: View {
    enum Tab: String, CaseIterable { case playlists = "Playlists", albums = "Alben" }

    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(\.openSettings) private var openSettings

    @State private var tab: Tab = .playlists
    @State private var playlists: [SPlaylist] = []
    @State private var albums: [SAlbum] = []
    @State private var user: SUser?
    @State private var loading = false

    var body: some View {
        List {
            Picker("Ansicht", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            .clearRow()

            NavigationLink(value: Route.liked) {
                HStack(spacing: 12) {
                    ZStack {
                        LinearGradient(colors: [Color.brand, Color.brand.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "heart.fill").foregroundStyle(.white)
                    }
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lieblingssongs")
                        Text("Playlist").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .clearRow()

            switch tab {
            case .playlists:
                ForEach(playlists, id: \.id) { p in
                    NavigationLink(value: Route.playlist(p)) {
                        MediaRow(title: p.name, subtitle: "Playlist · \(p.owner?.displayName ?? "")", images: p.images)
                    }
                    .clearRow()
                }
            case .albums:
                ForEach(albums, id: \.id) { a in
                    NavigationLink(value: Route.album(id: a.id, name: a.name)) {
                        MediaRow(title: a.name, subtitle: "Album · \(a.artists?.first?.name ?? "")", images: a.images)
                    }
                    .clearRow()
                }
            }
        }
        .listStyle(.plain)
        .screenBackground()
        .navigationTitle("Bibliothek")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openSettings() } label: {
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
            }
        } catch {
            player.showToast(error.localizedDescription)
        }
    }
}
