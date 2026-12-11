import SwiftUI

struct HomeView: View {
    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(\.openSettings) private var openSettings

    @State private var playlists: [SPlaylist] = []
    @State private var recent: [STrack] = []
    @State private var topTracks: [STrack] = []
    @State private var topArtists: [SArtist] = []
    @State private var loaded = false
    @State private var error: String?

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Guten Morgen"
        case 12..<18: return "Hallo"
        default: return "Guten Abend"
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if !player.engine.hasCredentials {
                    EngineCard()
                }
                if !playlists.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(playlists.prefix(6), id: \.id) { p in
                            NavigationLink(value: Route.playlist(p)) {
                                HStack(spacing: 10) {
                                    Artwork(url: art(p.images, small: true), size: 52, radius: 12)
                                    Text(p.name)
                                        .font(.footnote.weight(.semibold))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .glass(RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }

                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Zuletzt gehört")
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(recent, id: \.uri) { t in
                                    Button {
                                        Task { await player.play(context: t.album?.uri, uris: t.album == nil ? [t.uri] : nil, offsetURI: t.album == nil ? nil : t.uri) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Artwork(url: art(t.album?.images, small: true), size: 140, radius: 8)
                                            Text(t.name).font(.footnote.weight(.semibold)).lineLimit(1)
                                            Text(t.artistLine).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        .frame(width: 140)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }

                if !topArtists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Deine Top-Artists")
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(topArtists, id: \.name) { a in
                                    if let id = a.id {
                                        NavigationLink(value: Route.artist(id: id, name: a.name)) {
                                            VStack(spacing: 8) {
                                                Artwork(url: art(a.images, small: true), size: 110, circle: true)
                                                Text(a.name).font(.footnote.weight(.semibold)).lineLimit(1)
                                            }
                                            .frame(width: 110)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }

                if !topTracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Gerade oft gehört")
                        VStack(spacing: 10) {
                            ForEach(Array(topTracks.enumerated()), id: \.offset) { i, t in
                                Button {
                                    Task { await player.play(uris: topTracks.map(\.uri), offsetURI: t.uri) }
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
        do { playlists = try await p.items } catch { self.error = error.localizedDescription }
        recent = ((try? await r.items) ?? []).map(\.track).uniqued(by: \.uri)
        topTracks = (try? await tt.items) ?? []
        topArtists = (try? await ta.items) ?? []
        loaded = true
    }
}
