import SwiftUI

@main
struct LiteSpotApp: App {
    @State private var auth = AuthManager()
    @State private var player: PlayerStore
    @State private var importer: PlaylistImporter

    init() {
        let auth = AuthManager()
        let api = SpotifyAPI(auth: auth)
        _auth = State(initialValue: auth)
        _player = State(initialValue: PlayerStore(api: api))
        _importer = State(initialValue: PlaylistImporter(api: api))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(player)
                .environment(importer)
                .preferredColorScheme(.dark)
        }
    }
}
