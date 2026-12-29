import Foundation

/// Protection against taps and events that arrive faster than they can be handled. Nothing visible:
/// the interface reacts at once, but only one request goes out, and with several quick wishes the last one wins.
@MainActor
enum Once {
    private static var last: [String: Date] = [:]

    /// True at most once per `seconds` for the same key; everything in between is dropped, not queued.
    static func allow(_ key: String, every seconds: Double) -> Bool {
        let now = Date()
        if let l = last[key], now.timeIntervalSince(l) < seconds, now >= l { return false }
        last[key] = now
        return true
    }
}

/// Runs the same job only once at a time: whoever asks meanwhile gets the result of the running one.
@MainActor
final class SingleFlight<Value> {
    private var running: [String: Task<Value, Error>] = [:]

    func run(_ key: String, _ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        if let t = running[key] { return try await t.value }
        let t = Task { @MainActor in try await work() }
        running[key] = t
        defer { running[key] = nil }
        return try await t.value
    }
}

/// Short on-device list of when and why Spotify's page was loaded again (Settings → Data).
@MainActor
enum LoadLog {
    static var lines: [String] { UserDefaults.standard.stringArray(forKey: "web.log") ?? [] }

    static func add(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "dd.MM. HH:mm:ss"
        UserDefaults.standard.set(Array(([f.string(from: Date()) + "  " + text] + lines).prefix(25)), forKey: "web.log")
    }
}
