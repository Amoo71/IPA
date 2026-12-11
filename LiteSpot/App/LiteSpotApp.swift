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
                if auth.isLoggedIn {
                    RootView()
                } else {
                    LoginView()
                }
            }
            .environment(auth)
            .environment(api)
            .environment(player)
            .tint(Color.brand)
            .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.scenePhase) private var phase
    @State private var showPlayer = false
    @State private var showSettings = false

    var body: some View {
        TabView {
            NavigationStack { HomeView().withRoutes() }
                .tabItem { Label("Start", systemImage: "house.fill") }
            NavigationStack { SearchView().withRoutes() }
                .tabItem { Label("Suche", systemImage: "magnifyingglass") }
            NavigationStack { LibraryView().withRoutes() }
                .tabItem { Label("Bibliothek", systemImage: "square.stack.fill") }
        }
        .minimizingTabBar()
        .modifier(MiniPlayerHost(showPlayer: $showPlayer))
        .sheet(isPresented: $showSettings) { SettingsView() }
        .environment(\.openSettings, { showSettings = true })
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .sheet(isPresented: Binding(
            get: { player.showDevices && !showPlayer },
            set: { player.showDevices = $0 }
        )) { DevicesSheet() }
        .alert("Hinweis", isPresented: Binding(
            get: { player.lastError != nil },
            set: { if !$0 { player.lastError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.lastError ?? "")
        }
        // Battery: poll only while the app is visible.
        .onChange(of: phase, initial: true) { _, newPhase in
            if newPhase == .active {
                player.engine.ensureRunning()
                player.startPolling()
            } else {
                player.stopPolling()
            }
        }
        // Engine events (play/pause/track change) drive UI + lock screen updates, also in background.
        .onChange(of: player.engine.eventTick) { _, _ in
            let kind = player.engine.lastEventKind
            Task { await player.engineEvent(kind: kind) }
        }
    }
}

private struct OpenSettingsKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openSettings: () -> Void {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }
}
