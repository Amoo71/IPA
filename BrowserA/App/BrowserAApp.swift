import AVFoundation
import SwiftUI
import UIKit

@main
struct BrowserAApp: App {
    init() {
        SettingsBackup.restoreIfNeeded()      // fresh install: last settings come back before anything reads them
        URLCache.shared = URLCache(memoryCapacity: 24 * 1024 * 1024, diskCapacity: 200 * 1024 * 1024)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Browser.shared.memoryWarning() }
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)       // video sound also with the silent switch on; other music only stops when something plays
        Browser.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .onOpenURL { Self.open($0) }
        }
    }

    /// Links, magnet links and files from other apps.
    static func open(_ u: URL) {
        if ["http", "https", "browsera"].contains(u.scheme?.lowercased() ?? "") { Panels.shared.sheet = nil }
        switch u.scheme?.lowercased() {
        case "magnet": Torrents.shared.add(u.absoluteString)
        case "http", "https": Browser.shared.newTab(u)
        case "file":
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            if u.pathExtension.lowercased() == "torrent" {
                let t = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".torrent")
                try? FileManager.default.copyItem(at: u, to: t)
                Torrents.shared.add(t.path)
            } else {
                try? FileManager.default.copyItem(at: u, to: FileStore.place(u.lastPathComponent))
                FileStore.shared.changed()
                Panels.shared.sheet = .downloads
            }
        case "browsera":
            // browsera://open?url=https://…
            if let v = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value, let t = URL(string: v), t.scheme?.hasPrefix("http") == true { Browser.shared.newTab(t) }
        default: break
        }
    }
}
