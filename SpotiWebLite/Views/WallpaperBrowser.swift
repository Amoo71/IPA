import SwiftUI
import UniformTypeIdentifiers

/// Wallpapers from public PosterBoard repos (.tendies): the Lock part shows behind Spotify,
/// the Home (unlocked) part behind the library.
struct WallpaperBrowser: View {
    private var store: WallpaperStore { .shared }
    @State private var showAddRepo = false
    @State private var repoName = ""
    @State private var repoURL = ""
    @State private var showImport = false
    @State private var message: String?

    var body: some View {
        @Bindable var look = Appearance.shared
        List {
            Section {
                Picker(L("Background", "Hintergrund"), selection: $look.backgroundSource) {
                    Text(L("Animated", "Animiert")).tag(BackgroundSource.animated)
                    Text("Wallpaper").tag(BackgroundSource.wallpaper)
                }
                .pickerStyle(.segmented)
                if look.backgroundSource == .wallpaper {
                    sliderRow(L("Dim (main view)", "Abdunkeln (Hauptansicht)"), $look.wallpaperDim, 0...0.7)
                    sliderRow(L("Dim (library)", "Abdunkeln (Bibliothek)"), $look.libraryWallpaperDim, 0...0.9)
                }
            } footer: {
                Text(L("The lock-screen part shows in the main view, the slid-up (home) part behind the library. Needs the Glass look – it's switched on automatically.",
                       "Der Sperrbildschirm-Teil ist in der Hauptansicht zu sehen, der hochgeschobene (Home-)Teil hinter der Bibliothek. Braucht den Glass-Look – er wird automatisch eingeschaltet."))
            }

            if !store.installed.isEmpty {
                Section(L("Downloaded", "Geladen")) {
                    ForEach(store.installed) { w in
                        Button { store.use(w) } label: {
                            HStack(spacing: 12) {
                                thumb(w.thumb.flatMap(URL.init(string:)))
                                    .frame(width: 44, height: 66)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.name).foregroundStyle(.primary).lineLimit(2)
                                    if let v = w.variants, let sel = w.selected, v.indices.contains(sel) {
                                        Text("\(v[sel].name) · \(L("\(v.count) versions", "\(v.count) Versionen"))")
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                Spacer()
                                if look.backgroundSource == .wallpaper && look.wallpaperID == w.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.brand)
                                }
                            }
                        }
                        .contextMenu {
                            if let v = w.variants {
                                Section(L("Version", "Version")) {
                                    ForEach(v.indices, id: \.self) { i in
                                        Button {
                                            store.select(w, variant: i)
                                            store.use(store.installed.first { $0.id == w.id } ?? w)
                                        } label: {
                                            Label(v[i].name, systemImage: w.selected == i ? "checkmark" : "photo")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .onDelete { idx in for w in idx.map({ store.installed[$0] }) { store.remove(w) } }
                }
            }

            Section {
                ForEach(store.repos) { r in
                    NavigationLink { RepoGrid(repo: r) } label: {
                        Label(r.name, systemImage: "shippingbox.fill")
                    }
                }
                .onDelete { idx in for r in idx.map({ store.repos[$0] }) { store.removeRepo(r) } }
                Button { repoName = ""; repoURL = ""; showAddRepo = true } label: {
                    Label(L("Add source", "Quelle hinzufügen"), systemImage: "plus")
                }
                Button { showImport = true } label: {
                    Label(L("Import .tendies file", ".tendies-Datei importieren"), systemImage: "folder")
                }
            } header: {
                Text(L("Sources", "Quellen"))
            } footer: {
                Text(L("Any public catalog in Nugget format (JSON list) or Placard format ({\"items\": …}) works.",
                       "Jeder öffentliche Katalog im Nugget-Format (JSON-Liste) oder Placard-Format ({\"items\": …}) funktioniert."))
            }
        }
        .navigationTitle("Wallpaper")
        .alert(L("Add source", "Quelle hinzufügen"), isPresented: $showAddRepo) {
            TextField(L("Name", "Name"), text: $repoName)
            TextField("https://…/catalog.json", text: $repoURL)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(L("Add", "Hinzufügen")) { store.addRepo(name: repoName, url: repoURL) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                Task {
                    do {
                        store.use(try await store.add(data, name: url.deletingPathExtension().lastPathComponent, source: url.lastPathComponent, thumb: nil))
                    } catch { message = error.localizedDescription }
                }
            } catch {
                message = error.localizedDescription
            }
        }
        .alert("Wallpaper", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func sliderRow(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text("\(Int((value.wrappedValue * 100).rounded())) %").foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: value, in: range, step: 0.05)
        }
    }
}

/// Thumbnail grid of one repo.
private struct RepoGrid: View {
    let repo: WallpaperRepo
    @State private var items: [WallpaperItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var filter = ""
    @State private var selected: WallpaperItem?

    private var shown: [WallpaperItem] {
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return f.isEmpty ? items : items.filter { $0.name.lowercased().contains(f) || ($0.author ?? "").lowercased().contains(f) }
    }

    var body: some View {
        ScrollView {
            if loading { ProgressView().padding(.top, 40) }
            if let error { Text(error).foregroundStyle(.secondary).padding() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 14) {
                ForEach(shown) { item in
                    Button { selected = item } label: {
                        VStack(spacing: 5) {
                            thumb(item.thumb)
                                .aspectRatio(9 / 19.5, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    if WallpaperStore.shared.busy == item.id { ProgressView().tint(.white) }
                                }
                            Text(item.name).font(.caption2.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(BubbleButtonStyle())
                }
            }
            .padding(14)
        }
        .searchable(text: $filter)
        .navigationTitle(repo.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(reload: true) }
        .task { await load(reload: false) }
        .sheet(item: $selected) { WallpaperDetail(item: $0) }
    }

    private func load(reload: Bool) async {
        do {
            items = try await WallpaperStore.shared.catalog(repo, reload: reload)
            error = items.isEmpty ? L("No wallpapers found in this source.", "Keine Wallpaper in dieser Quelle gefunden.") : nil
        } catch {
            self.error = L("Couldn't load the source.", "Quelle konnte nicht geladen werden.")
        }
        loading = false
    }
}

/// Preview + install; once downloaded, a live preview with Lock / Home switch.
private struct WallpaperDetail: View {
    let item: WallpaperItem
    @Environment(\.dismiss) private var dismiss
    @State private var installed: InstalledWallpaper?
    @State private var unlocked = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    if let installed {
                        WallpaperView(wallpaper: installed, unlocked: unlocked, paused: false)
                    } else {
                        thumb(item.thumb)
                    }
                }
                .aspectRatio(9 / 19.5, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                .frame(maxHeight: 460)

                if let w = installed, let v = w.variants {
                    Picker(L("Version", "Version"), selection: Binding(
                        get: { w.selected ?? 0 },
                        set: { i in
                            WallpaperStore.shared.select(w, variant: i)
                            installed = WallpaperStore.shared.installed.first { $0.id == w.id }
                            if let n = installed { WallpaperStore.shared.use(n) }
                        })) {
                        ForEach(v.indices, id: \.self) { Text(v[$0].name).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .tint(Color.brand)
                }
                if installed != nil {
                    Picker("", selection: $unlocked) {
                        Text(L("Lock (main view)", "Sperre (Hauptansicht)")).tag(false)
                        Text(L("Home (library)", "Home (Bibliothek)")).tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                VStack(spacing: 2) {
                    Text(item.name).font(.headline)
                    if let a = item.author { Text(a).font(.caption).foregroundStyle(.secondary) }
                }

                Button {
                    guard !busy else { return }
                    busy = true
                    WallpaperStore.shared.wanted = item.id
                    Task {
                        do {
                            let w = try await WallpaperStore.shared.install(item)
                            installed = w
                            if WallpaperStore.shared.wanted == item.id { WallpaperStore.shared.use(w) }
                        } catch {
                            self.error = error.localizedDescription
                        }
                        busy = false
                    }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(.black) }
                        Text(installed == nil ? L("Use as background", "Als Hintergrund nutzen") : L("In use ✓", "Wird genutzt ✓")).fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(.black)
                    .background(Appearance.shared.brandStyle, in: Capsule())
                }
                .buttonStyle(BubbleButtonStyle())
                .disabled(busy)

                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } } }
            .onAppear { installed = WallpaperStore.shared.installed.first { $0.source == item.package.absoluteString } }
        }
        .tint(Color.brand)
    }
}

@ViewBuilder
private func thumb(_ url: URL?) -> some View {
    if let url {
        CachedImage(url: url, maxPixel: 300)
    } else {
        Color.white.opacity(0.08).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
    }
}
