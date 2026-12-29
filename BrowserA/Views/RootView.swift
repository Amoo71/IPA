import SwiftUI
import UIKit

/// Everything that opens as a sheet.
@MainActor
@Observable
final class Panels {
    static let shared = Panels()
    enum Sheet: String, Identifiable { case menu, settings, downloads, passwords, places, history, addons, cleaner, site; var id: String { rawValue } }
    var sheet: Sheet?
    var share: SharedURL?
    struct SharedURL: Identifiable { let id = UUID(); let items: [Any] }
}

struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var covered = false                 // hides private tabs in the app switcher
    @State private var locked = false
    @State private var area = Area(size: UIScreen.main.bounds.size, insets: .init(top: 59, leading: 0, bottom: 34, trailing: 0))
    private struct Area: Equatable { var size: CGSize; var insets: EdgeInsets }

    private var b: Browser { .shared }
    private var look: Appearance { .shared }
    private var panels: Panels { .shared }

    private var limits: [Double] { [look.btUpKB, look.btDownKB, look.btActive, look.btSeed ? 1 : 0] }

    var body: some View {
        let tab = b.current, full = b.gaming || b.player
        let wide = area.size.width > area.size.height
        // measured on the side: with a GeometryReader around everything, SwiftUI skipped updates of the layers inside
        ZStack {
                Color.clear.onGeometryChange(for: Area.self) { Area(size: $0.size, insets: $0.safeAreaInsets) } action: { area = $0 }
                backdrop(tab, full)
                page(tab, top: area.insets.top, bottom: area.insets.bottom, full: full, side: (area.insets.leading, area.insets.trailing))
                if !full {
                    ZStack {
                        BarView(tab: tab)
                            .frame(maxWidth: wide ? 620 : .infinity)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: look.barStyle.top ? .top : .bottom)
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(.opacity)
                    PageExtras()
                }
                if b.player { PlayerView(tab: tab).transition(.opacity) }
                if b.gaming { GameOverlay(tab: tab).transition(.opacity) }
                if let m = b.mini, !b.player, !b.gaming { MiniPlayer(tab: m, area: area.size).transition(.scale(scale: 0.6).combined(with: .opacity)) }
                if b.showTabs { TabsView().transition(.opacity.combined(with: .scale(scale: 1.04))) }
                if b.editing { SearchPanel().transition(.opacity) }
                if !Note.x("v") { VaultCards() }
                if locked, tab.isPrivate { lockScreen }
                if covered, tab.isPrivate { Color.black.ignoresSafeArea() }
                if !Note.x("t") { ToastView() }
        }
        .ignoresSafeArea(.keyboard, edges: Note.x("e") ? [] : .all)
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .tint(Color.brand)
        // game and film: no clock, no home line – the picture goes right under the island
        .modifier(Edges(full: full, game: b.gaming, off: Note.x("b")))
        .sheet(item: Binding(get: { panels.sheet }, set: { panels.sheet = $0 })) { s in SheetHost(sheet: s) }
        .sheet(item: Binding(get: { panels.share }, set: { panels.share = $0 })) { s in ShareSheet(items: s.items).presentationDetents([.medium, .large]) }
        .onChange(of: look.webSignature) { _, _ in b.applyLook() }
        .onChange(of: SiteStore.shared.sites) { _, _ in b.applyLook() }
        .onChange(of: limits) { _, _ in Torrents.shared.limits() }
        .onChange(of: phase) { _, p in changed(p) }
        .task {
            if Note.on { await testAddons() }
            if AddonStore.shared.enabledCount > 0 { WebExtHost.sync() }
            Torrents.shared.start()
            if look.autoUpdate, Updater.supported { await Updater.shared.checkAndPrepare(autoInstall: look.autoInstallUpdates) }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            await Cleaner.shared.auto()
        }
    }

    /// Only for the interface test.
    private func testAddons() async {
        guard let l = ProcessInfo.processInfo.environment["BA_ADDONS"] else { return }
        let store = AddonStore.shared
        for s in l.split(separator: " ") {
            guard let u = URL(string: String(s)) else { continue }
            do {
                let a = try await store.importURL(u)
                Note.add("addon \(a.name) \(a.note ?? "")")
            } catch { Note.add("addon failed \(u.absoluteString) \(error)") }
        }
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        for a in store.addons {
            let run = WebExtHost.running(a.key), p = WebExtHost.problem(a.key) ?? ""
            Note.add("addon \(a.name) running \(run) \(p)")
        }
    }

    // MARK: Layers

    /// The animated background only lives while something of it can be seen.
    @ViewBuilder
    private func backdrop(_ tab: Tab, _ full: Bool) -> some View {
        if full { Color.black.ignoresSafeArea() }
        else {
            let seen = tab.isStart || look.glassPages || tab.failure != nil || (look.strip == .theme) || b.showTabs
            if seen { ThemeBackground(paused: b.showTabs || panels.sheet != nil, unlocked: b.showTabs) } else { Color.black.ignoresSafeArea() }
        }
    }

    @ViewBuilder
    private func page(_ tab: Tab, top: CGFloat, bottom: CGFloat, full: Bool, side: (CGFloat, CGFloat)) -> some View {
        let bar = BarView.height
        ZStack {
            if tab.isStart {
                StartPage()
            } else if tab.failure != nil {
                FailureView(tab: tab)
            } else {
                // one and the same host with and without bars, so the page is never taken out of the window
                let t = full ? 0 : look.barStyle == .dockedTop ? top + bar + 8 : top
                VStack(spacing: 0) {
                    strip(tab).frame(height: t)
                    WebHost(tab: tab, insets: full ? .zero : UIEdgeInsets(
                        top: look.barStyle == .floatingTop ? bar + 10 : 0, left: 0,
                        bottom: look.barStyle.top ? bottom : (b.collapsed ? bottom + 30 : bar + bottom * 0.6 + 14 + max(0, look.barOffset)), right: 0),
                            touch: !b.player)
                }
                .padding(.leading, full ? 0 : side.0).padding(.trailing, full ? 0 : side.1)
                .ignoresSafeArea()
            }
        }
        .id(tab.id)
        .transition(.opacity)
    }

    /// Area behind the clock.
    @ViewBuilder
    private func strip(_ tab: Tab) -> some View {
        switch look.strip {
        case .black: Color.black
        case .theme: Color.clear
        case .auto: if look.glassPages { Color.black.opacity(0.18) } else { (tab.tint ?? (DarkMode.active(tab.url) ? Color(cssHex: look.darkBg) ?? .black : .black)).animation(.smooth, value: tab.tint) }
        }
    }

    private var lockScreen: some View {
        VStack(spacing: 18) {
            Image(systemName: "eyeglasses").font(.system(size: 54)).foregroundStyle(look.brandStyle)
            Text(L("Private tabs are locked", "Private Tabs sind gesperrt")).font(.title3.weight(.semibold))
            Button(L("Unlock", "Entsperren")) { unlock() }.buttonStyle(.borderedProminent)
            Button(L("Normal tabs", "Normale Tabs")) { b.switchPrivate(false) }.foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }
    private func unlock() { Task { if await Unlock.ask(L("Show private tabs", "Private Tabs zeigen")) { withAnimation { locked = false } } } }

    private func changed(_ p: ScenePhase) {
        switch p {
        case .active:
            covered = false
            b.background(false); Vault.shared.background(false); KeepAlive.shared.background(false)
            if DarkMode.possible, look.darkWhen == .system || look.darkWhen == .night { b.applyLook() }
            if locked, b.current.isPrivate { unlock() }
            Task { if look.autoUpdate, Updater.supported { await Updater.shared.checkAndPrepare(autoInstall: look.autoInstallUpdates) } }
        case .inactive: covered = true
        case .background:
            if look.lockPrivate, b.tabs.contains(where: \.isPrivate) { locked = true }
            b.background(true); Vault.shared.background(true); KeepAlive.shared.background(true)
            Places.shared.saveHistory()
            Torrents.shared.save()
            SettingsBackup.autoSave()
        @unknown default: break
        }
    }
}

private struct Edges: ViewModifier {
    let full: Bool, game: Bool, off: Bool
    func body(content: Content) -> some View {
        if off { content } else { content.statusBarHidden(full).persistentSystemOverlays(full ? .hidden : .automatic).defersSystemGestures(on: game ? .all : []) }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

/// Page didn't load.
struct FailureView: View {
    let tab: Tab
    var body: some View {
        let f = tab.failure
        VStack(spacing: 14) {
            Image(systemName: f?.offline == true ? "wifi.slash" : f?.certificate == true ? "lock.trianglebadge.exclamationmark.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 44)).foregroundStyle(Appearance.shared.brandStyle)
            Text(f?.offline == true ? L("No internet", "Kein Internet") : f?.certificate == true ? L("Connection isn't secure", "Verbindung ist nicht sicher") : L("Page can't be opened", "Seite lässt sich nicht öffnen"))
                .font(.title3.weight(.bold))
            Text(f?.text ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            Text(f?.url?.host ?? "").font(.footnote.monospaced()).foregroundStyle(.white.opacity(0.5))
            Button { tab.reload() } label: { Label(L("Try again", "Erneut versuchen"), systemImage: "arrow.clockwise").padding(.horizontal, 20).padding(.vertical, 12) }
                .buttonStyle(BubbleButtonStyle()).glass(Capsule(), interactive: true, surface: .panels)
            if f?.certificate == true, let h = f?.url?.host {
                Button(L("Open anyway (risky)", "Trotzdem öffnen (riskant)")) { WebDelegate.shared.trust(h); tab.reload() }.font(.footnote).foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Face ID / code, without touching the vault.
enum Unlock {
    @MainActor
    static func ask(_ reason: String) async -> Bool { await DeviceCheck.run(reason) }
}
