import SwiftUI

struct LoginView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(PlayerStore.self) private var player

    var body: some View {
        ZStack {
            ThemeBackground(paused: false)
            VStack(alignment: .leading, spacing: 22) {
                Spacer()
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Color.brand)
                VStack(alignment: .leading, spacing: 8) {
                    Text("LiteSpot")
                        .font(.system(size: 44, weight: .heavy))
                    Text("Deine Musik. Schnell, leicht, sparsam.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Button {
                    Task {
                        if let token = await auth.login() {
                            player.engine.start(token: token)
                        }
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

                Text("Einmal anmelden – danach spielt LiteSpot direkt auf deinem iPhone, ohne Spotify-App. Benötigt Spotify Premium.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer().frame(height: 30)
            }
            .padding(28)
        }
        .tint(Color.brand)
    }
}
