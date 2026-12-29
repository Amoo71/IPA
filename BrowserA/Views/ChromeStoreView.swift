import SwiftUI
import WebKit
import Observation

/// Browse the Chrome Web Store like on a PC; on an extension's page a glass button
/// downloads its package (.crx) and installs it as a BrowserA add-on.
struct ChromeStoreView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = StoreBrowser()

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                StoreWebHost(webView: store.webView)
                    .ignoresSafeArea(edges: .bottom)

                if let id = store.extensionID {
                    Button {
                        Task { await store.install(id) }
                    } label: {
                        HStack(spacing: 10) {
                            if store.busy {
                                ProgressView()
                            } else {
                                Image(systemName: "plus.circle.fill")
                            }
                            Text(L("Add to BrowserA", "Zu BrowserA hinzufügen")).fontWeight(.bold)
                        }
                        .foregroundStyle(Color.brand)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 15)
                    }
                    .buttonStyle(BubbleButtonStyle())
                    .glass(Capsule(), interactive: true)
                    .disabled(store.busy)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(Appearance.shared.spring, value: store.extensionID)
            .navigationTitle("Chrome Web Store")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.webView.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!store.canGoBack)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done", "Fertig")) { dismiss() }
                }
            }
            .alert("Chrome Web Store", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.message ?? "")
            }
        }
        .tint(Color.brand)
    }
}

@MainActor
@Observable
final class StoreBrowser {
    @ObservationIgnored let webView: WKWebView
    var extensionID: String?
    var canGoBack = false
    var busy = false
    var message: String?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []

    init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()     // nothing kept after closing
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = DeviceMode.windows.userAgent
        wv.allowsBackForwardNavigationGestures = true
        webView = wv
        observers.append(wv.observe(\.url, options: [.initial, .new]) { [weak self] view, _ in
            let id = StoreBrowser.extensionID(from: view.url)
            let back = view.canGoBack
            Task { @MainActor in
                self?.extensionID = id
                self?.canGoBack = back
            }
        })
        wv.load(URLRequest(url: URL(string: "https://chromewebstore.google.com/")!))
    }

    /// chromewebstore.google.com/detail/<name>/<32-letter id>
    nonisolated static func extensionID(from url: URL?) -> String? {
        guard let s = url?.absoluteString,
              let re = try? NSRegularExpression(pattern: "/detail/(?:[^/?#]+/)?([a-p]{32})"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    func install(_ id: String) async {
        busy = true
        defer { busy = false }
        // Same public download endpoint Chrome itself uses for extension packages.
        guard let url = URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=159.0.0.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc") else { return }
        var req = URLRequest(url: url)
        req.setValue(DeviceMode.windows.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 || data.isEmpty {
                message = L("Download failed (\(http.statusCode)).", "Download fehlgeschlagen (\(http.statusCode)).")
                return
            }
            let a = try AddonStore.shared.importData(data, filename: "\(id).crx", source: "chromewebstore:\(id)")
            message = L("“\(a.name)” is installed.", "„\(a.name)“ ist installiert.") + (a.hasMenu ? L("\n\nOpen its menu in Add-ons & themes.", "\n\nSein Menü öffnest du unter Add-ons & Themes.") : "") + (a.note.map { "\n\n\($0)" } ?? "")
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct StoreWebHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
