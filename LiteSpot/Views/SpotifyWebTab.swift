import SwiftUI
import WebKit

/// The Spotify web player inside LiteSpot's glass chrome.
struct SpotifyWebTab: View {
    private var web: SpotifyWebEngine { .shared }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { web.back() } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 36)
                }
                .disabled(!web.canGoBack)
                Button { web.goHome() } label: {
                    Image(systemName: "house").frame(width: 36, height: 36)
                }
                Spacer()
                VStack(spacing: 0) {
                    Text("Spotify Web").font(.caption.weight(.bold))
                    Text(web.loggedIn ? "Angemeldet" : "Gast – zum Abspielen anmelden")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button { web.reload() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 36, height: 36)
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .buttonStyle(BubbleButtonStyle())
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .glass(Capsule())
            .padding(.horizontal, 12)

            if web.activated {
                WebHost(webView: web.webView)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 6)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Re-parents the one shared WKWebView, so playback survives tab switches.
private struct WebHost: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        attach(to: v)
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        if webView.superview !== v { attach(to: v) }
    }

    private func attach(to v: UIView) {
        webView.removeFromSuperview()
        webView.frame = v.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.addSubview(webView)
    }
}
