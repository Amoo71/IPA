import SwiftUI

/// The address bar: floating or docked, top or bottom, with freely chosen buttons. Shrinks to a pill while reading.
struct BarView: View {
    let tab: Tab
    @State private var dx: CGFloat = 0
    @Namespace private var ns

    private var look: Appearance { .shared }
    private var b: Browser { .shared }

    static var height: CGFloat { 52 * Appearance.shared.barScale }

    var body: some View {
        let s = look.barScale, h = Self.height
        Group {
            if b.collapsed { pill } else if look.barStyle.floating { floating(h) } else { docked(h) }
        }
        .font(.system(size: 17 * s, weight: .medium))
        .foregroundStyle(.white)
        .animation(look.spring, value: b.collapsed)
    }

    private var shape: AnyShape { look.barRounded ? AnyShape(RoundedRectangle(cornerRadius: look.barRadius, style: .continuous)) : AnyShape(Capsule()) }

    // MARK: Forms

    private var pill: some View {
        Button { b.collapse(false) } label: {
            HStack(spacing: 6) {
                if tab.secure { Image(systemName: "lock.fill").font(.system(size: 9)) }
                Text(tab.host).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 16).frame(height: 30)
            .contentShape(Capsule())
        }
        .buttonStyle(BubbleButtonStyle())
        .glass(Capsule(), interactive: true, id: "bar", in: ns, surface: .bar)
        .overlay(alignment: .bottom) { line.padding(.horizontal, 14) }
        .padding(.bottom, look.barStyle.top ? 0 : 14 + look.barOffset)
        .padding(.top, look.barStyle.top ? 4 : 0)
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private func floating(_ h: CGFloat) -> some View {
        GlassContainer {
            HStack(spacing: 8) {
                group(look.barLeft, h)
                address(h)
                    .background { fill(shape) }
                    .glass(shape, interactive: true, id: "bar", in: ns, shadow: true, surface: .bar)
                group(look.barRight, h)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, look.barStyle.top ? 0 : max(8, SafeArea.bottom * 0.6) + look.barOffset)
        .padding(.top, look.barStyle.top ? 4 : 0)
        .transition(.scale(scale: 0.92).combined(with: .opacity))
    }

    private func docked(_ h: CGFloat) -> some View {
        let top = look.barStyle.top
        return HStack(spacing: 4) {
            ForEach(look.barLeft) { BarKey(k: $0, tab: tab, size: h - 6) }
            address(h - 8).background(.white.opacity(0.08), in: shape)
            ForEach(look.barRight) { BarKey(k: $0, tab: tab, size: h - 6) }
        }
        .padding(.horizontal, 10)
        .padding(.top, top ? 0 : 6).padding(.bottom, top ? 6 : max(6, SafeArea.bottom * 0.75))
        .background { fill(AnyShape(Rectangle())).ignoresSafeArea() }
        .background { Color.clear.glass(Rectangle(), surface: .bar).ignoresSafeArea() }
        .transition(.move(edge: top ? .top : .bottom))
    }

    @ViewBuilder
    private func fill(_ s: AnyShape) -> some View { if let f = look.barFill.style() { s.fill(f).opacity(look.barFillOpacity) } }

    @ViewBuilder
    private func group(_ l: [BarButton], _ h: CGFloat) -> some View {
        if l.count == 1 {
            BarKey(k: l[0], tab: tab, size: h).glass(Circle(), interactive: true, shadow: true, surface: .buttons)
        } else if !l.isEmpty {
            HStack(spacing: 0) { ForEach(l) { BarKey(k: $0, tab: tab, size: h * 0.86) } }
                .frame(height: h).padding(.horizontal, 5)
                .glass(shape, interactive: true, shadow: true, surface: .buttons)
        }
    }

    // MARK: Address

    private func address(_ h: CGFloat) -> some View {
        let text = tab.isStart ? L("Search or address", "Suche oder Adresse") : look.barFullURL ? (tab.url?.absoluteString ?? "") : tab.host
        return HStack(spacing: 7) {
            if tab.isPrivate { Image(systemName: "eyeglasses").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)) }
            else if tab.isStart { Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)) }
            else if !tab.secure, !tab.loading { Image(systemName: "lock.open.fill").font(.system(size: 11)).foregroundStyle(.orange) }
            Text(text).lineLimit(1).truncationMode(look.barFullURL ? .tail : .middle)
                .font(.system(size: 15 * look.barScale, weight: .medium))
                .foregroundStyle(tab.isStart ? .white.opacity(0.7) : .white)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .frame(height: h)
        .offset(x: dx * 0.6)
        .overlay(alignment: .trailing) {
            if tab.loading { Button { tab.stop() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.7)).frame(width: 36, height: h) } }
        }
        .overlay(alignment: .bottom) { line.padding(.horizontal, look.barRounded ? 12 : 22).padding(.bottom, 1) }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.smooth(duration: 0.22)) { b.editing = true } }
        .gesture(DragGesture(minimumDistance: 14)
            .onChanged { v in if look.swipeTabs, abs(v.translation.width) > abs(v.translation.height) { dx = v.translation.width } }
            .onEnded { v in
                let x = v.translation.width, y = v.translation.height
                withAnimation(look.spring) { dx = 0 }
                if abs(y) > 40, abs(y) > abs(x) { withAnimation(look.spring) { openTabs() }; return }
                if look.swipeTabs, abs(x) > 60 { tick(); withAnimation(.smooth(duration: 0.25)) { b.step(x < 0 ? 1 : -1) } }
            })
        .contextMenu {
            if let u = tab.url { Button { UIPasteboard.general.url = u } label: { Label(L("Copy address", "Adresse kopieren"), systemImage: "doc.on.doc") } }
            Button { if let s = UIPasteboard.general.string { b.open(s) } } label: { Label(L("Paste & go", "Einsetzen & öffnen"), systemImage: "arrow.right.doc.on.clipboard") }
            if let p = b.closed.first { Button { b.reopen() } label: { Label(L("Reopen “\(p.title.prefix(24))”", "„\(p.title.prefix(24))“ wieder öffnen"), systemImage: "arrow.uturn.backward") } }
            Button { Panels.shared.sheet = .settings } label: { Label(L("Customize", "Anpassen"), systemImage: "paintpalette") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isButton)
    }

    private var line: some View {
        GeometryReader { g in
            Capsule().fill(look.brandStyle)
                .frame(width: max(8, g.size.width * tab.progress))
                .animation(.smooth(duration: 0.25), value: tab.progress)
        }
        .frame(height: 2.5)
        .opacity(tab.loading ? 1 : 0)
        .animation(.easeOut(duration: 0.3).delay(tab.loading ? 0 : 0.15), value: tab.loading)
        .allowsHitTesting(false)
    }
}

@MainActor func tick() { if Appearance.shared.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() } }
@MainActor func openTabs() {
    let b = Browser.shared
    b.current.snap()
    b.showTabs = true
}

/// The screen's real edges (also inside views that ignore them).
@MainActor
enum SafeArea {
    static var insets: UIEdgeInsets { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets ?? .zero }
    static var bottom: CGFloat { Note.x("a") ? 34 : insets.bottom }
}

/// One button of the bar, with a second function on long press.
struct BarKey: View {
    let k: BarButton
    let tab: Tab
    let size: CGFloat

    var body: some View {
        let b = Browser.shared
        Button { tick(); run() } label: { icon.frame(width: size, height: size).contentShape(Rectangle()) }
            .buttonStyle(BubbleButtonStyle())
            .opacity(off ? 0.35 : 1)
            .disabled(off)
            .accessibilityLabel(k.title)
            .contextMenu {
                switch k {
                case .back, .forward:
                    ForEach(Array(((k == .back ? tab.web?.backForwardList.backList.reversed() : tab.web?.backForwardList.forwardList) ?? []).prefix(10).enumerated()), id: \.offset) { _, i in
                        Button(i.title ?? i.url.host ?? "–") { tab.web?.go(to: i) }
                    }
                case .tabs, .newTab:
                    Button { b.newTab() } label: { Label(L("New tab", "Neuer Tab"), systemImage: "plus") }
                    Button { b.newTab(nil, isPrivate: true) } label: { Label(L("New private tab", "Neuer privater Tab"), systemImage: "eyeglasses") }
                    if !b.closed.isEmpty { Button { b.reopen() } label: { Label(L("Reopen closed tab", "Geschlossenen Tab öffnen"), systemImage: "arrow.uturn.backward") } }
                    Button(role: .destructive) { b.close(tab) } label: { Label(L("Close this tab", "Diesen Tab schließen"), systemImage: "xmark") }
                case .desktop: ModePicker(tab: tab)
                default: EmptyView()
                }
            }
    }

    private var off: Bool {
        switch k {
        case .back: return !(tab.canBack || tab.parent != nil || !tab.isStart)
        case .forward: return !tab.canForward
        case .reload, .share, .bookmark, .desktop, .dark, .game, .home: return tab.isStart
        case .player: return tab.video == nil
        default: return false
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch k {
        case .tabs:
            Text("\(min(99, Browser.shared.shownTabs.count))").font(.system(size: 12, weight: .bold)).monospacedDigit()
                .frame(width: 22, height: 22)
                .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(.white, lineWidth: 1.8))
        case .downloads:
            Image(systemName: k.icon).overlay { if let p = Downloads.shared.progress { Circle().trim(from: 0, to: max(0.04, p)).stroke(Color.brand, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90)).padding(-5) } }
        case .bookmark: Image(systemName: Places.shared.isBookmarked(tab.url) ? "bookmark.fill" : "bookmark")
        case .dark: Image(systemName: DarkMode.active(tab.url) ? "moon.fill" : "moon")
        case .desktop: Image(systemName: SiteStore.shared.mode(tab.url).icon)
        case .menu:
            Image(systemName: k.icon).overlay(alignment: .topTrailing) {
                if Downloads.shared.progress != nil || Updater.shared.available || Updater.shared.needsRestart { Circle().fill(Color.brand).frame(width: 7, height: 7).offset(x: 4, y: -6) }
            }
        default: Image(systemName: k.icon)
        }
    }

    private func run() {
        let b = Browser.shared, p = Panels.shared
        switch k {
        case .back: tab.back()
        case .forward: tab.forward()
        case .reload: tab.reload()
        case .home: tab.home()
        case .tabs: withAnimation(Appearance.shared.spring) { openTabs() }
        case .newTab: b.newTab()
        case .menu: p.sheet = .menu
        case .share: if let u = tab.url { p.share = .init(items: [u]) }
        case .bookmark: if let u = tab.url { Places.shared.toggleBookmark(u, tab.title) }
        case .desktop: b.toggleDesktop(tab)
        case .dark: b.toggleDark(tab)
        case .player: b.openPlayer()
        case .downloads: p.sheet = .downloads
        case .passwords: p.sheet = .passwords
        case .game: b.startGame()
        case .nuke: Task { await Cleaner.shared.nuke() }
        }
    }
}

/// All desktop modes, as menu entries.
struct ModePicker: View {
    let tab: Tab
    var body: some View {
        let now = SiteStore.shared.mode(tab.url)
        ForEach(DeviceMode.allCases) { m in
            Button { Browser.shared.setMode(m, for: tab) } label: { Label(m.title, systemImage: m == now ? "checkmark" : m.icon) }
        }
    }
}

/// Things that float above the page: video button, game offer, login help.
struct PageExtras: View {
    private var tab: Tab { Browser.shared.current }
    private var b: Browser { .shared }
    private var look: Appearance { .shared }

    var body: some View {
        let video = tab.video != nil && look.playerPill && b.miniID == nil && !b.collapsed
        let fill = Autofill.shared.offer.flatMap { $0.tab == tab.id ? $0 : nil }
        let _ = Note.add("extras video \(tab.video != nil) pill \(look.playerPill) mini \(String(describing: b.miniID)) collapsed \(b.collapsed) fill \(fill != nil) → \(video)")
        VStack(spacing: 8) {
            Spacer()
            if b.gameOffer == tab.id {
                chip(L("Play in full screen", "Im Vollbild spielen"), "gamecontroller.fill") { b.startGame() }
            }
            if let o = fill {
                HStack(spacing: 8) {
                    if o.known || o.code { chip(o.code ? L("Fill in code", "Code einsetzen") : L("Fill in login", "Login ausfüllen"), "key.fill") { Task { await Autofill.shared.fillNow() } } }
                    if o.fresh { chip(L("Strong password", "Starkes Passwort"), "wand.and.stars") { Autofill.shared.suggest() } }
                }
            } else if video {
                HStack(spacing: 8) {
                    chip("Player", "play.rectangle.fill") { b.openPlayer() }
                    if tab.video?.canPip == true {
                        Button { tick(); tab.player("pip", tab.video?.pip == true ? 0 : 1) } label: { Image(systemName: "pip.enter").frame(width: 42, height: 42) }
                            .buttonStyle(BubbleButtonStyle()).glass(Circle(), interactive: true, shadow: true, surface: .buttons)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 14)
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity)
        .padding(.bottom, look.barStyle.top ? 10 : BarView.height + max(8, SafeArea.bottom * 0.6) + look.barOffset + 10)
        .ignoresSafeArea(.container, edges: .bottom)
        .animation(look.spring, value: video)
        .animation(look.spring, value: fill)
        .animation(look.spring, value: b.gameOffer)
    }

    private func chip(_ t: String, _ i: String, _ f: @escaping () -> Void) -> some View {
        Button { tick(); f() } label: { Label { Text(t) } icon: { Image(systemName: i).foregroundStyle(look.brandStyle) }.padding(.horizontal, 16).frame(height: 42) }
            .buttonStyle(BubbleButtonStyle())
            .glass(Capsule(), interactive: true, shadow: true, surface: .buttons)
            .transition(.scale(scale: 0.7).combined(with: .opacity))
    }
}
