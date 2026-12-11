import SwiftUI
import UIKit

struct LoginView: View {
    @Environment(AuthManager.self) private var auth
    @State private var copied = false

    var body: some View {
        @Bindable var auth = auth
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Color.brand)
                    Text("LiteSpot")
                        .font(.largeTitle.weight(.heavy))
                    Text("Ein schneller, sparsamer Client für deinen Spotify-Account.")
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 40)

                VStack(alignment: .leading, spacing: 14) {
                    Text("Einmalige Einrichtung").font(.headline)
                    step(1, "Öffne developer.spotify.com/dashboard und melde dich an.")
                    step(2, "„Create app“ → Name egal, bei „Which API/SDKs“ Web API anhaken.")
                    step(3, "Als Redirect URI genau das hier eintragen:")
                    Button {
                        UIPasteboard.general.string = AuthManager.redirectURI
                        copied = true
                    } label: {
                        HStack {
                            Text(AuthManager.redirectURI).font(.body.monospaced())
                            Spacer()
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        }
                        .padding(12)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    step(4, "Speichern, dann die Client ID kopieren und unten einfügen.")
                }

                TextField("Client ID", text: $auth.clientID)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(14)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))

                Button {
                    Task { await auth.login() }
                } label: {
                    HStack {
                        if auth.isBusy { ProgressView().tint(.black) }
                        Text("Mit Spotify anmelden").fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .foregroundStyle(.black)
                    .background(Color.brand, in: Capsule())
                }
                .disabled(auth.clientID.trimmingCharacters(in: .whitespaces).isEmpty || auth.isBusy)

                if let err = auth.errorMessage {
                    Text(err).font(.footnote).foregroundStyle(.red)
                }

                Text("Hinweis: Spotify verlangt seit 2026 für eigene Developer-Apps einen Premium-Account. Die Musik selbst spielt über Spotify Connect (Spotify-App, PC, Lautsprecher).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Color.brand.opacity(0.25), in: Circle())
            Text(text).font(.subheadline)
        }
    }
}
