import SwiftUI
import AVFoundation

@main
struct SpotiWebLiteApp: App {
    init() {
        SettingsBackup.restoreIfNeeded()      // fresh install: last settings come back before anything reads them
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
