import SwiftUI
import WebKit
import UIKit

/// One full-screen web view (the Spotify web player) under a native Liquid Glass navigation.
/// On the mobile site Spotify's own bottom bar keeps its space but turns invisible, and our
/// glass bar sits exactly on top of it – so nothing on the page jumps or resizes.
struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @State private var showSettings = false
    @State private var drawerOpen = false
    @State private var showLibrary = Appearance.shared.startPage == .library
    @State private var libMounted = false     // once built, the library stays (fast, keeps its scroll spot)
    @State private var dragIndex: Int?
    @State private var dragX: CGFloat?
    @State private var capsuleWidth: CGFloat = 0
    @State private var lastDragSelect = Date.distantPast
    @State private var updateDismissed = false
    @State private var pressedKey: String?
    @Bindable private var picker = PlaylistPicker.shared
    @Namespace private var glassNS

    private var look: Appearance { .shared }
    private var web: WebPlayer { .shared }

    static let baseHeight: CGFloat = 54
    private var barHeight: CGFloat { Self.baseHeight * look.barScale }

    var body: some View {
        GeometryReader { geo in
            let pad = barPadding(safe: geo.safeAreaInsets.bottom)
            let band = bandHeight(pad: pad)
            ZStack {
                background

                // Strip under the status bar takes the page's own top colour (no odd bar above Spotify's views).
                StatusStrip(height: geo.safeAreaInsets.top)

                WebHost()
                    .padding(.bottom, reservesBottom ? barHeight + pad + 6 : 0)
                    .ignoresSafeArea(edges: .bottom)
                    .opacity(showLibrary && wallpaperActive ? 0 : 1)   // the wallpaper's home state shows behind the library

                BackIndicator()

                if showLibrary || libMounted {
                    LibraryPanel(visible: showLibrary) { withAnimation(look.spring) { showLibrary = false } }
                        .equatable()
                        .padding(.leading, look.nav == .sideLeft ? 76 : 0)
                        .padding(.trailing, look.nav == .sideRight ? 76 : 0)
                        .background { libraryBackground.ignoresSafeArea() }
                        .modifier(LibraryShown(shown: showLibrary, style: look.libraryOpen))
                        .onAppear { libMounted = true }
                }

                if web.failed && !showLibrary {
                    OfflineCard(openLibrary: { withAnimation(look.spring) { showLibrary = true } })
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }

                if web.loading && !showLibrary {
                    ProgressView()
                        .padding(14)
                        .glass(Circle(), surface: .buttons)
                        .transition(.scale.combined(with: .opacity))
                }

                if showUpdateBanner { updateBanner } else { NetPill().zIndex(20) }

                ToastView().zIndex(30)

                // own file playing: a native mini bar above our nav bar (Spotify's mini player shows only Spotify)
                if LocalPlayer.shared.active, !web.showPlayer, let st = LocalPlayer.shared.state {
                    VStack {
                        Spacer()
                        LocalMiniBar(state: st) { withAnimation(.smooth(duration: 0.34)) { web.showPlayer = true } }
                            .padding(.horizontal, 12)
                            .padding(.bottom, max(band, pad + 70) + 6)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(5)
                }

                if web.showPlayer {
                    NowPlayingView { withAnimation(.lsHide) { web.showPlayer = false } }
                        .transition(.move(edge: .bottom))
                        .zIndex(10)
                }

                switch look.nav {
                case .floating: if !hideBar { floatingBar(pad: pad) }
                case .fixed: if !hideBar { fixedBar(pad: pad) }
                case .sideLeft, .sideRight: if !hideBar { sideRail }
                case .gestures, .spotify: if !web.showPlayer { edgeDrawer }
                }
            }
            .onAppear { web.setBand(band) }
            .onChange(of: band) { _, b in web.setBand(b) }
        }
        .tint(Color.brand)
        .animation(look.spring, value: look.nav)
        .animation(look.spring, value: web.loading)
        .animation(look.spring, value: web.failed)
        .animation(look.spring, value: showLibrary)
        .animation(.lsHide, value: hideBar)
        .animation(.smooth(duration: 0.34), value: web.showPlayer)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(item: $picker.track) { PlaylistPickerSheet(track: $0) }
        .onChange(of: web.reveal) { _, _ in withAnimation(.smooth(duration: 0.34)) { showLibrary = false } }
        .onChange(of: look.webSignature) { _, _ in web.applyLookSoon() }
        .onChange(of: look.lockScreen) { _, _ in NowPlayingBridge.shared.update(Playback.state) }
        .onChange(of: AutoTheme.signature) { _, _ in AutoTheme.apply() }
        .onChange(of: phase) { _, p in
            web.setBackground(p != .active)
            if p == .background { SettingsBackup.autoSave() }
        }
        // both cover the whole screen: an open settings sheet would block or hide them
        .onChange(of: LoginFlow.shared.requested) { _, on in if on { showSettings = false } }
        .onChange(of: web.showPlayer) { _, on in if on { showSettings = false } }
        .task {
            // the page loads first, the update check afterwards (they shared a slow connection)
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if look.autoUpdate, !Net.shared.constrained { await Updater.shared.checkAndPrepare(autoInstall: look.autoInstallUpdates) }
        }
    }

    // MARK: Background & strip

    @ViewBuilder
    private var background: some View {
        if look.webTheme == .glass {
            // Only rendered when visible; paused while the (nearly opaque) library covers it.
            ThemeBackground(paused: web.showPlayer || showSettings || (showLibrary && !wallpaperActive && look.panelOpacity > 0.9), unlocked: showLibrary)
        } else {
            Color.black.ignoresSafeArea()
        }
    }

    // MARK: Layout helpers

    /// A repo wallpaper is the background (needs the see-through Glass look).
    private var wallpaperActive: Bool {
        look.webTheme == .glass && look.backgroundSource == .wallpaper && WallpaperStore.shared.wallpaper(look.wallpaperID) != nil
    }

    @ViewBuilder
    private var libraryBackground: some View {
        let opacity = wallpaperActive ? look.libraryWallpaperDim : look.panelOpacity
        if let style = look.libraryFill.style() {
            Rectangle().fill(style).opacity(opacity)
        } else {
            Color.black.opacity(opacity)
        }
    }

    /// Spotify's full-screen player (or our own) is open → get out of its way.
    private var hideBar: Bool { (web.overlay && !look.desktopMode && !showLibrary) || web.showPlayer }

    /// The desktop site has no bottom bar to sit on, so the page ends above our bar.
    private var reservesBottom: Bool { look.desktopMode && look.nav.hasBottomBar }

    /// Distance of our bar from the screen bottom. On the mobile site it fits inside Spotify's
    /// (invisible) bar, so it never covers Spotify's mini player.
    /// Distance of the bar from the screen bottom, fitted to the device: clear of the rounded
    /// display corners and the home indicator on every iPhone (13 – 18), compact on Home-button iPhones.
    private func barPadding(safe: CGFloat) -> CGFloat {
        (safe > 0 ? max(safe - 12, 14) : 10) + CGFloat(look.barOffset)
    }

    /// Room our bar needs at the bottom of the mobile site; Spotify's invisible bar grows to it,
    /// which moves Spotify's mini player above our bar.
    private func bandHeight(pad: CGFloat) -> CGFloat {
        guard !look.desktopMode, look.nav.hasBottomBar else { return 0 }
        // collapsed: only the thin pill needs room → the mini player slides down into the space
        if look.nav == .floating && collapsed { return (Self.pillHeight + pad + CGFloat(look.miniGap)).rounded() }
        return (barHeight + pad + CGFloat(look.miniGap)).rounded()
    }

    // MARK: Entries (Spotify's items + our library + customize) in the user's order

    private struct Entry: Hashable {
        let key: String
        let kind: NavKind
        let label: String
        let icon: String
        let item: WebPlayer.NavItem?
    }

    private var entries: [Entry] {
        var list: [Entry] = web.displayItems.map { i in
            let k = WebPlayer.kind(of: i)
            let label: String
            switch k {
            case .home: label = L("Home", "Start")
            case .search: label = L("Search", "Suche")
            case .library: label = L("Library", "Bibliothek")
            default: label = WebPlayer.label(for: i)
            }
            return Entry(key: i.key, kind: k, label: label, icon: k == .other ? WebPlayer.icon(for: i) : k.icon, item: i)
        }
        if !list.contains(where: { $0.kind == .library }) {
            list.append(Entry(key: "lib", kind: .library, label: L("Library", "Bibliothek"), icon: NavKind.library.icon,
                              item: WebPlayer.NavItem(key: "lib", href: "lib", label: "")))
        }
        list.append(Entry(key: "customize", kind: .customize, label: L("Customize", "Anpassen"), icon: NavKind.customize.icon, item: nil))
        let order = look.navOrder
        return list.enumerated()
            .filter { !look.isHidden($0.element.kind) }
            .sorted { a, b in
                let ia = order.firstIndex(of: a.element.kind) ?? 99, ib = order.firstIndex(of: b.element.kind) ?? 99
                return ia == ib ? a.offset < b.offset : ia < ib
            }
            .map(\.element)
    }

    private var searchEntry: Entry? { look.searchCircle ? entries.first { $0.kind == .search } : nil }
    private var customizeEntry: Entry? { look.customizeCircle ? entries.first { $0.kind == .customize } : nil }
    private var capsuleEntries: [Entry] {
        let s = searchEntry?.key, c = customizeEntry?.key
        return entries.filter { $0.key != s && $0.key != c }
    }

    private var activeKey: String? { showLibrary ? "lib" : web.activeKey }

    private func isActive(_ e: Entry) -> Bool {
        if let p = pressedKey { return p == e.key }      // lights up on touch-down, before the finger lifts
        return e.kind == .library ? showLibrary : (!showLibrary && web.activeKey == e.key)
    }

    /// Only real destinations light up early (not settings/player buttons).
    private func pressChanged(_ e: Entry, _ down: Bool) {
        guard [.home, .search, .library, .other].contains(e.kind) else { return }
        if down {
            if pressedKey != e.key {
                pressedKey = e.key
                if look.haptics { UISelectionFeedbackGenerator().selectionChanged() }
            }
        } else {
            // the tap action normally clears it; a cancelled touch falls back after a moment
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if pressedKey == e.key { pressedKey = nil } }
        }
    }

    private func select(_ e: Entry) {
        defer { pressedKey = nil }
        switch e.kind {
        case .customize:
            showSettings = true
        case .library:
            withAnimation(look.libraryOpen == .bottom ? look.spring : .smooth(duration: 0.32)) { showLibrary.toggle() }
        case .player:
            withAnimation(look.spring) { web.showPlayer = true }
        default:
            withAnimation(look.spring) { showLibrary = false }
            if let item = e.item { web.go(item) }
        }
    }

    // MARK: Buttons

    private func entryButton(_ e: Entry, compact: Bool = false, lens: Bool = false) -> some View {
        let active = isActive(e)
        return Button {
            guard Date().timeIntervalSince(lastDragSelect) > 0.35 else { return }
            select(e)
        } label: {
            VStack(spacing: 1) {
                Image(systemName: e.icon)
                    .font(.system(size: look.showLabels && !compact ? 17 : 19, weight: .semibold))
                    .symbolEffect(.bounce, value: active)
                if look.showLabels && !compact {
                    Text(e.label)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .foregroundStyle(active ? look.brandStyle : AnyShapeStyle(Color.primary.opacity(0.88)))
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(width: compact ? 48 : nil, height: compact ? 48 : 46)
            .background {
                if !lens && active { selectionShape(width: nil).transition(.opacity) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressReportingStyle { pressChanged(e, $0) })
        .accessibilityLabel(e.label)
    }

    private func circleButton(_ e: Entry) -> some View {
        let active = isActive(e)
        return Button { select(e) } label: {
            Image(systemName: e.icon)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(active ? look.brandStyle : AnyShapeStyle(Color.primary.opacity(0.9)))
                .frame(width: Self.baseHeight, height: Self.baseHeight)
                .contentShape(Circle())
                .background { barFill(Circle()) }
        }
        .buttonStyle(BubbleButtonStyle())
        .glass(Circle(), interactive: true, id: e.key, in: glassNS, shadow: true, surface: .buttons)
        .accessibilityLabel(e.label)
    }

    /// Highlight of the active item, in the chosen selection style.
    @ViewBuilder
    private func selectionShape(width: CGFloat?, dragging: Bool = false) -> some View {
        switch look.selection {
        case .tint:
            Capsule().fill(look.brandStyle).opacity(dragging ? 0.32 : 0.22)
                .frame(width: width)
        case .glass:
            Capsule().fill(Color.brand.opacity(0.12))
                .frame(width: width)
                .glass(Capsule(), tint: Color.brand.opacity(0.15), surface: .bar)
        case .dot:
            Circle().fill(Color.brand)
                .frame(width: 5, height: 5)
                .frame(width: width, height: 46, alignment: .bottom)
                .padding(.bottom, 1)
        }
    }

    /// Capsule, or rounded corners of the user's choice.
    private var barShape: AnyShape {
        look.barRounded ? AnyShape(RoundedRectangle(cornerRadius: CGFloat(look.barRadius), style: .continuous)) : AnyShape(Capsule())
    }

    /// Optional colour/gradient inside the bar's glass.
    @ViewBuilder
    private func barFill<S: Shape>(_ shape: S) -> some View {
        if let style = look.barFill.style() { shape.fill(style).opacity(look.barFillOpacity) }
    }

    // MARK: Capsule with swipe-to-select (liquid lens follows the finger)

    private var capsule: some View {
        let items = capsuleEntries
        let activeIdx = items.firstIndex(where: isActive)
        return HStack(spacing: 0) {
            ForEach(items, id: \.key) { entryButton($0, lens: true) }
        }
        .padding(4)
        .background { barFill(barShape) }
        .background(alignment: .leading) { lens(count: items.count, activeIdx: activeIdx) }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { capsuleWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in capsuleWidth = w }
        })
        .glass(barShape, id: "tabs", in: glassNS, shadow: true, surface: .bar)
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .local)
                .onChanged { v in
                    guard look.swipeSelect, !items.isEmpty else { return }
                    dragX = v.location.x
                    let i = index(at: v.location.x, count: items.count)
                    if i != dragIndex {
                        dragIndex = i
                        if look.haptics { UISelectionFeedbackGenerator().selectionChanged() }
                    }
                }
                .onEnded { v in
                    guard look.swipeSelect, !items.isEmpty else { return }
                    let i = index(at: v.location.x, count: items.count)
                    withAnimation(look.spring) { dragX = nil; dragIndex = nil }
                    lastDragSelect = Date()
                    select(items[i])
                }
        )
    }

    private func index(at x: CGFloat, count: Int) -> Int {
        let inner = max(1, capsuleWidth - 8)
        return min(max(Int((x - 4) / (inner / CGFloat(count))), 0), count - 1)
    }

    @ViewBuilder
    private func lens(count: Int, activeIdx: Int?) -> some View {
        if count > 0, capsuleWidth > 0, let idx = dragIndex ?? activeIdx {
            let inner = capsuleWidth - 8
            let w = inner / CGFloat(count)
            let center = dragX.map { min(max($0, 4 + w / 2), 4 + inner - w / 2) } ?? (4 + w * (CGFloat(idx) + 0.5))
            selectionShape(width: w, dragging: dragX != nil)
                .frame(height: 46)
                .scaleEffect(dragX != nil ? 1.12 : 1)
                .offset(x: center - w / 2)
                .animation(dragX != nil ? .interactiveSpring(response: 0.18, dampingFraction: 0.82) : look.spring, value: center)
                .animation(look.spring, value: dragX != nil)
        }
    }

    // MARK: Floating bar: customize ● | tabs capsule | ● search

    private var collapsed: Bool {
        look.navAutoCollapse && web.scrolledDown && !showLibrary && dragIndex == nil
    }

    static let pillHeight: CGFloat = 7

    /// Collapsed: a thin glass pill in the middle (tap or swipe up = the bar morphs back out of it).
    private var collapsedButton: some View {
        Capsule()
            .fill(look.brandStyle)
            .opacity(0.55)
            .frame(width: 120, height: Self.pillHeight)
            .glass(Capsule(), interactive: true, id: "tabs", in: glassNS, shadow: true, surface: .bar)
            .frame(width: 200, height: 34, alignment: .bottom)        // bigger touch area than it looks
            .contentShape(Rectangle())
            .onTapGesture { expandBar() }
            .gesture(DragGesture(minimumDistance: 8).onEnded { v in if v.translation.height < -6 { expandBar() } })
            .frame(maxWidth: .infinity)
            .accessibilityLabel(L("Show navigation bar", "Navigationsleiste zeigen"))
            .accessibilityAddTraits(.isButton)
    }

    private func expandBar() {
        if look.haptics { UISelectionFeedbackGenerator().selectionChanged() }
        withAnimation(look.spring) { web.scrolledDown = false }
    }

    private func floatingBar(pad: CGFloat) -> some View {
        VStack {
            Spacer()
            GlassContainer {
                if collapsed {
                    collapsedButton
                } else {
                HStack(spacing: 10) {
                    if let c = customizeEntry {
                        circleButton(c)
                    } else if capsuleEntries.isEmpty && searchEntry == nil {
                        // everything hidden: keep one way into the settings
                        circleButton(Entry(key: "customize", kind: .customize, label: L("Customize", "Anpassen"),
                                           icon: NavKind.customize.icon, item: nil))
                    }
                    if !capsuleEntries.isEmpty { capsule }
                    if let s = searchEntry { circleButton(s) }
                }
                .padding(.horizontal, 14)
                }
            }
            .animation(look.spring, value: collapsed)
            .scaleEffect(look.barScale, anchor: .bottom)
            .padding(.bottom, pad)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.7).onEnded { _ in showSettings = true })
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Fixed bar docked at the bottom

    private func fixedBar(pad: CGFloat) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 0) {
                ForEach(entries, id: \.key) { entryButton($0) }
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .scaleEffect(look.barScale, anchor: .bottom)
            .padding(.bottom, pad)
            .background { barFill(Rectangle()) }
            .background { Color.clear.glass(Rectangle(), surface: .bar) }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.7).onEnded { _ in showSettings = true })
        }
        .ignoresSafeArea(edges: .bottom)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Side rail floating over the full-screen page

    private var sideRail: some View {
        let left = look.nav == .sideLeft
        return HStack {
            if !left { Spacer() }
            VStack(spacing: 6) {
                ForEach(entries, id: \.key) { entryButton($0, compact: true) }
            }
            .padding(6)
            .background { barFill(barShape) }
            .glass(barShape, shadow: true, surface: .bar)
            .scaleEffect(look.barScale, anchor: left ? .leading : .trailing)
            .padding(.horizontal, 8)
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.7).onEnded { _ in showSettings = true })
            if left { Spacer() }
        }
        .transition(.move(edge: left ? .leading : .trailing).combined(with: .opacity))
    }

    // MARK: No bar: glass rim at the screen edge morphs into a menu

    private var edgeDrawer: some View {
        let left = look.drawerLeft
        return ZStack(alignment: left ? .leading : .trailing) {
            if drawerOpen {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(look.spring) { drawerOpen = false } }
                    .transition(.opacity)
            }
            HStack {
                if !left { Spacer() }
                GlassContainer(spacing: CGFloat(look.glassMorph) * 2) {
                    if drawerOpen {
                        drawer(left: left)
                    } else {
                        Capsule()
                            .fill(.clear)
                            .frame(width: 12, height: 80)
                            .glass(Capsule(), interactive: true, id: "drawer", in: glassNS, surface: .buttons)
                            .padding(left ? .leading : .trailing, 3)
                            .frame(width: 30, height: 260, alignment: left ? .leading : .trailing)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(look.spring) { drawerOpen = true } }
                            .gesture(DragGesture(minimumDistance: 8).onEnded { v in
                                if left ? v.translation.width > 24 : v.translation.width < -24 { withAnimation(look.spring) { drawerOpen = true } }
                            })
                            .transition(.scale(scale: 0.5, anchor: left ? .leading : .trailing).combined(with: .opacity))
                    }
                }
                if left { Spacer() }
            }
        }
    }

    private func drawer(left: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SpotiWebLite").font(.title3.weight(.heavy)).padding(.bottom, 8)
            if look.nav == .gestures {
                ForEach(entries.filter { $0.kind != .customize }, id: \.key) { e in
                    let active = isActive(e)
                    Button {
                        select(e)
                        withAnimation(look.spring) { drawerOpen = false }
                    } label: {
                        Label(e.label, systemImage: e.icon)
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
            drawerButton(L("Customize", "Anpassen"), "paintpalette.fill") { drawerOpen = false; showSettings = true }
            drawerButton(L("Back", "Zurück"), "chevron.left") { web.goBack() }
            drawerButton(L("Reload", "Neu laden"), "arrow.clockwise") { drawerOpen = false; web.reloadPage() }
            Spacer()
        }
        .padding(20)
        .padding(.top, 40)
        .frame(width: 250)
        .frame(maxHeight: .infinity)
        .glass(RoundedRectangle(cornerRadius: 34, style: .continuous), id: "drawer", in: glassNS, shadow: true, surface: .bar)
        .padding(.vertical, 8)
        .padding(left ? .leading : .trailing, 8)
        .gesture(DragGesture(minimumDistance: 10).onEnded { v in
            if left ? v.translation.width < -40 : v.translation.width > 40 { withAnimation(look.spring) { drawerOpen = false } }
        })
        .transition(.scale(scale: 0.3, anchor: left ? .leading : .trailing).combined(with: .opacity))
    }

    private func drawerButton(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .buttonStyle(BubbleButtonStyle())
    }

    // MARK: Update banner

    private var showUpdateBanner: Bool {
        let u = Updater.shared
        if u.needsRestart || u.busy { return true }
        if case .failed = u.phase { return !updateDismissed }
        return u.available && !updateDismissed
    }

    /// Available → downloading → installing → "restart". Only the restart leaves the app.
    private var updateBanner: some View {
        let u = Updater.shared
        return VStack {
            HStack(spacing: 12) {
                Group {
                    switch u.phase {
                    case .downloading(let p):
                        ProgressView(value: p).progressViewStyle(.circular).tint(Color.brand)
                    case .installing:
                        ProgressView().tint(Color.brand)
                    case .ready:
                        Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Color.brand)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.orange)
                    case .idle:
                        Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(Color.brand)
                    }
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bannerTitle(u)).font(.subheadline.weight(.bold)).lineLimit(1)
                    Text(bannerSubtitle(u)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                switch u.phase {
                case .ready:
                    Button(L("Restart", "Neustart")) { Task { await u.restart() } }
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .foregroundStyle(.black)
                        .background(look.brandStyle, in: Capsule())
                        .buttonStyle(BubbleButtonStyle())
                case .idle, .failed:
                    Button(u.phase == .idle ? L("Update", "Updaten") : L("Retry", "Nochmal")) { Task { await u.install() } }
                        .font(.subheadline.weight(.bold))
                        .buttonStyle(BubbleButtonStyle())
                default:
                    EmptyView()
                }
                if !u.busy && !u.needsRestart {
                    Button { withAnimation(.lsHide) { updateDismissed = true } } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(BubbleButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glass(Capsule(), shadow: true, surface: .banners)
            .padding(.horizontal, 14)
            .animation(.smooth(duration: 0.25), value: u.phase)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func bannerTitle(_ u: Updater) -> String {
        switch u.phase {
        case .downloading: return L("Downloading update…", "Update wird geladen…")
        case .installing: return L("Installing…", "Wird installiert…")
        case .ready: return L("Update ready", "Update bereit")
        case .failed: return L("Update failed", "Update fehlgeschlagen")
        case .idle: return L("Update available", "Update verfügbar")
        }
    }

    private func bannerSubtitle(_ u: Updater) -> String {
        switch u.phase {
        case .downloading(let p): return "Build \(u.latest ?? 0) · \(Int(p * 100)) %"
        case .installing: return "Build \(u.latest ?? 0)"
        case .ready: return L("Restart to finish – you stay logged in", "Neustart zum Abschließen – du bleibst eingeloggt")
        case .failed(let m): return m
        case .idle: return "Build \(u.latest ?? 0)" + (u.inPlace ? "" : L(" · opens in Safari", " · öffnet in Safari"))
        }
    }
}

/// Glass chevron that follows the native back swipe.
private struct BackIndicator: View {
    var body: some View {
        let d = WebPlayer.shared.backDrag
        let p = min(d / 90, 1)
        Image(systemName: "chevron.left")
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(p >= 1 ? Color.brand : Color.primary)
            .frame(width: 46, height: 46)
            .glass(Circle(), surface: .buttons)
            .scaleEffect(0.6 + 0.4 * p)
            .opacity(d > 4 ? 1 : 0)
            .offset(x: -40 + min(d, 150) * 0.55)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.8), value: d)
            .allowsHitTesting(false)
    }
}

/// The shared web view, placed once.
private struct WebHost: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { WebPlayer.shared.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Mini bar for own files (glass, cover, title, play/pause, next).
private struct LocalMiniBar: View {
    let state: WebPlayer.State
    var open: () -> Void

    var body: some View {
        let look = Appearance.shared
        HStack(spacing: 12) {
            LocalCover(url: state.artwork)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: CGFloat(look.miniCoverRadius >= 40 ? 22 : look.miniCoverRadius + 4), style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(state.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { Playback.command("toggle") } label: {
                Image(systemName: state.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 40, height: 40)
            }
            .buttonStyle(BubbleButtonStyle())
            Button { Playback.command("next") } label: {
                Image(systemName: "forward.fill").font(.body).frame(width: 36, height: 40)
            }
            .buttonStyle(BubbleButtonStyle())
        }
        .foregroundStyle(.white)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .gesture(DragGesture(minimumDistance: 12).onEnded { v in if v.translation.height < -10 { open() } })
        .glass(RoundedRectangle(cornerRadius: CGFloat(look.miniCustom ? look.miniRadius : 14), style: .continuous),
               interactive: true, shadow: true, surface: .player)
    }
}


/// Shows/hides the always-mounted library the way the chosen opening style looks.
private struct LibraryShown: ViewModifier {
    var shown: Bool
    var style: LibraryOpen

    func body(content: Content) -> some View {
        let b = UIScreen.main.bounds
        let x: CGFloat = shown ? 0 : (style == .left ? -b.width : style == .right ? b.width : 0)
        let y: CGFloat = shown ? 0 : (style == .bottom ? b.height : style == .top ? -b.height : 0)
        content
            .scaleEffect(shown || style != .zoom ? 1 : 0.9)
            .offset(x: x, y: y)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}

/// Strip under the status bar in the page's own top colour. Its own view: the colour changes while
/// scrolling, and only these few points redraw for it.
private struct StatusStrip: View {
    let height: CGFloat
    var body: some View {
        let look = Appearance.shared, web = WebPlayer.shared
        let color: Color
        switch look.strip {
        case .auto: color = web.topColor ?? (look.webTheme == .glass ? .clear : .black)
        case .theme: color = .clear
        case .black: color = .black
        }
        return VStack(spacing: 0) {
            color.frame(height: height)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea(edges: .top)
        .animation(.linear(duration: 0.09), value: color)
        .allowsHitTesting(false)
    }
}

/// Small glass pill at the top: a tapped song is still loading, didn't start, or there is no internet.
private struct NetPill: View {
    @State private var slow = false          // only when it takes a moment, a quick start shows nothing
    @State private var showOffline = false

    var body: some View {
        let web = WebPlayer.shared, online = Net.shared.online
        VStack {
            Group {
                if web.opening == .failed {
                    Button { web.retryOpen() } label: {
                        label("arrow.clockwise", online ? L("Didn't start – tap to retry", "Nicht gestartet – nochmal tippen")
                                                        : L("No internet – tap to retry", "Kein Internet – nochmal tippen"))
                    }
                    .buttonStyle(BubbleButtonStyle())
                } else if web.opening == .loading && slow {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(online ? L("Loading…", "Lädt…") : L("Waiting for internet…", "Warte auf Internet…"))
                    }
                    .pill()
                } else if showOffline {
                    label("wifi.slash", L("Offline", "Offline"))
                }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
            Spacer()
        }
        .font(.footnote.weight(.semibold))
        .padding(.top, 6)
        .animation(.smooth(duration: 0.28), value: web.opening)
        .animation(.smooth(duration: 0.28), value: slow)
        .animation(.smooth(duration: 0.28), value: showOffline)
        .task(id: web.opening) {
            slow = false
            guard web.opening == .loading else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled { slow = true }
        }
        .task(id: online) {
            showOffline = !online
            guard !online else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { showOffline = false }
        }
    }

    private func label(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).pill()
    }
}

private extension View {
    func pill() -> some View {
        padding(.horizontal, 16).padding(.vertical, 10).glass(Capsule(), shadow: true, surface: .banners)
    }
}

/// Spotify's page couldn't load: say so and keep the parts that work without it one tap away.
private struct OfflineCard: View {
    var openLibrary: () -> Void
    var body: some View {
        let online = Net.shared.online
        VStack(spacing: 14) {
            Image(systemName: online ? "exclamationmark.icloud.fill" : "wifi.slash")
                .font(.system(size: 34, weight: .semibold)).foregroundStyle(Appearance.shared.brandStyle)
            Text(online ? L("Spotify doesn't answer", "Spotify antwortet nicht") : L("No internet", "Kein Internet"))
                .font(.title3.weight(.bold))
            Text(L("It loads again by itself as soon as the connection works. Your own files play offline.",
                   "Es lädt von selbst neu, sobald die Verbindung klappt. Deine eigenen Dateien laufen auch offline."))
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button { WebPlayer.shared.retryLoad() } label: {
                    Text(L("Try again", "Nochmal")).fontWeight(.bold).foregroundStyle(.black)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .background(Appearance.shared.brandStyle, in: Capsule())
                }
                .buttonStyle(BubbleButtonStyle())
                Button(action: openLibrary) {
                    Text(L("Library", "Bibliothek")).fontWeight(.semibold)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .glass(Capsule(), interactive: true, surface: .buttons)
                }
                .buttonStyle(BubbleButtonStyle())
            }
            .padding(.top, 4)
        }
        .foregroundStyle(.white)
        .padding(24)
        .glass(RoundedRectangle(cornerRadius: 30, style: .continuous), shadow: true, surface: .banners)
        .padding(.horizontal, 28)
    }
}
