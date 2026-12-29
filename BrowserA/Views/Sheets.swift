import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Common frame of all sheets.
struct SheetHost: View {
    let sheet: Panels.Sheet

    var body: some View {
        NavigationStack {
            content.sheetPage()
        }
        .tint(Color.brand)
        .preferredColorScheme(.dark)
        .presentationDetents(sheet == .menu || sheet == .site ? [.medium, .large] : [.large])
        .presentationDragIndicator(.visible)
        .overlay { ToastView() }
    }

    @ViewBuilder
    private var content: some View {
        switch sheet {
        case .menu: MenuView()
        case .settings: SettingsView()
        case .downloads: DownloadsView()
        case .passwords: PasswordsView()
        case .places: PlacesView()
        case .history: PlacesView(history: true)
        case .addons: AddonsView()
        case .cleaner: CleanerView()
        case .site: SiteView(url: Browser.shared.current.url)
        }
    }
}

extension View {
    /// Small title and "Done" on every page of a sheet, also deeper ones.
    func sheetPage() -> some View {
        navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { Panels.shared.sheet = nil } } }
    }
}

@MainActor private func close() { Panels.shared.sheet = nil }

// MARK: - Menu

struct MenuView: View {
    private var b: Browser { .shared }
    private var look: Appearance { .shared }

    var body: some View {
        let t = b.current, site = SiteStore.shared.prefs(t.url), mode = SiteStore.shared.mode(t.url)
        ScrollView {
            VStack(spacing: 18) {
                if !t.isStart {
                    HStack(spacing: 12) {
                        SiteIcon(url: t.url, title: t.name, size: 40, radius: 10)
                        VStack(alignment: .leading, spacing: 2) { Text(t.name).font(.headline).lineLimit(1); Text(t.host).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        NavigationLink { SiteView(url: t.url).sheetPage() } label: { Image(systemName: "slider.horizontal.3").font(.title3) }.accessibilityLabel(L("Site settings", "Website-Einstellungen"))
                    }
                    grid {
                        tile("arrow.clockwise", L("Reload", "Neu laden")) { t.reload(); close() }
                        tile("square.and.arrow.up", L("Share", "Teilen")) { close(); if let u = t.url { later { Panels.shared.share = .init(items: [u]) } } }
                        tile(Places.shared.isBookmarked(t.url) ? "bookmark.fill" : "bookmark", L("Bookmark", "Lesezeichen"), on: Places.shared.isBookmarked(t.url)) { if let u = t.url { Places.shared.toggleBookmark(u, t.title) } }
                        tile(Places.shared.isFav(t.url) ? "star.fill" : "star", L("Favourite", "Favorit"), on: Places.shared.isFav(t.url)) { if let u = t.url { Places.shared.toggleFav(u, t.title) } }
                        tile("doc.text.magnifyingglass", L("Find", "Suchen")) { close(); later { t.web?.findInteraction?.presentFindNavigator(showingReplace: false) } }
                        tile(DarkMode.active(t.url) ? "moon.fill" : "moon", "Dark Mode", on: DarkMode.active(t.url)) { b.toggleDark(t) }
                        tile("gamecontroller.fill", L("Game mode", "Spiele-Modus")) { close(); later { b.startGame() } }
                        tile("play.rectangle.fill", "Player", on: t.video != nil) { if t.video != nil { close(); later { b.openPlayer() } } else { Toast.show(L("No video on this page yet", "Noch kein Video auf dieser Seite"), icon: "play.slash") } }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Show this site as", "Diese Seite zeigen als")).font(.subheadline.weight(.semibold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(DeviceMode.allCases) { m in
                                    Button { tick(); b.setMode(m, for: t) } label: {
                                        VStack(spacing: 5) { Image(systemName: m.icon).font(.title3); Text(m.title).font(.caption2.weight(.semibold)); Text(m.detail).font(.system(size: 9)).opacity(0.6) }
                                            .lineLimit(1).padding(.horizontal, 12).padding(.vertical, 9)
                                            .background(m == mode ? AnyShapeStyle(Color.brand.opacity(0.35)) : AnyShapeStyle(.white.opacity(0.07)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    }
                                    .buttonStyle(BubbleButtonStyle())
                                }
                            }
                        }
                        HStack {
                            Text(L("Page size", "Seitengröße")).font(.subheadline)
                            Spacer()
                            let z = site.zoom ?? look.pageZoom
                            Button { zoom(t, z - 0.1) } label: { Image(systemName: "minus").frame(width: 40, height: 34) }
                            Button("\(Int((z * 100).rounded())) %") { zoom(t, look.pageZoom) }.monospacedDigit().frame(width: 62)
                            Button { zoom(t, z + 0.1) } label: { Image(systemName: "plus").frame(width: 40, height: 34) }
                        }
                    }
                    .padding(14).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                grid {
                    tile("plus", L("New tab", "Neuer Tab")) { close(); b.newTab() }
                    tile("eyeglasses", L("Private tab", "Privater Tab")) { close(); b.newTab(nil, isPrivate: true) }
                    nav("bookmark.fill", L("Bookmarks", "Lesezeichen")) { PlacesView() }
                    nav("clock.fill", L("History", "Verlauf")) { PlacesView(history: true) }
                    nav("arrow.down.circle.fill", "Downloads", badge: Downloads.shared.running.count) { DownloadsView() }
                    nav("key.fill", L("Passwords", "Passwörter")) { PasswordsView() }
                    nav("puzzlepiece.extension.fill", "Add-ons", badge: AddonStore.shared.enabledCount) { AddonsView() }
                    nav("sparkles", "Cleaner") { CleanerView() }
                }
                NavigationLink { SettingsView().sheetPage() } label: { wide("paintpalette.fill", L("Customize & settings", "Anpassen & Einstellungen"), .white.opacity(0.08)) }.buttonStyle(BubbleButtonStyle())
                Button { close(); later { Task { await Cleaner.shared.nuke() } } } label: { wide("flame.fill", "Nuke", .red.opacity(0.28)) }.buttonStyle(BubbleButtonStyle())
            }
            .padding(18)
        }
        .navigationTitle("BrowserA")
    }

    private func later(_ f: @escaping @MainActor () -> Void) { Task { try? await Task.sleep(nanoseconds: 450_000_000); f() } }
    private func zoom(_ t: Tab, _ z: Double) { tick(); let v = min(3, max(0.3, z)); SiteStore.shared.edit(t.url) { $0.zoom = abs(v - look.pageZoom) < 0.01 ? nil : v }; t.zoom() }

    private func grid<C: View>(@ViewBuilder _ c: () -> C) -> some View { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) { c() } }
    private func face(_ i: String, _ t: String, on: Bool = false, badge: Int = 0) -> some View {
        VStack(spacing: 7) {
            Image(systemName: i).font(.system(size: 19, weight: .semibold)).foregroundStyle(on ? look.brandStyle : AnyShapeStyle(.primary)).frame(height: 24)
            Text(t).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 13).padding(.horizontal, 3)
        .background(on ? AnyShapeStyle(Color.brand.opacity(0.18)) : AnyShapeStyle(.white.opacity(0.07)), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(alignment: .topTrailing) { if badge > 0 { Text("\(badge)").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Color.brand, in: Capsule()).foregroundStyle(.black).offset(x: -5, y: 5) } }
        .contentShape(Rectangle())
    }
    private func tile(_ i: String, _ t: String, on: Bool = false, _ f: @escaping () -> Void) -> some View { Button { tick(); f() } label: { face(i, t, on: on) }.buttonStyle(BubbleButtonStyle()) }
    private func nav<D: View>(_ i: String, _ t: String, badge: Int = 0, @ViewBuilder _ d: @escaping () -> D) -> some View { NavigationLink { d().sheetPage() } label: { face(i, t, badge: badge) }.buttonStyle(BubbleButtonStyle()) }
    private func wide(_ i: String, _ t: String, _ c: Color) -> some View { Label(t, systemImage: i).font(.headline).frame(maxWidth: .infinity).frame(height: 52).background(c, in: Capsule()).contentShape(Capsule()) }
}

// MARK: - This site

struct SiteView: View {
    let url: URL?
    @State private var cleared = false

    var body: some View {
        let key = SiteStore.key(url) ?? "", p = SiteStore.shared.prefs(url), look = Appearance.shared
        func set(_ f: @escaping (inout SitePrefs) -> Void) { SiteStore.shared.edit(url, f) }
        return Form {
            Section(L("Display", "Darstellung")) {
                Picker(L("Show as", "Zeigen als"), selection: Binding(get: { SiteStore.shared.mode(url) }, set: { Browser.shared.setMode($0, for: Browser.shared.current) })) {
                    ForEach(DeviceMode.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                sliderRow(L("Page size", "Seitengröße"), value: Binding(get: { p.zoom ?? look.pageZoom }, set: { v in set { $0.zoom = abs(v - look.pageZoom) < 0.01 ? nil : v }; Browser.shared.current.zoom() }), range: 0.4...2.5, step: 0.05, percent: true)
                Picker("Dark Mode", selection: Binding(get: { p.dark.map { $0 ? 1 : 2 } ?? 0 }, set: { v in set { $0.dark = v == 0 ? nil : v == 1 } })) {
                    Text(L("Like everywhere", "Wie überall")).tag(0); Text(L("Always dark", "Immer dunkel")).tag(1); Text(L("Never", "Nie")).tag(2)
                }
            }
            Section(L("Games", "Spiele")) {
                Toggle(L("Open as a game", "Als Spiel öffnen"), isOn: Binding(get: { p.game == true }, set: { v in set { $0.game = v ? true : nil } }))
                Picker(L("Detail limit", "Schärfe-Grenze"), selection: Binding(get: { p.res ?? look.gameRes }, set: { v in set { $0.res = v == look.gameRes ? nil : v } })) { ForEach(GameRes.allCases) { Text($0.title).tag($0) } }
            }
            Section(L("Privacy", "Datenschutz")) {
                Toggle("JavaScript", isOn: Binding(get: { p.js ?? look.javaScript }, set: { v in set { $0.js = v == look.javaScript ? nil : v }; Browser.shared.current.reload() }))
                Toggle(L("Save logins here", "Logins hier speichern"), isOn: Binding(get: { p.noSave != true }, set: { v in set { $0.noSave = v ? nil : true } }))
                Button(cleared ? L("Deleted ✓", "Gelöscht ✓") : L("Delete this site's data", "Daten dieser Website löschen"), role: .destructive) {
                    Task {
                        let s = WKWebsiteDataStore.default(), types = WKWebsiteDataStore.allWebsiteDataTypes()
                        let l = await s.dataRecords(ofTypes: types).filter { Vault.same(key, $0.displayName) }
                        await s.removeData(ofTypes: types, for: l)
                        cleared = true
                        Browser.shared.current.reload()
                    }
                }
            }
            if !p.isEmpty { Button(L("Reset to general settings", "Auf allgemeine Einstellungen zurück")) { SiteStore.shared.remove(key); Browser.shared.applyLook() } }
        }
        .navigationTitle(key)
    }
}

// MARK: - Bookmarks & history

struct PlacesView: View {
    @State var history = false
    @State private var query = ""
    @State private var ask = false

    var body: some View {
        let places = Places.shared
        func fits(_ p: Place) -> Bool { query.isEmpty || p.title.localizedCaseInsensitiveContains(query) || p.url.localizedCaseInsensitiveContains(query) }
        return List {
            Picker("", selection: $history) { Text(L("Bookmarks", "Lesezeichen")).tag(false); Text(L("History", "Verlauf")).tag(true) }
                .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            if history {
                let days = Dictionary(grouping: places.history.lazy.filter(fits).prefix(600)) { Calendar.current.startOfDay(for: $0.date) }
                ForEach(days.keys.sorted(by: >), id: \.self) { d in
                    Section(d.formatted(.dateTime.weekday(.wide).day().month().locale(Locale(identifier: Appearance.shared.language.rawValue)))) {
                        ForEach(days[d] ?? []) { p in row(p) }
                            .onDelete { i in places.removeHistory(Set(i.compactMap { days[d]?[$0].id })) }
                    }
                }
                if places.history.isEmpty { none(L("Nothing visited yet", "Noch nichts besucht"), "clock") }
            } else {
                Section {
                    ForEach(places.books.filter(fits)) { p in row(p) }
                        .onDelete { i in let ids = i.map { places.books.filter(fits)[$0].id }; places.books.removeAll { ids.contains($0.id) } }
                        .onMove { if query.isEmpty { places.books.move(fromOffsets: $0, toOffset: $1) } }
                }
                if places.books.isEmpty { none(L("No bookmarks yet", "Noch keine Lesezeichen"), "bookmark") }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(history ? L("History", "Verlauf") : L("Bookmarks", "Lesezeichen"))
        .toolbar { if history, !places.history.isEmpty { ToolbarItem(placement: .topBarLeading) { Button(L("Clear", "Leeren"), role: .destructive) { ask = true } } } }
        .confirmationDialog(L("Clear the whole history?", "Den ganzen Verlauf löschen?"), isPresented: $ask, titleVisibility: .visible) { Button(L("Clear", "Leeren"), role: .destructive) { places.clearHistory() } }
    }

    private func row(_ p: Place) -> some View {
        Button { close(); if let u = p.link { Browser.shared.current.load(u); Browser.shared.touch() } } label: { PlaceRow(place: p) }
            .foregroundStyle(.primary)
            .contextMenu {
                if let u = p.link {
                    Button { close(); Browser.shared.newTab(u) } label: { Label(L("Open in new tab", "In neuem Tab öffnen"), systemImage: "plus.square.on.square") }
                    Button { UIPasteboard.general.url = u } label: { Label(L("Copy address", "Adresse kopieren"), systemImage: "doc.on.doc") }
                    Button { Places.shared.toggleFav(u, p.title) } label: { Label(L("Favourite", "Favorit"), systemImage: "star") }
                }
            }
    }
    private func none(_ t: String, _ i: String) -> some View { ContentUnavailableView(t, systemImage: i).listRowBackground(Color.clear) }
}

// MARK: - Cleaner

struct CleanerView: View {
    var body: some View {
        let c = Cleaner.shared
        @Bindable var look = Appearance.shared
        Form {
            Section {
                VStack(spacing: 6) {
                    Text(c.scanning && c.sizes.isEmpty ? "…" : size(c.total)).font(.system(size: 44, weight: .bold, design: .rounded)).contentTransition(.numericText())
                    Text(c.freed.map { L("\(size($0)) freed", "\(size($0)) freigemacht") } ?? L("can be freed", "können frei werden")).font(.subheadline).foregroundStyle(.secondary)
                    Button { Task { await c.clean() } } label: {
                        HStack { if c.working { ProgressView() } else { Image(systemName: "sparkles") }; Text(L("Clean", "Aufräumen")) }.font(.headline).frame(maxWidth: .infinity).frame(height: 48)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).disabled(c.working || c.chosen.isEmpty).padding(.top, 8)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            Section {
                ForEach(Cleaner.Kind.allCases) { k in
                    Toggle(isOn: Binding(get: { c.chosen.contains(k) }, set: { if $0 { c.chosen.insert(k) } else { c.chosen.remove(k) } })) {
                        HStack(spacing: 12) {
                            Image(systemName: k.icon).foregroundStyle(Color.brand).frame(width: 26)
                            VStack(alignment: .leading, spacing: 1) { Text(k.title); Text(k.detail).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text(c.sizes[k].map(size) ?? c.counts[k].map(String.init) ?? "").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle(L("Tidy up by itself every week", "Jede Woche von selbst aufräumen"), isOn: $look.cleanAuto)
            } footer: { Text(L("Logins, passwords and bookmarks always stay.", "Logins, Passwörter und Lesezeichen bleiben immer.")) }
            if !c.doubles.isEmpty {
                Section {
                    ForEach(c.doubles, id: \.self) { g in VStack(alignment: .leading) { Text(g[0].name).lineLimit(1); Text("\(g.count)× \(size(g[0].size))").font(.caption).foregroundStyle(.secondary) } }
                    Button(L("Delete extra copies (\(size(c.doubleSize)))", "Doppelte löschen (\(size(c.doubleSize)))"), role: .destructive) { c.removeDoubles() }
                } header: { Text(L("Same files", "Gleiche Dateien")) }
            }
            if !c.large.isEmpty {
                Section(L("Large files", "Große Dateien")) {
                    ForEach(c.large) { f in HStack { Image(systemName: f.kind.icon).foregroundStyle(Color.brand).frame(width: 26); Text(f.name).lineLimit(1); Spacer(); Text(size(f.size)).font(.footnote).foregroundStyle(.secondary) } }
                        .onDelete { i in FileStore.shared.delete(i.map { c.large[$0].url }); Task { await c.scan() } }
                }
            }
            NukeSection()
        }
        .navigationTitle("Cleaner")
        .task { await c.scan() }
    }
}

struct NukeSection: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Section {
            Button { Task { await Cleaner.shared.nuke() } } label: { Label("Nuke", systemImage: "flame.fill").font(.headline).frame(maxWidth: .infinity).frame(height: 40) }.listRowBackground(Color.red.opacity(0.35)).foregroundStyle(.white)
            Toggle(L("Stay logged in on saved sites", "Auf gespeicherten Seiten angemeldet bleiben"), isOn: $look.nukeKeepLogins)
            Toggle(L("Also delete downloaded files", "Auch geladene Dateien löschen"), isOn: $look.nukeFiles)
            Toggle(L("Ask first", "Vorher fragen"), isOn: $look.nukeConfirm)
        } footer: {
            Text(L("One tap: all tabs, history, cookies, caches and unfinished downloads are gone. Passwords, passkeys, bookmarks, favourites, settings, add-ons and wallpapers stay.",
                   "Ein Tipp: Alle Tabs, Verlauf, Cookies, Caches und unfertige Downloads sind weg. Passwörter, Passkeys, Lesezeichen, Favoriten, Einstellungen, Add-ons und Wallpaper bleiben."))
        }
    }
}

// MARK: - Shared rows

func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, percent: Bool = false, unit: String = "") -> some View {
    VStack(alignment: .leading, spacing: 4) {
        HStack {
            Text(title)
            Spacer()
            Text(percent ? "\(Int((value.wrappedValue * 100).rounded())) %" : (step < 1 ? String(format: "%.2f", value.wrappedValue) : "\(Int(value.wrappedValue.rounded()))") + unit)
                .foregroundStyle(.secondary).monospacedDigit()
        }
        Slider(value: value, in: range, step: step)
    }
}
