import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AuthManager.self) private var auth
    @Environment(\.dismiss) private var dismiss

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
                    LabeledContent("Lokale Dateien", value: "\(LocalFileManager.shared.tracks.count) Songs")
                    LabeledContent("Quelle", value: "Audius + Lokale Dateien")
                } header: {
                    Text("Wiedergabe")
                } footer: {
                    Text("Lautstärke über die iPhone-Tasten. Lokale Dateien über Bibliothek → Dateien importieren hinzufügen.")
                }

                Section {
                    Toggle("Glass-Look für Spotify Web", isOn: Binding(
                        get: { SpotifyWebEngine.shared.glassTheme },
                        set: { SpotifyWebEngine.shared.glassTheme = $0 }))
                    NavigationLink("Eigenes CSS / Userstyle") { CustomCSSView() }
                } header: {
                    Text("Spotify Web")
                } footer: {
                    Text("Chrome-Add-ons laufen auf iOS nicht, aber die meisten Spotify-Themes sind nur CSS. Füg den CSS-Code eines Userstyles hier ein.")
                }

                Section {
                    if auth.isLoggedIn {
                        LabeledContent("Spotify", value: "Verbunden")
                        Button("Spotify trennen", role: .destructive) {
                            auth.logout()
                        }
                    } else {
                        LabeledContent("Spotify", value: "Nicht verbunden")
                        Text("Verbinde Spotify in der Bibliothek, um Playlists zu importieren.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Konto")
                } footer: {
                    Text("Spotify-Login wird nur für Playlist-Import benötigt. Musik läuft über lokale Dateien und Audius.")
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    Link("Audius", destination: URL(string: "https://audius.co")!)
                } header: {
                    Text("Info")
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onChange(of: look.signature) { _, _ in look.save() }
        }
        .tint(Color.brand)
    }
}

private struct CustomCSSView: View {
    @State private var text = SpotifyWebEngine.shared.customCSS

    var body: some View {
        VStack(spacing: 0) {
            TextEditor(text: $text)
                .font(.caption.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .padding(10)
        }
        .navigationTitle("Eigenes CSS")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Einfügen") { if let s = UIPasteboard.general.string { text = s } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Anwenden") { SpotifyWebEngine.shared.customCSS = text }
            }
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
