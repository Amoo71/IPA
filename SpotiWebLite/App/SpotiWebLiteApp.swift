import SwiftUI
import AVFoundation

@main
struct SpotiWebLiteApp: App {
    init() {
        SettingsBackup.restoreIfNeeded()      // fresh install: last settings come back before anything reads them
        // covers & thumbnails come from the cache instead of the network (faster, less battery)
        URLCache.shared = URLCache(memoryCapacity: 48 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        WebPlayer.shared.onState = { NowPlayingBridge.shared.update($0) }
    }

    var body: some Scene {
        WindowGroup {
            AppGate()       // login screen on first start, straight into the app when a login exists
        }
    }
}
