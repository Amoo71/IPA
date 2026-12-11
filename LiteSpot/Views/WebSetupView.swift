import SwiftUI
import UIKit

/// One-time setup: connect the user's own Spotify developer app for browsing/search/library.
/// (The shared desktop client ID gets rate-limited by Spotify → HTTP 429.)
struct WebSetupView: View {
    var asSheet = false
    @Environment(AuthManager.self) private var auth
    @Environment(SpotifyAPI.self) private var api
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = UserDefaults.standard.string(forKey: "clientID") ?? ""
    @State private var copied = false

    var body: some View {
        ZStack {
            if !asSheet { ThemeBackground(paused: false) }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.system(size: 50))
                            .foregroundStyle(Color.brand)
                        Text("Noch ein Schritt")
                            .font(.largeTitle.weight(.heavy))
                        Text("Wiedergabe ist eingerichtet. Für Startseite, Suche und Bibliothek braucht LiteSpot deine eigene Spotify-Client-ID – die gemeinsame wird von Spotify gedrosselt (Fehler 429).")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, asSheet ? 10 : 50)

                    VStack(alignment: .leading, spacing: 12) {
                        step(1, "developer.spotify.com/dashboard öffnen und deine App wählen (oder neu erstellen, „Web API“ anhaken).")
                        step(2, "Unter Settings als Redirect URI genau das eintragen:")
                        Button {
                            UIPasteboard.general.string = AuthManager.webRedirect
                            copied = true
                        } label: {
                            HStack {
                                Text(AuthManager.webRedirect).font(.body.monospaced())
                                Spacer()
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            }
                            .padding(12)
                            .glass(RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                        }
                        .buttonStyle(.plain)
                        step(3, "Unter User Management deine Spotify-E-Mail hinzufügen.")
                        step(4, "Client ID kopieren und hier einfügen:")
                    }

                    TextField("Client ID", text: $clientID)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Button {
                        Task {
                            if await auth.connectWebClient(clientID) {
                                api.clearCache()
                                if asSheet { dismiss() }
                            }
                        }
                    } label: {
                        HStack {
                            if auth.isBusy { ProgressView().tint(.black) }
                            Text("Verbinden").fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .foregroundStyle(.black)
                        .background(Color.brand, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(auth.isBusy || clientID.trimmingCharacters(in: .whitespaces).isEmpty)

                    if let err = auth.errorMessage {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }

                    if !asSheet {
                        Button("Später") { auth.skipWebSetup() }
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(24)
            }
        }
        .tint(Color.brand)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .glass(Circle(), tint: Color.brand.opacity(0.35))
            Text(text).font(.subheadline)
        }
    }
}
