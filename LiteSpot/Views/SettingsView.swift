import SwiftUI
import UIKit

struct EngineCard: View {
    @Environment(PlayerStore.self) private var player
    private var engine: Engine { player.engine }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.title2)
                    .foregroundStyle(Color.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Direkt auf diesem iPhone abspielen").font(.headline)
                    Text("Einmal aktivieren – danach brauchst du die Spotify-App nicht mehr.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                Task { await engine.activate() }
            } label: {
                HStack {
                    if engine.isBusy || engine.status == .connecting { ProgressView().tint(.black) }
                    Text("Wiedergabe aktivieren").fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(.black)
                .background(Color.brand, in: Capsule())
            }
            .buttonStyle(.plain)
            if case .error(let msg) = engine.status {
                Text(msg).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(16)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal)
    }
}

struct SettingsView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var engine = player.engine
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Status")
                        Spacer()
                        statusLabel
                    }
                    if engine.hasCredentials {
                        Button("Engine neu verbinden") { engine.restart() }
                        Button("Wiedergabe-Login entfernen", role: .destructive) { engine.logout() }
                    } else {
                        Button("Wiedergabe aktivieren") { Task { await engine.activate() } }
                    }
                } header: {
                    Text("Wiedergabe auf diesem iPhone")
                } footer: {
                    Text("Die eingebaute Engine meldet dein iPhone als Spotify-Connect-Gerät „\(Engine.deviceName)“ an und spielt die Musik selbst ab. Bereits gehörte Songs werden lokal zwischengespeichert (max. 1 GB), damit Wiederholungen keinen Akku fürs Netz kosten.")
                }

                Section {
                    NavigationLink("Engine-Log anzeigen") { EngineLogView() }
                }

                Section("Audioqualität") {
                    Picker("Qualität", selection: $engine.quality) {
                        ForEach(Engine.Quality.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .onChange(of: engine.quality) { _, _ in engine.restart() }
                }

                Section {
                    Button("Bei Spotify abmelden", role: .destructive) {
                        player.stopPolling()
                        engine.logout()
                        auth.logout()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }

    @ViewBuilder private var statusLabel: some View {
        switch player.engine.status {
        case .off: Text("Aus").foregroundStyle(.secondary)
        case .connecting: Text("Verbinde …").foregroundStyle(.secondary)
        case .ready: Label("Bereit", systemImage: "checkmark.circle.fill").foregroundStyle(Color.brand)
        case .error: Label("Fehler", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
}

struct EngineLogView: View {
    @Environment(PlayerStore.self) private var player
    @State private var text = ""

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "Noch keine Einträge." : text)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Engine-Log")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { UIPasteboard.general.string = text } label: { Image(systemName: "doc.on.doc") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { text = player.engine.copyLog() } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .onAppear { text = player.engine.copyLog() }
    }
}
