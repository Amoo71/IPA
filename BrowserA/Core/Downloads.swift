import AVFoundation
import Foundation
import Observation
import UIKit
import WebKit

@MainActor
@Observable
final class Download: Identifiable {
    enum State: Equatable { case waiting, running, paused, done, failed(String) }
    let id: UUID
    let url: URL
    fileprivate(set) var name: String
    fileprivate(set) var file: URL
    fileprivate(set) var state: State = .waiting
    fileprivate(set) var total: Int64
    fileprivate(set) var got: Int64 = 0
    fileprivate(set) var speed: Double = 0
    fileprivate(set) var connections = 0
    let date: Date
    @ObservationIgnored fileprivate var headers: [String: String]
    @ObservationIgnored fileprivate var parts: [Fetcher.Part] = []
    @ObservationIgnored fileprivate var tag: String?
    @ObservationIgnored fileprivate var job: Fetcher?
    @ObservationIgnored fileprivate var web: WKDownload?
    @ObservationIgnored fileprivate var asked = false             // paused by hand

    fileprivate init(id: UUID = UUID(), url: URL, name: String, file: URL, total: Int64, headers: [String: String], date: Date = Date()) {
        self.id = id; self.url = url; self.name = name; self.file = file; self.total = total; self.headers = headers; self.date = date
    }
    var part: URL { file.appendingPathExtension("part") }
    var progress: Double { total > 0 ? min(1, Double(got) / Double(total)) : 0 }
    var active: Bool { state == .running || state == .waiting }
    var left: TimeInterval? { speed > 1000 && total > got ? Double(total - got) / speed : nil }
}

@MainActor
@Observable
final class Downloads {
    static let shared = Downloads()
    private(set) var list: [Download] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let web = WebDownloads()
    @ObservationIgnored private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("downloads.json")
    private var look: Appearance { .shared }

    private struct Saved: Codable { var id: UUID; var url: URL; var name: String; var path: String; var total: Int64; var got: Int64; var done: Bool; var headers: [String: String]; var parts: [Fetcher.Part]; var tag: String?; var date: Date }

    private init() {
        guard let d = try? Data(contentsOf: file), let l = try? JSONDecoder().decode([Saved].self, from: d) else { return }
        list = l.map { s in
            let x = Download(id: s.id, url: s.url, name: s.name, file: FileStore.root.appendingPathComponent(s.path), total: s.total, headers: s.headers, date: s.date)
            x.got = s.got; x.parts = s.parts; x.tag = s.tag; x.state = s.done ? .done : .paused
            return x
        }
    }

    private func save() {
        let root = FileStore.root.path + "/"
        let l = list.filter { $0.web == nil || $0.state == .done }.map { x in
            Saved(id: x.id, url: x.url, name: x.name, path: x.file.path.replacingOccurrences(of: root, with: ""), total: x.total, got: x.got, done: x.state == .done,
                  headers: x.state == .done ? [:] : x.headers, parts: x.parts, tag: x.tag, date: x.date)
        }
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
    }

    var running: [Download] { list.filter(\.active) }
    var progress: Double? {
        let r = running.filter { $0.total > 0 }
        guard !r.isEmpty else { return running.isEmpty ? nil : 0 }
        return Double(r.reduce(0) { $0 + $1.got }) / Double(r.reduce(0) { $0 + $1.total })
    }

    // MARK: Start

    /// From a page: with its cookies and browser name, so files behind a login work too.
    func start(_ url: URL, from wv: WKWebView?, name: String? = nil, size: Int64 = -1) async {
        if url.scheme?.lowercased() == "magnet" { Torrents.shared.add(url.absoluteString); return }
        guard url.scheme?.hasPrefix("http") == true else { return }
        guard Once.allow("dl." + url.absoluteString, every: 2) else { return }
        if let old = list.first(where: { $0.url == url && $0.state != .done }) { resume(old); return }
        var h: [String: String] = [:]
        if let wv {
            let host = url.host?.lowercased() ?? ""
            let c = await wv.configuration.websiteDataStore.httpCookieStore.allCookies().filter { c in
                let d = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                return (host == d || host.hasSuffix("." + d)) && url.path.hasPrefix(c.path == "/" ? "" : c.path) && (!c.isSecure || url.scheme == "https")
            }
            if !c.isEmpty { h["Cookie"] = c.map { "\($0.name)=\($0.value)" }.joined(separator: "; ") }
            if let a = wv.customUserAgent { h["User-Agent"] = a }
            if let r = wv.url, r.scheme == "https" || url.scheme == "http" { h["Referer"] = r.absoluteString }
        }
        var n = name ?? url.lastPathComponent.removingPercentEncoding ?? "download"
        if n.isEmpty || n == "/" { n = url.host ?? "download" }
        if n.lowercased().hasSuffix(".torrent") || url.pathExtension.lowercased() == "torrent" { await torrent(url, h); return }
        if look.dlAsk {
            let s = size > 0 ? ByteCountFormatter.string(fromByteCount: size, countStyle: .file) : url.host ?? ""
            guard let v = await Dialogs.prompt(L("Download", "Laden"), s, n), !v.isEmpty else { return }
            n = v
        }
        let x = Download(url: url, name: n, file: FileStore.place(n), total: size, headers: h)
        x.name = x.file.lastPathComponent
        list.insert(x, at: 0)
        Toast.show(L("Downloading \(x.name)", "\(x.name) wird geladen"), icon: "arrow.down.circle.fill")
        next()
    }

    private func torrent(_ url: URL, _ h: [String: String]) async {
        var r = URLRequest(url: url)
        for (k, v) in h { r.setValue(v, forHTTPHeaderField: k) }
        guard let (d, _) = try? await URLSession.shared.data(for: r), d.first == 0x64 else {            // "d": a torrent file starts with a dictionary
            Toast.show(L("That's not a torrent file", "Das ist keine Torrent-Datei"), icon: "exclamationmark.triangle.fill"); return
        }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".torrent")
        try? d.write(to: f)
        Torrents.shared.add(f.path)
    }

    /// Downloads only WebKit itself can do (created inside a page, or sent by a form).
    func take(_ d: WKDownload, _ url: URL?) {
        let x = Download(url: url ?? URL(string: "about:blank")!, name: "…", file: FileManager.default.temporaryDirectory, total: -1, headers: [:])
        x.web = d; x.state = .running
        list.insert(x, at: 0)
        d.delegate = web
        tick()
    }
    fileprivate func named(_ d: WKDownload, _ n: String, _ size: Int64) -> URL {
        guard let x = list.first(where: { $0.web === d }) else { return FileStore.place(n) }
        x.file = FileStore.place(n); x.name = x.file.lastPathComponent; x.total = size
        return x.part
    }
    fileprivate func ended(_ d: WKDownload, _ error: Error?) {
        guard let x = list.first(where: { $0.web === d }) else { return }
        if let error { x.state = .failed(error.localizedDescription); x.web = nil; try? FileManager.default.removeItem(at: x.part) } else { complete(x) }
    }

    // MARK: Queue

    private func next() {
        let busy = list.filter { $0.state == .running }.count
        for x in list.reversed().filter({ $0.state == .waiting }).prefix(max(0, Int(look.dlActive) - busy)) { run(x) }
        save()
        tick()
        KeepAlive.shared.update()
    }

    private func run(_ x: Download) {
        var r = URLRequest(url: x.url)
        r.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in x.headers { r.setValue(v, forHTTPHeaderField: k) }
        if !FileManager.default.fileExists(atPath: x.part.path) { x.parts = []; x.got = 0; x.tag = nil }
        if x.total > 0, let free = try? FileStore.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free > 0, free < x.total - x.got {
            x.state = .failed(L("Not enough storage", "Nicht genug Speicher")); return
        }
        x.state = .running; x.asked = false
        let id = x.id
        let f = Fetcher(r, file: x.part, total: x.parts.isEmpty ? -1 : x.total, parts: x.parts, tag: x.tag, connections: Int(look.dlParts)) { res in
            Task { @MainActor in Downloads.shared.finished(id, res) }
        }
        x.job = f
        f.start()
    }

    private func finished(_ id: UUID, _ r: Fetcher.Result) {
        guard let x = list.first(where: { $0.id == id }), x.job != nil else { return }
        read(x)
        x.job = nil; x.speed = 0; x.connections = 0
        switch r {
        case .done: complete(x)
        case .failed(let t):
            x.state = Net.shared.online ? .failed(t) : .paused
            next()
        }
    }

    private func complete(_ x: Download) {
        do {
            if FileManager.default.fileExists(atPath: x.file.path) { x.file = FileStore.place(x.name); x.name = x.file.lastPathComponent }
            try FileManager.default.moveItem(at: x.part, to: x.file)
        } catch { x.state = .failed(error.localizedDescription); next(); return }
        x.web = nil; x.parts = []; x.speed = 0
        x.got = Int64((try? x.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int(x.got)); x.total = x.got
        x.state = .done
        FileStore.shared.changed()
        if look.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        Toast.show(L("\(x.name) is ready", "\(x.name) ist fertig"), icon: "checkmark.circle.fill")
        let ext = x.file.pathExtension.lowercased()
        if ext == "torrent" { Torrents.shared.add(x.file.path) } else if ext == "zip", look.dlUnzip { Task { await FileStore.shared.unzip(x.file) } }
        next()
    }

    func pause(_ x: Download) {
        guard x.active else { return }
        read(x)
        x.job?.stop(); x.job = nil
        if let w = x.web { w.cancel { _ in }; x.web = nil; x.state = .failed(L("Stopped", "Gestoppt")) } else { x.state = .paused }
        x.asked = true; x.speed = 0; x.connections = 0
        next()
    }
    func resume(_ x: Download) { guard x.job == nil, x.state != .done, x.url.scheme?.hasPrefix("http") == true else { return }; x.state = .waiting; next() }
    func remove(_ x: Download, file del: Bool) {
        x.job?.stop(); x.job = nil
        x.web?.cancel { _ in }
        list.removeAll { $0.id == x.id }
        try? FileManager.default.removeItem(at: x.part)
        if del { try? FileManager.default.removeItem(at: x.file); FileStore.shared.changed() }
        next()
    }
    func clearDone() { list.removeAll { $0.state == .done }; save() }
    /// Nuke: list and unfinished files.
    func wipe() { for x in list { x.job?.stop(); x.web?.cancel { _ in }; if x.state != .done { try? FileManager.default.removeItem(at: x.part) } }; list = []; save() }
    func networkBack() { for x in list where !x.asked && x.web == nil { switch x.state { case .paused, .failed: resume(x); default: break } } }

    private func read(_ x: Download) {
        guard let s = x.job?.state else { return }
        x.parts = s.parts; x.tag = s.tag
        if s.total != x.total { x.total = s.total }
        x.got = s.done; x.connections = s.running
    }

    /// Numbers twice a second while something runs, otherwise nothing at all.
    private func tick() {
        guard timer == nil, !running.isEmpty else { return }
        timer = Task { [weak self] in
            var last: [UUID: Int64] = [:], n = 0
            while !Task.isCancelled, let self, !self.running.isEmpty {
                try? await Task.sleep(nanoseconds: 500_000_000)
                for x in self.running {
                    if let w = x.web { x.got = w.progress.completedUnitCount; if w.progress.totalUnitCount > 0 { x.total = w.progress.totalUnitCount } } else { self.read(x) }
                    let d = Double(x.got - (last[x.id] ?? x.got)) * 2
                    last[x.id] = x.got
                    x.speed = x.speed < 1 ? max(0, d) : x.speed * 0.7 + max(0, d) * 0.3
                }
                n += 1
                if n % 10 == 0 { self.save() }
            }
            self?.timer = nil
        }
    }
}

private final class WebDownloads: NSObject, WKDownloadDelegate {
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename n: String) async -> URL? {
        await MainActor.run { Downloads.shared.named(d, n, r.expectedContentLength) }
    }
    func downloadDidFinish(_ d: WKDownload) { Task { @MainActor in Downloads.shared.ended(d, nil) } }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) { Task { @MainActor in Downloads.shared.ended(d, e) } }
}

/// iOS stops apps in the background. While something loads, a silent sound keeps this one running (can be switched off).
@MainActor
final class KeepAlive {
    static let shared = KeepAlive()
    private var player: AVAudioPlayer?
    private var task: UIBackgroundTaskIdentifier = .invalid
    private var away = false

    private var needed: Bool { !Downloads.shared.running.isEmpty || Torrents.shared.busy }

    func background(_ on: Bool) { away = on; update() }

    func update() {
        if away, needed {
            if task == .invalid { task = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.release() } } }
            guard Appearance.shared.dlBackground, player == nil else { return }
            // one second of silence as a WAV file
            let n: UInt32 = 16_000
            var d = Data("RIFF".utf8)
            func p32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            func p16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            p32(36 + n); d.append(contentsOf: "WAVEfmt ".utf8); p32(16); p16(1); p16(1); p32(8000); p32(16_000); p16(2); p16(16)
            d.append(contentsOf: "data".utf8); p32(n); d.append(Data(count: Int(n)))
            try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)       // music of other apps goes on
            try? AVAudioSession.sharedInstance().setActive(true)
            player = try? AVAudioPlayer(data: d)
            player?.numberOfLoops = -1
            player?.volume = 0
            player?.play()
        } else {
            if player != nil {
                player?.stop(); player = nil
                try? AVAudioSession.sharedInstance().setCategory(.playback)
            }
            release()
        }
    }
    private func release() { if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid } }
}
