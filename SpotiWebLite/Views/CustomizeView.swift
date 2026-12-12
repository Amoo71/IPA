import SwiftUI
import UIKit

/// Themes, navigation, add-ons and data — everything that's customizable.
struct CustomizeView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmLogout = false
    @State private var cacheCleared = false
    @State private var structureCopied = false

    var body: some View {
        @Bindable var look = Appearance.shared
        NavigationStack {
            Form {
                Section {
                    Toggle("Desktop-Version", isOn: $look.desktopMode)
                    if look.desktopMode {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Zoom")
                                Spacer()
                                Text("\(Int(look.desktopZoom * 100)) %").foregroundStyle(.secondary).monospacedDigit()
                            }
                            Slider(value: $look.desktopZoom, in: 0.4...1.0, step: 0.05)
                        }
                    }
                } header: {
                    Text("Seite")
                } footer: {
                    Text(look.desktopMode
                         ? "Volle Spotify-Desktopseite inkl. Bibliothek. Weniger Zoom = mehr Platz, kleinere Schrift."
                         : "Mobile Spotify-Seite – leichter, aber ohne volle Bibliothek.")
                }

                Section {
                    Picker("Spotify-Look", selection: $look.webTheme) {
                        ForEach(WebTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Spotify-Look")
                } footer: {
                    switch look.webTheme {
                    case .original: Text("Spotify unverändert – am sparsamsten.")
                    case .oled: Text("Echtes Schwarz – spart Akku auf OLED-Displays.")
                    case .glass: Text("Spotify wird durchsichtig, dein animierter Hintergrund scheint durch.")
                    }
                }

                if look.webTheme == .glass {
                    Section("Hintergrund") {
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
                }

                Section {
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
                    Toggle("Auch in Spotify statt Grün", isOn: $look.useAccent)
                } header: {
                    Text("Akzentfarbe")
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
                    if look.nav == .floating || look.nav == .fixed {
                        Toggle("Beschriftungen anzeigen", isOn: $look.showLabels)
                    }
                } header: {
                    Text("Navigation")
                }

                Section {
                    NavigationLink {
                        AddonsView()
                    } label: {
                        LabeledContent {
                            Text("\(AddonStore.shared.enabledCount) aktiv")
                        } label: {
                            Label("Add-ons & Themes", systemImage: "puzzlepiece.extension.fill")
                        }
                    }
                } footer: {
                    Text("Userstyles (CSS), Userskripte und Chrome-Erweiterungen (.zip/.crx).")
                }

                Section {
                    Toggle("Sperrbildschirm-Steuerung", isOn: $look.lockScreen)
                } header: {
                    Text("Wiedergabe")
                } footer: {
                    Text("Titel, Cover und Steuerung auf dem Sperrbildschirm und im Kontrollzentrum.")
                }

                Section {
                    Button(cacheCleared ? "Cache geleert ✓" : "Cache leeren") {
                        Task {
                            await WebPlayer.shared.clearCache()
                            cacheCleared = true
                        }
                    }
                    Button("Abmelden & alle Daten löschen", role: .destructive) { confirmLogout = true }
                } header: {
                    Text("Daten")
                }

                Section {
                    Button(structureCopied ? "Seitenstruktur kopiert ✓" : "Seitenstruktur kopieren") {
                        Task {
                            UIPasteboard.general.string = await WebPlayer.shared.dumpStructure()
                            structureCopied = true
                        }
                    }
                } header: {
                    Text("Fehlersuche")
                } footer: {
                    Text("Kopiert den HTML-Aufbau der aktuellen Spotify-Seite: Elemente, Beschriftungen und Positionen, keine Passwörter oder Cookies. Im Chat einfügen, damit Anpassungen genau passen.")
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                } footer: {
                    Text("SpotiWebLite zeigt den offiziellen Spotify-Webplayer mit eigener Oberfläche. Kein offizielles Spotify-Produkt.")
                }
            }
            .navigationTitle("Anpassen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .confirmationDialog("Abmelden und alle Spotify-Daten in der App löschen?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Abmelden & löschen", role: .destructive) {
                    Task { await WebPlayer.shared.logoutAndClear() }
                    dismiss()
                }
            }
        }
        .tint(Color.brand)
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
