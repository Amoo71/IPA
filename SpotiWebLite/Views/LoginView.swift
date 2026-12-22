import SwiftUI
import WebKit

/// Decides on launch: straight into the app when a login exists (also right after an update –
/// the saved session is restored first), otherwise our login screen.
struct AppGate: View {
    private enum Phase { case checking, login, key, app }
    @State private var phase: Phase = .checking
    private var flow: LoginFlow { .shared }

    var body: some View {
        ZStack {
            switch phase {
            case .checking:
                ThemeBackground(paused: false).overlay(ProgressView().tint(.white))
            case .login:
                LoginView { withAnimation(.smooth(duration: 0.45)) { phase = Self.needsKey ? .key : .app } }
                    .transition(.opacity)
            case .key:
                KeySetupView { withAnimation(.smooth(duration: 0.45)) { phase = .app } }
                    .transition(.opacity)
            case .app:
                RootView()
                    .transition(.opacity)
                if flow.requested {
                    LoginView { withAnimation(.smooth(duration: 0.35)) { flow.requested = false } }
                        .transition(.opacity)
                        .zIndex(20)
                }
            }
        }
        .animation(.smooth(duration: 0.35), value: flow.requested)
        .preferredColorScheme(.dark)
        .task {
            await SessionBackup.restoreIfNeeded()
            let ok = await LoginFlow.hasSession() || UserDefaults.standard.bool(forKey: "login.skipped")
            if ok { WebPlayer.shared.prewarm() }     // Spotify starts loading while the UI comes in
            withAnimation(.smooth(duration: 0.3)) { phase = ok ? (Self.needsKey ? .key : .app) : .login }
        }
    }
}

extension AppGate {
    /// Right after logging in: the library needs the user's own Spotify app key.
    static var needsKey: Bool { !SpotifyAccount.shared.connected && !UserDefaults.standard.bool(forKey: "key.skipped") }
}

/// Step after the login: enter the Spotify developer key for the library (can be done later in Library).
struct KeySetupView: View {
    var onDone: () -> Void
    @Bindable private var account = SpotifyAccount.shared

    var body: some View {
        ZStack {
            ThemeBackground(paused: false).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    ConnectCard()
                    Button {
                        UserDefaults.standard.set(true, forKey: "key.skipped")
                        onDone()
                    } label: {
                        Text(L("Later (library stays empty)", "Später (Bibliothek bleibt leer)"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onChange(of: account.connected) { _, on in if on { onDone() } }
    }
}

struct LoginView: View {
    var onDone: () -> Void

    @State private var user = UserDefaults.standard.string(forKey: "login.user") ?? ""
    @State private var password = ""
    @State private var code = ""
    @State private var reveal = false
    @FocusState private var focus: Field?
    private enum Field { case user, password, code }

    private var flow: LoginFlow { .shared }
    private var look: Appearance { .shared }

    var body: some View {
        ZStack {
            ThemeBackground(paused: flow.showPage)
                .overlay(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 22) {
                    Spacer(minLength: 40)
                    header
                    card
                    if let message { messageView(message) }
                    primaryButton
                    secondary
                    Text(L("Your details go straight into Spotify's own login page inside this app. The password is never saved.",
                           "Deine Daten gehen direkt in Spotifys eigene Login-Seite in dieser App. Das Passwort wird nie gespeichert."))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                    Spacer(minLength: 20)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .opacity(flow.showPage ? 0 : 1)
            .allowsHitTesting(!flow.showPage)

            pagePanel
        }
        .foregroundStyle(.white)
        .tint(Color.brand)
        .animation(.smooth(duration: 0.32), value: flow.showPage)
        .animation(.smooth(duration: 0.25), value: flow.stage)
        .onChange(of: flow.stage) { _, s in
            if s == .code { focus = .code }
            if s == .done { onDone() }
        }
        .onAppear {
            if flow.stage == .done { flow.cancel() }        // fresh start after logging out
            focus = user.isEmpty ? .user : .password
        }
    }

    // MARK: Pieces

    private var header: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(look.brandStyle)
                .symbolEffect(.variableColor.iterative, isActive: flow.busy)
                .frame(width: 92, height: 92)
                .glass(Circle(), shadow: true)
            Text("SpotiWebLite").font(.system(size: 34, weight: .heavy, design: .rounded))
            Text(L("Log in with your Spotify account", "Mit deinem Spotify-Konto anmelden"))
                .font(.callout).foregroundStyle(.white.opacity(0.75))
        }
    }

    private var card: some View {
        VStack(spacing: 0) {
            fieldRow("person.fill") {
                TextField("", text: $user, prompt: Text(L("Email or username", "E-Mail oder Benutzername")).foregroundStyle(.white.opacity(0.45)))
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .user)
                    .onSubmit { focus = .password }
            }
            Divider().overlay(.white.opacity(0.12)).padding(.leading, 52)
            fieldRow("lock.fill") {
                Group {
                    if reveal {
                        TextField("", text: $password, prompt: Text(L("Password", "Passwort")).foregroundStyle(.white.opacity(0.45)))
                    } else {
                        SecureField("", text: $password, prompt: Text(L("Password", "Passwort")).foregroundStyle(.white.opacity(0.45)))
                    }
                }
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit(login)
                Button { reveal.toggle() } label: {
                    Image(systemName: reveal ? "eye.slash.fill" : "eye.fill").foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(BubbleButtonStyle())
            }
            if flow.stage == .code {
                Divider().overlay(.white.opacity(0.12)).padding(.leading, 52)
                fieldRow("number") {
                    TextField("", text: $code, prompt: Text(L("Code from Spotify's email", "Code aus Spotifys E-Mail")).foregroundStyle(.white.opacity(0.45)))
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numberPad)
                        .focused($focus, equals: .code)
                        .onChange(of: code) { _, c in if c.filter(\.isNumber).count == 6 { flow.submit(code: c) } }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .glass(RoundedRectangle(cornerRadius: 26, style: .continuous), shadow: true)
        .disabled(flow.busy)
    }

    private func fieldRow<Content: View>(_ icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(look.brandStyle)
                .frame(width: 24)
            content()
        }
        .font(.body.weight(.medium))
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    private var message: (String, Bool)? {
        switch flow.stage {
        case .failed(let m): return (m, true)
        case .code: return (L("Spotify sent you a code by email – enter it above.", "Spotify hat dir einen Code per E-Mail geschickt – gib ihn oben ein."), false)
        case .working: return (L("Logging in…", "Anmelden…"), false)
        default: return nil
        }
    }

    private func messageView(_ m: (String, Bool)) -> some View {
        Label(m.0, systemImage: m.1 ? "exclamationmark.triangle.fill" : "info.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(m.1 ? Color(red: 1, green: 0.45, blue: 0.45) : .white.opacity(0.8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
    }

    private var canLogin: Bool {
        flow.stage == .code ? code.filter(\.isNumber).count >= 6
            : !user.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    private var primaryButton: some View {
        Button(action: login) {
            HStack(spacing: 10) {
                if flow.busy { ProgressView().tint(.black) }
                Text(flow.stage == .code ? L("Confirm code", "Code bestätigen") : L("Log in", "Anmelden"))
                    .font(.headline.weight(.bold))
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(look.brandStyle, in: Capsule())
            .opacity(canLogin || flow.busy ? 1 : 0.5)
        }
        .buttonStyle(BubbleButtonStyle())
        .disabled(!canLogin || flow.busy)
    }

    private var secondary: some View {
        VStack(spacing: 4) {
            Button { focus = nil; flow.openPage() } label: {
                Label(L("Other ways (Google, Apple, Facebook, phone)", "Andere Wege (Google, Apple, Facebook, Telefon)"), systemImage: "ellipsis.circle")
                    .font(.subheadline.weight(.semibold))
                    .padding(.vertical, 10)
            }
            .buttonStyle(BubbleButtonStyle())
            Button { focus = nil; flow.skip(); onDone() } label: {
                Text(L("Continue without account", "Ohne Konto weiter"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.65))
                    .padding(.vertical, 6)
            }
            .buttonStyle(BubbleButtonStyle())
        }
    }

    /// Spotify's page: invisible while we fill it in, full screen when the user is needed.
    private var pagePanel: some View {
        VStack(spacing: 0) {
            if flow.showPage {
                HStack {
                    Button { flow.closePage() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(BubbleButtonStyle())
                    .glass(Circle(), interactive: true)
                    Spacer()
                    Text("accounts.spotify.com").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            LoginPageHost()
                .clipShape(RoundedRectangle(cornerRadius: flow.showPage ? 22 : 0, style: .continuous))
                .padding(.horizontal, flow.showPage ? 8 : 0)
        }
        .frame(width: flow.showPage ? nil : 2, height: flow.showPage ? nil : 2)
        .frame(maxWidth: flow.showPage ? .infinity : nil, maxHeight: flow.showPage ? .infinity : nil)
        .opacity(flow.showPage ? 1 : 0.02)           // never fully hidden: WebKit would slow the page down
        .allowsHitTesting(flow.showPage)
        .background { if flow.showPage { Color.black.opacity(0.6).ignoresSafeArea() } }
    }

    private func login() {
        guard canLogin, !flow.busy else { return }
        focus = nil
        if flow.stage == .code { flow.submit(code: code) } else { code = ""; flow.start(user: user, password: password) }
    }
}

private struct LoginPageHost: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { LoginFlow.shared.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
