import SwiftUI

/// Native "Your Library" (playlists, liked songs, albums, artists) from the Web API.
/// Tapping an entry opens it in the Spotify web player and starts playback there.
struct LibraryPanel: View, Equatable {
    // RootView redraws often (bar drag, player, colours); a list of 1000+ songs must not redraw with it
    static func == (a: LibraryPanel, b: LibraryPanel) -> Bool { a.visible == b.visible }

    var visible: Bool = true
    var onPlay: () -> Void

    @State private var section: LibrarySection = Appearance.shared.visibleLibraryTabs.first ?? .playlists
    @State private var filter = ""
    private var account: SpotifyAccount { .shared }
    private var store: LibraryStore { .shared }

    // header (title, tabs, search) slides away while scrolling down and comes back on the first scroll up
    @State private var headerShown = true
    @State private var headerHeight: CGFloat = 170
    @State private var scroll = ScrollTrack()          // not observed: scrolling alone never redraws the list
    // long-press actions
    @State private var renaming: LibraryItem?
    @State private var renameText = ""
    @State private var removing: LibraryItem?
    @State private var creating = false
    @State private var newName = ""
    @State private var newDescription = ""
    @State private var newPublic = false
    @State private var actionError: String?

    var body: some View {
        ZStack(alignment: .top) {
            if section == .files || account.canLoad {
                list
            } else {
                ScrollView {
                    Color.clear.frame(height: headerHeight)
                    ConnectCard().padding(.horizontal, 16)
                }
            }
            header
                .offset(y: headerShown ? 0 : -headerHeight - 30)
                .opacity(headerShown ? 1 : 0)
                .animation(.smooth(duration: 0.28), value: headerShown)
        }
        .padding(.top, 8)
        .onAppear { if !Appearance.shared.visibleLibraryTabs.contains(section) { section = Appearance.shared.visibleLibraryTabs[0] } }
        .onAppear { if account.canLoad { store.kick() } }
        .onChange(of: visible) { _, on in if on && account.canLoad { store.kick() } }
        .onChange(of: account.canLoad) { _, on in if on { store.kick() } }
        .onChange(of: section) { _, _ in scroll.last = 0; withAnimation(.smooth(duration: 0.25)) { headerShown = true } }
        .alert(L("Rename playlist", "Playlist umbenennen"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("Name", "Name"), text: $renameText)
            Button(L("Save", "Sichern")) {
                if let item = renaming { run { try await store.renamePlaylist(item, name: renameText, description: nil) } }
            }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
        .confirmationDialog(removeTitle, isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(L("Remove", "Entfernen"), role: .destructive) {
                if let item = removing { let sec = section; run { try await store.remove(item, from: sec) } }
            }
        }
        .alert(L("Didn't work", "Hat nicht geklappt"), isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(actionError ?? "") }
        .sheet(isPresented: $creating) { createSheet }
    }

    private var removeTitle: String {
        switch section {
        case .playlists: return L("Remove playlist from your library?", "Playlist aus deiner Bibliothek entfernen?")
        case .songs: return L("Remove from Liked Songs?", "Aus Lieblingssongs entfernen?")
        case .albums: return L("Remove album from your library?", "Album aus deiner Bibliothek entfernen?")
        default: return L("Unfollow artist?", "Künstler entfolgen?")
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { actionError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(L("Library", "Bibliothek")).font(.largeTitle.weight(.heavy))
                Spacer()
                if section == .playlists && account.canLoad {
                    Button { newName = ""; newDescription = ""; newPublic = false; creating = true } label: {
                        Image(systemName: "plus").font(.system(size: 17, weight: .bold)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(BubbleButtonStyle())
                    .glass(Circle(), interactive: true, surface: .library)
                }
                if account.canLoad && section != .files {
                    Button {
                        Task { await store.refresh() }
                    } label: {
                        Group {
                            if store.loading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        .frame(width: 40, height: 40)
                    }
                    .buttonStyle(BubbleButtonStyle())
                    .glass(Circle(), interactive: true, surface: .library)
                }
            }
            .padding(.horizontal, 20)

            let tabs = Appearance.shared.visibleLibraryTabs
            if tabs.count > 1 {
                Picker("", selection: $section) {
                    ForEach(tabs) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Search your library", "In Bibliothek suchen"), text: $filter)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .glass(Capsule(), surface: .library)
            .padding(.horizontal, 16)

            if let e = store.error, section != .files {
                Label(e, systemImage: Net.shared.online ? "exclamationmark.triangle.fill" : "wifi.slash")
                    .font(.footnote).foregroundStyle(Net.shared.online ? Color.red : Color.secondary).padding(.horizontal, 20)
            }
        }
        .padding(.bottom, 10)
        .background {
            // keeps the header readable over the list scrolling underneath
            Rectangle().fill(.ultraThinMaterial)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .padding(.top, -80)
                .ignoresSafeArea(edges: .top)
        }
        .background(GeometryReader { g in Color.clear.preference(key: HeaderHeightKey.self, value: g.size.height) })
        .onPreferenceChange(HeaderHeightKey.self) { h in if abs(h - headerHeight) > 1 { headerHeight = h } }
    }

    private func scrolled(_ minY: CGFloat) {
        let offset = -minY
        let delta = offset - scroll.last
        if offset < 30 {
            if !headerShown { headerShown = true }
            scroll.last = offset
        } else if delta > 8 {
            if headerShown && offset > headerHeight { headerShown = false }
            scroll.last = offset
        } else if delta < -8 {
            if !headerShown { headerShown = true }       // first scroll up: search is back
            scroll.last = offset
        }
    }

    private var items: [LibraryItem] {
        let all = store.list(section)
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return all }
        return all.filter { $0.name.lowercased().contains(f) || $0.subtitle.lowercased().contains(f) }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                GeometryReader { g in Color.clear.preference(key: LibScrollKey.self, value: g.frame(in: .named("libscroll")).minY) }
                    .frame(height: 0)
                Color.clear.frame(height: headerHeight)
                if section == .files {
                    LocalFilesView(filter: filter, onPlay: onPlay)
                } else {
                    spotifyList
                }
            }
        }
        .coordinateSpace(name: "libscroll")
        .onPreferenceChange(LibScrollKey.self) { scrolled($0) }
        .contentMargins(.horizontal, 10, for: .scrollContent)
        .contentMargins(.bottom, 130, for: .scrollContent)      // room for the glass bar
        .scrollDismissesKeyboard(.immediately)
        .id(section)                                             // another tab starts at the top, not somewhere in the middle
    }

    @ViewBuilder
    private var spotifyList: some View {
        let look = Appearance.shared
        let items = self.items
        let lastID = items.last?.id
        let nowKey = section == .songs && !Playback.local ? WebPlayer.shared.nowKey : ""
        let pins = Set(section == .playlists ? store.pinned : [])
        if look.libLayout == .grid && section != .songs {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104 * look.listScale), spacing: 12 + look.listSpacing)],
                      spacing: 14 + look.listSpacing) {
                ForEach(items) { item in
                    tile(item) { WebPlayer.shared.open(item.uri); onPlay() }
                        .contextMenu { menu(item) }
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                if section == .songs && filter.isEmpty && !items.isEmpty {
                    row(title: L("Liked Songs", "Lieblingssongs"), subtitle: L("\(items.count) songs · play all", "\(items.count) Songs · alle abspielen"),
                        image: nil, heart: true, last: false) {
                        WebPlayer.shared.open("/collection/tracks")
                        onPlay()
                    }
                }
                ForEach(items) { item in
                    row(title: item.name, subtitle: item.subtitle, image: item.image, round: section == .artists,
                        pinned: pins.contains(item.id),
                        now: section == .songs && nowKey == item.name + "|" + item.subtitle,
                        last: item.id == lastID) {
                        if section == .songs { WebPlayer.shared.play(track: item.uri) } else { WebPlayer.shared.open(item.uri) }
                        onPlay()
                    }
                    .contextMenu { menu(item) }
                }
            }
        }
        if items.isEmpty && !store.loading {
            Text(filter.isEmpty ? L("Nothing loaded yet – tap ↻ above.", "Noch nichts geladen – tippe oben auf ↻.") : L("Nothing found.", "Nichts gefunden."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 30)
        }
    }

    @ViewBuilder
    private func menu(_ item: LibraryItem) -> some View {
        Button { if section == .songs { WebPlayer.shared.play(track: item.uri) } else { WebPlayer.shared.open(item.uri) }; onPlay() } label: { Label(L("Play", "Abspielen"), systemImage: "play.fill") }
        if section == .songs {
            Button {
                PlaylistPicker.shared.track = PickTrack(title: item.name, artist: item.subtitle, artwork: item.image.flatMap(URL.init(string:)), uri: item.uri)
            } label: { Label(L("Add to playlist", "Zu Playlist hinzufügen"), systemImage: "text.badge.plus") }
        } else {
            Button { WebPlayer.shared.show("/\(section.uriType)/\(LibraryStore.spotifyID(item))") } label: {
                Label(L("Open without playing", "Öffnen ohne Abspielen"), systemImage: "arrow.up.right.square")
            }
        }
        if section == .playlists {
            Button { withAnimation(.smooth) { store.togglePin(item) } } label: {
                store.pinned.contains(item.id)
                    ? Label(L("Unpin", "Nicht mehr anheften"), systemImage: "pin.slash")
                    : Label(L("Pin to top", "Oben anheften"), systemImage: "pin")
            }
            Button { renameText = item.name; renaming = item } label: { Label(L("Rename", "Umbenennen"), systemImage: "pencil") }
        }
        Button(role: .destructive) { removing = item } label: {
            Label(section == .artists ? L("Unfollow", "Entfolgen") : L("Remove", "Entfernen"), systemImage: section == .artists ? "person.badge.minus" : "trash")
        }
    }

    private var createSheet: some View {
        NavigationStack {
            Form {
                TextField(L("Name", "Name"), text: $newName)
                TextField(L("Description (optional)", "Beschreibung (optional)"), text: $newDescription, axis: .vertical)
                Toggle(L("Public", "Öffentlich"), isOn: $newPublic)
            }
            .navigationTitle(L("New playlist", "Neue Playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { creating = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Create", "Erstellen")) {
                        let n = newName, d = newDescription, pub = newPublic
                        creating = false
                        run { try await store.createPlaylist(name: n.isEmpty ? L("My playlist", "Meine Playlist") : n, description: d, isPublic: pub) }
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .tint(Color.brand)
    }

    private func cover(image: String?, round: Bool, heart: Bool, size: CGFloat?) -> some View {
        let look = Appearance.shared
        return Color.clear
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .overlay { coverImage(image: image, heart: heart) }
            .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: CGFloat(look.libCoverRadius), style: .continuous)))
    }

    @ViewBuilder
    private func coverImage(image: String?, heart: Bool) -> some View {
        Group {
            if heart {
                LinearGradient(colors: [Color(red: 0.3, green: 0.2, blue: 0.95), Color(red: 0.55, green: 0.85, blue: 0.8)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "heart.fill").foregroundStyle(.white))
            } else if let image, let url = URL(string: image) {
                CachedImage(url: url, maxPixel: 240)
            } else {
                Color.white.opacity(0.08).overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
            }
        }
    }

    private func row(title: String, subtitle: String, image: String?, round: Bool = false, heart: Bool = false,
                     pinned: Bool = false, now: Bool = false, last: Bool, action: @escaping () -> Void) -> some View {
        let look = Appearance.shared
        let k = CGFloat(look.listScale)
        let side = CGFloat(look.libCover) * k
        return Button(action: action) {
            HStack(spacing: 12 * k) {
                cover(image: image, round: round, heart: heart, size: side)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if pinned { Image(systemName: "pin.fill").font(.system(size: 11 * k)).foregroundStyle(Color.brand) }
                        Text(title).font(.system(size: 17 * k, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(now ? look.brandStyle : AnyShapeStyle(.primary))
                    }
                    if look.libSubtitles {
                        Text(subtitle).font(.system(size: 13 * k)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if now {
                    Image(systemName: "waveform").font(.system(size: 14 * k, weight: .semibold)).foregroundStyle(look.brandStyle)
                } else if look.libPlayIcon {
                    Image(systemName: "play.fill").font(.system(size: 13 * k)).foregroundStyle(Color.brand)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6 + CGFloat(look.listSpacing) / 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .overlay(alignment: .bottom) {
            if look.sepOn && look.sepLibrary && !last {
                Divider_(inset: CGFloat(look.sepInset))
            }
        }
    }

    private func tile(_ item: LibraryItem, action: @escaping () -> Void) -> some View {
        let look = Appearance.shared
        let k = CGFloat(look.listScale)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                cover(image: item.image, round: section == .artists, heart: false, size: nil)
                Text(item.name).font(.system(size: 14 * k, weight: .semibold)).lineLimit(1)
                if look.libSubtitles {
                    Text(item.subtitle).font(.system(size: 12 * k)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle())
    }
}

/// Divider line in the user's style (thickness, colour, opacity, dash, left inset).
struct Divider_: View {
    var inset: CGFloat = 0
    var body: some View {
        let look = Appearance.shared
        let t = CGFloat(look.sepThickness)
        Path { p in
            p.move(to: CGPoint(x: 0, y: t / 2))
            p.addLine(to: CGPoint(x: 4000, y: t / 2))
        }
        .stroke(look.sepSwiftColor, style: StrokeStyle(lineWidth: t, lineCap: look.sepStyle == .dotted ? .round : .butt, dash: look.sepStyle.dash))
        .frame(height: max(t, 0.5))
        .clipped()
        .padding(.leading, 10 + inset)
        .padding(.trailing, 10)
        .allowsHitTesting(false)
    }
}

/// One-time setup: the user's own Spotify developer app (free) for reading the library.
struct ConnectCard: View {
    @Bindable private var account = SpotifyAccount.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "books.vertical.fill").font(.largeTitle).foregroundStyle(Color.brand)
            Text(L("Your library", "Deine Bibliothek")).font(.title2.weight(.bold))
            Text(L("To show your playlists, songs, albums and artists here, SpotiWebLite needs one-time read access through your own Spotify app (free). Playback stays in Spotify Web.", "Damit deine Playlists, Songs, Alben und Künstler hier erscheinen, braucht SpotiWebLite einmalig Lesezugriff über deine eigene Spotify-App (kostenlos). Abgespielt wird weiter über Spotify Web."))
                .font(.subheadline).foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("1. developer.spotify.com/dashboard → create app (Web API)", "1. developer.spotify.com/dashboard → App erstellen (Web API)"))
                Text("2. Redirect URI: \(SpotifyAccount.redirect)")
                Text(L("3. Add your account under “User Management”", "3. Unter „User Management“ deinen Account eintragen"))
                Text(L("4. Copy the Client ID and paste it here", "4. Client ID kopieren und hier einfügen"))
            }
            .font(.footnote)

            Link(L("Open Spotify dashboard", "Spotify-Dashboard öffnen"), destination: URL(string: "https://developer.spotify.com/dashboard")!)
                .font(.footnote.weight(.semibold))

            TextField("Client ID", text: $account.clientID)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(12)
                .glass(RoundedRectangle(cornerRadius: 14, style: .continuous), surface: .library)

            Button {
                Task { await account.connect() }
            } label: {
                HStack {
                    if account.busy { ProgressView().tint(.black) }
                    Text(L("Connect with Spotify", "Mit Spotify verbinden")).fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .foregroundStyle(.black)
                .background(Color.brand, in: Capsule())
            }
            .buttonStyle(BubbleButtonStyle())
            .disabled(account.busy)

            if let e = account.error {
                Text(e).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(20)
        .glass(RoundedRectangle(cornerRadius: 28, style: .continuous), surface: .library)
    }
}

private final class ScrollTrack { var last: CGFloat = 0 }

private struct HeaderHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 170
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct LibScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
