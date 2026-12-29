import Foundation
import Observation

struct Torrent: Decodable, Identifiable, Equatable {
    var id: String
    var name: String
    var dir: String
    var state: String              // metadata, checking, downloading, queued, paused, seeding, done, error
    var progress: Double
    var done: Int64
    var total: Int64
    var down: Int
    var up: Int
    var peers: Int
    var seeds: Int
    var seq: Bool
    var error: String
    var running: Bool { ["metadata", "checking", "downloading", "queued"].contains(state) }
    var title: String { name.isEmpty ? L("Looking for peers…", "Suche nach Quellen…") : name }
    var left: TimeInterval? { down > 1000 && total > done ? Double(total - done) / Double(down) : nil }
}

struct TorrentFile: Decodable, Identifiable, Equatable { var i: Int; var path: String; var size: Int64; var done: Int64; var on: Bool; var id: Int { i } }

/// Swift side of the torrent engine (libtorrent, native code). It only runs while there is something to do.
@MainActor
@Observable
final class Torrents {
    static let shared = Torrents()
    private(set) var list: [Torrent] = []
    @ObservationIgnored private var up = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var held: Set<String> = []          // paused because of mobile data
    /// A list is on screen → numbers every second instead of every five.
    @ObservationIgnored var watched = 0 { didSet { if watched > 0 { poll() } } }
    @ObservationIgnored private let queue = DispatchQueue(label: "torrents", qos: .userInitiated)

    private static var state: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("torrents") }
    private static var out: URL { FileStore.root.appendingPathComponent(FileKind.torrent.folder) }

    var busy: Bool { list.contains(where: \.running) }

    /// At launch: only if something from last time is still there.
    func start() {
        let l = (try? FileManager.default.contentsOfDirectory(atPath: Self.state.path)) ?? []
        if l.contains(where: { $0.hasSuffix(".resume") }) { boot(); poll() }
    }

    private func boot() {
        guard !up else { return }
        up = true
        for u in [Self.state, Self.out] { try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        let s = Self.state.path, o = Self.out.path
        queue.async { ba_bt_start(s, o) }
        limits()
    }

    func limits() {
        guard up else { return }
        let l = Appearance.shared, d = Int32(l.btDownKB) * 1024, u = Int32(l.btUpKB) * 1024, n = Int32(l.btActive), s: Int32 = l.btSeed ? 1 : 0
        queue.async { ba_bt_limits(d, u, n, s) }
    }

    /// Magnet link or path of a .torrent file.
    func add(_ what: String) {
        guard Once.allow("bt." + what.prefix(120), every: 2) else { return }
        boot()
        let o = Self.out.path
        queue.async {
            let r = Self.take(ba_bt_add(what, o))
            if !what.hasPrefix("magnet:"), what.contains("/tmp/") { try? FileManager.default.removeItem(atPath: what) }
            Task { @MainActor in
                if r.hasPrefix("!") { Toast.show(L("Torrent can't be opened", "Torrent lässt sich nicht öffnen"), icon: "exclamationmark.triangle.fill") }
                else {
                    Toast.show(L("Torrent added", "Torrent hinzugefügt"), icon: "arrow.down.circle.fill")
                    if Net.shared.expensive, !Appearance.shared.btCellular { self.held.insert(r); self.call { ba_bt_pause(r) }; Toast.show(L("Waits for Wi-Fi", "Wartet auf WLAN"), icon: "wifi") }
                }
                self.poll()
            }
        }
    }

    func pause(_ t: Torrent) { let h = t.id; call { ba_bt_pause(h) } }
    func resume(_ t: Torrent) { held.remove(t.id); let h = t.id; call { ba_bt_resume(h) } }
    func remove(_ t: Torrent, files: Bool) {
        let h = t.id
        list.removeAll { $0.id == h }
        call { ba_bt_remove(h, files ? 1 : 0) }
        if files { FileStore.shared.changed() }
    }
    func sequential(_ t: Torrent, _ on: Bool) { let h = t.id; call { ba_bt_sequential(h, on ? 1 : 0) } }
    func choose(_ t: Torrent, _ f: TorrentFile, _ on: Bool) { let h = t.id, i = Int32(f.i); call { ba_bt_file_priority(h, i, on ? 4 : 0) } }
    func files(_ t: Torrent) async -> [TorrentFile] {
        let h = t.id
        return await withCheckedContinuation { c in
            queue.async { c.resume(returning: (try? JSONDecoder().decode([TorrentFile].self, from: Data(Self.take(ba_bt_files(h)).utf8))) ?? []) }
        }
    }

    private func call(_ f: @escaping @Sendable () -> Void) { queue.async(execute: f); poll() }
    nonisolated private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String { guard let p else { return "" }; defer { ba_bt_free(p) }; return String(cString: p) }

    private func poll() {
        guard up, loop == nil else { return }
        loop = Task { [weak self] in
            var idle = 0
            while let self, !Task.isCancelled {
                let q = self.queue
                let l: [Torrent] = await withCheckedContinuation { c in
                    q.async { c.resume(returning: (try? JSONDecoder().decode([Torrent].self, from: Data(Self.take(ba_bt_list()).utf8))) ?? []) }
                }
                for t in l where t.state == "done" || t.state == "seeding" {
                    if self.list.contains(where: { $0.id == t.id && $0.running }) {
                        Toast.show(L("\(t.title) is ready", "\(t.title) ist fertig"), icon: "checkmark.circle.fill")
                        FileStore.shared.changed()
                        KeepAlive.shared.update()
                    }
                }
                if l != self.list { self.list = l }
                // nothing to do for a while → the engine is shut down, no radio, no battery
                let quiet = !l.contains { $0.running || $0.state == "seeding" }
                idle = quiet && self.watched == 0 ? idle + 1 : 0
                if idle > 12 { self.up = false; q.async { ba_bt_stop() }; break }
                try? await Task.sleep(nanoseconds: self.watched > 0 ? 1_000_000_000 : 5_000_000_000)
            }
            self?.loop = nil
        }
        KeepAlive.shared.update()
    }

    /// The engine sleeps when idle; opening the list or resuming wakes it.
    func wake() { if !up { start() } }
    func save() { if up { queue.async { ba_bt_save() } } }

    func networkChanged() {
        guard up, !Appearance.shared.btCellular else { return }
        if Net.shared.expensive { for t in list where t.running && t.state != "paused" { held.insert(t.id); pause(t) } }
        else { let h = held; held = []; for t in list where h.contains(t.id) { resume(t) } }
    }
}
