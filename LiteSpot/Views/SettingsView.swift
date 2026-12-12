import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(AuthManager.self) private var auth
    @Environment(SpotifyAPI.self) private var api
    @Environment(\.dismiss) private var dismiss
    @State private var user: SUser?
    @State private var showWebSetup = false

    var body: some View {
        @Bindable var look = Appearance.shared
        NavigationStack {
            Form {
                Section("Theme") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(ThemeKind.allCases) { theme in
                                ThemeCard(theme: theme, selected: look.theme == theme)
                                    .onTapGesture { withAnimation(.snappy) { look.theme = theme } }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    if look.theme != .oled {
                        VStack(alignment: .leading) {
                            Text("Intensität").font(.subheadline)
                            Slider(value: $look.intensity, in: 0.4...1.6)
                        }
                    }
                    Toggle("Effekte im Stromsparmodus pausieren", isOn: $look.pauseInLowPower)
                }

                Section("Akzentfarbe") {
                    HStack(spacing: 14) {
                        ForEach(AccentChoice.allCases) { a in
                            Circle()
                                .fill(a.color)
                                .frame(width: 32, height: 32)
                                .overlay(Circle().stroke(.white, lineWidth: look.accent == a ? 3 : 0))
                                .onTapGesture { look.accent = a }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    ForEach(NavStyle.allCases) { style in
                        Button { withAnimation(.snappy) { look.nav = style } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: style.icon)
                                    .font(.title3)
                                    .frame(width: 30)
                                    .foregroundStyle(Color.brand)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(style.title).foregroundStyle(.primary)
                                    Text(style.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if look.nav == style { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                            }
                        }
                    }
                    Toggle("Beschriftungen anzeigen", isOn: $look.showLabels)
                    Toggle("Beim Scrollen automatisch einziehen", isOn: $look.autoHideBar)
                } header: {
                    Text("Navigation")
                }

                Section {
                    Picker("Abspielen über", selection: Binding(get: { player.mode }, set: { player.setMode($0) })) {
                        Text("Eingebaute Engine").tag(PlayerStore.Mode.engine)
                        Text("Spotify-App (Fallback)").tag(PlayerStore.Mode.remote)
                    }
                    HStack {
                        Text("Status")
                        Spacer()
                        statusLabel
                    }
                    Picker("Qualität", selection: Binding(get: { player.engine.quality }, set: { player.engine.setQuality($0) })) {
                        ForEach(Engine.Quality.allCases) { Text($0.label).tag($0) }
                    }
                    Button("Audio testen (kurzer Ton)") { AudioOutput.shared.testTone() }
                    Button("Neu verbinden") { player.engine.start(token: nil) }
                    NavigationLink("Engine-Log") { EngineLogView() }
                } header: {
                    Text("Wiedergabe")
                } footer: {
                    if player.mode == .remote {
                        Text("Strom sparen mit der Spotify-App: Playlists dort herunterladen (dann wird nichts gestreamt), wenn möglich WLAN statt Mobilfunk nutzen und Streaming-Qualität im Mobilnetz senken. LiteSpot darf beim Hören geschlossen sein – Steuerung dann über den Sperrbildschirm.")
                    } else {
                        Text("Gespielte Songs werden lokal zwischengespeichert (max. 1 GB), damit Wiederholungen kein Netz brauchen. Lautstärke über die iPhone-Tasten.")
                    }
                }

                Section {
                    LabeledContent("Verbindung", value: auth.hasWebClient ? "Eigene Client ID" : "Gemeinsam (kann drosseln)")
                    Button(auth.hasWebClient ? "Client ID ändern" : "Eigene Client ID einrichten") { showWebSetup = true }
                    if auth.hasWebClient {
                        Button("Eigene Client ID trennen", role: .destructive) { auth.disconnectWebClient(); api.clearCache() }
                    }
                } header: {
                    Text("Startseite, Suche & Bibliothek")
                } footer: {
                    Text("Spotify drosselt die gemeinsame Kennung stark (Fehler 429). Mit deiner eigenen Client ID hast du ein eigenes Kontingent.")
                }

                Section {
                    if let name = user?.displayName { LabeledContent("Angemeldet als", value: name) }
                    Button("Abmelden", role: .destructive) {
                        player.engine.logout()
                        auth.logout()
                        dismiss()
                    }
                } header: {
                    Text("Konto")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .task { user = try? await api.me() }
            .sheet(isPresented: $showWebSetup) { WebSetupView(asSheet: true) }
            .onChange(of: look.signature) { _, _ in look.save() }
        }
        .tint(Color.brand)
    }

    @ViewBuilder private var statusLabel: some View {
        if player.mode == .remote {
            Text(player.remoteDevice ?? "Spotify-App").foregroundStyle(.secondary)
        } else {
            engineStatusLabel
        }
    }

    @ViewBuilder private var engineStatusLabel: some View {
        switch player.engine.status {
        case .off: Text("Aus").foregroundStyle(.secondary)
        case .connecting: Text("Verbinde …").foregroundStyle(.secondary)
        case .ready: Label("Bereit", systemImage: "checkmark.circle.fill").foregroundStyle(Color.brand)
        case .error: Label("Fehler", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }
}

private struct ThemeCard: View {
    let theme: ThemeKind
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                LinearGradient(colors: theme.swatch, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: theme.icon).font(.title2).foregroundStyle(.white.opacity(0.9))
            }
            .frame(width: 96, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(selected ? Color.brand : .clear, lineWidth: 3))
            Text(theme.title).font(.caption.weight(.semibold))
            Text(theme.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 96)
        .contentShape(Rectangle())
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
