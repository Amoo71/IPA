import SwiftUI

struct SiteIcon: View {
    let url: URL?
    let title: String
    var size: CGFloat = 32
    var radius: CGFloat = 8

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color.gradient)
            Text(String((title.first(where: \.isLetter) ?? "•")).uppercased()).font(.system(size: size * 0.46, weight: .bold, design: .rounded)).foregroundStyle(.white)
            if let i = Favicons.shared.icon(url) { CachedImage(url: i, maxPixel: size * 3).clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous)) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    private var color: Color {
        let n = (SiteStore.key(url) ?? title).unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Color(hue: Double(n % 360) / 360, saturation: 0.45, brightness: 0.5)
    }
}

struct StartPage: View {
    private var look: Appearance { .shared }
    private var b: Browser { .shared }
    @State private var free = ""

    var body: some View {
        let places = Places.shared, priv = b.current.isPrivate
        ScrollView {
            VStack(spacing: 26) {
                if look.startClock || look.startDate || !look.startText.isEmpty { header }
                if priv {
                    Label(L("Private: nothing of this tab is kept", "Privat: Von diesem Tab bleibt nichts gespeichert"), systemImage: "eyeglasses")
                        .font(.footnote.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 10).glass(Capsule(), surface: .panels)
                }
                if look.startSearch {
                    Button { withAnimation(.smooth(duration: 0.22)) { b.editing = true } } label: {
                        Label(L("Search or address", "Suche oder Adresse"), systemImage: "magnifyingglass").foregroundStyle(.white.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).frame(height: 52).contentShape(Capsule())
                    }
                    .buttonStyle(BubbleButtonStyle())
                    .glass(Capsule(), interactive: true, shadow: true, surface: .panels)
                }
                if look.startFavs, !places.favs.isEmpty { favs(places) }
                if look.startStats, !priv { stats }
                if look.startRecent, !priv, !places.history.isEmpty { recent(places) }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, look.barStyle.top ? BarView.height + 30 : 34)
            .padding(.bottom, BarView.height + 60)
        }
        .scrollIndicators(.hidden)
        .task { free = Self.space() }
    }

    private var header: some View {
        VStack(spacing: 2) {
            if look.startClock {
                TimelineView(.everyMinute) { c in
                    Text(c.date, format: .dateTime.hour().minute())
                        .font(.system(size: look.clockSize, weight: .semibold, design: look.clockFont.design)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                }
            }
            if look.startDate {
                Text(Date(), format: .dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: look.language.rawValue)))
                    .font(.headline.weight(.medium)).foregroundStyle(.white.opacity(0.8))
            }
            if !look.startText.isEmpty { Text(look.startText).font(.title3.weight(.semibold)).foregroundStyle(look.brandStyle).padding(.top, 6).multilineTextAlignment(.center) }
        }
        .shadow(color: .black.opacity(0.35), radius: 10)
    }

    private func favs(_ places: Places) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: max(2, Int(look.favColumns)))
        return LazyVGrid(columns: cols, spacing: 18) {
            ForEach(places.favs) { p in
                Button { tick(); if let u = p.link { b.current.load(u); b.touch() } } label: {
                    VStack(spacing: 7) {
                        SiteIcon(url: p.link, title: p.title, size: look.favSize * 0.72, radius: look.favRadius * 0.6)
                            .frame(width: look.favSize, height: look.favSize)
                            .glass(RoundedRectangle(cornerRadius: look.favRadius, style: .continuous), interactive: true, surface: .buttons)
                        if look.favLabels { Text(p.title).font(.caption2.weight(.medium)).lineLimit(1).foregroundStyle(.white.opacity(0.9)) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(BubbleButtonStyle())
                .contextMenu {
                    Button { if let u = p.link { b.newTab(u) } } label: { Label(L("Open in new tab", "In neuem Tab öffnen"), systemImage: "plus.square.on.square") }
                    Button { if let i = places.favs.firstIndex(of: p), i > 0 { withAnimation { places.favs.move(fromOffsets: [i], toOffset: 0) } } } label: { Label(L("Move to front", "Nach vorn"), systemImage: "arrow.up.left") }
                    Button(role: .destructive) { withAnimation { places.favs.removeAll { $0.id == p.id } } } label: { Label(L("Remove", "Entfernen"), systemImage: "trash") }
                }
            }
        }
    }

    private var stats: some View {
        HStack(spacing: 10) {
            card("arrow.down.circle.fill", Downloads.shared.running.isEmpty ? "Downloads" : "\(Downloads.shared.running.count) · \(Int((Downloads.shared.progress ?? 0) * 100)) %", .downloads)
            card("key.fill", L("Passwords", "Passwörter"), .passwords)
            card("sparkles", free.isEmpty ? "Cleaner" : free, .cleaner)
        }
    }
    private func card(_ i: String, _ t: String, _ s: Panels.Sheet) -> some View {
        Button { tick(); Panels.shared.sheet = s } label: {
            VStack(spacing: 6) { Image(systemName: i).font(.title3).foregroundStyle(look.brandStyle); Text(t).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7) }
                .frame(maxWidth: .infinity).padding(.vertical, 14).padding(.horizontal, 6).contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle())
        .glass(RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true, surface: .panels)
    }

    private func recent(_ places: Places) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(L("Recently visited", "Zuletzt besucht")).font(.headline)
                Spacer()
                Button(L("All", "Alle")) { Panels.shared.sheet = .history }.font(.subheadline)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            ForEach(places.history.prefix(6)) { p in
                Button { if let u = p.link { b.current.load(u); b.touch() } } label: { PlaceRow(place: p).padding(.horizontal, 12).padding(.vertical, 7) }.buttonStyle(RowButtonStyle())
            }
        }
        .padding(.bottom, 8)
        .glass(RoundedRectangle(cornerRadius: 24, style: .continuous), surface: .panels)
    }

    static func space() -> String {
        guard let n = try? FileStore.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, n > 0 else { return "" }
        return L("\(size(n)) free", "\(size(n)) frei")
    }
}

func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

struct PlaceRow: View {
    let place: Place
    var body: some View {
        HStack(spacing: 12) {
            SiteIcon(url: place.link, title: place.title, size: 30, radius: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(place.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(place.host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Address / search

struct SearchPanel: View {
    @State private var text = ""
    @State private var ideas: [String] = []
    @FocusState private var focus: Bool
    private var look: Appearance { .shared }
    private var b: Browser { .shared }

    var body: some View {
        let hits = Places.shared.matches(text)
        VStack(spacing: 14) {
            if look.barStyle.top { field }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if text.isEmpty { empty } else {
                        ForEach(hits) { p in row(p.title, p.host, nil, p.link) { if let u = p.link { go { b.current.load(u) } } } }
                        ForEach(ideas, id: \.self) { s in
                            HStack(spacing: 0) {
                                row(s, nil, "magnifyingglass", nil) { go { b.open(s) } }
                                Button { text = s + " " } label: { Image(systemName: "arrow.up.left").foregroundStyle(.white.opacity(0.5)).frame(width: 44, height: 40) }
                            }
                        }
                        row(text, look.searchEngine.title, "magnifyingglass", nil) { go { if let u = look.searchEngine.url(text) { b.current.load(u) } } }
                    }
                }
                .padding(8)
                .glass(RoundedRectangle(cornerRadius: 26, style: .continuous), surface: .panels)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(look.barStyle.top ? .top : .bottom)
            if !look.barStyle.top { field }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .modifier(KeyboardLift())
        .background { Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.35)).ignoresSafeArea().onTapGesture { close() } }
        .onAppear { text = b.current.url?.absoluteString ?? ""; focus = true; DispatchQueue.main.async { UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil) } }
        .task(id: text) {
            guard look.suggest, !b.current.isPrivate, text.count > 1, !text.hasPrefix("http"), !text.lowercased().hasPrefix("magnet:") else { ideas = []; return }
            try? await Task.sleep(nanoseconds: 140_000_000)       // only once typing pauses
            guard !Task.isCancelled else { return }
            let l = await Self.suggestions(text)
            if !Task.isCancelled { ideas = l }
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField(L("Search, address or magnet link", "Suche, Adresse oder Magnet-Link"), text: $text)
                    .focused($focus).keyboardType(.webSearch).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go)
                    .onSubmit { let t = text; if t.trimmingCharacters(in: .whitespaces).isEmpty { close() } else { go { b.open(t) } } }
                if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5)) } }
            }
            .padding(.horizontal, 16).frame(height: 52)
            .glass(Capsule(), interactive: true, shadow: true, surface: .bar)
            Button { close() } label: { Image(systemName: "xmark").font(.headline).frame(width: 52, height: 52) }.buttonStyle(BubbleButtonStyle()).glass(Circle(), interactive: true, surface: .buttons)
        }
    }

    @ViewBuilder
    private var empty: some View {
        if UIPasteboard.general.hasStrings || UIPasteboard.general.hasURLs {
            row(L("Paste & open", "Einsetzen & öffnen"), nil, "doc.on.clipboard", nil) { if let s = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString { go { b.open(s) } } }
        }
        ForEach((Places.shared.favs + Places.shared.books).prefix(8)) { p in row(p.title, p.host, nil, p.link) { if let u = p.link { go { b.current.load(u) } } } }
    }

    private func row(_ t: String, _ sub: String?, _ icon: String?, _ url: URL?, _ f: @escaping () -> Void) -> some View {
        Button(action: f) {
            HStack(spacing: 12) {
                if let icon { Image(systemName: icon).frame(width: 28, height: 28).foregroundStyle(.white.opacity(0.7)) } else { SiteIcon(url: url, title: t, size: 28, radius: 7) }
                VStack(alignment: .leading, spacing: 0) { Text(t).lineLimit(1); if let sub { Text(sub).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1) } }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
    }

    private func go(_ f: () -> Void) { focus = false; f(); withAnimation(.smooth(duration: 0.2)) { b.editing = false }; b.touch() }
    private func close() { focus = false; withAnimation(.smooth(duration: 0.2)) { b.editing = false } }

    private static let session: URLSession = { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 4; c.httpCookieStorage = nil; return URLSession(configuration: c) }()
    static func suggestions(_ q: String) async -> [String] {
        let e = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let url: String
        switch Appearance.shared.searchEngine {
        case .duckduckgo, .startpage, .ecosia: url = "https://duckduckgo.com/ac/?type=list&q="
        case .brave: url = "https://search.brave.com/api/suggest?q="
        case .bing: url = "https://api.bing.com/osjson.aspx?query="
        default: url = "https://suggestqueries.google.com/complete/search?client=firefox&ie=utf-8&oe=utf-8&q="
        }
        guard let u = URL(string: url + e), let (d, _) = try? await session.data(from: u), let a = try? JSONSerialization.jsonObject(with: d) as? [Any], a.count > 1 else { return [] }
        return Array((a[1] as? [String] ?? []).filter { $0.lowercased() != q.lowercased() }.prefix(6))
    }
}

/// The page itself ignores the keyboard; panels with a text field move up with it.
struct KeyboardLift: ViewModifier {
    @State private var h: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .padding(.bottom, max(0, h - (h > 0 ? SafeArea.bottom : 0)))
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
                guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.bounds.height ?? f.maxY
                withAnimation(.smooth(duration: 0.25)) { h = max(0, screen - f.minY) }
            }
    }
}

// MARK: - Tabs

struct TabsView: View {
    @State private var query = ""
    private var look: Appearance { .shared }
    private var b: Browser { .shared }

    var body: some View {
        let priv = b.current.isPrivate
        let list = b.shownTabs.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.host.localizedCaseInsensitiveContains(query) }
        ZStack {
            ScrollViewReader { proxy in
                ScrollView {
                    if look.tabLayout == .grid {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: max(1, Int(look.tabColumns))), spacing: 14) {
                            ForEach(list) { t in TabCard(tab: t).id(t.id) }
                        }
                        .padding(16)
                    } else {
                        LazyVStack(spacing: 8) { ForEach(list) { t in TabRow(tab: t).id(t.id) } }.padding(16)
                    }
                    Color.clear.frame(height: 90)
                }
                .scrollIndicators(.hidden)
                .onAppear { proxy.scrollTo(b.currentID, anchor: .center) }
            }
            .safeAreaInset(edge: .top) {
                HStack(spacing: 10) {
                    Picker("", selection: Binding(get: { priv }, set: { v in withAnimation(look.spring) { b.switchPrivate(v); b.showTabs = true } })) {
                        Text("\(b.tabs.filter { !$0.isPrivate }.count) Tabs").tag(false)
                        Text(L("Private", "Privat")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    Menu {
                        Button { look.tabLayout = look.tabLayout == .grid ? .list : .grid } label: { Label(look.tabLayout == .grid ? TabLayout.list.title : TabLayout.grid.title, systemImage: look.tabLayout == .grid ? "list.bullet" : "square.grid.2x2") }
                        if !b.closed.isEmpty { Menu(L("Recently closed", "Zuletzt geschlossen")) { ForEach(b.closed) { p in Button(p.title) { if let u = p.link { b.newTab(u, isPrivate: false); b.showTabs = false } } } } }
                        Button(role: .destructive) { withAnimation(look.spring) { b.closeAll(priv) } } label: { Label(L("Close all", "Alle schließen"), systemImage: "xmark") }
                    } label: { Image(systemName: "ellipsis").frame(width: 40, height: 40).glass(Circle(), interactive: true, surface: .buttons) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            VStack {
                Spacer()
                GlassContainer {
                    HStack(spacing: 12) {
                        HStack { Image(systemName: "magnifyingglass").opacity(0.6); TextField(L("Search tabs", "Tabs suchen"), text: $query).autocorrectionDisabled() }
                            .padding(.horizontal, 16).frame(height: 52).glass(Capsule(), interactive: true, surface: .bar)
                        Button { tick(); b.newTab() } label: { Image(systemName: "plus").font(.title2.weight(.semibold)).frame(width: 52, height: 52) }.accessibilityLabel(L("New tab", "Neuer Tab"))
                            .buttonStyle(BubbleButtonStyle()).glass(Circle(), interactive: true, tint: Color.brand.opacity(0.5), surface: .buttons)
                        Button { withAnimation(look.spring) { b.showTabs = false } } label: { Image(systemName: "checkmark").font(.title3.weight(.semibold)).frame(width: 52, height: 52) }
                            .buttonStyle(BubbleButtonStyle()).glass(Circle(), interactive: true, surface: .buttons)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 6)
            }
            .modifier(KeyboardLift())
        }
        .background { ThemeBackground(paused: false, unlocked: true).overlay(Color.black.opacity(look.backgroundSource == .wallpaper ? look.libraryWallpaperDim : 0.25)).ignoresSafeArea() }
    }
}

private struct TabCard: View {
    let tab: Tab
    @State private var x: CGFloat = 0
    private var look: Appearance { .shared }

    var body: some View {
        let b = Browser.shared, on = tab.id == b.currentID, shape = RoundedRectangle(cornerRadius: look.tabRadius, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SiteIcon(url: tab.url, title: tab.name, size: 20, radius: 5)
                Text(tab.name).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if tab.playing { Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(look.brandStyle) }
                Button { tick(); withAnimation(look.spring) { b.close(tab) } } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 30, height: 34).contentShape(Rectangle()) }
                    .buttonStyle(BubbleButtonStyle()).accessibilityLabel(L("Close", "Schließen"))
            }
            .padding(.leading, 11).padding(.trailing, 3).frame(height: 36)
            Color.black.opacity(0.35)
                .overlay(alignment: .top) {
                    if let s = tab.snapshot { Image(uiImage: s).resizable().aspectRatio(contentMode: .fill) }
                    else { SiteIcon(url: tab.url, title: tab.name, size: 52, radius: 13).padding(.top, 54).opacity(tab.isStart ? 0.3 : 0.9) }
                }
                .clipped()
        }
        .frame(height: look.tabColumns > 2 ? 150 : look.tabColumns < 2 ? 260 : 220)
        .clipShape(shape)
        .glass(shape, surface: .panels)
        .overlay(shape.stroke(on ? look.brandStyle : AnyShapeStyle(Color.white.opacity(0.08)), lineWidth: on ? 3 : 1))
        .contentShape(shape)
        .offset(x: x).opacity(1 - min(0.8, abs(x) / 260))
        .onTapGesture { tick(); withAnimation(look.spring) { b.select(tab.id); b.showTabs = false } }
        .simultaneousGesture(DragGesture(minimumDistance: 24)
            .onChanged { v in if abs(v.translation.width) > abs(v.translation.height) * 1.6 { x = v.translation.width } }
            .onEnded { v in if abs(x) > 90 { tick(); withAnimation(look.spring) { b.close(tab) } } else { withAnimation(look.spring) { x = 0 } } })
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .accessibilityAddTraits(.isButton)
    }
}

private struct TabRow: View {
    let tab: Tab
    var body: some View {
        let b = Browser.shared, look = Appearance.shared, on = tab.id == b.currentID, shape = RoundedRectangle(cornerRadius: min(24, look.tabRadius), style: .continuous)
        HStack(spacing: 12) {
            SiteIcon(url: tab.url, title: tab.name, size: 34, radius: 9)
            VStack(alignment: .leading, spacing: 2) { Text(tab.name).font(.subheadline.weight(.semibold)).lineLimit(1); Text(tab.host).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
            Spacer(minLength: 0)
            if tab.playing { Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(look.brandStyle) }
            Button { tick(); withAnimation(look.spring) { b.close(tab) } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 40, height: 44).contentShape(Rectangle()) }.buttonStyle(BubbleButtonStyle())
        }
        .padding(.leading, 14).padding(.vertical, 6)
        .glass(shape, surface: .panels)
        .overlay(shape.stroke(on ? look.brandStyle : AnyShapeStyle(Color.clear), lineWidth: 2.5))
        .contentShape(shape)
        .onTapGesture { tick(); withAnimation(look.spring) { b.select(tab.id); b.showTabs = false } }
    }
}
