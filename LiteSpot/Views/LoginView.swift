import SwiftUI

/// Spotify login sheet — optional, only for playlist import.
struct LoginView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                ThemeBackground(paused: false)
                VStack(alignment: .leading, spacing: 22) {
                    Spacer()
                    Image(systemName: "music.note.list")
                        .font(.system(size: 54))
                        .foregroundStyle(Color.brand)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Spotify verbinden")
                            .font(.system(size: 34, weight: .heavy))
                        Text("Importiere deine Playlists und finde die Songs auf Audius oder in deinen Dateien.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        Task {
                            _ = await auth.login()
                            if auth.isLoggedIn { dismiss() }
                        }
                    } label: {
                        HStack {
                            if auth.isBusy { ProgressView().tint(.black) }
                            Text("Mit Spotify anmelden").fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 17)
                        .foregroundStyle(.black)
                        .background(Color.brand, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(auth.isBusy)

                    if let err = auth.errorMessage {
                        Text(err).font(.footnote).foregroundStyle(.red)
                    }

                    Text("Der Login wird nur für den Playlist-Import gebraucht. Musik läuft über lokale Dateien und Audius – kein Spotify Premium nötig.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer().frame(height: 30)
                }
                .padding(28)
            }
            .tint(Color.brand)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }
}
