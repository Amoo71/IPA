import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// All settings in one file: every look/bar/glass/list/player option, wallpaper repos,
/// the library's client ID and remembered login name.
/// - saved automatically (Documents + Keychain) whenever the app goes to the background
/// - restored by itself on a fresh install (before anything reads the settings)
/// - exported / imported as a .json file
enum SettingsBackup {
    private static let prefix = "ap."
    private static let extraKeys = ["wp.repos", "wp.removedDefaults", "sp.clientID", "login.user", "web.lastPath", "lib.pinned"]
    private static var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".spotiweblite-settings.json")
    }

    // MARK: Snapshot

    static func snapshot() -> Data? {
        let d = UserDefaults.standard
        var values: [String: Any] = [:]
        for (k, v) in d.dictionaryRepresentation() where k.hasPrefix(prefix) || extraKeys.contains(k) {
            if let data = v as? Data { values[k] = ["__data": data.base64EncodedString()] }
            else if JSONSerialization.isValidJSONObject([v]) { values[k] = v }
        }
        let doc: [String: Any] = [
            "app": "SpotiWebLite",
            "format": 1,
            "build": Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0,
            "saved": ISO8601DateFormatter().string(from: Date()),
            "settings": values,
        ]
        return try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys])
    }

    /// Writes the values of a settings file (only known keys).
    @discardableResult
    static func write(_ data: Data) throws -> Int {
        guard let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              doc["app"] as? String == "SpotiWebLite",
              let values = doc["settings"] as? [String: Any] else {
            throw Failure(text: L("That's not a SpotiWebLite settings file.", "Das ist keine SpotiWebLite-Einstellungsdatei."))
        }
        let d = UserDefaults.standard
        var n = 0
        for (k, v) in values where k.hasPrefix(prefix) || extraKeys.contains(k) {
            if let wrapped = v as? [String: Any], let b64 = wrapped["__data"] as? String, let raw = Data(base64Encoded: b64) {
                d.set(raw, forKey: k)
            } else {
                d.set(v, forKey: k)
            }
            n += 1
        }
        if let id = values["sp.clientID"] as? String, !id.isEmpty { Keychain.set(id, for: "sp.clientID") }
        return n
    }

    struct Failure: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    // MARK: Automatic backup (carried over even through a fresh install)

    static func autoSave() {
        guard let data = snapshot() else { return }
        try? data.write(to: file, options: .atomic)
        Keychain.set(data.base64EncodedString(), for: "settings")
    }

    /// Fresh install (no settings yet) → take the last backup. Must run before the settings are read.
    static func restoreIfNeeded() {
        let d = UserDefaults.standard
        guard !d.dictionaryRepresentation().keys.contains(where: { $0.hasPrefix(prefix) }) else { return }
        let data = (try? Data(contentsOf: file)) ?? Keychain.get("settings").flatMap { Data(base64Encoded: $0) }
        if let data { _ = try? write(data) }
    }

    // MARK: Import into the running app

    @MainActor
    static func importAndApply(_ data: Data) throws -> Int {
        let n = try write(data)
        Appearance.shared.reloadFromStore()
        WallpaperStore.shared.reloadRepos()
        SpotifyAccount.shared.reloadClientID()
        WebPlayer.shared.applyLook()
        AutoTheme.apply()
        autoSave()
        return n
    }
}

/// The exported file.
struct SettingsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
