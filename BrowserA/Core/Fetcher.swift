import Foundation

/// One file, fetched over several connections at once. A connection that is done takes over half of the
/// largest rest, so the last part never drags on. Runs entirely off the main thread.
final class Fetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Part: Codable { var pos: Int64; var end: Int64 }        // end exclusive, -1 = unknown size
    enum Result { case done, failed(String) }

    private let lock = NSLock()
    private let request: URLRequest, file: URL, want: Int
    private var parts: [Part]
    private var total: Int64
    private var tag: String?
    private var ranges = true
    private var fd: Int32 = -1
    private var jobs: [ObjectIdentifier: (part: Int, session: URLSession)] = [:]
    private var tries: [Int: Int] = [:]
    private var over = false
    private let finish: @Sendable (Result) -> Void
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInitiated; return q }()

    init(_ r: URLRequest, file: URL, total: Int64, parts: [Part], tag: String?, connections: Int, finish: @escaping @Sendable (Result) -> Void) {
        request = r; self.file = file; self.total = total; self.parts = parts; self.tag = tag; want = max(1, min(16, connections)); self.finish = finish
    }

    var state: (parts: [Part], total: Int64, tag: String?, ranges: Bool, done: Int64, running: Int) {
        lock.lock(); defer { lock.unlock() }
        let left = parts.reduce(Int64(0)) { $0 + ($1.end < 0 ? 0 : max(0, $1.end - $1.pos)) }
        return (parts, total, tag, ranges, total > 0 ? total - left : parts.first?.pos ?? 0, jobs.count)
    }

    func start() {
        queue.addOperation { [self] in
            fd = open(file.path, O_RDWR | O_CREAT, 0o644)
            guard fd >= 0 else { end(.failed("No space")); return }
            lock.lock()
            if parts.isEmpty { parts = [Part(pos: 0, end: total > 0 ? total : -1)] }
            lock.unlock()
            fill()
        }
    }

    func stop() { queue.addOperation { [self] in over = true; close() } }

    private func close() {
        lock.lock(); let j = jobs; jobs = [:]; lock.unlock()
        for v in j.values { v.session.invalidateAndCancel() }
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }
    private func end(_ r: Result) { guard !over else { return }; over = true; close(); finish(r) }

    /// Keeps as many connections busy as wanted.
    private func fill() {
        guard !over else { return }
        lock.lock()
        let busy = Set(jobs.values.map(\.part))
        var open = parts.indices.filter { !busy.contains($0) && (parts[$0].end < 0 || parts[$0].pos < parts[$0].end) }
        while total > 0, ranges, tag != nil || jobs.count > 0 || parts.count > 1, busy.count + open.count < want {
            // split the biggest rest in two
            guard let i = parts.indices.max(by: { parts[$0].end - parts[$0].pos < parts[$1].end - parts[$1].pos }) else { break }
            let left = parts[i].end - parts[i].pos
            guard left > 1_500_000 else { break }
            let mid = parts[i].pos + left / 2
            parts.append(Part(pos: mid, end: parts[i].end))
            parts[i].end = mid
            open.append(parts.count - 1)
        }
        let free = max(0, want - jobs.count)
        lock.unlock()
        if open.isEmpty, busy.isEmpty { end(.done); return }
        for i in open.prefix(ranges ? free : (busy.isEmpty ? 1 : 0)) { connect(i) }
    }

    private func connect(_ i: Int) {
        var r = request
        let p = parts[i]
        r.setValue("bytes=\(p.pos)-" + (p.end > 0 ? "\(p.end - 1)" : ""), forHTTPHeaderField: "Range")
        r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let tag, p.pos > 0 || parts.count > 1 { r.setValue(tag, forHTTPHeaderField: "If-Range") }
        // a session of its own = a connection of its own, also with HTTP/2 and 3 where everything would share one
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = 25
        c.timeoutIntervalForResource = 7 * 86_400
        c.networkServiceType = .responsiveData
        c.waitsForConnectivity = false
        let s = URLSession(configuration: c, delegate: self, delegateQueue: queue)
        lock.lock(); jobs[ObjectIdentifier(s)] = (i, s); lock.unlock()
        s.dataTask(with: r).resume()
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler done: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !over, let job = jobs[ObjectIdentifier(s)], let h = r as? HTTPURLResponse else { done(.cancel); return }
        let i = job.part
        switch h.statusCode {
        case 206:
            lock.lock()
            if total <= 0, let t = h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap({ Int64($0) }) { total = t; if parts[i].end < 0 { parts[i].end = t } }
            if tag == nil { tag = Self.mark(h) }
            lock.unlock()
            done(.allow)
            queue.addOperation { [self] in fill() }           // the server can do parts → more connections
        case 200:
            // no parts possible, or the file changed: from the beginning, one connection
            lock.lock()
            let other = jobs.filter { $0.key != ObjectIdentifier(s) }
            jobs = jobs.filter { $0.key == ObjectIdentifier(s) }
            jobs[ObjectIdentifier(s)] = (0, s)
            ranges = false
            total = h.expectedContentLength > 0 ? h.expectedContentLength : -1
            parts = [Part(pos: 0, end: total)]
            tag = Self.mark(h)
            lock.unlock()
            for o in other.values { o.session.invalidateAndCancel() }
            ftruncate(fd, 0)
            done(.allow)
        case 416 where parts[i].end < 0: done(.cancel); end(.done)       // nothing left to fetch
        default:
            done(.cancel)
            if [408, 425, 429, 500, 502, 503, 504].contains(h.statusCode) { retry(s, "HTTP \(h.statusCode)", slower: h.statusCode == 429 || h.statusCode == 503) } else { end(.failed("HTTP \(h.statusCode)")) }
        }
    }
    private static func mark(_ h: HTTPURLResponse) -> String? {
        if let e = h.value(forHTTPHeaderField: "ETag"), !e.hasPrefix("W/") { return e }
        return h.value(forHTTPHeaderField: "Last-Modified")
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        guard !over, let i = jobs[ObjectIdentifier(s)]?.part else { return }
        lock.lock(); var pos = parts[i].pos; let stop = parts[i].end; lock.unlock()
        var bad = false
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            var o = 0
            let n = stop > 0 ? min(b.count, Int(max(0, stop - pos))) : b.count      // the end may have moved closer meanwhile
            while o < n {
                let w = pwrite(fd, b.baseAddress! + o, n - o, off_t(pos))
                if w <= 0 { bad = true; break }
                o += w; pos += Int64(w)
            }
        }
        lock.lock(); parts[i].pos = pos; lock.unlock()
        tries[i] = 0
        if bad { end(.failed(String(cString: strerror(errno)))); return }
        if stop > 0, pos >= stop { drop(s); fill() }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        guard !over, let i = jobs[ObjectIdentifier(s)]?.part else { return }
        if let e { retry(s, e.localizedDescription, slower: false); return }
        drop(s)
        lock.lock(); let p = parts[i]; lock.unlock()
        if p.end < 0 { end(.done) } else if p.pos < p.end { retry(nil, "Connection closed", slower: false, part: i) } else { fill() }
    }

    private func drop(_ s: URLSession) { lock.lock(); jobs[ObjectIdentifier(s)] = nil; lock.unlock(); s.invalidateAndCancel() }

    private func retry(_ s: URLSession?, _ why: String, slower: Bool, part: Int? = nil) {
        guard let i = part ?? s.flatMap({ jobs[ObjectIdentifier($0)]?.part }) else { return }
        if let s { drop(s) }
        let n = (tries[i] ?? 0) + 1
        tries[i] = n
        guard n <= 6 else { end(.failed(why)); return }
        // others are still running: this part simply waits its turn
        DispatchQueue.global().asyncAfter(deadline: .now() + (slower ? 3 : 0.4) * Double(n)) { [weak self] in self?.queue.addOperation { self?.fill() } }
    }
}
