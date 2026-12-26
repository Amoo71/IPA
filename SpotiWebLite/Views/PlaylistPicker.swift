import SwiftUI

/// The song a playlist is picked for.
struct PickTrack: Identifiable, Equatable {
    var id: String { title + "|" + artist + "|" + (uri ?? "") }
    let title: String
    let artist: String
    let album: String
    let artwork: URL?
    let uri: String?
    let durationMs: Int

    init(title: String, artist: String, album: String = "", artwork: URL? = nil, uri: String? = nil, durationMs: Int = 0) {
        self.title = title; self.artist = artist; self.album = album
        self.artwork = artwork; self.uri = uri; self.durationMs = durationMs
    }

    init(_ s: WebPlayer.State) {
        self.init(title: s.title, artist: s.artist, album: s.album, artwork: s.artwork, uri: s.uri, durationMs: s.durationMs)
    }
}

/// Hold a heart / + anywhere → this sheet; a tap on a playlist adds the song at once.
@MainActor
@Observable
final class PlaylistPicker {
    static let shared = PlaylistPicker()
    var track: PickTrack?
    @ObservationIgnored private var saving: Set<String> = []

    /// Last used playlists come first.
    private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "pl.recent") ?? [] {
        didSet { UserDefaults.standard.set(recent, forKey: "pl.recent") }
    }

    func used(_ id: String) {
        recent = Array(([id] + recent.filter { $0 != id }).prefix(6))
    }

    func unlike(_ t: PickTrack) async { await favourite(t, false) }

    /// Favourite through the library access – for pages without a heart button.
    func favourite(_ t: PickTrack, _ on: Bool) async {
        guard !saving.contains(t.id) else { return }
        saving.insert(t.id)
        defer { saving.remove(t.id) }
        do {
            let info = try await LibraryStore.shared.resolve(t)
            if on {
                try await LibraryStore.shared.saveSong(uri: info.uri)
                Toast.show(L("Added to favourites", "Zu Favoriten hinzugefügt"), icon: "heart.fill")
            } else {
                try await LibraryStore.shared.removeSong(uri: info.uri)
            }
        } catch {
            Toast.show(error.localizedDescription, icon: "exclamationmark.triangle.fill")
        }
    }
}

struct PlaylistPickerSheet: View {
    let track: PickTrack
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var adding: String?          // playlist being written to
    @State private var error: String?
    @State private var naming = false
    @State private var newName = ""

    private var store: LibraryStore { .shared }
    private var look: Appearance { .shared }

    private var playlists: [LibraryItem] {
        let recent = PlaylistPicker.shared.recent
        let own = store.editablePlaylists
        let sorted = recent.compactMap { id in own.first { $0.id == id } } + own.filter { !recent.contains($0.id) }
        let f = filter.trimmingCharacters(in: .whitespaces)
        return f.isEmpty ? sorted : sorted.filter { $0.name.localizedCaseInsensitiveContains(f) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if SpotifyAccount.shared.canLoad {
                search
                ScrollView {
                    LazyVStack(spacing: 2) {
                        newRow
                        ForEach(playlists) { p in row(p) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
            } else {
                ScrollView { ConnectCard().padding(16) }
            }
        }
        .foregroundStyle(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground { Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.35)) }
        .preferredColorScheme(.dark)
        .tint(Color.brand)
        .task { _ = try? await store.resolve(track) }        // looked up while you choose → adding is instant
        .task { store.kick() }
        .alert(L("New playlist", "Neue Playlist"), isPresented: $naming) {
            TextField(L("Name", "Name"), text: $newName)
            Button(L("Create & add", "Erstellen & hinzufügen")) { createAndAdd() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Group {
                if let a = track.artwork { CachedImage(url: a, maxPixel: 240) }
                else { Color.white.opacity(0.08).overlay(Image(systemName: "music.note").foregroundStyle(.secondary)) }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Add to playlist", "Zu Playlist hinzufügen")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(track.title).font(.headline).lineLimit(1)
                if let error { Text(error).font(.caption).foregroundStyle(.red).lineLimit(3) }
                else if !track.artist.isEmpty { Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 14)
        .animation(.smooth(duration: 0.2), value: error)
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L("Find a playlist", "Playlist suchen"), text: $filter)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.white.opacity(0.09), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var newRow: some View {
        Button { newName = ""; naming = true } label: {
            rowLabel(L("New playlist", "Neue Playlist"), trailing: { EmptyView() }) {
                Color.white.opacity(0.1).overlay(Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundStyle(look.brandStyle))
            }
        }
        .buttonStyle(RowButtonStyle())
        .disabled(adding != nil)
    }

    private func row(_ p: LibraryItem) -> some View {
        Button { add(p) } label: {
            rowLabel(p.name, trailing: {
                if adding == p.id { ProgressView().controlSize(.small) }
                else { Image(systemName: "plus.circle").font(.title3).foregroundStyle(.white.opacity(0.55)) }
            }) {
                if let s = p.image, let u = URL(string: s) { CachedImage(url: u, maxPixel: 240) }
                else { Color.white.opacity(0.08).overlay(Image(systemName: "music.note.list").foregroundStyle(.secondary)) }
            }
        }
        .buttonStyle(RowButtonStyle())
        .disabled(adding != nil)
    }

    private func rowLabel<T: View, C: View>(_ name: String, @ViewBuilder trailing: () -> T, @ViewBuilder cover: () -> C) -> some View {
        HStack(spacing: 12) {
            cover().frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(name).font(.body.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func add(_ p: LibraryItem) {
        run(p.id) {
            let info = try await store.resolve(track)
            try await store.add(uri: info.uri, to: p)
            finished(p)
        }
    }

    private func createAndAdd() {
        let n = newName.trimmingCharacters(in: .whitespaces)
        run("new") {
            let info = try await store.resolve(track)
            guard let p = try await store.createPlaylist(name: n.isEmpty ? track.title : n, description: "", isPublic: false) else {
                throw LibraryError.message(L("Spotify didn't create the playlist.", "Spotify hat die Playlist nicht erstellt."))
            }
            try await store.add(uri: info.uri, to: p)
            finished(p)
        }
    }

    private func finished(_ p: LibraryItem) {
        PlaylistPicker.shared.used(p.id)
        if look.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        Toast.show(L("Added to \(p.name)", "Zu \(p.name) hinzugefügt"), icon: "checkmark.circle.fill")
        dismiss()
    }

    private func run(_ id: String, _ work: @escaping () async throws -> Void) {
        guard adding == nil else { return }
        adding = id
        error = nil
        Task {
            do { try await work() } catch {
                self.error = error.localizedDescription
                if look.haptics { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            }
            adding = nil
        }
    }
}

// MARK: - Toast

/// One short message at the top, above everything.
@MainActor
@Observable
final class Toast {
    static let shared = Toast()
    struct Message: Equatable { let text: String; let icon: String; let id = UUID() }
    private(set) var message: Message?
    @ObservationIgnored private var task: Task<Void, Never>?

    static func show(_ text: String, icon: String) {
        shared.message = Message(text: text, icon: icon)
        shared.task?.cancel()
        shared.task = Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { shared.message = nil }
        }
    }
}

struct ToastView: View {
    var body: some View {
        let m = Toast.shared.message
        VStack {
            if let m {
                Label { Text(m.text).lineLimit(2) } icon: { Image(systemName: m.icon).foregroundStyle(Appearance.shared.brandStyle) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glass(Capsule(), shadow: true, surface: .banners)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(m.id)
            }
            Spacer()
        }
        .padding(.top, 6)
        .animation(.spring(duration: 0.4, bounce: 0.25), value: m)
        .allowsHitTesting(false)
    }
}
