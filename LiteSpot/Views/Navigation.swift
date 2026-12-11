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
/// and a navigation chrome chosen in settings (floating / fixed / side / gestures).
struct RootView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.scenePhase) private var phase

    @State private var tab: AppTab = .home
    @State private var paths: [AppTab: NavigationPath] = [:]
    @State private var showPlayer = false
    @State private var showSettings = false
    @State private var drawerOpen = false
    @Namespace private var selection

    private var look: Appearance { Appearance.shared }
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
                .safeAreaInset(edge: .leading, spacing: 0) { Color.clear.frame(width: look.nav == .sideLeft ? 70 : 0) }
                .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: look.nav == .sideRight ? 70 : 0) }

            bottomChrome
            sideChrome
            if look.nav == .gestures { gestureChrome }
            statusOverlay
        }
        .tint(Color.brand)
        .sensoryFeedback(.selection, trigger: tab)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: hasMini)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: look.nav)
        .environment(\.openSettings, { showSettings = true })
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onChange(of: phase, initial: true) { _, p in
            if p == .active { Task { await player.bootstrap() } }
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
        if tab == t {
            paths[t] = NavigationPath() // tap again: back to the top level
        } else {
            tab = t
        }
        drawerOpen = false
    }

    // MARK: Bottom: mini player + floating/fixed bar

    private var bottomChrome: some View {
        VStack(spacing: 8) {
            Spacer()
            if hasMini {
                MiniPlayer { showPlayer = true }
                    .padding(.horizontal, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            switch look.nav {
            case .floating: floatingBar
            case .fixed: fixedBar
            default: EmptyView()
            }
        }
        .ignoresSafeArea(.keyboard)
    }

    private func tabButton(_ t: AppTab, vertical: Bool = true) -> some View {
        Button { select(t) } label: {
            VStack(spacing: 2) {
                Image(systemName: t.icon).font(.system(size: 19, weight: .semibold))
                if look.showLabels && vertical { Text(t.title).font(.caption2.weight(.semibold)) }
            }
            .foregroundStyle(tab == t ? Color.brand : Color.primary.opacity(0.8))
            .frame(maxWidth: vertical ? .infinity : nil)
            .frame(width: vertical ? nil : 48, height: vertical ? (look.showLabels ? 52 : 44) : 48)
            .background {
                if tab == t {
                    Capsule().fill(.white.opacity(0.12)).matchedGeometryEffect(id: "sel", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var floatingBar: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tabButton($0) }
        }
        .padding(6)
        .glass(Capsule())
        .padding(.horizontal, 28)
        .padding(.bottom, 2)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: tab)
    }

    private var fixedBar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tabButton($0) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .background(alignment: .top) {
            Color.clear
                .glass(Rectangle())
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(.spring(duration: 0.35, bounce: 0.25), value: tab)
    }

    // MARK: Side rail

    @ViewBuilder
    private var sideChrome: some View {
        if look.nav == .sideLeft || look.nav == .sideRight {
            HStack {
                if look.nav == .sideRight { Spacer() }
                VStack(spacing: 6) {
                    ForEach(AppTab.allCases) { tabButton($0, vertical: false) }
                    Divider().frame(width: 28).padding(.vertical, 4)
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").font(.system(size: 17, weight: .semibold)).frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                }
                .padding(6)
                .glass(Capsule())
                .padding(.horizontal, 8)
                .animation(.spring(duration: 0.35, bounce: 0.25), value: tab)
                if look.nav == .sideLeft { Spacer() }
            }
            .padding(.bottom, hasMini ? 70 : 0)
            .transition(.opacity)
        }
    }

    // MARK: Gesture mode: swipe in from the right edge

    private var gestureChrome: some View {
        ZStack(alignment: .trailing) {
            // edge catcher + subtle handle
            HStack {
                Spacer()
                ZStack {
                    Color.clear.frame(width: 22).contentShape(Rectangle())
                    Capsule().fill(.white.opacity(0.25)).frame(width: 4, height: 44).offset(x: 6)
                }
                .frame(maxHeight: 340)
                .gesture(DragGesture(minimumDistance: 10).onEnded { v in
                    if v.translation.width < -30 { withAnimation(.spring(duration: 0.4, bounce: 0.2)) { drawerOpen = true } }
                })
            }

            if drawerOpen {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.spring(duration: 0.35)) { drawerOpen = false } }
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 6) {
                    Text("LiteSpot").font(.title2.weight(.heavy)).padding(.bottom, 8)
                    ForEach(AppTab.allCases) { t in
                        Button { withAnimation(.spring(duration: 0.35)) { select(t) } } label: {
                            Label(t.title, systemImage: t.icon)
                                .font(.headline)
                                .foregroundStyle(tab == t ? Color.brand : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 12)
                                .padding(.horizontal, 14)
                                .background { if tab == t { Capsule().fill(.white.opacity(0.1)) } }
                        }
                        .buttonStyle(.plain)
                    }
                    Divider().padding(.vertical, 6)
                    Button { drawerOpen = false; showSettings = true } label: {
                        Label("Einstellungen", systemImage: "gearshape").font(.headline).padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    if player.track != nil {
                        Button { drawerOpen = false; showPlayer = true } label: {
                            Label("Jetzt läuft", systemImage: "waveform").font(.headline).padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(20)
                .padding(.top, 40)
                .frame(width: 250)
                .frame(maxHeight: .infinity)
                .glass(RoundedRectangle(cornerRadius: 34, style: .continuous))
                .padding(.vertical, 8)
                .padding(.trailing, 8)
                .gesture(DragGesture(minimumDistance: 10).onEnded { v in
                    if v.translation.width > 40 { withAnimation(.spring(duration: 0.35)) { drawerOpen = false } }
                })
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    // MARK: Connection status + toasts

    private var statusOverlay: some View {
        VStack {
            if let toast = player.toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glass(Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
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
                .buttonStyle(.plain)
                .padding(.horizontal)
            }
            Spacer()
        }
        .padding(.top, 4)
        .animation(.spring(duration: 0.3), value: player.toast)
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
