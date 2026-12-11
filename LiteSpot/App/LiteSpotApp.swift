import SwiftUI

@main
struct LiteSpotApp: App {
    @State private var auth: AuthManager
    @State private var api: SpotifyAPI
    @State private var player: PlayerStore

    init() {
        let auth = AuthManager()
        let api = SpotifyAPI(auth: auth)
        _auth = State(initialValue: auth)
        _api = State(initialValue: api)
        _player = State(initialValue: PlayerStore(api: api))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if !auth.isLoggedIn {
                    LoginView()
                } else if !auth.hasWebClient && !auth.webSetupSkipped {
                    WebSetupView()
                } else {
                    RootView()
                }
            }
            .environment(auth)
            .environment(api)
            .environment(player)
            .preferredColorScheme(.dark)
        }
    }
}
