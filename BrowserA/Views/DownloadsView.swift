import AVKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct DownloadsView: View {
    enum Part: Hashable { case loads, torrents, files }
    @State private var part: Part = .loads
    @State private var magnet = ""
    @State private var picking = false
    @State private var delete: Torrent?

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $part) { Text("Downloads").tag(Part.loads); Text("Torrents").tag(Part.torrents); Text(L("Files", "Dateien")).tag(Part.files) }
                .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
            switch part {
            case .loads: loads
            case .torrents: torrents
            case .files: FilesView(dir: FileStore.root)
            }
        }
        .navigationTitle("Downloads")
        .onAppear { if Downloads.shared.running.isEmpty, Torrents.shared.busy { part = .torrents } }
    }

    // MARK: Downloads

    private var loads: some View {
        let d = Downloads.shared
        return List {
            ForEach(d.list) { x in LoadRow(x: x) }
            if d.list.contains(where: { $0.state == .done }) { Button(L("Clear finished from the list", "Fertige aus der Liste nehmen")) { withAnimation { d.clearDone() } } }
        }
        .overlay { if d.list.isEmpty { ContentUnavailableView(L("No downloads", "Keine Downloads"), systemImage: "arrow.down.circle", description: Text(L("Files from websites land here – several connections at once, and they go on after a break.", "Dateien von Websites landen hier – über mehrere Verbindungen gleichzeitig, und nach Unterbrechungen geht es weiter."))) } }
    }

    // MARK: Torrents

    private var torrents: some View {
        let s = Torrents.shared
        return List {
            Section {
                HStack {
                    TextField(L("Magnet link", "Magnet-Link"), text: $magnet).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if magnet.isEmpty { Button { if let p = UIPasteboard.general.string, p.lowercased().hasPrefix("magnet:") { s.add(p) } else { Toast.show(L("No magnet link copied", "Kein Magnet-Link kopiert"), icon: "doc.on.clipboard") } } label: { Image(systemName: "doc.on.clipboard") } }
                    else { Button(L("Add", "Laden")) { s.add(magnet.trimmingCharacters(in: .whitespacesAndNewlines)); magnet = "" } }
                }
                Button { picking = true } label: { Label(L("Open .torrent file", ".torrent-Datei öffnen"), systemImage: "doc.badge.plus") }
            } footer: { Text(L("Others in the swarm can see your IP address. Only load what you're allowed to.", "Andere Teilnehmer sehen deine IP-Adresse. Lade nur, was du laden darfst.")) }
            ForEach(s.list) { t in
                NavigationLink { TorrentView(id: t.id) } label: { TorrentRow(t: t) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { delete = t } label: { Image(systemName: "trash") }
                        if t.running || t.state == "seeding" { Button { s.pause(t) } label: { Image(systemName: "pause.fill") } } else if t.state != "done" { Button { s.resume(t) } label: { Image(systemName: "play.fill") } }
                    }
            }
        }
        .onAppear { s.wake(); s.watched += 1 }
        .onDisappear { s.watched = max(0, s.watched - 1) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data, .data]) { r in if case .success(let u) = r { BrowserAApp.open(u) } }
        .confirmationDialog(delete?.title ?? "", isPresented: Binding(get: { delete != nil }, set: { if !$0 { delete = nil } }), titleVisibility: .visible) {
            Button(L("Remove, keep files", "Entfernen, Dateien behalten")) { if let delete { s.remove(delete, files: false) } }
            Button(L("Remove with files", "Mit Dateien löschen"), role: .destructive) { if let delete { s.remove(delete, files: true) } }
        }
    }
}

private struct Bar: View {
    let p: Double
    var dim = false
    var body: some View {
        GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.12)); Capsule().fill(Appearance.shared.brandStyle).opacity(dim ? 0.4 : 1).frame(width: max(0, min(1, p)) * g.size.width) } }.frame(height: 5)
    }
}

private func rate(_ b: Double) -> String { size(Int64(b)) + "/s" }
private func remaining(_ t: TimeInterval?) -> String {
    guard let t, t.isFinite, t < 864_000 else { return "" }
    return " · " + (t < 60 ? "\(Int(t)) s" : t < 3600 ? "\(Int(t / 60)) min" : String(format: "%.1f h", t / 3600))
}

private struct LoadRow: View {
    let x: Download
    @State private var show: URL?
    @State private var film: URL?

    var body: some View {
        let d = Downloads.shared
        HStack(spacing: 12) {
            Image(systemName: FileKind.of(x.name).icon).font(.title3).foregroundStyle(Appearance.shared.brandStyle).frame(width: 30)
            VStack(alignment: .leading, spacing: 5) {
                Text(x.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if x.active || x.state == .paused { Bar(p: x.progress, dim: x.state == .paused) }
                Text(line).font(.caption.monospacedDigit()).foregroundStyle(failed ? .red : .secondary).lineLimit(1)
            }
            switch x.state {
            case .running, .waiting: button("pause.fill") { d.pause(x) }
            case .paused, .failed: button("arrow.clockwise") { d.resume(x) }
            case .done: button("arrow.up.right.square") { open() }
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { if x.state == .done { open() } }
        .swipeActions { Button(role: .destructive) { withAnimation { d.remove(x, file: x.state != .done) } } label: { Image(systemName: "trash") } }
        .contextMenu {
            if x.state == .done { Button { withAnimation { d.remove(x, file: true) } } label: { Label(L("Delete file", "Datei löschen"), systemImage: "trash") } }
            Button { UIPasteboard.general.url = x.url } label: { Label(L("Copy address", "Adresse kopieren"), systemImage: "doc.on.doc") }
        }
        .quickLookPreview($show)
        .fullScreenCover(item: Binding(get: { film.map(Film.init) }, set: { film = $0?.url })) { FilmView(url: $0.url) }
    }
    private func open() { if [.video, .music].contains(FileKind.of(x.name)), FilmView.can(x.file) { film = x.file } else { show = x.file } }
    private var failed: Bool { if case .failed = x.state { return true }; return false }
    private var line: String {
        switch x.state {
        case .waiting: return L("Waiting", "Wartet")
        case .running: return size(x.got) + (x.total > 0 ? " / " + size(x.total) : "") + " · " + rate(x.speed) + remaining(x.left) + (x.connections > 1 ? " · \(x.connections)×" : "")
        case .paused: return L("Paused", "Pausiert") + " · " + size(x.got) + (x.total > 0 ? " / " + size(x.total) : "")
        case .done: return size(x.total)
        case .failed(let t): return t
        }
    }
    private func button(_ i: String, _ f: @escaping () -> Void) -> some View { Button { tick(); f() } label: { Image(systemName: i).frame(width: 40, height: 40) }.buttonStyle(.borderless) }
}

private struct TorrentRow: View {
    let t: Torrent
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t.title).font(.subheadline.weight(.medium)).lineLimit(2)
            Bar(p: t.progress, dim: !t.running)
            Text(Self.line(t)).font(.caption.monospacedDigit()).foregroundStyle(t.state == "error" ? .red : .secondary).lineLimit(2)
        }
        .padding(.vertical, 3)
    }
    static func line(_ t: Torrent) -> String {
        let part = size(t.done) + " / " + size(t.total)
        switch t.state {
        case "metadata": return L("Looking for peers", "Suche nach Quellen") + " · \(t.peers)"
        case "checking": return L("Checking", "Wird geprüft") + " · \(Int(t.progress * 100)) %"
        case "queued": return L("Waiting", "Wartet") + " · " + part
        case "paused": return L("Paused", "Pausiert") + " · " + part
        case "done": return L("Ready", "Fertig") + " · " + size(t.total)
        case "seeding": return L("Sharing", "Wird geteilt") + " · ↑ " + rate(Double(t.up))
        case "error": return t.error
        default: return part + " · ↓ " + rate(Double(t.down)) + remaining(t.left) + " · \(t.peers) Peers"
        }
    }
}

private struct TorrentView: View {
    let id: String
    @State private var files: [TorrentFile] = []

    var body: some View {
        let s = Torrents.shared
        Form {
            if let t = s.list.first(where: { $0.id == id }) {
                Section {
                    TorrentRow(t: t)
                    if t.running || t.state == "seeding" { Button { s.pause(t) } label: { Label(L("Pause", "Pausieren"), systemImage: "pause.fill") } }
                    else if t.state != "done" { Button { s.resume(t) } label: { Label(L("Continue", "Weiter"), systemImage: "play.fill") } }
                    Toggle(L("In order (watch while loading)", "Der Reihe nach (schon beim Laden ansehen)"), isOn: Binding(get: { t.seq }, set: { s.sequential(t, $0) }))
                }
                Section(L("Files", "Dateien")) {
                    ForEach(files) { f in
                        Toggle(isOn: Binding(get: { f.on }, set: { v in s.choose(t, f, v); if let i = files.firstIndex(where: { $0.i == f.i }) { files[i].on = v } })) {
                            HStack(spacing: 10) {
                                Image(systemName: FileKind.of(f.path).icon).foregroundStyle(Color.brand).frame(width: 24)
                                VStack(alignment: .leading, spacing: 1) { Text((f.path as NSString).lastPathComponent).font(.subheadline).lineLimit(2); Text(size(f.done) + " / " + size(f.size)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                .task(id: t.state == "metadata") { while !Task.isCancelled { files = await s.files(t); try? await Task.sleep(nanoseconds: 3_000_000_000) } }
            }
        }
        .navigationTitle("Torrent")
        .onAppear { s.watched += 1 }
        .onDisappear { s.watched = max(0, s.watched - 1) }
    }
}

// MARK: - Files

struct Film: Identifiable { let url: URL; var id: String { url.path } }

/// Own videos and music with the iOS player: picture in picture, AirPlay, background sound.
struct FilmView: UIViewControllerRepresentable {
    let url: URL
    static func can(_ u: URL) -> Bool { ["mp4", "mov", "m4v", "mp3", "m4a", "aac", "wav", "flac", "aiff", "m4b", "3gp"].contains(u.pathExtension.lowercased()) }
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = AVPlayer(url: url)
        c.allowsPictureInPicturePlayback = true
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.player?.play()
        return c
    }
    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {}
}

struct FilesView: View {
    let dir: URL
    enum Order: String, CaseIterable { case date, name, size; var title: String { switch self { case .date: return L("Newest", "Neueste"); case .name: return "Name"; case .size: return L("Size", "Größe") } } }

    @AppStorage("files.order") private var order = Order.date
    @State private var items: [FileItem] = []
    @State private var query = ""
    @State private var kind: FileKind?
    @State private var show: URL?
    @State private var film: Film?
    @State private var rename: FileItem?
    @State private var name = ""
    @State private var folder = false
    @State private var importing = false
    @State private var moving: FileItem?
    @State private var chosen = Set<String>()
    @State private var editing = false

    private struct Key: Equatable { var v: Int; var o: Order; var q: String; var k: FileKind? }

    var body: some View {
        let store = FileStore.shared
        List(selection: $chosen) {
            if dir == FileStore.root {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(FileKind.allCases) { k in Button { withAnimation { kind = kind == k ? nil : k } } label: { Label(k.title, systemImage: k.icon).font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8).background(kind == k ? AnyShapeStyle(Color.brand.opacity(0.4)) : AnyShapeStyle(.white.opacity(0.08)), in: Capsule()) }.buttonStyle(.plain) } }.padding(.horizontal, 16)
                }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if let u = store.unpacking { HStack { ProgressView(); Text(L("Unpacking \(u)", "\(u) wird entpackt")).font(.footnote) } }
            ForEach(items) { f in row(f).tag(f.id) }
        }
        .overlay { if items.isEmpty { ContentUnavailableView(L("Nothing here", "Nichts hier"), systemImage: "folder") } }
        .environment(\.editMode, .constant(editing ? .active : .inactive))
        .searchable(text: $query)
        .navigationTitle(dir == FileStore.root ? L("Files", "Dateien") : dir.lastPathComponent)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker(L("Sort", "Sortieren"), selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.title).tag($0) } }
                    Button { withAnimation { editing.toggle(); chosen = [] } } label: { Label(editing ? L("Stop selecting", "Auswahl beenden") : L("Select", "Auswählen"), systemImage: "checkmark.circle") }
                    Button { name = ""; folder = true } label: { Label(L("New folder", "Neuer Ordner"), systemImage: "folder.badge.plus") }
                    Button { importing = true } label: { Label(L("Import files", "Dateien importieren"), systemImage: "square.and.arrow.down") }
                    if dir == FileStore.root { Button { let n = store.tidy(); Toast.show(L("\(n) files sorted", "\(n) Dateien sortiert"), icon: "folder.fill") } label: { Label(L("Sort into folders", "In Ordner sortieren"), systemImage: "wand.and.stars") } }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            if editing, !chosen.isEmpty {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { Panels.shared.sheet = nil; let l = items.filter { chosen.contains($0.id) }.map(\.url); Task { try? await Task.sleep(nanoseconds: 450_000_000); Panels.shared.share = .init(items: l) } } label: { Image(systemName: "square.and.arrow.up") }
                    Spacer()
                    Text("\(chosen.count)").font(.footnote)
                    Spacer()
                    Button(role: .destructive) { store.delete(items.filter { chosen.contains($0.id) }.map(\.url)); chosen = []; editing = false } label: { Image(systemName: "trash") }
                }
            }
        }
        .task(id: Key(v: store.version, o: order, q: query, k: kind)) { await load() }
        .quickLookPreview($show)
        .fullScreenCover(item: $film) { FilmView(url: $0.url).ignoresSafeArea() }
        .sheet(item: $moving) { f in FolderPicker { store.move([f.url], to: $0) } }
        .alert(L("Rename", "Umbenennen"), isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } })) { TextField("Name", text: $name); Button("OK") { if let rename { store.rename(rename.url, name) } }; Button(L("Cancel", "Abbrechen"), role: .cancel) {} }
        .alert(L("New folder", "Neuer Ordner"), isPresented: $folder) { TextField("Name", text: $name); Button("OK") { if !name.isEmpty { store.folder(name, in: dir) } }; Button(L("Cancel", "Abbrechen"), role: .cancel) {} }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            guard case .success(let l) = r else { return }
            for u in l { let a = u.startAccessingSecurityScopedResource(); try? FileManager.default.copyItem(at: u, to: FileStore.place(u.lastPathComponent, in: dir == FileStore.root ? nil : dir)); if a { u.stopAccessingSecurityScopedResource() } }
            store.changed()
        }
    }

    private func load() async {
        let d = dir, q = query, k = kind, o = order
        let l = await Task.detached(priority: .userInitiated) { () -> [FileItem] in
            let base = q.isEmpty && k == nil ? FileStore.list(d) : FileStore.all(d).filter { (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) && (k == nil || $0.kind == k) }
            return base.sorted { a, b in
                if a.folder != b.folder { return a.folder }
                switch o { case .date: return a.date > b.date; case .size: return a.size > b.size; case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            }
        }.value
        if !Task.isCancelled { items = l }
    }

    @ViewBuilder
    private func row(_ f: FileItem) -> some View {
        let face = HStack(spacing: 12) {
            Image(systemName: f.folder ? "folder.fill" : f.kind.icon).font(.title3).foregroundStyle(Appearance.shared.brandStyle).frame(width: 30)
            VStack(alignment: .leading, spacing: 1) { Text(f.name).font(.subheadline.weight(.medium)).lineLimit(2); Text((f.folder ? "" : size(f.size) + " · ") + f.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
        Group {
            if f.folder { NavigationLink { FilesView(dir: f.url) } label: { face } } else if editing { face } else { Button { open(f) } label: { face }.foregroundStyle(.primary) }
        }
        .swipeActions { Button(role: .destructive) { FileStore.shared.delete([f.url]) } label: { Image(systemName: "trash") } }
        .contextMenu {
            if !f.folder {
                ShareLink(item: f.url)
                if ["zip", "cbz"].contains(f.url.pathExtension.lowercased()) { Button { Task { await FileStore.shared.unzip(f.url) } } label: { Label(L("Unpack", "Entpacken"), systemImage: "doc.zipper") } }
            }
            Button { name = f.name; rename = f } label: { Label(L("Rename", "Umbenennen"), systemImage: "pencil") }
            Button { moving = f } label: { Label(L("Move", "Bewegen"), systemImage: "folder") }
            Button(role: .destructive) { FileStore.shared.delete([f.url]) } label: { Label(L("Delete", "Löschen"), systemImage: "trash") }
        }
    }
    private func open(_ f: FileItem) {
        let e = f.url.pathExtension.lowercased()
        if e == "torrent" { Torrents.shared.add(f.url.path) } else if e == "zip" || e == "cbz" { Task { await FileStore.shared.unzip(f.url) } }
        else if FilmView.can(f.url) { film = Film(url: f.url) } else { show = f.url }
    }
}

private struct FolderPicker: View {
    let done: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack { FolderList(dir: FileStore.root) { done($0); dismiss() }.toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen")) { dismiss() } } } }
    }
}
private struct FolderList: View {
    let dir: URL
    let pick: (URL) -> Void
    var body: some View {
        List {
            Button(L("Move here", "Hierher bewegen")) { pick(dir) }
            ForEach(FileStore.list(dir).filter(\.folder).sorted { $0.name < $1.name }) { f in NavigationLink { FolderList(dir: f.url, pick: pick) } label: { Label(f.name, systemImage: "folder.fill") } }
        }
        .navigationTitle(dir == FileStore.root ? L("Files", "Dateien") : dir.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}
