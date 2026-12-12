import SwiftUI
import WebKit

/// One web view (the Spotify web player) under a native Liquid Glass navigation.
/// In floating/fixed mode Spotify's own bottom bar keeps its space but turns invisible,
/// and our glass bar sits exactly on top of it – so nothing on the page jumps or resizes.
struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @State private var showCustomize = false
    @State private var drawerOpen = false
    @Namespace private var selection
    @Namespace private var glassNS

    private var look: Appearance { .shared }
    private var web: WebPlayer { .shared }

    /// Height of our floating/fixed bar content.
    static let barHeight: CGFloat = 54

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets.bottom
            let pad = barPadding(safe: safe)
            ZStack {
                background

                WebHost()
                    .padding(.bottom, reservesBottom ? Self.barHeight + pad + 6 : 0)
                    .ignoresSafeArea(edges: .bottom)
                    .padding(.leading, look.nav == .sideLeft ? 72 : 0)
                    .padding(.trailing, look.nav == .sideRight ? 72 : 0)

                if web.loading {
                    ProgressView()
                        .padding(14)
                        .glass(Circle())
                        .transition(.scale.combined(with: .opacity))
                }

                switch look.nav {
                case .floating: floatingBar(pad: pad)
                case .fixed: fixedBar(pad: pad)
                case .sideLeft, .sideRight: sideRail
                case .gestures, .spotify: edgeDrawer
                }
            }
        }
        .tint(Color.brand)
        .animation(.lsSpring, value: look.nav)
        .animation(.lsSpring, value: web.loading)
        .animation(.lsSpring, value: web.navSpace)
        .sensoryFeedback(.selection, trigger: web.activeHref)
        .sheet(isPresented: $showCustomize) { CustomizeView() }
        .onChange(of: look.signature) { _, _ in
            look.save()
            web.applyLook()
            NowPlayingBridge.shared.update(web.state)
        }
        .onChange(of: phase) { _, p in web.setBackground(p != .active) }
    }

    /// Desktop site has no bottom bar to sit on, so the page ends above our bar.
    private var reservesBottom: Bool {
        look.desktopMode && (look.nav == .floating || look.nav == .fixed)
    }

    /// Distance of our bar from the screen bottom. On the mobile site it is sized to fit
    /// inside Spotify's (now invisible) bar, so it never covers Spotify's mini player.
    private func barPadding(safe: CGFloat) -> CGFloat {
        if look.desktopMode { return max(6, safe - 14) }
        let space = web.navSpace ?? 64
        return max(2, min(safe - 6, space - Self.barHeight - 4))
    }

    @ViewBuilder
    private var background: some View {
        if look.webTheme == .glass {
            ThemeBackground(paused: false)        // only rendered when it can actually be seen
        } else {
            Color.black.ignoresSafeArea()
        }
    }

    // MARK: Items

    private var items: [WebPlayer.NavItem] { web.displayItems }
    private var searchItem: WebPlayer.NavItem? { items.first { $0.href.contains("search") } }
    private var mainItems: [WebPlayer.NavItem] { items.filter { !$0.href.contains("search") } }

    private func itemButton(_ item: WebPlayer.NavItem, compact: Bool = false) -> some View {
        let active = web.activeHref == item.href
        let label = WebPlayer.label(for: item)
        return Button { web.go(item.href) } label: {
            VStack(spacing: 2) {
                Image(systemName: WebPlayer.icon(for: item.href))
                    .font(.system(size: look.showLabels && !compact ? 17 : 19, weight: .semibold))
                    .symbolEffect(.bounce, value: active)
                if look.showLabels && !compact {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .foregroundStyle(active ? Color.brand : Color.primary.opacity(0.85))
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(width: compact ? 48 : nil, height: compact ? 48 : 46)
            .background {
                if active {
                    Capsule()
                        .fill(Color.brand.opacity(0.2))
                        .matchedGeometryEffect(id: "sel", in: selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle())
        .accessibilityLabel(label)
    }

    private func circleButton(_ icon: String, active: Bool = false, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(active ? Color.brand : Color.primary.opacity(0.9))
                .frame(width: Self.barHeight, height: Self.barHeight)
                .contentShape(Circle())
        }
        .buttonStyle(BubbleButtonStyle())
        .glass(Circle(), interactive: true, id: icon, in: glassNS)
        .accessibilityLabel(label)
    }

    // MARK: iOS 27 floating bar: customize ● | tabs capsule | ● search

    private func floatingBar(pad: CGFloat) -> some View {
        VStack {
            Spacer()
            GlassContainer(spacing: 14) {
                HStack(spacing: 10) {
                    circleButton("paintpalette.fill", label: "Anpassen") { showCustomize = true }
                    HStack(spacing: 2) {
                        ForEach(mainItems, id: \.href) { itemButton($0) }
                    }
                    .padding(4)
                    .glass(Capsule(), id: "tabs", in: glassNS)
                    if let s = searchItem {
                        circleButton("magnifyingglass", active: web.activeHref == s.href, label: WebPlayer.label(for: s)) { web.go(s.href) }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, pad)
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Fixed bar docked at the bottom

    private func fixedBar(pad: CGFloat) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 0) {
                ForEach(items, id: \.href) { itemButton($0) }
                Button { showCustomize = true } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "paintpalette.fill").font(.system(size: look.showLabels ? 17 : 19, weight: .semibold))
                        if look.showLabels { Text("Anpassen").font(.caption2.weight(.semibold)) }
                    }
                    .foregroundStyle(Color.primary.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                }
                .buttonStyle(BubbleButtonStyle())
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, pad)
            .background { Color.clear.glass(Rectangle()) }
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Side rail

    private var sideRail: some View {
        let left = look.nav == .sideLeft
        return HStack {
            if !left { Spacer() }
            VStack(spacing: 6) {
                ForEach(items, id: \.href) { itemButton($0, compact: true) }
                Divider().frame(width: 28).padding(.vertical, 4)
                Button { showCustomize = true } label: {
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(BubbleButtonStyle())
            }
            .padding(6)
            .glass(Capsule())
            .padding(.horizontal, 10)
            if left { Spacer() }
        }
        .transition(.move(edge: left ? .leading : .trailing).combined(with: .opacity))
    }

    // MARK: No bar: glass rim on the right edge morphs into a menu

    private var edgeDrawer: some View {
        ZStack(alignment: .trailing) {
            if drawerOpen {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.lsSpring) { drawerOpen = false } }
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
                            .frame(width: 12, height: 80)
                            .glass(Capsule(), interactive: true, id: "drawer", in: glassNS)
                            .padding(.trailing, 3)
                            .frame(width: 30, height: 260, alignment: .trailing)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.lsSpring) { drawerOpen = true } }
                            .gesture(DragGesture(minimumDistance: 8).onEnded { v in
                                if v.translation.width < -24 { withAnimation(.lsSpring) { drawerOpen = true } }
                            })
                            .transition(.scale(scale: 0.5, anchor: .trailing).combined(with: .opacity))
                    }
                }
            }
        }
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SpotiWebLite").font(.title3.weight(.heavy)).padding(.bottom, 8)
            if look.nav == .gestures {
                ForEach(items, id: \.href) { item in
                    let active = web.activeHref == item.href
                    Button {
                        web.go(item.href)
                        withAnimation(.lsSpring) { drawerOpen = false }
                    } label: {
                        Label(WebPlayer.label(for: item), systemImage: WebPlayer.icon(for: item.href))
                            .font(.headline)
                            .foregroundStyle(active ? Color.brand : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 14)
                            .background { if active { Capsule().fill(Color.brand.opacity(0.2)) } }
                    }
                    .buttonStyle(BubbleButtonStyle())
                }
                Divider().padding(.vertical, 6)
            }
            Button {
                drawerOpen = false
                showCustomize = true
            } label: {
                Label("Anpassen", systemImage: "paintpalette.fill")
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
            .buttonStyle(BubbleButtonStyle())
            Button {
                drawerOpen = false
                web.reloadPage()
            } label: {
                Label("Neu laden", systemImage: "arrow.clockwise")
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
            .buttonStyle(BubbleButtonStyle())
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
            if v.translation.width > 40 { withAnimation(.lsSpring) { drawerOpen = false } }
        })
        .transition(.scale(scale: 0.3, anchor: .trailing).combined(with: .opacity))
    }
}

/// The shared web view, placed once.
private struct WebHost: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { WebPlayer.shared.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
