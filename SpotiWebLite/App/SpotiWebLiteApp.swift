import SwiftUI
import AVFoundation

@main
struct SpotiWebLiteApp: App {
    init() {
        SettingsBackup.restoreIfNeeded()      // fresh install: last settings come back before anything reads them
        // covers & thumbnails come from the cache instead of the network (faster, less battery)
        URLCache.shared = URLCache(memoryCapacity: 48 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        // low memory: give back caches instead of being closed by iOS (disk cache stays)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            let mem = URLCache.shared.memoryCapacity
            URLCache.shared.memoryCapacity = 0
            URLCache.shared.memoryCapacity = mem
            MainActor.assumeIsolated { Artwork.clearCache() }
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        WebPlayer.shared.onState = { s in
            if s?.playing == true { LocalPlayer.shared.yield() }      // Spotify plays again → own file stops
            NowPlayingBridge.shared.update(Playback.state)
        }
    }

    var body: some Scene {
        WindowGroup {
            AppGate()       // login screen on first start, straight into the app when a login exists
        }
    }
}
