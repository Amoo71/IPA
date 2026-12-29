import Foundation
import os

/// Notes for the interface test; silent for everyone else.
enum Note {
    static let on = ProcessInfo.processInfo.environment["BA_LOG"] == "1"
    static let fresh = ProcessInfo.processInfo.environment["BA_FRESH"] == "1"
    /// Parts of the interface switched off, to find out which one causes a problem.
    private static let off = ProcessInfo.processInfo.environment["BA_X"] ?? ""
    static func x(_ c: Character) -> Bool { off.contains(c) }
    private static let log = Logger(subsystem: "app.browsera", category: "test")
    static func add(_ s: @autoclosure () -> String) { if on { let t = s(); log.notice("BA: \(t, privacy: .public)") } }
}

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
