import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(PlaylistImporter.self) private var importer
    @State private var showFilePicker = false
    @State private var showSpotifyImport = false
    @State private var spotifyPlaylists: [SPlaylist] = []
    @State private var loadingSpotify = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Import buttons
                HStack(spacing: 12) {
                    Button {
                        showFilePicker = true
                    } label: {
                        Label("Dateien importieren", systemImage: "plus.circle.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showSpotifyImport = true
                    } label: {
                        Label("Spotify Import", systemImage: "arrow.down.circle.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)

                // Local music
                let localTracks = LocalFileManager.shared.tracks
                if !localTracks.isEmpty {
                    sectionHeader("Deine Dateien (\(localTracks.count))")
                    Button {
                        player.play(tracks: localTracks.map { $0.toNowTrack() })
                    } label: {
                        Label("Alle abspielen", systemImage: "play.fill")
                            .font(.subheadline)
                            .padding(.horizontal)
                    }
                    .buttonStyle(.plain)

                    ForEach(localTracks) { track in
                        localTrackRow(track)
                    }
                    .padding(.horizontal)
                }

                // Local playlists
                let localPlaylists = LocalFileManager.shared.playlists
                if !localPlaylists.isEmpty {
                    sectionHeader("Deine Playlists")
                    ForEach(localPlaylists) { pl in
                        NavigationLink(value: Route.localPlaylist(pl.id)) {
                            HStack(spacing: 12) {
                                Image(systemName: "music.note.list")
                                    .frame(width: 48, height: 48)
                                    .background(.ultraThinMaterial)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pl.name).font(.subheadline).lineLimit(1)
                                    Text("\(pl.trackIDs.count) Songs").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal)
                }

                // Imported playlists (from Spotify matching)
                if !importer.importedPlaylists.isEmpty {
                    sectionHeader("Importierte Playlists")
                    ForEach(importer.importedPlaylists) { pl in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(pl.name).font(.subheadline.bold())
                                Spacer()
                                Text("\(pl.matchedCount)/\(pl.totalCount) gefunden")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button {
                                let matched = pl.results.compactMap(\.matched)
                                if !matched.isEmpty { player.play(tracks: matched) }
                            } label: {
                                Label("Gefundene abspielen", systemImage: "play.fill")
                                    .font(.caption)
                            }
                            .buttonStyle(.plain)

                            // Show unmatched
                            let unmatched = pl.results.filter { $0.matched == nil }
                            if !unmatched.isEmpty {
                                DisclosureGroup("Nicht gefunden (\(unmatched.count))") {
                                    ForEach(unmatched) { r in
                                        HStack {
                                            VStack(alignment: .leading) {
                                                Text(r.spotifyTrack.name).font(.caption).lineLimit(1)
                                                Text(r.spotifyTrack.artistLine).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                    }
                                }
                                .font(.caption)
                            }
                        }
                        .padding()
                        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .padding(.horizontal)
                }

                if localTracks.isEmpty && localPlaylists.isEmpty && importer.importedPlaylists.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note.house.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                        Text("Noch keine Musik")
                            .font(.headline)
                        Text("Importiere Dateien oder eine Spotify-Playlist.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                }

                Spacer(minLength: 120)
            }
            .padding(.top, 8)
            .screenBackground()
        }
        .sheet(isPresented: $showFilePicker) {
            DocumentPickerView { urls in
                let count = LocalFileManager.shared.importFiles(urls)
                if count > 0 { player.showToast("\(count) Songs importiert") }
            }
        }
        .sheet(isPresented: $showSpotifyImport) {
            SpotifyImportSheet(playlists: $spotifyPlaylists, loading: $loadingSpotify)
        }
    }

    private func localTrackRow(_ track: LocalTrack) -> some View {
        Button {
            let all = LocalFileManager.shared.tracks.map { $0.toNowTrack() }
            let idx = LocalFileManager.shared.tracks.firstIndex(of: track) ?? 0
            player.play(tracks: all, at: idx)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "music.note")
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(track.durationMs.mmss).font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title).font(.title3.bold()).padding(.horizontal)
    }
}

// MARK: - Document picker

struct DocumentPickerView: UIViewControllerRepresentable {
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let types = [UTType.audio, UTType.mp3, UTType.mpeg4Audio, UTType.wav, UTType.aiff].compactMap { $0 }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uvc: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}

// MARK: - Spotify import sheet

struct SpotifyImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlaylistImporter.self) private var importer
    @Environment(AuthManager.self) private var auth
    @Binding var playlists: [SPlaylist]
    @Binding var loading: Bool

    var body: some View {
        NavigationStack {
            Group {
                if !auth.isLoggedIn {
                    VStack(spacing: 16) {
                        Text("Spotify Login nötig")
                            .font(.headline)
                        Text("Um deine Playlists zu importieren, musst du dich bei Spotify anmelden.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Bei Spotify anmelden") {
                            Task {
                                try? await auth.login()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                } else if loading {
                    ProgressView("Lade Playlists …")
                } else if playlists.isEmpty {
                    VStack(spacing: 12) {
                        Text("Keine Playlists gefunden")
                            .font(.headline)
                        Button("Erneut laden") {
                            loadPlaylists()
                        }
                    }
                } else {
                    List(playlists, id: \.id) { pl in
                        Button {
                            Task {
                                await importer.importPlaylist(pl)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: art(pl.images, small: true)) { img in
                                    img.resizable().scaledToFill()
                                } placeholder: {
                                    RoundedRectangle(cornerRadius: 4).fill(.ultraThinMaterial)
                                }
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 4))

                                VStack(alignment: .leading) {
                                    Text(pl.name).lineLimit(1)
                                    Text(pl.owner?.displayName ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(importer.isImporting)
                    }
                }
            }
            .navigationTitle("Spotify Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .overlay {
                if importer.isImporting {
                    VStack {
                        ProgressView()
                        Text(importer.progress).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding()
                    .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
        .onAppear { if playlists.isEmpty && auth.isLoggedIn { loadPlaylists() } }
    }

    private func loadPlaylists() {
        loading = true
        Task {
            playlists = (try? await importer.fetchPlaylists()) ?? []
            loading = false
        }
    }
}
