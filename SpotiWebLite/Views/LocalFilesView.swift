import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// "Files" tab of the library: own audio files and own playlists.
struct LocalFilesView: View {
    var filter: String
    var onPlay: () -> Void

    private enum Mode: String, CaseIterable { case songs, playlists }
    @State private var mode: Mode = .songs
    @State private var importing = false
    @State private var busy = false
    @State private var message: String?
    @State private var editing: LocalTrack?
    @State private var openPlaylist: LocalPlaylist?
    @State private var newPlaylist = false
    @State private var newName = ""

    private var lib: LocalLibrary { .shared }
    private var look: Appearance { .shared }

    private var songs: [LocalTrack] {
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return lib.tracks }
        return lib.tracks.filter { $0.title.lowercased().contains(f) || $0.artist.lowercased().contains(f) || $0.album.lowercased().contains(f) }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Picker("", selection: $mode) {
                    Text("Songs").tag(Mode.songs)
                    Text("Playlists").tag(Mode.playlists)
                }
                .pickerStyle(.segmented)
                Button { if mode == .songs { importing = true } else { newName = ""; newPlaylist = true } } label: {
                    Group { if busy { ProgressView() } else { Image(systemName: "plus") } }
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(BubbleButtonStyle())
                .glass(Circle(), interactive: true, surface: .library)
            }
            .padding(.horizontal, 6)
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 10) }

            if mode == .songs {
                let songs = self.songs
                if songs.isEmpty {
                    empty(L("No own songs yet – tap + to add audio files (MP3, M4A, AAC, WAV, AIFF, FLAC, ALAC …).",
                            "Noch keine eigenen Songs – tippe auf +, um Audiodateien hinzuzufügen (MP3, M4A, AAC, WAV, AIFF, FLAC, ALAC …)."))
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { i, t in
                            trackRow(t, last: i == songs.count - 1) {
                                LocalPlayer.shared.play(songs, start: i)
                                onPlay()
                            }
                        }
                    }
                }
            } else {
                if lib.playlists.isEmpty {
                    empty(L("No own playlists yet – tap + to create one.", "Noch keine eigenen Playlists – tippe auf +, um eine zu erstellen."))
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(lib.playlists.enumerated()), id: \.element.id) { i, p in
                            playlistRow(p, last: i == lib.playlists.count - 1)
                        }
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .mpeg4Audio, .mp3, .wav, .aiff], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            busy = true
            Task {
                let failed = await lib.importFiles(urls)
                busy = false
                let ok = urls.count - failed.count
                message = failed.isEmpty
                    ? L("\(ok) added ✓", "\(ok) hinzugefügt ✓")
                    : L("\(ok) added · iOS can't play: \(failed.joined(separator: ", "))", "\(ok) hinzugefügt · iOS kann nicht abspielen: \(failed.joined(separator: ", "))")
            }
        }
        .sheet(item: $editing) { TrackEditor(track: $0) }
        .sheet(item: $openPlaylist) { p in LocalPlaylistView(playlistID: p.id, onPlay: onPlay) }
        .alert(L("New playlist", "Neue Playlist"), isPresented: $newPlaylist) {
            TextField(L("Name", "Name"), text: $newName)
            Button(L("Create", "Erstellen")) { lib.createPlaylist(newName) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 30).padding(.horizontal, 20)
    }

    private func trackRow(_ t: LocalTrack, last: Bool, action: @escaping () -> Void) -> some View {
        LocalRow(title: t.title, subtitle: [t.artist, t.album].filter { !$0.isEmpty }.joined(separator: " · "),
                 artwork: lib.artworkURL(t.artwork), playing: LocalPlayer.shared.active && LocalPlayer.shared.current?.id == t.id,
                 last: last, action: action)
            .contextMenu {
                Button { action() } label: { Label(L("Play", "Abspielen"), systemImage: "play.fill") }
                Button { editing = t } label: { Label(L("Edit title, artist, cover", "Titel, Künstler, Cover bearbeiten"), systemImage: "pencil") }
                if !lib.playlists.isEmpty {
                    Menu {
                        ForEach(lib.playlists) { p in Button(p.name) { lib.add(t, to: p) } }
                    } label: { Label(L("Add to playlist", "Zu Playlist hinzufügen"), systemImage: "text.badge.plus") }
                }
                Button { lib.createPlaylist(t.title, with: [t.id]) } label: { Label(L("New playlist with this", "Neue Playlist damit"), systemImage: "plus.rectangle.on.rectangle") }
                Button(role: .destructive) { lib.delete(t) } label: { Label(L("Delete", "Löschen"), systemImage: "trash") }
            }
    }

    private func playlistRow(_ p: LocalPlaylist, last: Bool) -> some View {
        let items = lib.tracks(of: p)
        let cover = lib.artworkURL(p.artwork) ?? items.lazy.compactMap { lib.artworkURL($0.artwork) }.first
        return LocalRow(title: p.name, subtitle: L("\(items.count) songs", "\(items.count) Songs"), artwork: cover,
                        playing: false, last: last) { openPlaylist = p }
            .contextMenu {
                Button { LocalPlayer.shared.play(items); onPlay() } label: { Label(L("Play", "Abspielen"), systemImage: "play.fill") }
                Button { openPlaylist = p } label: { Label(L("Edit / reorder", "Bearbeiten / sortieren"), systemImage: "pencil") }
                Button(role: .destructive) { lib.delete(p) } label: { Label(L("Delete playlist", "Playlist löschen"), systemImage: "trash") }
            }
    }
}

/// Row in the same style as the library (size, cover corners, dividers follow the settings).
struct LocalRow: View {
    let title: String
    let subtitle: String
    let artwork: URL?
    var playing = false
    var last = false
    let action: () -> Void

    var body: some View {
        let look = Appearance.shared
        let k = CGFloat(look.listScale)
        let side = CGFloat(look.libCover) * k
        Button(action: action) {
            HStack(spacing: 12 * k) {
                LocalCover(url: artwork)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: CGFloat(look.libCoverRadius), style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17 * k, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(playing ? AnyShapeStyle(look.brandStyle) : AnyShapeStyle(.primary))
                    if look.libSubtitles && !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 13 * k)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if playing { Image(systemName: "waveform").foregroundStyle(look.brandStyle).symbolEffect(.variableColor.iterative) }
                else if look.libPlayIcon { Image(systemName: "play.fill").font(.system(size: 13 * k)).foregroundStyle(Color.brand) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6 + CGFloat(look.listSpacing) / 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle())
        .overlay(alignment: .bottom) {
            if look.sepOn && look.sepLibrary && !last { Divider_(inset: CGFloat(look.sepInset)) }
        }
    }
}

struct LocalCover: View {
    let url: URL?
    var maxPixel: CGFloat = 240
    var body: some View {
        Group {
            if let url, FileManager.default.fileExists(atPath: url.path) {
                CachedImage(url: url, maxPixel: maxPixel)
            } else {
                LinearGradient(colors: [Color.brand.opacity(0.55), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").foregroundStyle(.white.opacity(0.85)))
            }
        }
    }
}

/// Edit title, artist, album and cover of an own song.
struct TrackEditor: View {
    let track: LocalTrack
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""
    @State private var cover: UIImage?
    @State private var pick: PhotosPickerItem?
    @State private var fromFiles = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        Group {
                            if let cover { Image(uiImage: cover).resizable().scaledToFill() }
                            else { LocalCover(url: LocalLibrary.shared.artworkURL(track.artwork), maxPixel: 600) }
                        }
                        .frame(width: 160, height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        Spacer()
                    }
                    PhotosPicker(selection: $pick, matching: .images) {
                        Label(L("Cover from Photos", "Cover aus Fotos"), systemImage: "photo")
                    }
                    Button { fromFiles = true } label: { Label(L("Cover from Files", "Cover aus Dateien"), systemImage: "folder") }
                }
                Section {
                    TextField(L("Title", "Titel"), text: $title)
                    TextField(L("Artist", "Künstler"), text: $artist)
                    TextField(L("Album", "Album"), text: $album)
                }
            }
            .navigationTitle(L("Edit song", "Song bearbeiten"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save", "Sichern")) {
                        LocalLibrary.shared.update(track, title: title, artist: artist, album: album, artwork: cover)
                        dismiss()
                    }
                }
            }
            .onAppear { title = track.title; artist = track.artist; album = track.album }
            .onChange(of: pick) { _, item in
                Task { if let d = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: d) { cover = img } }
            }
            .fileImporter(isPresented: $fromFiles, allowedContentTypes: [.image]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: url), let img = UIImage(data: d) { cover = img }
            }
        }
        .tint(Color.brand)
    }
}

/// Own playlist: play, rename, cover, reorder by dragging, swipe to remove, add songs.
struct LocalPlaylistView: View {
    let playlistID: String
    var onPlay: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var name = ""
    @State private var adding = false
    @State private var pick: PhotosPickerItem?

    private var lib: LocalLibrary { .shared }
    private var playlist: LocalPlaylist? { lib.playlists.first { $0.id == playlistID } }

    var body: some View {
        NavigationStack {
            if let p = playlist {
                let items = lib.tracks(of: p)
                List {
                    Section {
                        Button { LocalPlayer.shared.play(items); dismiss(); onPlay() } label: {
                            Label(L("Play", "Abspielen"), systemImage: "play.fill").fontWeight(.semibold)
                        }
                        .disabled(items.isEmpty)
                        Button { adding = true } label: { Label(L("Add songs", "Songs hinzufügen"), systemImage: "plus") }
                        PhotosPicker(selection: $pick, matching: .images) { Label(L("Playlist cover", "Playlist-Cover"), systemImage: "photo") }
                    }
                    Section {
                        ForEach(items) { t in
                            HStack(spacing: 12) {
                                LocalCover(url: lib.artworkURL(t.artwork)).frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading) {
                                    Text(t.title).lineLimit(1)
                                    if !t.artist.isEmpty { Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                }
                            }
                        }
                        .onMove { lib.move(in: p, from: $0, to: $1) }
                        .onDelete { lib.remove(at: $0, from: p) }
                    } footer: {
                        Text(L("Drag to reorder, swipe to remove.", "Ziehen zum Sortieren, wischen zum Entfernen."))
                    }
                }
                .environment(\.editMode, .constant(.active))
                .navigationTitle(p.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(L("Done", "Fertig")) { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { Button(L("Rename", "Umbenennen")) { name = p.name; renaming = true } }
                }
                .alert(L("Rename playlist", "Playlist umbenennen"), isPresented: $renaming) {
                    TextField(L("Name", "Name"), text: $name)
                    Button(L("Save", "Sichern")) { lib.rename(p, name) }
                    Button(L("Cancel", "Abbrechen"), role: .cancel) {}
                }
                .onChange(of: pick) { _, item in
                    Task { if let d = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: d) { lib.rename(p, "", artwork: img) } }
                }
                .sheet(isPresented: $adding) {
                    NavigationStack {
                        List(lib.tracks.filter { !p.trackIDs.contains($0.id) }) { t in
                            Button { lib.add(t, to: p) } label: {
                                HStack { Text(t.title); Spacer(); Image(systemName: "plus.circle.fill").foregroundStyle(Color.brand) }
                            }
                        }
                        .navigationTitle(L("Add songs", "Songs hinzufügen"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { adding = false } } }
                    }
                }
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .tint(Color.brand)
    }
}
