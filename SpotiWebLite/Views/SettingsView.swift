import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// All customization, grouped into pages.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private var look: Appearance { .shared }
    private var updater: Updater { .shared }

    var body: some View {
        NavigationStack {
            Form {
                if updater.available || updater.needsRestart || updater.busy {
                    Section {
                        UpdateInstallButton(title: L("Install update (build \(updater.latest ?? 0))", "Update installieren (Build \(updater.latest ?? 0))"))
                    }
                }

                Section {
                    link(L("Spotify look & background", "Spotify-Look & Hintergrund"), "paintbrush.pointed.fill", .pink) { LookSettings() }
                    link(L("Navigation bar", "Navigationsleiste"), "dock.rectangle", .blue) { NavSettings() }
                    link("Liquid Glass", "drop.halffull", .cyan) { GlassSettings() }
                    link(L("Page", "Seite"), "macwindow", .indigo) { PageSettings() }
                    link("Player", "play.rectangle.fill", .purple) { PlayerSettings() }
                    link(L("Mini player", "Mini-Player"), "rectangle.bottomhalf.inset.filled", .purple,
                         value: look.miniCustom ? "✓" : nil) { MiniPlayerSettings() }
                    link("Wallpaper", "photo.on.rectangle.angled", .mint,
                         value: look.backgroundSource == .wallpaper ? "✓" : nil) { WallpaperBrowser() }
                } header: {
                    Text(L("Look & feel", "Aussehen"))
                }

                Section {
                    link(L("Add-ons & themes", "Add-ons & Themes"), "puzzlepiece.extension.fill", .orange,
                         value: "\(AddonStore.shared.enabledCount)") { AddonsView() }
                    link(L("Library", "Bibliothek"), "books.vertical.fill", .green) { LibrarySettings() }
                    link(L("Lists & dividers", "Listen & Trennlinien"), "list.bullet.rectangle", .green,
                         value: look.sepOn ? "✓" : nil) { ListSettings() }
                    link(L("Playback", "Wiedergabe"), "play.circle.fill", .red,
                         value: SleepTimer.shared.endDate == nil ? nil : "⏾") { PlaybackSettings() }
                }

                Section {
                    link(L("General", "Allgemein"), "gearshape.fill", .gray, value: look.language.title) { GeneralSettings() }
                    if Updater.supported {
                        link("Updates", "arrow.down.circle.fill", .teal, value: updater.available ? "1" : nil) { UpdateSettings() }
                    }
                    link(L("Data & troubleshooting", "Daten & Fehlersuche"), "wrench.and.screwdriver.fill", .brown) { DataSettings() }
                }

                Section {
                } footer: {
                    Text("SpotiWebLite 3.2 · Build \(updater.current)\n" + L("Shows the official Spotify web player with its own interface. Not an official Spotify product.",
                                                                     "Zeigt den offiziellen Spotify-Webplayer mit eigener Oberfläche. Kein offizielles Spotify-Produkt."))
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
            .navigationTitle(L("Customize", "Anpassen"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done", "Fertig")) { dismiss() } }
            }
        }
        .tint(Color.brand)
    }

    private func link<D: View>(_ title: String, _ icon: String, _ color: Color, value: String? = nil,
                               @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                Spacer()
                if let value { Text(value).foregroundStyle(.secondary) }
            }
        }
    }
}

// MARK: - Look

private struct LookSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Picker(L("Spotify look", "Spotify-Look"), selection: $look.webTheme) {
                    ForEach(WebTheme.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                switch look.webTheme {
                case .original: Text(L("Spotify unchanged – the lightest option.", "Spotify unverändert – am sparsamsten."))
                case .oled: Text(L("True black – saves battery on OLED screens.", "Echtes Schwarz – spart Akku auf OLED-Displays."))
                case .glass: Text(L("Spotify turns see-through and your animated background shows through.", "Spotify wird durchsichtig, dein animierter Hintergrund scheint durch."))
                }
            }

            Section {
                HStack(spacing: 12) {
                    ForEach(AccentChoice.allCases) { a in
                        Circle()
                            .fill(a.color)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: !look.autoTheme && look.accentHex.uppercased() == a.hex ? 3 : 0))
                            .onTapGesture { AutoTheme.setEnabled(false); look.accentHex = a.hex }
                    }
                }
                .padding(.vertical, 4)
                Toggle(isOn: Binding(get: { look.autoTheme }, set: { AutoTheme.setEnabled($0) })) {
                    Label(L("Auto theme from background", "Auto-Theme vom Hintergrund"), systemImage: "wand.and.stars")
                }
                ColorPicker(L("Own colour", "Eigene Farbe"), selection: Binding(
                    get: { look.brandColor }, set: { AutoTheme.setEnabled(false); look.accentHex = $0.cssHex }), supportsOpacity: false)
                Toggle(L("Gradient", "Verlauf"), isOn: $look.accentGradient)
                if look.accentGradient {
                    ColorPicker(L("Second colour", "Zweite Farbe"), selection: Binding(
                        get: { look.brand2Color }, set: { AutoTheme.setEnabled(false); look.accent2Hex = $0.cssHex }), supportsOpacity: false)
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.brandStyle).frame(height: 26)
                }
                Toggle(L("Use it in Spotify instead of green", "Auch in Spotify statt Grün"), isOn: $look.useAccent)
            } header: {
                Text(L("Accent colour", "Akzentfarbe"))
            } footer: {
                Text(L("Used for the bar, selection, player, library and switches. Auto theme takes the colours from your wallpaper (or animated background) and also tints Spotify itself.",
                       "Für Leiste, Auswahl, Player, Bibliothek und Schalter. Auto-Theme nimmt die Farben deines Wallpapers (oder animierten Hintergrunds) und färbt auch Spotify selbst."))
            }

            Section {
                NavigationLink { WallpaperBrowser() } label: {
                    LabeledContent(L("Wallpaper sources", "Wallpaper-Quellen"),
                                   value: look.backgroundSource == .wallpaper ? (WallpaperStore.shared.wallpaper(look.wallpaperID)?.name ?? "–") : L("Off", "Aus"))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(ThemeKind.allCases) { theme in
                            ThemeCard(theme: theme, selected: look.backgroundSource == .animated && look.theme == theme)
                                .onTapGesture { withAnimation(.snappy) { look.theme = theme; look.backgroundSource = .animated } }
                        }
                    }
                    .padding(.vertical, 6)
                }
                if look.theme != .oled {
                    sliderRow(L("Intensity", "Intensität"), value: $look.intensity, range: 0.4...1.6, step: 0.1, percent: true)
                    Picker(L("Frame rate", "Bildrate"), selection: $look.frameRate) {
                        Text("30 Hz").tag(30.0)
                        Text("60 Hz").tag(60.0)
                        Text("120 Hz").tag(120.0)
                    }
                    .pickerStyle(.segmented)
                }
                Toggle(L("Pause effects in Low Power Mode", "Effekte im Stromsparmodus pausieren"), isOn: $look.pauseInLowPower)
            } header: {
                Text(L("Animated background", "Animierter Hintergrund"))
            } footer: {
                Text(look.webTheme == .glass
                     ? L("120 Hz is smoothest on ProMotion screens and uses a bit more battery.", "120 Hz ist auf ProMotion-Displays am flüssigsten und braucht etwas mehr Akku.")
                     : L("Visible with the Glass look.", "Sichtbar mit dem Glass-Look."))
            }
        }
        .navigationTitle(L("Look", "Aussehen"))
    }
}

// MARK: - Navigation bar

private struct NavSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                ForEach(NavStyle.allCases) { style in
                    Button { withAnimation(.snappy) { look.nav = style } } label: {
                        HStack(spacing: 14) {
                            Image(systemName: style.icon).font(.title3).frame(width: 30).foregroundStyle(Color.brand)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(style.title).foregroundStyle(.primary)
                                Text(style.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if look.nav == style { Image(systemName: "checkmark").foregroundStyle(Color.brand) }
                        }
                    }
                }
            } header: {
                Text(L("Style", "Stil"))
            }

            if look.nav != .spotify {
                Section {
                    NavigationLink(L("Order & visible items", "Reihenfolge & Einträge")) { NavOrderSettings() }
                    Toggle(L("Show labels", "Beschriftungen anzeigen"), isOn: $look.showLabels)
                    if look.nav == .floating {
                        Toggle(L("Search as separate circle", "Suche als eigener Kreis"), isOn: $look.searchCircle)
                        Toggle(L("Customize as separate circle", "Anpassen als eigener Kreis"), isOn: $look.customizeCircle)
                        Toggle(L("Swipe across the bar to switch", "Über die Leiste wischen zum Wechseln"), isOn: $look.swipeSelect)
                        Toggle(L("Collapse while scrolling", "Beim Scrollen einklappen"), isOn: $look.navAutoCollapse)
                    }
                    if look.nav == .gestures {
                        Toggle(L("Menu on the left edge", "Menü am linken Rand"), isOn: $look.drawerLeft)
                    }
                } header: {
                    Text(L("Items", "Einträge"))
                } footer: {
                    Text(L("Tip: long-press the bar to open these settings.", "Tipp: Leiste lange drücken öffnet diese Einstellungen."))
                }

                Section {
                    FillEditor(fill: $look.barFill, allowsCover: false)
                    if look.barFill.kind != .none {
                        sliderRow(L("Strength", "Stärke"), value: $look.barFillOpacity, range: 0.1...1, step: 0.05, percent: true)
                    }
                } header: {
                    Text(L("Bar colour", "Leistenfarbe"))
                }

                Section {
                    sliderRow(L("Size", "Größe"), value: $look.barScale, range: 0.8...1.25, step: 0.05, percent: true)
                    if look.nav.hasBottomBar {
                        sliderRow(L("Height above bottom", "Abstand nach unten"), value: $look.barOffset, range: -10...40, step: 1, unit: " pt")
                    }
                } header: {
                    Text(L("Size & position", "Größe & Position"))
                }
            } else {
                Section {
                    Toggle(L("Menu on the left edge", "Menü am linken Rand"), isOn: $look.drawerLeft)
                }
            }
        }
        .navigationTitle(L("Navigation bar", "Navigationsleiste"))
    }
}

private struct NavOrderSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        List {
            Section {
                ForEach(look.navOrder) { k in
                    HStack(spacing: 12) {
                        Image(systemName: k.icon).frame(width: 26).foregroundStyle(Color.brand)
                        Text(k.title)
                        Spacer()
                        Toggle("", isOn: Binding(get: { !look.isHidden(k) }, set: { look.setHidden(k, !$0) }))
                            .labelsHidden()
                    }
                }
                .onMove { from, to in look.navOrder.move(fromOffsets: from, toOffset: to) }
            } footer: {
                Text(L("Drag to reorder. “Other Spotify items” are extras like Premium.", "Ziehen zum Sortieren. „Weitere Spotify-Einträge“ sind Extras wie Premium."))
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(L("Order", "Reihenfolge"))
    }
}

// MARK: - Liquid glass

private struct GlassSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                GlassPreview()
            }

            Section {
                Picker(L("Glass", "Glas"), selection: $look.glassStyle) {
                    ForEach(GlassStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker(L("Frost (older iOS & mini player)", "Mattierung (älteres iOS & Mini-Player)"), selection: $look.glassMaterial) {
                    ForEach(GlassMaterial.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L("Reacts to touch", "Reagiert auf Berührung"), isOn: $look.glassInteractive)
            } header: {
                Text(L("Material", "Material"))
            } footer: {
                Text(L("Real Liquid Glass needs iOS 26 or newer; older systems use the frosted material.",
                       "Echtes Liquid Glass braucht iOS 26 oder neuer; ältere Systeme nutzen das matte Material."))
            }

            Section {
                Picker(L("Colour", "Farbe"), selection: $look.glassTintSource) {
                    ForEach(GlassTintSource.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if look.glassTintSource == .custom {
                    ColorPicker(L("Tint colour", "Tönungsfarbe"), selection: Binding(
                        get: { Color(cssHex: look.glassTintHex) ?? .white }, set: { look.glassTintHex = $0.cssHex }), supportsOpacity: false)
                }
                sliderRow(L("Strength", "Stärke"), value: $look.glassTint, range: 0...0.6, step: 0.02, percent: true)
            } header: {
                Text(L("Tint", "Tönung"))
            }

            Section {
                sliderRow(L("Rim light", "Lichtkante"), value: $look.glassRim, range: 0...1, step: 0.05, percent: true)
                if look.glassRim > 0.01 {
                    sliderRow(L("Rim width", "Kantenbreite"), value: $look.glassRimWidth, range: 0.5...3, step: 0.25, unit: " pt")
                }
                Toggle(L("Gloss on top", "Glanz oben"), isOn: $look.glassSheen)
            } header: {
                Text(L("Edges & gloss", "Kanten & Glanz"))
            }

            Section {
                Toggle(L("Shadow", "Schatten"), isOn: $look.glassShadow)
                if look.glassShadow {
                    sliderRow(L("Darkness", "Dunkelheit"), value: $look.glassShadowStrength, range: 0.05...0.7, step: 0.01, percent: true)
                    sliderRow(L("Softness", "Weichheit"), value: $look.glassShadowRadius, range: 2...36, step: 1, unit: " pt")
                }
            } header: {
                Text(L("Shadow", "Schatten"))
            }

            Section {
                Toggle(L("Rounded bar instead of capsule", "Abgerundete Leiste statt Kapsel"), isOn: $look.barRounded)
                if look.barRounded {
                    sliderRow(L("Corner radius", "Eckenradius"), value: $look.barRadius, range: 4...32, step: 1, unit: " pt")
                }
                sliderRow(L("Melt together", "Verschmelzen"), value: $look.glassMorph, range: 0...40, step: 1, unit: " pt")
                Picker(L("Selection", "Auswahl"), selection: $look.selection) {
                    ForEach(SelectionStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                sliderRow(L("Bounciness", "Federung"), value: $look.bounce, range: 0...0.6, step: 0.02, percent: true)
            } header: {
                Text(L("Shape & motion", "Form & Bewegung"))
            } footer: {
                Text(L("“Melt together”: how close glass shapes have to be to flow into each other (iOS 26).",
                       "„Verschmelzen“: wie nah sich Glasformen kommen müssen, um ineinanderzufließen (iOS 26)."))
            }

            Section {
                ForEach(GlassSurface.configurable) { place in
                    Toggle(isOn: Binding(get: { look.glassOn(place) }, set: { look.setGlass(place, $0) })) {
                        Label(place.title, systemImage: place.icon)
                    }
                }
                if GlassSurface.configurable.contains(where: { !look.glassOn($0) }) {
                    sliderRow(L("Solid surface opacity", "Deckkraft fester Flächen"), value: $look.glassSolidOpacity, range: 0.5...1, step: 0.02, percent: true)
                }
            } header: {
                Text(L("Glass on", "Glas bei"))
            } footer: {
                Text(L("Places switched off get a solid dark surface. The mini player's glass is set under Mini player and follows frost and tint from here.",
                       "Ausgeschaltete Stellen bekommen eine feste dunkle Fläche. Das Glas des Mini-Players stellst du unter Mini-Player ein; es folgt Mattierung und Tönung von hier."))
            }
        }
        .navigationTitle("Liquid Glass")
    }
}

private struct GlassPreview: View {
    @State private var on = 0
    var body: some View {
        let look = Appearance.shared
        let shape = look.barRounded ? AnyShape(RoundedRectangle(cornerRadius: CGFloat(look.barRadius), style: .continuous)) : AnyShape(Capsule())
        ZStack {
            LinearGradient(colors: ThemeKind.aurora.swatch, startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.white.opacity(0.5)).frame(width: 70).offset(x: -70, y: -24).blur(radius: 2)
            Image(systemName: "music.note").font(.system(size: 54, weight: .black)).foregroundStyle(.white.opacity(0.6)).offset(x: 80, y: -10)
            GlassContainer {
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach(0..<3) { i in
                            Button { withAnimation(look.spring) { on = i } } label: {
                                Image(systemName: ["house.fill", "books.vertical.fill", "magnifyingglass"][i])
                                    .foregroundStyle(on == i ? look.brandStyle : AnyShapeStyle(Color.white))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background { if on == i && look.selection != .dot { Capsule().fill(Color.brand.opacity(0.22)) } }
                            }
                            .buttonStyle(BubbleButtonStyle())
                        }
                    }
                    .padding(4)
                    .glass(shape, interactive: true, shadow: true, surface: .bar)
                    Image(systemName: "paintpalette.fill")
                        .frame(width: 52, height: 52)
                        .glass(Circle(), interactive: true, shadow: true, surface: .buttons)
                }
            }
            .padding(.horizontal, 22)
            .offset(y: 26)
        }
        .foregroundStyle(.white)
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .listRowInsets(EdgeInsets())
    }
}

// MARK: - Page

private struct PageSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Toggle(L("Desktop version", "Desktop-Version"), isOn: $look.desktopMode)
                if look.desktopMode {
                    sliderRow(L("Page size", "Seitengröße"), value: $look.desktopZoom, range: 0.4...1.0, step: 0.05, percent: true)
                } else {
                    sliderRow(L("Page size", "Seitengröße"), value: $look.mobileZoom, range: 0.7...1.2, step: 0.05, percent: true)
                }
            } footer: {
                Text(look.desktopMode
                     ? L("Full Spotify desktop site. Smaller size = more room, smaller text.", "Volle Spotify-Desktopseite. Kleiner = mehr Platz, kleinere Schrift.")
                     : L("Mobile Spotify site – lighter.", "Mobile Spotify-Seite – leichter."))
            }

            Section {
                Toggle(L("Hide footer & “Install app” buttons", "Fußzeile & „App installieren“ ausblenden"), isOn: $look.cleanPage)
                Picker(L("Status bar area", "Bereich oben"), selection: $look.strip) {
                    ForEach(StripMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L("Tap on a song always plays it", "Tipp auf einen Song spielt ihn immer"), isOn: $look.tapPlays)
                Toggle(L("Swipe from the left edge to go back", "Vom linken Rand wischen = zurück"), isOn: $look.backSwipe)
            } header: {
                Text(L("Clean-up & gestures", "Aufräumen & Gesten"))
            }

            Section {
                Picker(L("Open at launch", "Beim Start öffnen"), selection: $look.startPage) {
                    ForEach(StartPage.allCases) { Text($0.title).tag($0) }
                }
            }
        }
        .navigationTitle(L("Page", "Seite"))
    }
}

// MARK: - Lists

private struct ListSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section { ListPreview() }

            Section {
                Toggle(L("Divider lines", "Trennlinien"), isOn: $look.sepOn)
                if look.sepOn {
                    Picker(L("Style", "Stil"), selection: $look.sepStyle) {
                        ForEach(LineStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    sliderRow(L("Thickness", "Dicke"), value: $look.sepThickness, range: 0.33...3, step: 0.17, unit: " pt")
                    Picker(L("Colour", "Farbe"), selection: $look.sepColor) {
                        ForEach(LineColor.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if look.sepColor == .custom {
                        ColorPicker(L("Line colour", "Linienfarbe"), selection: Binding(
                            get: { Color(cssHex: look.sepHex) ?? .white }, set: { look.sepHex = $0.cssHex }), supportsOpacity: false)
                    }
                    sliderRow(L("Visibility", "Sichtbarkeit"), value: $look.sepOpacity, range: 0.04...1, step: 0.02, percent: true)
                    sliderRow(L("Indent from left", "Einzug von links"), value: $look.sepInset, range: 0...90, step: 2, unit: " pt")
                    Toggle(L("In the library", "In der Bibliothek"), isOn: $look.sepLibrary)
                    Toggle(L("In Spotify (albums, playlists, home, search)", "In Spotify (Alben, Playlists, Startseite, Suche)"), isOn: $look.sepSpotify)
                }
            } header: {
                Text(L("Dividers", "Trennlinien"))
            } footer: {
                Text(L("Thin lines between songs, albums and playlists. Tip: an indent the size of the cover makes the line start at the title.",
                       "Dünne Linien zwischen Songs, Alben und Playlists. Tipp: ein Einzug so groß wie das Cover lässt die Linie beim Titel beginnen."))
            }

            Section {
                sliderRow(L("Row spacing", "Zeilenabstand"), value: $look.listSpacing, range: 0...24, step: 1, unit: " pt")
                Toggle(L("Spacing also in Spotify (mobile page)", "Abstand auch in Spotify (mobile Seite)"), isOn: $look.listSpacingSpotify)
                sliderRow(L("Size", "Größe"), value: $look.listScale, range: 0.8...1.3, step: 0.05, percent: true)
            } header: {
                Text(L("Spacing & scale", "Abstände & Skalierung"))
            } footer: {
                Text(L("Size scales text and covers in the library. Spotify's page itself is scaled under Page → zoom.",
                       "Größe skaliert Text und Cover in der Bibliothek. Spotifys Seite selbst skalierst du unter Seite → Zoom."))
            }

            Section {
                Picker(L("Layout", "Darstellung"), selection: $look.libLayout) {
                    ForEach(LibraryLayout.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                sliderRow(L("Cover size", "Cover-Größe"), value: $look.libCover, range: 36...80, step: 2, unit: " pt")
                sliderRow(L("Cover corners", "Cover-Ecken"), value: $look.libCoverRadius, range: 0...26, step: 1, unit: " pt")
                Toggle(L("Second line (owner, artist…)", "Zweite Zeile (Ersteller, Künstler…)"), isOn: $look.libSubtitles)
                Toggle(L("Play symbol", "Play-Symbol"), isOn: $look.libPlayIcon)
            } header: {
                Text(L("Library rows", "Bibliotheks-Zeilen"))
            }
        }
        .navigationTitle(L("Lists", "Listen"))
    }
}

private struct ListPreview: View {
    var body: some View {
        let look = Appearance.shared
        let k = CGFloat(look.listScale)
        let names = [("Night Drive", "Playlist · 42"), ("Blue Hour", L("Album · Various", "Album · Diverse")), ("Late Bloom", "Single · 2026")]
        VStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                HStack(spacing: 12 * k) {
                    RoundedRectangle(cornerRadius: CGFloat(look.libCoverRadius), style: .continuous)
                        .fill(LinearGradient(colors: [ThemeKind.allCases[i % ThemeKind.allCases.count].swatch.first ?? .purple, .black],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: CGFloat(look.libCover) * k * 0.8, height: CGFloat(look.libCover) * k * 0.8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.0).font(.system(size: 16 * k, weight: .semibold))
                        if look.libSubtitles { Text(n.1).font(.system(size: 12 * k)).foregroundStyle(.secondary) }
                    }
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5 + CGFloat(look.listSpacing) / 2)
                .overlay(alignment: .bottom) {
                    if look.sepOn && i < names.count - 1 { Divider_(inset: CGFloat(look.sepInset)) }
                }
            }
        }
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .listRowInsets(EdgeInsets())
        .foregroundStyle(.white)
    }
}

// MARK: - Mini player

private struct MiniPlayerSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                sliderRow(L("Distance to the bar", "Abstand zur Leiste"), value: $look.miniGap, range: 0...40, step: 1, unit: " pt")
            } footer: {
                Text(L("How far Spotify's mini player sits above our bar.", "Wie weit Spotifys Mini-Player über unserer Leiste sitzt."))
            }
            Section {
                Toggle(L("Customize look", "Aussehen anpassen"), isOn: $look.miniCustom)
                if look.miniCustom {
                    Picker(L("Background", "Hintergrund"), selection: $look.miniBackground) {
                        ForEach(MiniBackground.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    sliderRow(L("Player corners", "Player-Ecken"), value: $look.miniRadius, range: 0...32, step: 1, unit: " pt")
                    sliderRow(L("Overall size", "Gesamtgröße"), value: $look.miniScale, range: 0.85...1.1, step: 0.01, percent: true)
                    sliderRow(L("Cover corners (40 = round)", "Cover-Ecken (40 = rund)"), value: $look.miniCoverRadius, range: 0...40, step: 1, unit: " pt")
                    sliderRow(L("Cover size", "Cover-Größe"), value: $look.miniCoverScale, range: 0.7...1.4, step: 0.05, percent: true)
                    sliderRow(L("Text size", "Textgröße"), value: $look.miniTextScale, range: 0.8...1.3, step: 0.05, percent: true)
                    sliderRow(L("Side margin", "Seitenabstand"), value: $look.miniInset, range: 0...28, step: 1, unit: " pt")
                    Toggle(L("Shadow", "Schatten"), isOn: $look.miniShadow)
                }
            } footer: {
                Text(L("It stays Spotify's own mini player – only its shape and background change. Tap or swipe it up to open the player.",
                       "Es bleibt Spotifys eigener Mini-Player – nur Form und Hintergrund ändern sich. Antippen oder hochwischen öffnet den Player."))
            }
        }
        .navigationTitle(L("Mini player", "Mini-Player"))
    }
}

/// Download + install in the app; afterwards only "Restart".
private struct UpdateInstallButton: View {
    let title: String

    var body: some View {
        let u = Updater.shared
        switch u.phase {
        case .downloading(let p):
            HStack {
                Text(L("Downloading…", "Wird geladen…"))
                Spacer()
                ProgressView(value: p).frame(width: 120)
            }
        case .installing:
            HStack { Text(L("Installing…", "Wird installiert…")); Spacer(); ProgressView() }
        case .ready:
            Button { Task { await u.restart() } } label: {
                Label(L("Restart to finish (build \(u.pendingBuild ?? 0))", "Neustart zum Abschließen (Build \(u.pendingBuild ?? 0))"),
                      systemImage: "arrow.clockwise.circle.fill").fontWeight(.semibold)
            }
        case .failed(let m):
            VStack(alignment: .leading, spacing: 6) {
                Text(m).font(.footnote).foregroundStyle(.red)
                Button(L("Try again", "Nochmal versuchen")) { Task { await u.install() } }
            }
        case .idle:
            Button { Task { await u.install() } } label: {
                Label(title, systemImage: "arrow.down.circle.fill").fontWeight(.semibold)
            }
        }
    }
}

/// Spotify login of the web player (our own login screen).
private struct AccountSection: View {
    @State private var loggedIn: Bool?
    @State private var confirmLogout = false

    var body: some View {
        Section {
            LabeledContent("Spotify", value: loggedIn == nil ? "…" : (loggedIn! ? L("Logged in", "Angemeldet") : L("Not logged in", "Nicht angemeldet")))
            if loggedIn == true {
                Button(L("Log out", "Abmelden"), role: .destructive) { confirmLogout = true }
            } else {
                Button(L("Log in", "Anmelden")) { LoginFlow.shared.requested = true }
            }
        } header: {
            Text(L("Account", "Konto"))
        } footer: {
            Text(L("The login is kept across updates.", "Der Login bleibt bei Updates erhalten."))
        }
        .task { loggedIn = await LoginFlow.hasSession() }
        .confirmationDialog(L("Log out of Spotify?", "Von Spotify abmelden?"), isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(L("Log out", "Abmelden"), role: .destructive) {
                Task {
                    await WebPlayer.shared.logoutAndClear()
                    SessionBackup.clear()
                    loggedIn = false
                    UserDefaults.standard.set(false, forKey: "login.skipped")
                    LoginFlow.shared.requested = true
                }
            }
        }
    }
}

private struct LibraryTabSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        List {
            Section {
                ForEach(look.libraryTabs) { t in
                    HStack {
                        Text(t.title)
                        Spacer()
                        Toggle("", isOn: Binding(get: { !look.libraryHiddenTabs.contains(t) }, set: { on in
                            look.libraryHiddenTabs.removeAll { $0 == t }
                            if !on { look.libraryHiddenTabs.append(t) }
                        }))
                        .labelsHidden()
                    }
                }
                .onMove { from, to in look.libraryTabs.move(fromOffsets: from, toOffset: to) }
            } footer: {
                Text(L("Drag to reorder. The first tab opens first.", "Ziehen zum Sortieren. Der erste Tab öffnet zuerst."))
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(L("Library tabs", "Bibliotheks-Tabs"))
    }
}

// MARK: - Player

private struct PlayerSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Toggle(L("SpotiWebLite player", "SpotiWebLite-Player"), isOn: $look.nativePlayer)
            } footer: {
                Text(L("Tapping Spotify's mini player opens this customizable player instead of Spotify's.",
                       "Ein Tipp auf Spotifys Mini-Player öffnet diesen anpassbaren Player statt Spotifys."))
            }
            Section {
                FillEditor(fill: $look.playerFill, allowsCover: true)
                Toggle(L("Blurred cover underneath", "Verschwommenes Cover darunter"), isOn: $look.playerBlur)
            } header: {
                Text(L("Background", "Hintergrund"))
            }
            Section {
                Picker(L("Buttons", "Knöpfe"), selection: $look.playerButtons) {
                    ForEach(PlayerButtons.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker(L("Colour", "Farbe"), selection: $look.playerTint) {
                    ForEach(PlayerTint.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle(L("Volume & AirPlay", "Lautstärke & AirPlay"), isOn: $look.playerVolume)
            } header: {
                Text(L("Controls", "Steuerung"))
            }
            Section {
                sliderRow(L("Size", "Größe"), value: $look.artworkScale, range: 0.6...1.0, step: 0.02, percent: true)
                sliderRow(L("Corners", "Ecken"), value: $look.artworkRadius, range: 0...60, step: 1, unit: " pt")
                Toggle(L("Shadow", "Schatten"), isOn: $look.artworkShadow)
            } header: {
                Text("Cover")
            }
            Section {
                Button(L("Open player", "Player öffnen")) { WebPlayer.shared.showPlayer = true }
            }
        }
        .navigationTitle("Player")
    }
}

/// Off / colour / gradient / accent / cover colours, with colours and direction.
private struct FillEditor: View {
    @Binding var fill: FillStyle
    var allowsCover: Bool

    var body: some View {
        let kinds = FillStyle.Kind.allCases.filter { allowsCover || $0 != .cover }
        Picker(L("Fill", "Füllung"), selection: $fill.kind) {
            ForEach(kinds) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        if fill.kind == .solid || fill.kind == .gradient {
            ColorPicker(fill.kind == .solid ? L("Colour", "Farbe") : L("First colour", "Erste Farbe"),
                        selection: Binding(get: { Color(cssHex: fill.c1) ?? .black }, set: { fill.c1 = $0.cssHex }))
        }
        if fill.kind == .gradient {
            ColorPicker(L("Second colour", "Zweite Farbe"),
                        selection: Binding(get: { Color(cssHex: fill.c2) ?? .black }, set: { fill.c2 = $0.cssHex }))
        }
        if fill.kind == .gradient || fill.kind == .accent || fill.kind == .cover {
            sliderRow(L("Direction", "Richtung"), value: $fill.angle, range: 0...360, step: 15, unit: "°")
        }
        if let style = fill.style() {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(style).frame(height: 26)
        }
    }
}

// MARK: - Library

private struct LibrarySettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        let account = SpotifyAccount.shared
        Form {
            Section {
                Picker(L("Opens", "Öffnet"), selection: $look.libraryOpen) {
                    ForEach(LibraryOpen.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                NavigationLink { LibraryTabSettings() } label: {
                    LabeledContent(L("Tabs & order", "Tabs & Reihenfolge"),
                                   value: look.visibleLibraryTabs.map(\.title).joined(separator: " · "))
                }
            } header: {
                Text(L("Layout", "Aufbau"))
            }
            Section {
                FillEditor(fill: $look.libraryFill, allowsCover: false)
                sliderRow(L("Background opacity", "Hintergrund-Deckkraft"), value: $look.panelOpacity, range: 0.6...1.0, step: 0.02, percent: true)
            } header: {
                Text(L("Look", "Aussehen"))
            } footer: {
                Text(L("With a wallpaper the library shows its home part; its dimming is set under Wallpaper.",
                       "Mit einem Wallpaper zeigt die Bibliothek dessen Home-Teil; das Abdunkeln stellst du unter Wallpaper ein."))
            }
            Section {
                LabeledContent(L("Own Spotify app", "Eigene Spotify-App"), value: account.connected ? L("Connected", "Verbunden") : L("Not connected", "Nicht verbunden"))
                if account.canLoad {
                    Button(L("Refresh library", "Bibliothek neu laden")) { Task { await LibraryStore.shared.refresh() } }
                }
                if account.connected {
                    Button(L("Disconnect own app", "Eigene App trennen"), role: .destructive) { account.disconnect() }
                } else {
                    ConnectCard().listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            } header: {
                Text(L("Account", "Konto"))
            } footer: {
                Text(L("The library loads with your own Spotify developer app (free). Its client ID and sign-in stay saved, also through updates. Spotify asks for a new sign-in every 6 months.",
                       "Die Bibliothek lädt über deine eigene Spotify-Entwickler-App (kostenlos). Client-ID und Anmeldung bleiben gespeichert, auch über Updates. Spotify verlangt alle 6 Monate eine neue Anmeldung."))
            }
        }
        .navigationTitle(L("Library", "Bibliothek"))
    }
}

// MARK: - Playback

private struct PlaybackSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        let timer = SleepTimer.shared
        Form {
            Section {
                Toggle(L("Lock screen controls", "Sperrbildschirm-Steuerung"), isOn: $look.lockScreen)
            } footer: {
                Text(L("Title, cover and controls on the lock screen and in Control Center.",
                       "Titel, Cover und Steuerung auf dem Sperrbildschirm und im Kontrollzentrum."))
            }
            Section {
                if let end = timer.endDate {
                    HStack {
                        Text(L("Stops at", "Stoppt um"))
                        Spacer()
                        Text(end, style: .time).foregroundStyle(.secondary)
                    }
                    Button(L("Cancel timer", "Timer abbrechen"), role: .destructive) { timer.cancel() }
                }
                ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                    Button("\(m) min") { timer.start(minutes: m) }
                }
            } header: {
                Text(L("Sleep timer", "Schlaf-Timer"))
            }
        }
        .navigationTitle(L("Playback", "Wiedergabe"))
    }
}

// MARK: - General

private struct GeneralSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Picker(L("Language", "Sprache"), selection: $look.language) {
                    ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
                }
                Toggle(L("Haptics", "Haptik"), isOn: $look.haptics)
            }
            AccountSection()
        }
        .navigationTitle(L("General", "Allgemein"))
    }
}

// MARK: - Updates

private struct UpdateSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        let u = Updater.shared
        Form {
            Section {
                LabeledContent(L("Installed", "Installiert"), value: "Build \(u.current)")
                LabeledContent(L("Newest", "Neueste"), value: u.latest.map { "Build \($0)" } ?? "–")
                if u.available || u.needsRestart || u.busy {
                    UpdateInstallButton(title: L("Install update", "Update installieren"))
                }
                Button {
                    Task { await u.check(force: true) }
                } label: {
                    HStack {
                        Text(L("Check now", "Jetzt prüfen"))
                        if u.checking { Spacer(); ProgressView() }
                    }
                }
                if let e = u.error { Text(e).font(.footnote).foregroundStyle(.red) }
            } footer: {
                Text(u.inPlace
                     ? L("The update is downloaded and installed right here. Afterwards only a restart is needed – LiveContainer opens SpotiWebLite again by itself, your login stays.",
                         "Das Update wird direkt hier geladen und installiert. Danach ist nur ein Neustart nötig – LiveContainer öffnet SpotiWebLite von selbst wieder, dein Login bleibt.")
                     : L("The update is downloaded here. Then pick your sideload app (SideStore, AltStore, Feather …) in the share sheet to install it.", "Das Update wird hier geladen. Wähle danach im Teilen-Menü deine Sideload-App (SideStore, AltStore, Feather …) zum Installieren."))
            }
            Section {
                Toggle(L("Check automatically", "Automatisch prüfen"), isOn: $look.autoUpdate)
                if look.autoUpdate {
                    Toggle(L("Install automatically", "Automatisch installieren"), isOn: $look.autoInstallUpdates)
                }
            }
        }
        .navigationTitle("Updates")
    }
}

// MARK: - Data

private struct DataSettings: View {
    @State private var exportDoc: SettingsDocument?
    @State private var showExport = false
    @State private var showImport = false
    @State private var backupMessage: String?
    @State private var cacheCleared = false
    @State private var copied = false
    @State private var confirmLogout = false
    @State private var confirmReset = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                Button {
                    if let d = SettingsBackup.snapshot() { exportDoc = SettingsDocument(data: d); showExport = true }
                } label: {
                    Label(L("Export settings", "Einstellungen exportieren"), systemImage: "square.and.arrow.up")
                }
                Button { showImport = true } label: {
                    Label(L("Import settings", "Einstellungen importieren"), systemImage: "square.and.arrow.down")
                }
                if let backupMessage { Text(backupMessage).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text(L("Settings backup", "Einstellungs-Backup"))
            } footer: {
                Text(L("Everything you set up – look, bar, glass, lists, player, wallpaper sources, library client ID. It is also saved automatically and carried over through updates and reinstalls.",
                       "Alles, was du eingestellt hast – Look, Leiste, Glas, Listen, Player, Wallpaper-Quellen, Bibliotheks-Client-ID. Wird außerdem automatisch gesichert und bei Updates und Neuinstallationen übernommen."))
            }
            Section {
                Button(cacheCleared ? L("Cache cleared ✓", "Cache geleert ✓") : L("Clear cache", "Cache leeren")) {
                    Task { await WebPlayer.shared.clearCache(); cacheCleared = true }
                }
                Button(L("Sign out & delete all data", "Abmelden & alle Daten löschen"), role: .destructive) { confirmLogout = true }
                Button(L("Reset all settings", "Alle Einstellungen zurücksetzen"), role: .destructive) { confirmReset = true }
            } header: {
                Text(L("Data", "Daten"))
            }
            Section {
                Button(copied ? L("Page structure copied ✓", "Seitenstruktur kopiert ✓") : L("Copy page structure", "Seitenstruktur kopieren")) {
                    Task {
                        UIPasteboard.general.string = await WebPlayer.shared.dumpStructure()
                        copied = true
                    }
                }
            } header: {
                Text(L("Troubleshooting", "Fehlersuche"))
            } footer: {
                Text(L("Copies the HTML outline of the current Spotify page (elements, labels, positions – no passwords or cookies) to paste into a chat.",
                       "Kopiert den HTML-Aufbau der aktuellen Spotify-Seite (Elemente, Beschriftungen, Positionen – keine Passwörter oder Cookies) zum Einfügen in einen Chat."))
            }
            Section {
                let log = LoadLog.lines
                if log.isEmpty { Text(L("Nothing yet", "Noch nichts")).foregroundStyle(.secondary) }
                ForEach(Array(log.prefix(8).enumerated()), id: \.offset) { Text($0.element).font(.caption.monospaced()).foregroundStyle(.secondary) }
                if !log.isEmpty {
                    Button(L("Copy log", "Protokoll kopieren")) { UIPasteboard.general.string = LoadLog.lines.joined(separator: "\n") }
                }
            } header: {
                Text(L("Page reloads", "Neu geladen"))
            } footer: {
                Text(L("When and why Spotify's page was loaded again. Stays on this device.", "Wann und warum Spotifys Seite neu geladen wurde. Bleibt auf diesem Gerät."))
            }
        }
        .navigationTitle(L("Data", "Daten"))
        .fileExporter(isPresented: $showExport, document: exportDoc, contentType: .json,
                      defaultFilename: "SpotiWebLite-Settings") { result in
            if case .success = result { backupMessage = L("Settings exported ✓", "Einstellungen exportiert ✓") }
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let n = try SettingsBackup.importAndApply(try Data(contentsOf: url))
                backupMessage = L("\(n) settings imported ✓", "\(n) Einstellungen importiert ✓")
            } catch {
                backupMessage = error.localizedDescription
            }
        }
        .confirmationDialog(L("Sign out and delete all Spotify data in the app?", "Abmelden und alle Spotify-Daten in der App löschen?"),
                            isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(L("Sign out & delete", "Abmelden & löschen"), role: .destructive) {
                Task {
                    await WebPlayer.shared.logoutAndClear()
                    SessionBackup.clear()
                    UserDefaults.standard.set(false, forKey: "login.skipped")
                    LoginFlow.shared.requested = true
                }
                dismiss()
            }
        }
        .confirmationDialog(L("Reset all settings?", "Alle Einstellungen zurücksetzen?"), isPresented: $confirmReset, titleVisibility: .visible) {
            Button(L("Reset", "Zurücksetzen"), role: .destructive) { Appearance.shared.resetAll() }
        }
    }
}

// MARK: - Shared rows

private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                       percent: Bool = false, unit: String = "") -> some View {
    VStack(alignment: .leading, spacing: 4) {
        HStack {
            Text(title)
            Spacer()
            Text(percent ? "\(Int((value.wrappedValue * 100).rounded())) %" : (step < 1 ? String(format: "%.2f", value.wrappedValue) : "\(Int(value.wrappedValue.rounded()))") + unit)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        Slider(value: value, in: range, step: step)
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
