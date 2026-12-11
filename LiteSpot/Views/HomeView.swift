import SwiftUI

struct HomeView: View {
    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(\.openSettings) private var openSettings

    @State private var playlists: [SPlaylist] = []
    @State private var recent: [STrack] = []
    @State private var topTracks: [STrack] = []
    @State private var topArtists: [SArtist] = []
    @State private var releases: [SAlbum] = []
    @State private var loaded = false
    @State private var error: String?

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Guten Morgen"
        case 12..<18: return "Hallo"
        default: return "Guten Abend"
        }
    }

    private let grid = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                LazyVGrid(columns: grid, spacing: 8) {
                    NavigationLink(value: Route.liked) {
                        QuickTile(title: "Lieblingssongs", images: nil, systemImage: "heart.fill")
                    }
                    .buttonStyle(.plain)
                    ForEach(playlists.prefix(7), id: \.id) { p in
                        NavigationLink(value: Route.playlist(p)) {
                            QuickTile(title: p.name, images: p.images, systemImage: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)

                if !recent.isEmpty {
                    Shelf(title: "Zuletzt gehört") {
                        ForEach(recent, id: \.uri) { t in
                            Button {
                                if let album = t.album {
                                    player.play(context: album.uri, offsetURI: t.uri)
                                } else {
                                    player.play(uris: [t.uri])
                                }
                            } label: {
                                CoverCard(title: t.name, subtitle: t.artistLine, images: t.album?.images)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !topArtists.isEmpty {
                    Shelf(title: "Deine Top-Artists") {
                        ForEach(topArtists, id: \.name) { a in
                            if let id = a.id {
                                NavigationLink(value: Route.artist(id: id, name: a.name)) {
                                    VStack(spacing: 8) {
                                        Artwork(url: art(a.images, small: true), size: 120, circle: true)
                                        Text(a.name).font(.footnote.weight(.semibold)).lineLimit(1)
                                    }
                                    .frame(width: 120)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !releases.isEmpty {
                    Shelf(title: "Neu erschienen") {
                        ForEach(releases, id: \.id) { a in
                            NavigationLink(value: Route.album(id: a.id, name: a.name)) {
                                CoverCard(title: a.name, subtitle: a.artists?.first?.name ?? "", images: a.images)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !topTracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Gerade oft gehört")
                        VStack(spacing: 10) {
                            ForEach(Array(topTracks.enumerated()), id: \.offset) { _, t in
                                Button {
                                    player.play(uris: topTracks.map(\.uri), offsetURI: t.uri)
                                } label: { TrackRow(track: t) }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
            .padding(.vertical)
        }
        .screenBackground()
        .navigationTitle(greeting)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { openSettings() } label: { Image(systemName: "gearshape") }
            }
        }
        .refreshable { await load() }
        .task { if !loaded { await load() } }
        .overlay {
            if loaded && playlists.isEmpty && recent.isEmpty, let error {
                ContentUnavailableView("Konnte nicht laden", systemImage: "wifi.exclamationmark", description: Text(error))
            } else if !loaded {
                ProgressView()
            }
        }
    }

    private func load() async {
        async let p = api.myPlaylists()
        async let r = api.recentlyPlayed()
        async let tt = api.topTracks()
        async let ta = api.topArtists()
        async let nr = api.newReleases()
        do { playlists = try await p.items } catch { self.error = error.localizedDescription }
        recent = ((try? await r.items) ?? []).map(\.track).uniqued(by: \.uri)
        topTracks = (try? await tt.items) ?? []
        topArtists = (try? await ta.items) ?? []
        releases = (try? await nr) ?? []
        loaded = true
    }
}

// MARK: - Building blocks

struct QuickTile: View {
    let title: String
    let images: [SImage]?
    let systemImage: String?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let systemImage {
                    ZStack {
                        LinearGradient(colors: [Color.brand, Color.brand.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: systemImage).font(.title3).foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    Artwork(url: art(images, small: true), size: 52, radius: 12)
                }
            }
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(4)
        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
    }
}

struct CoverCard: View {
    let title: String
    let subtitle: String
    let images: [SImage]?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Artwork(url: art(images, small: true), size: 140, radius: 12)
            Text(title).font(.footnote.weight(.semibold)).lineLimit(1)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 140)
    }
}

struct Shelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) { content }
                    .padding(.horizontal)
            }
        }
    }
}
