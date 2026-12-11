import SwiftUI

struct SearchView: View {
    @Environment(SpotifyAPI.self) private var api
    @Environment(PlayerStore.self) private var player

    @State private var query = ""
    @State private var results: SearchResults?
    @State private var error: String?

    var body: some View {
        List {
            if let r = results {
                if let tracks = r.tracks?.items, !tracks.isEmpty {
                    Section("Songs") {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { _, t in
                            Button {
                                if let album = t.album {
                                    player.play(context: album.uri, offsetURI: t.uri)
                                } else {
                                    player.play(uris: [t.uri])
                                }
                            } label: { TrackRow(track: t) }
                            .buttonStyle(.plain)
                            .clearRow()
                        }
                    }
                }
                if let artists = r.artists?.items, !artists.isEmpty {
                    Section("Artists") {
                        ForEach(artists, id: \.uri) { a in
                            if let id = a.id {
                                NavigationLink(value: Route.artist(id: id, name: a.name)) {
                                    MediaRow(title: a.name, subtitle: "Artist", images: a.images, circle: true)
                                }
                                .clearRow()
                            }
                        }
                    }
                }
                if let albums = r.albums?.items, !albums.isEmpty {
                    Section("Alben") {
                        ForEach(albums, id: \.id) { al in
                            NavigationLink(value: Route.album(id: al.id, name: al.name)) {
                                MediaRow(title: al.name, subtitle: [al.year, al.artists?.first?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), images: al.images)
                            }
                            .clearRow()
                        }
                    }
                }
                if let lists = r.playlists?.items, !lists.isEmpty {
                    Section("Playlists") {
                        ForEach(lists, id: \.id) { p in
                            NavigationLink(value: Route.playlist(p)) {
                                MediaRow(title: p.name, subtitle: p.owner?.displayName ?? "Playlist", images: p.images)
                            }
                            .clearRow()
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .screenBackground()
        .navigationTitle("Suche")
        // Own glass search field pinned to the top, so it never ends up under the bottom bar.
        .safeAreaInset(edge: .top, spacing: 0) {
            GlassSearchField(text: $query)
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
        .overlay {
            if query.isEmpty {
                ContentUnavailableView("Was willst du hören?", systemImage: "magnifyingglass", description: Text("Suche nach Songs, Artists, Alben und Playlists."))
            } else if let error {
                ContentUnavailableView("Suche fehlgeschlagen", systemImage: "exclamationmark.triangle", description: Text(error))
            }
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { results = nil; return }
            try? await Task.sleep(for: .milliseconds(350)) // debounce: fewer requests, less radio time
            guard !Task.isCancelled else { return }
            do {
                results = try await api.search(q)
                error = nil
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}


// MARK: - Liquid Glass search field

struct GlassSearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(focused ? Color.brand : .secondary)
                    .symbolEffect(.bounce, value: focused)
                TextField("Songs, Artists, Alben", text: $text)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !text.isEmpty {
                    Button { withAnimation(ChromeState.spring) { text = "" } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(BubbleButtonStyle())
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .glass(Capsule(), interactive: true)
            .contentShape(Capsule())
            .onTapGesture { focused = true }

            if focused {
                Button("Abbrechen") {
                    withAnimation(ChromeState.spring) {
                        text = ""
                        focused = false
                    }
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(BubbleButtonStyle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(ChromeState.spring, value: focused)
        .animation(ChromeState.spring, value: text.isEmpty)
    }
}
