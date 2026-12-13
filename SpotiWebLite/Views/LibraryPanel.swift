import SwiftUI

/// Native "Your Library" (playlists, liked songs, albums, artists) from the Web API.
/// Tapping an entry opens it in the Spotify web player and starts playback there.
struct LibraryPanel: View {
    var onPlay: () -> Void

    @State private var section: LibrarySection = Appearance.shared.visibleLibraryTabs.first ?? .playlists
    @State private var filter = ""
    private var account: SpotifyAccount { .shared }
    private var store: LibraryStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Library", "Bibliothek")).font(.largeTitle.weight(.heavy))
                Spacer()
                if account.canLoad {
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

            if account.canLoad {
                library
            } else {
                ScrollView { ConnectCard().padding(.horizontal, 16) }
            }
        }
        .padding(.top, 8)
        .onAppear { if !Appearance.shared.visibleLibraryTabs.contains(section) { section = Appearance.shared.visibleLibraryTabs[0] } }
        .task { if account.canLoad { await store.loadIfNeeded() } }
        .onChange(of: account.canLoad) { _, on in if on { Task { await store.loadIfNeeded() } } }
    }

    private var items: [LibraryItem] {
        let all = store.list(section)
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !f.isEmpty else { return all }
        return all.filter { $0.name.lowercased().contains(f) || $0.subtitle.lowercased().contains(f) }
    }

    private var library: some View {
        VStack(spacing: 10) {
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

            if let e = store.error {
                Text(e).font(.footnote).foregroundStyle(.red).padding(.horizontal, 20)
            }

            ScrollView {
                let look = Appearance.shared
                Group {
                    if look.libLayout == .grid && section != .songs {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104 * look.listScale), spacing: 12 + look.listSpacing)],
                                  spacing: 14 + look.listSpacing) {
                            ForEach(items) { item in
                                tile(item) { WebPlayer.shared.open(item.uri); onPlay() }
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
                                    last: item.id == items.last?.id) {
                                    WebPlayer.shared.open(item.uri)
                                    onPlay()
                                }
                            }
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
            .contentMargins(.horizontal, 10, for: .scrollContent)
            .contentMargins(.bottom, 130, for: .scrollContent)      // room for the glass bar
            .scrollDismissesKeyboard(.immediately)
        }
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
                AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
            } else {
                Color.white.opacity(0.08).overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
            }
        }
    }

    private func row(title: String, subtitle: String, image: String?, round: Bool = false, heart: Bool = false,
                     last: Bool, action: @escaping () -> Void) -> some View {
        let look = Appearance.shared
        let k = CGFloat(look.listScale)
        let side = CGFloat(look.libCover) * k
        return Button(action: action) {
            HStack(spacing: 12 * k) {
                cover(image: image, round: round, heart: heart, size: side)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17 * k, weight: .semibold)).lineLimit(1)
                    if look.libSubtitles {
                        Text(subtitle).font(.system(size: 13 * k)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if look.libPlayIcon {
                    Image(systemName: "play.fill").font(.system(size: 13 * k)).foregroundStyle(Color.brand)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6 + CGFloat(look.listSpacing) / 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle())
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
private struct ConnectCard: View {
    @Bindable private var account = SpotifyAccount.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "books.vertical.fill").font(.largeTitle).foregroundStyle(Color.brand)
            Text(L("Your library", "Deine Bibliothek")).font(.title2.weight(.bold))
            Label(L("Logged in to Spotify Web? Then your library loads by itself as soon as Spotify's page has loaded – nothing else to do.",
                    "In Spotify Web eingeloggt? Dann lädt deine Bibliothek von selbst, sobald Spotifys Seite geladen ist – sonst nichts zu tun."),
                  systemImage: "checkmark.seal.fill")
                .font(.subheadline.weight(.medium))
            Divider().overlay(.white.opacity(0.15))
            Text(L("Optional: your own Spotify app", "Optional: eigene Spotify-App")).font(.headline)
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
