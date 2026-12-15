import Foundation
import WidgetKit

/// A computer that can be woken up.
struct Device: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name: String
    var mac: String               // stored normalized: "AA:BB:CC:DD:EE:FF"
    var address: String           // IP / hostname; empty = LAN broadcast
    var port: Int = 9
    var icon: String = "desktopcomputer"
    var tint: Int = 0             // index into Palette

    var macBytes: [UInt8]? { Device.parseMAC(mac) }

    /// The whole device in one string – widgets, controls and shortcuts keep it as their
    /// identifier, so they work even when the shared app group isn't available.
    var token: String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return "d1." + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Token (or plain id from older builds) → device; the stored version wins when it exists.
    static func resolve(_ id: String) -> Device? {
        let stored = DeviceStore.shared.load()
        guard id.hasPrefix("d1.") else { return stored.first { $0.id == id } }
        var b = String(id.dropFirst(3)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let data = Data(base64Encoded: b), let d = try? JSONDecoder().decode(Device.self, from: data) else { return nil }
        return stored.first { $0.id == d.id } ?? d
    }

    static func parseMAC(_ s: String) -> [UInt8]? {
        let hex = s.uppercased().filter { $0.isHexDigit }
        guard hex.count == 12 else { return nil }
        var out: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            out.append(b)
            i = j
        }
        return out
    }

    static func format(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined(separator: ":") }

    static let icons = ["desktopcomputer", "laptopcomputer", "pc", "server.rack", "macmini", "display", "tv", "gamecontroller", "externaldrive.connected.to.line.below", "cpu"]
}

/// Accent colours for devices (shared by app and widgets).
enum Palette {
    static let hex = ["#6E8BFF", "#38D39F", "#FF8A5B", "#C77DFF", "#FF5C8A", "#4CC9F0", "#FFD166", "#A0A0B0"]
}

/// Devices live in the app group, so widgets, controls and shortcuts see the same list.
final class DeviceStore {
    static let shared = DeviceStore()
    static let group = "group.com.amoo71.wakelan"

    private let defaults: UserDefaults
    private let key = "devices.v1"
    private let wakeKey = "lastWake.v1"

    private init() {
        // SideStore/AltStore rename the app group (team ID appended) and list the real name here
        let real = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first
        defaults = UserDefaults(suiteName: real ?? Self.group) ?? .standard
    }

    func load() -> [Device] {
        guard let d = defaults.data(forKey: key), let list = try? JSONDecoder().decode([Device].self, from: d) else { return [] }
        return list
    }

    func save(_ list: [Device]) {
        if let d = try? JSONEncoder().encode(list) { defaults.set(d, forKey: key) }
        reloadSurfaces()
    }

    func device(_ id: String) -> Device? { load().first { $0.id == id } }

    func lastWake(_ id: String) -> Date? {
        (defaults.dictionary(forKey: wakeKey) as? [String: Double])?[id].map { Date(timeIntervalSince1970: $0) }
    }

    /// Outcome of the last wake (shown in widgets): nil error = sent.
    func lastError(_ id: String) -> String? {
        guard let r = defaults.dictionary(forKey: "lastError.v1") as? [String: String] else { return nil }
        return r[id]
    }

    func markResult(_ id: String, error: String?) {
        var r = (defaults.dictionary(forKey: "lastError.v1") as? [String: String]) ?? [:]
        r[id] = error
        defaults.set(r, forKey: "lastError.v1")
        if error == nil { markWoken(id) } else { WidgetCenter.shared.reloadAllTimelines() }
    }

    func markWoken(_ id: String) {
        var d = (defaults.dictionary(forKey: wakeKey) as? [String: Double]) ?? [:]
        d[id] = Date().timeIntervalSince1970
        defaults.set(d, forKey: wakeKey)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func reloadSurfaces() {
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenterReload.reload() }
    }
}

@available(iOS 18.0, *)
enum ControlCenterReload {
    static func reload() { ControlCenter.shared.reloadAllControls() }
}
