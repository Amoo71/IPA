import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home, search, library
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Start"
        case .search: return "Suche"
        case .library: return "Bibliothek"
        }
    }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "square.stack.fill"
        }
    }
}

/// App shell: one shared theme background, three navigation stacks kept alive,
/// and a Liquid Glass navigation chrome chosen in settings. The bar tucks itself into a
/// small glass handle while scrolling down and morphs back out on tap, pull or scroll up.
struct RootView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(AuthManager.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var showWebSetup = false

    @State private var tab: AppTab = .home
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var showPlayer = false
    @State private var showSettings = false
    @State private var drawerOpen = false
    @Namespace private var selection
    @Namespace private var glassNS

    private var look: Appearance { Appearance.shared }
    private var chrome: ChromeState { ChromeState.shared }
    private var collapsed: Bool { look.autoHideBar && chrome.collapsed }
    private var hasMini: Bool { player.track != nil }

    private var bottomReserve: CGFloat {
        let mini: CGFloat = hasMini ? 66 : 0
        switch look.nav {
        case .floating: return mini + (look.showLabels ? 76 : 68)
        case .fixed: return mini + (look.showLabels ? 54 : 46)
        case .sideLeft, .sideRight, .gestures: return mini + (hasMini ? 4 : 0)
        }
    }

    var body: some View {
        ZStack {
            ThemeBackground(paused: showPlayer)

            stacks
                .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bottomReserve) }
                .safeAreaInset(edge: .leading, spacing: 0) { Color.clear.frame(width: look.nav == .sideLeft && !collapsed ? 70 : 0) }
                .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: look.nav == .sideRight && !collapsed ? 70 : 0) }

            bottomChrome
            sideChrome
            if look.nav == .gestures { gestureChrome }
            statusOverlay
            if player.showKeyRefusal { keyRefusalCard }
        }
        .tint(Color.brand)
        .sensoryFeedback(.selection, trigger: tab)
        .animation(ChromeState.spring, value: hasMini)
        .animation(ChromeState.spring, value: look.nav)
        .environment(\.openSettings, { showSettings = true })
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showWebSetup) { WebSetupView(asSheet: true) }
        .animation(ChromeState.spring, value: player.showKeyRefusal)
        .onChange(of: phase, initial: true) { _, p in
            if p == .active { Task { await player.bootstrap() } } else { player.appWillResignActive() }
        }
    }

    // MARK: Content

    private var stacks: some View {
        ZStack {
            ForEach(AppTab.allCases) { t in
                NavigationStack(path: binding(for: t)) {
                    root(for: t).withRoutes()
                }
                .opacity(tab == t ? 1 : 0)
                .allowsHitTesting(tab == t)
                .accessibilityHidden(tab != t)
            }
        }
    }

    @ViewBuilder
    private func root(for t: AppTab) -> some View {
        switch t {
        case .home: HomeView()
        case .search: SearchView()
        case .library: LibraryView()
        }
    }

    private func binding(for t: AppTab) -> Binding<NavigationPath> {
        Binding(get: { paths[t] ?? NavigationPath() }, set: { paths[t] = $0 })
    }

    private func select(_ t: AppTab) {
        withAnimation(ChromeState.spring) {
            if tab == t {
                paths[t] = NavigationPath() // tap again: back to the top level
            } else {
                tab = t
            }
            drawerOpen = false
        }
        chrome.set(false)
    }

    // MARK: Tab buttons

    private func tabButton(_ t: AppTab, vertical: Bool = true) -> some View {
        Button { select(t) } label: {
            VStack(spacing: 2) {
                Image(systemName: t.icon)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolEffect(.bounce, value: tab == t)
                if look.showLabels && vertical { Text(t.title).font(.caption2.weight(.semibold)) }
            }
            .foregroundStyle(tab == t ? Color.brand : Color.primary.opacity(0.8))
            .frame(maxWidth: vertical ? .infinity : nil)
            .frame(width: vertical ? nil : 48, height: vertical ? (look.showLabels ? 52 : 44) : 48)
            .background {
                if tab == t {
                    Capsule()
                        .fill(Color.brand.opacity(0.2))
                        .matchedGeometryEffect(id: "sel", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle())
    }

    // MARK: Bottom: mini player + floating/fixed bar (or its handle)

    private var bottomChrome: some View {
        VStack(spacing: 8) {
            Spacer()
            if hasMini {
                MiniPlayer { showPlayer = true }
                    .padding(.horizontal, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            GlassContainer(spacing: 24) {
                switch look.nav {
                case .floating:
                    if collapsed { bottomHandle } else { floatingBar }
                case .fixed:
                    if collapsed { bottomHandle } else { fixedBar }
                default:
                    EmptyView()
                }
            }
        }
        .ignoresSafeArea(.keyboard)
    }

    private var floatingBar: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tabButton($0) }
        }
        .padding(6)
        .glass(Capsule(), id: "navbar", in: glassNS)
        .padding(.horizontal, 28)
        .padding(.bottom, 2)
        .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
    }

    private var fixedBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tabButton($0) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .background(alignment: .top) {
            Color.clear
                .glass(Rectangle(), id: "navbar", in: glassNS)
                .ignoresSafeArea(edges: .bottom)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// What stays visible when the bar is tucked away: a small glass rim to pull it back out.
    private var bottomHandle: some View {
        Button { chrome.set(false) } label: {
            Capsule()
                .fill(Color.primary.opacity(0.45))
                .frame(width: 36, height: 5)
                .frame(width: 92, height: 26)
                .contentShape(Capsule())
        }
        .buttonStyle(BubbleButtonStyle())
        .glass(Capsule(), interactive: true, id: "navbar", in: glassNS)
        .highPriorityGesture(DragGesture(minimumDistance: 4).onEnded { v in
            if v.translation.height < -6 { chrome.set(false) }
        })
        .padding(.bottom, 4)
        .transition(.scale(scale: 0.4, anchor: .bottom).combined(with: .opacity))
    }

    // MARK: Side rail (or its edge handle)

    @ViewBuilder
    private var sideChrome: some View {
        if look.nav == .sideLeft || look.nav == .sideRight {
            let left = look.nav == .sideLeft
            HStack {
                if !left { Spacer() }
                GlassContainer(spacing: 24) {
                    if collapsed {
                        Button { chrome.set(false) } label: {
                            Image(systemName: left ? "chevron.compact.right" : "chevron.compact.left")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 78)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(BubbleButtonStyle())
                        .glass(Capsule(), interactive: true, id: "rail", in: glassNS)
                        .highPriorityGesture(DragGesture(minimumDistance: 4).onEnded { v in
                            if (left && v.translation.width > 6) || (!left && v.translation.width < -6) { chrome.set(false) }
                        })
                        .padding(.horizontal, 2)
                        .transition(.scale(scale: 0.4, anchor: left ? .leading : .trailing).combined(with: .opacity))
                    } else {
                        VStack(spacing: 6) {
                            ForEach(AppTab.allCases) { tabButton($0, vertical: false) }
                            Divider().frame(width: 28).padding(.vertical, 4)
                            Button { showSettings = true } label: {
                                Image(systemName: "gearshape").font(.system(size: 17, weight: .semibold)).frame(width: 48, height: 48)
                            }
                            .buttonStyle(BubbleButtonStyle())
                        }
                        .padding(6)
                        .glass(Capsule(), id: "rail", in: glassNS)
                        .padding(.horizontal, 8)
                        .transition(.scale(scale: 0.6, anchor: left ? .leading : .trailing).combined(with: .opacity))
                    }
                }
                if left { Spacer() }
            }
            .padding(.bottom, hasMini ? 70 : 0)
        }
    }

    // MARK: Gesture mode: a glass rim on the right edge morphs into the menu

    private var gestureChrome: some View {
        ZStack(alignment: .trailing) {
            if drawerOpen {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(ChromeState.spring) { drawerOpen = false } }
                    .transition(.opacity)
            }
            HStack {
                Spacer()
                GlassContainer(spacing: 30) {
                    if drawerOpen {
                        drawer
                    } else {
                        Capsule()
                            .fill(.clear)
                            .frame(width: 14, height: 88)
                            .glass(Capsule(), interactive: true, id: "drawer", in: glassNS)
                            .padding(.trailing, 3)
                            .frame(width: 34, height: 300, alignment: .trailing)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(ChromeState.spring) { drawerOpen = true } }
                            .gesture(DragGesture(minimumDistance: 8).onEnded { v in
                                if v.translation.width < -24 { withAnimation(ChromeState.spring) { drawerOpen = true } }
                            })
                            .transition(.scale(scale: 0.5, anchor: .trailing).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LiteSpot").font(.title2.weight(.heavy)).padding(.bottom, 8)
            ForEach(AppTab.allCases) { t in
                Button { select(t) } label: {
                    Label(t.title, systemImage: t.icon)
                        .font(.headline)
                        .foregroundStyle(tab == t ? Color.brand : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 14)
                        .background { if tab == t { Capsule().fill(Color.brand.opacity(0.2)) } }
                }
                .buttonStyle(BubbleButtonStyle())
            }
            Divider().padding(.vertical, 6)
            Button { drawerOpen = false; showSettings = true } label: {
                Label("Einstellungen", systemImage: "gearshape").font(.headline).padding(.horizontal, 14).padding(.vertical, 10)
            }
            .buttonStyle(BubbleButtonStyle())
            if player.track != nil {
                Button { drawerOpen = false; showPlayer = true } label: {
                    Label("Jetzt läuft", systemImage: "waveform").font(.headline).padding(.horizontal, 14).padding(.vertical, 10)
                }
                .buttonStyle(BubbleButtonStyle())
            }
            Spacer()
        }
        .padding(20)
        .padding(.top, 40)
        .frame(width: 250)
        .frame(maxHeight: .infinity)
        .glass(RoundedRectangle(cornerRadius: 34, style: .continuous), id: "drawer", in: glassNS)
        .padding(.vertical, 8)
        .padding(.trailing, 8)
        .gesture(DragGesture(minimumDistance: 10).onEnded { v in
            if v.translation.width > 40 { withAnimation(ChromeState.spring) { drawerOpen = false } }
        })
        .transition(.scale(scale: 0.3, anchor: .trailing).combined(with: .opacity))
    }

    // MARK: Spotify refused the decryption keys → offer the Spotify app as player

    private var keyRefusalCard: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture { player.showKeyRefusal = false }
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(.yellow)
                Text("Spotify blockiert die direkte Wiedergabe")
                    .font(.title3.weight(.bold))
                Text("Spotify gibt für deinen Account keine Entschlüsselungs-Schlüssel an die eingebaute Engine heraus. Das ist ein bekanntes Problem, das vor allem neuere Accounts trifft – die App selbst kann daran nichts ändern.\n\nLiteSpot kann stattdessen die offizielle Spotify-App im Hintergrund als Abspieler nutzen. Du bleibst in LiteSpot und steuerst alles von hier.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    if auth.hasWebClient {
                        player.switchToRemoteAndRetry()
                    } else {
                        player.showKeyRefusal = false
                        showWebSetup = true
                    }
                } label: {
                    Text(auth.hasWebClient ? "Über Spotify-App abspielen" : "Erst eigene Client ID verbinden")
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(.black)
                        .background(Color.brand, in: Capsule())
                }
                .buttonStyle(BubbleButtonStyle())
                Button("Später") { player.showKeyRefusal = false }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.secondary)
                    .buttonStyle(BubbleButtonStyle())
            }
            .padding(22)
            .glass(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .padding(20)
            .transition(.scale(scale: 0.85).combined(with: .opacity))
        }
    }

    // MARK: Connection status + toasts

    private var statusOverlay: some View {
        VStack {
            if let toast = player.toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glass(Capsule())
                    .padding(.horizontal)
                    .transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
            } else if case .error(let msg) = player.engine.status {
                Button { Task { await player.bootstrap() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                        Text(msg).lineLimit(2).font(.caption)
                        Text("Erneut").font(.caption.weight(.bold)).foregroundStyle(Color.brand)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glass(Capsule())
                }
                .buttonStyle(BubbleButtonStyle())
                .padding(.horizontal)
            }
            Spacer()
        }
        .padding(.top, 4)
        .animation(ChromeState.spring, value: player.toast)
    }
}

// MARK: - Environment: open settings from anywhere

private struct OpenSettingsKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openSettings: () -> Void {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }
}
