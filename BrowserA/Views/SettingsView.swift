import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

/// All customization, grouped into pages. Shown inside a NavigationStack.
struct SettingsView: View {
    private var look: Appearance { .shared }
    private var updater: Updater { .shared }

    var body: some View {
        Form {
            if updater.available || updater.needsRestart || updater.busy {
                Section { UpdateInstallButton(title: L("Install update (build \(updater.latest ?? 0))", "Update installieren (Build \(updater.latest ?? 0))")) }
            }
            Section(L("Look & feel", "Aussehen")) {
                link(L("Colours & background", "Farben & Hintergrund"), "paintbrush.pointed.fill", .pink) { LookSettings() }
                link("Wallpaper", "photo.on.rectangle.angled", .mint, value: look.backgroundSource == .wallpaper ? "✓" : nil) { WallpaperBrowser() }
                link(L("Address bar", "Adressleiste"), "dock.rectangle", .blue) { BarSettings() }
                link("Liquid Glass", "drop.halffull", .cyan) { GlassSettings() }
                link(L("Start page", "Startseite"), "house.fill", .indigo) { StartSettings() }
                link("Tabs", "square.on.square", .indigo) { TabSettings() }
            }
            Section(L("Websites", "Websites")) {
                link("Dark Mode", "moon.fill", .purple, value: look.darkWhen.title) { DarkSettings() }
                link(L("Desktop modes & page", "Desktop-Modi & Seite"), "desktopcomputer", .blue, value: look.deviceMode.title) { PageSettings() }
                link(L("Search & browsing", "Suche & Surfen"), "magnifyingglass", .gray, value: look.searchEngine.title) { BrowseSettings() }
                link("Add-ons & Themes", "puzzlepiece.extension.fill", .orange, value: "\(AddonStore.shared.enabledCount)") { AddonsView() }
            }
            Section(L("Features", "Funktionen")) {
                link(L("Video player", "Video-Player"), "play.rectangle.fill", .red) { PlayerSettings() }
                link(L("Games", "Spiele"), "gamecontroller.fill", .green) { GameSettings() }
                link("Downloads & Torrents", "arrow.down.circle.fill", .teal) { LoadSettings() }
                link(L("Passwords & passkeys", "Passwörter & Passkeys"), "key.fill", .yellow) { VaultSettings() }
                link("Cleaner & Nuke", "flame.fill", .red) { CleanerView() }
            }
            Section {
                link(L("General", "Allgemein"), "gearshape.fill", .gray, value: look.language.title) { GeneralSettings() }
                if Updater.supported { link("Updates", "arrow.down.app.fill", .teal, value: updater.available ? "1" : nil) { UpdateSettings() } }
            } footer: {
                Text("BrowserA \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · Build \(updater.current)").frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(L("Customize", "Anpassen"))
    }

    private func link<D: View>(_ title: String, _ icon: String, _ color: Color, value: String? = nil, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink { destination().navigationBarTitleDisplayMode(.inline) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 29, height: 29)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                Spacer()
                if let value { Text(value).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}

private func hexBinding(_ b: Binding<String>, _ def: Color) -> Binding<Color> { Binding(get: { Color(cssHex: b.wrappedValue) ?? def }, set: { b.wrappedValue = $0.cssHex }) }

// MARK: - Look

private struct LookSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                HStack(spacing: 12) {
                    ForEach(AccentChoice.allCases) { a in
                        Circle().fill(a.color).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: !look.autoTheme && look.accentHex.uppercased() == a.hex ? 3 : 0))
                            .onTapGesture { AutoTheme.setEnabled(false); look.accentHex = a.hex }
                    }
                }
                .padding(.vertical, 4)
                Toggle(isOn: Binding(get: { look.autoTheme }, set: { AutoTheme.setEnabled($0) })) { Label(L("Auto theme from background", "Auto-Theme vom Hintergrund"), systemImage: "wand.and.stars") }
                ColorPicker(L("Own colour", "Eigene Farbe"), selection: Binding(get: { look.brandColor }, set: { AutoTheme.setEnabled(false); look.accentHex = $0.cssHex }), supportsOpacity: false)
                Toggle(L("Gradient", "Verlauf"), isOn: $look.accentGradient)
                if look.accentGradient {
                    ColorPicker(L("Second colour", "Zweite Farbe"), selection: Binding(get: { look.brand2Color }, set: { AutoTheme.setEnabled(false); look.accent2Hex = $0.cssHex }), supportsOpacity: false)
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.brandStyle).frame(height: 26)
                }
                Toggle(L("Tint forms and buttons of websites", "Formulare und Schalter von Websites färben"), isOn: $look.useAccent)
            } header: { Text(L("Accent colour", "Akzentfarbe")) }

            Section {
                NavigationLink { WallpaperBrowser() } label: { LabeledContent(L("Wallpaper sources", "Wallpaper-Quellen"), value: look.backgroundSource == .wallpaper ? (WallpaperStore.shared.wallpaper(look.wallpaperID)?.name ?? "–") : L("Off", "Aus")) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(ThemeKind.allCases) { theme in
                            ThemeCard(theme: theme, selected: look.backgroundSource == .animated && look.theme == theme).onTapGesture { withAnimation(.snappy) { look.theme = theme; look.backgroundSource = .animated } }
                        }
                    }
                    .padding(.vertical, 6)
                }
                if look.theme != .oled {
                    sliderRow(L("Intensity", "Intensität"), value: $look.intensity, range: 0.4...1.6, step: 0.1, percent: true)
                    Picker(L("Frame rate", "Bildrate"), selection: $look.frameRate) { Text("30 Hz").tag(30.0); Text("60 Hz").tag(60.0); Text("120 Hz").tag(120.0) }.pickerStyle(.segmented)
                }
                Toggle(L("Pause effects in Low Power Mode", "Effekte im Stromsparmodus pausieren"), isOn: $look.pauseInLowPower)
            } header: { Text(L("Background", "Hintergrund")) } footer: { Text(L("Only runs while it can be seen: start page, tab overview and with Glass pages.", "Läuft nur, wenn man ihn sieht: Startseite, Tab-Übersicht und mit Glass-Seiten.")) }

            Section {
                Toggle(L("Glass pages", "Glass-Seiten"), isOn: $look.glassPages)
                Picker(L("Behind the clock", "Hinter der Uhr"), selection: $look.strip) { ForEach(StripMode.allCases) { Text($0.title).tag($0) } }
            } footer: { Text(L("Glass pages: websites turn see-through and your background shines through. Doesn't suit every site.", "Glass-Seiten: Websites werden durchsichtig und dein Hintergrund scheint durch. Passt nicht zu jeder Seite.")) }
        }
        .navigationTitle(L("Look", "Aussehen"))
    }
}

// MARK: - Bar

private struct BarSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section(L("Style", "Stil")) {
                ForEach(BarStyle.allCases) { s in
                    Button { withAnimation(.snappy) { look.barStyle = s } } label: {
                        HStack(spacing: 14) { Image(systemName: s.icon).font(.title3).frame(width: 30).foregroundStyle(Color.brand); Text(s.title).foregroundStyle(.primary); Spacer(); if look.barStyle == s { Image(systemName: "checkmark").foregroundStyle(Color.brand) } }
                    }
                }
            }
            Section(L("Buttons", "Knöpfe")) {
                NavigationLink { ButtonPicker(title: L("Left", "Links"), list: $look.barLeft) } label: { preview(L("Left", "Links"), look.barLeft) }
                NavigationLink { ButtonPicker(title: L("Right", "Rechts"), list: $look.barRight) } label: { preview(L("Right", "Rechts"), look.barRight) }
            }
            Section {
                Toggle(L("Shrink while scrolling", "Beim Scrollen verkleinern"), isOn: $look.barCollapse)
                Toggle(L("Swipe to change tabs", "Wischen wechselt den Tab"), isOn: $look.swipeTabs)
                Toggle(L("Show full address", "Ganze Adresse zeigen"), isOn: $look.barFullURL)
            } header: { Text(L("Behaviour", "Verhalten")) } footer: { Text(L("Swipe up on the bar opens the tab overview.", "Hochwischen auf der Leiste öffnet die Tab-Übersicht.")) }
            Section(L("Bar colour", "Leistenfarbe")) {
                FillEditor(fill: $look.barFill)
                if look.barFill.kind != .none { sliderRow(L("Strength", "Stärke"), value: $look.barFillOpacity, range: 0.1...1, step: 0.05, percent: true) }
            }
            Section(L("Size & position", "Größe & Position")) {
                sliderRow(L("Size", "Größe"), value: $look.barScale, range: 0.8...1.25, step: 0.05, percent: true)
                if look.barStyle == .floatingBottom { sliderRow(L("Height above bottom", "Abstand nach unten"), value: $look.barOffset, range: -8...40, step: 1, unit: " pt") }
            }
        }
        .navigationTitle(L("Address bar", "Adressleiste"))
    }
    private func preview(_ t: String, _ l: [BarButton]) -> some View { HStack { Text(t); Spacer(); ForEach(l) { Image(systemName: $0.icon).foregroundStyle(.secondary) } } }
}

private struct ButtonPicker: View {
    let title: String
    @Binding var list: [BarButton]
    var body: some View {
        List {
            Section(L("Shown (up to 5)", "Sichtbar (bis zu 5)")) {
                ForEach(list) { Label($0.title, systemImage: $0.icon) }
                    .onMove { list.move(fromOffsets: $0, toOffset: $1) }.onDelete { list.remove(atOffsets: $0) }
            }
            Section(L("More", "Weitere")) {
                ForEach(BarButton.allCases.filter { !list.contains($0) }) { k in Button { if list.count < 5 { withAnimation { list.append(k) } } } label: { HStack { Label(k.title, systemImage: k.icon).foregroundStyle(.primary); Spacer(); Image(systemName: "plus.circle.fill").foregroundStyle(.green) } } }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(title)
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
                Picker(L("Frost (older iOS)", "Mattierung (älteres iOS)"), selection: $look.glassMaterial) {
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
                Text(L("Places switched off get a solid dark surface.",
                       "Ausgeschaltete Stellen bekommen eine feste dunkle Fläche."))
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
            Image(systemName: "globe").font(.system(size: 54, weight: .black)).foregroundStyle(.white.opacity(0.6)).offset(x: 80, y: -10)
            GlassContainer {
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        ForEach(0..<3) { i in
                            Button { withAnimation(look.spring) { on = i } } label: {
                                Image(systemName: ["chevron.left", "house.fill", "square.on.square"][i])
                                    .foregroundStyle(on == i ? look.brandStyle : AnyShapeStyle(Color.white))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background { if on == i { Capsule().fill(Color.brand.opacity(0.22)) } }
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


// MARK: - Start page & tabs

private struct StartSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section(L("Clock", "Uhr")) {
                Toggle(L("Clock", "Uhr"), isOn: $look.startClock)
                if look.startClock {
                    sliderRow(L("Size", "Größe"), value: $look.clockSize, range: 36...120, step: 2, unit: " pt")
                    Picker(L("Font", "Schrift"), selection: $look.clockFont) { ForEach(ClockFont.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                }
                Toggle(L("Date", "Datum"), isOn: $look.startDate)
                TextField(L("Own text", "Eigener Text"), text: $look.startText)
            }
            Section(L("Favourites", "Favoriten")) {
                Toggle(L("Show favourites", "Favoriten zeigen"), isOn: $look.startFavs)
                if look.startFavs {
                    sliderRow(L("Columns", "Spalten"), value: $look.favColumns, range: 2...7, step: 1)
                    sliderRow(L("Size", "Größe"), value: $look.favSize, range: 40...90, step: 2, unit: " pt")
                    sliderRow(L("Corners", "Ecken"), value: $look.favRadius, range: 0...45, step: 1, unit: " pt")
                    Toggle(L("Names", "Namen"), isOn: $look.favLabels)
                    ForEach(Places.shared.favs) { p in PlaceRow(place: p) }
                        .onDelete { Places.shared.favs.remove(atOffsets: $0) }.onMove { Places.shared.favs.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            Section(L("More", "Weiteres")) {
                Toggle(L("Search field", "Suchfeld"), isOn: $look.startSearch)
                Toggle(L("Quick access", "Schnellzugriff"), isOn: $look.startStats)
                Toggle(L("Recently visited", "Zuletzt besucht"), isOn: $look.startRecent)
            }
            Section { TextField(L("Address (empty = this page)", "Adresse (leer = diese Seite)"), text: $look.homeURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL) } header: { Text(L("New tabs open", "Neue Tabs öffnen")) }
        }
        .navigationTitle(L("Start page", "Startseite"))
    }
}

private struct TabSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Picker(L("Layout", "Anordnung"), selection: $look.tabLayout) { ForEach(TabLayout.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                if look.tabLayout == .grid { sliderRow(L("Columns", "Spalten"), value: $look.tabColumns, range: 1...4, step: 1) }
                sliderRow(L("Corners", "Ecken"), value: $look.tabRadius, range: 0...40, step: 1, unit: " pt")
            }
            Section {
                Toggle(L("Open last tabs again", "Letzte Tabs wieder öffnen"), isOn: $look.restoreTabs)
                Toggle(L("Lock private tabs with Face ID", "Private Tabs mit Face ID sperren"), isOn: $look.lockPrivate)
            } footer: { Text(L("Tabs in the background sleep and wake up where they were – that saves memory and battery.", "Tabs im Hintergrund schlafen und wachen dort auf, wo sie waren – das spart Speicher und Akku.")) }
        }
        .navigationTitle("Tabs")
    }
}

// MARK: - Websites

private struct DarkSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Picker(L("Websites dark", "Websites dunkel"), selection: $look.darkWhen) { ForEach(DarkWhen.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle(L("Leave dark sites as they are", "Dunkle Seiten so lassen"), isOn: $look.darkSkipDark)
            } footer: { Text(L("Recolours every site by itself, with the engine of the Dark Reader add-on and its corrections for thousands of sites. Can be set per site in the menu.", "Färbt jede Seite von selbst um, mit der Technik des Add-ons Dark Reader und seinen Korrekturen für tausende Seiten. Pro Seite im Menü einstellbar.")) }
            Section(L("Fine tuning", "Feineinstellung")) {
                sliderRow(L("Brightness", "Helligkeit"), value: $look.darkBrightness, range: 50...130, step: 5, unit: " %")
                sliderRow(L("Contrast", "Kontrast"), value: $look.darkContrast, range: 50...130, step: 5, unit: " %")
                sliderRow(L("Warm tone", "Warmer Ton"), value: $look.darkSepia, range: 0...60, step: 5, unit: " %")
                ColorPicker(L("Background", "Hintergrund"), selection: hexBinding($look.darkBg, .black), supportsOpacity: false)
                ColorPicker("Text", selection: hexBinding($look.darkText, .white), supportsOpacity: false)
                HStack { Button("OLED") { look.darkBg = "#000000"; look.darkText = "#E8E6E3" }; Spacer(); Button("Dark Reader") { look.darkBg = "#121416"; look.darkText = "#E8E6E3"; look.darkBrightness = 100; look.darkContrast = 95; look.darkSepia = 0 }; Spacer(); Button(L("Night blue", "Nachtblau")) { look.darkBg = "#0B1020"; look.darkText = "#DDE4F5" } }.buttonStyle(.borderless)
            }
            let l = SiteStore.shared.sites.filter { $0.value.dark != nil }.keys.sorted()
            if !l.isEmpty { Section(L("Sites with their own setting", "Seiten mit eigener Einstellung")) { ForEach(l, id: \.self) { k in HStack { Text(k); Spacer(); Text(SiteStore.shared.sites[k]?.dark == true ? L("Dark", "Dunkel") : L("Off", "Aus")).foregroundStyle(.secondary) } }.onDelete { i in for x in i { SiteStore.shared.edit(URL(string: "https://" + l[x])) { $0.dark = nil } } } } }
        }
        .navigationTitle("Dark Mode")
    }
}

private struct PageSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                ForEach(DeviceMode.allCases) { m in
                    Button { look.deviceMode = m } label: {
                        HStack(spacing: 14) { Image(systemName: m.icon).font(.title3).frame(width: 30).foregroundStyle(Color.brand); VStack(alignment: .leading, spacing: 1) { Text(m.title).foregroundStyle(.primary); Text(m.detail).font(.caption).foregroundStyle(.secondary) }; Spacer(); if look.deviceMode == m { Image(systemName: "checkmark").foregroundStyle(Color.brand) } }
                    }
                }
                if look.deviceMode == .custom {
                    sliderRow(L("Width", "Breite"), value: $look.customWidth, range: 600...2560, step: 20, unit: " px")
                    TextField(L("Own browser name (user agent)", "Eigener Browser-Name (User-Agent)"), text: $look.customUA, axis: .vertical).font(.footnote.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            } header: { Text(L("Show websites as", "Websites zeigen als")) } footer: { Text(L("For all sites without their own setting. Per site: menu, or hold the desktop button.", "Für alle Seiten ohne eigene Einstellung. Pro Seite: Menü, oder Desktop-Knopf gedrückt halten.")) }
            Section {
                sliderRow(L("Page size", "Seitengröße"), value: $look.pageZoom, range: 0.5...2, step: 0.05, percent: true)
                Toggle("120 Hz", isOn: $look.highRefresh)
                Toggle("JavaScript", isOn: $look.javaScript)
                Toggle(L("Block pop-ups", "Pop-ups blockieren"), isOn: $look.blockPopups)
                Toggle(L("Swipe from the edge: back & forward", "Vom Rand wischen: zurück & vor"), isOn: $look.swipeNav)
            } footer: { Text(L("120 Hz and pop-ups apply to newly opened tabs.", "120 Hz und Pop-ups gelten für neu geöffnete Tabs.")) }
        }
        .navigationTitle(L("Page", "Seite"))
    }
}

private struct BrowseSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Picker(L("Search with", "Suchen mit"), selection: $look.searchEngine) { ForEach(SearchEngine.allCases) { Text($0.title).tag($0) } }
                if look.searchEngine == .custom { TextField("https://…?q=%s", text: $look.customSearch).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL) }
                Toggle(L("Suggestions while typing", "Vorschläge beim Tippen"), isOn: $look.suggest)
            } footer: { Text(L("Suggestions come from the search engine; never in private tabs.", "Vorschläge kommen von der Suchmaschine; nie in privaten Tabs.")) }
            let l = SiteStore.shared.sites.keys.sorted()
            if !l.isEmpty { Section(L("Sites with their own settings", "Seiten mit eigenen Einstellungen")) { ForEach(l, id: \.self) { k in NavigationLink(k) { SiteView(url: URL(string: "https://" + k)) } }.onDelete { $0.map { l[$0] }.forEach(SiteStore.shared.remove) } } }
        }
        .navigationTitle(L("Browsing", "Surfen"))
    }
}

// MARK: - Features

private struct PlayerSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section(L("Detection", "Erkennung")) {
                Toggle(L("Find videos by itself", "Videos automatisch erkennen"), isOn: $look.playerDetect)
                Toggle(L("Player button on the page", "Player-Knopf auf der Seite"), isOn: $look.playerPill)
                Toggle(L("Open the player when a video starts", "Player öffnen, wenn ein Video startet"), isOn: $look.playerAutoOpen)
            }
            Section {
                Toggle(L("When switching tabs", "Beim Tab-Wechsel"), isOn: $look.miniOnSwitch)
                Toggle(L("When scrolling on", "Beim Weiterscrollen"), isOn: $look.miniOnScroll)
                Toggle(L("Picture in picture when leaving the app", "Bild-in-Bild beim Verlassen der App"), isOn: $look.pipOnLeave)
                sliderRow(L("Width", "Breite"), value: $look.miniWidth, range: 150...360, step: 10, unit: " pt")
                sliderRow(L("Corners", "Ecken"), value: $look.miniRadius, range: 0...36, step: 1, unit: " pt")
            } header: { Text(L("Mini player", "Mini-Player")) }
            Section(L("Controls", "Bedienung")) {
                sliderRow(L("Skip", "Springen"), value: $look.skipSeconds, range: 5...60, step: 5, unit: " s")
                Toggle(L("Gestures", "Gesten"), isOn: $look.playerGestures)
                Toggle(L("Accent colour", "Akzentfarbe"), isOn: $look.playerAccent)
            }
            Section { FillEditor(fill: $look.playerFill) } header: { Text(L("Control panel colour", "Farbe der Bedienleiste")) } footer: { Text(L("Gestures: double-tap left/right = skip, middle = fill, hold = 2×, drag sideways = seek, down = close.", "Gesten: Doppeltippen links/rechts = springen, Mitte = füllen, halten = 2×, seitlich ziehen = spulen, runter = schließen.")) }
        }
        .navigationTitle("Player")
    }
}

private struct GameSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Toggle(L("Detect games and 3D (three.js, WebGL, WebGPU)", "Spiele und 3D erkennen (three.js, WebGL, WebGPU)"), isOn: $look.gameDetect)
                Toggle(L("Go full screen right away", "Sofort in den Vollbild gehen"), isOn: $look.gameAuto)
            } footer: { Text(L("Game mode fills the whole screen – under the Dynamic Island, without clock and home line. The faint handle at the right edge opens the controls.", "Der Spiele-Modus füllt den ganzen Bildschirm – unter der Dynamic Island, ohne Uhr und Home-Strich. Der blasse Griff am rechten Rand öffnet die Bedienung.")) }
            Section {
                Picker(L("Detail limit", "Schärfe-Grenze"), selection: $look.gameRes) { ForEach(GameRes.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle(L("Without edge smoothing (faster)", "Ohne Kantenglättung (schneller)"), isOn: $look.gameNoAA)
                Toggle(L("Show frame rate", "Bildrate zeigen"), isOn: $look.gameFPS)
            } header: { Text(L("Speed", "Tempo")) } footer: { Text(L("Lower detail means many more frames per second and less heat. Applies after reloading the game.", "Weniger Schärfe bringt viel mehr Bilder pro Sekunde und weniger Hitze. Gilt nach dem Neuladen des Spiels.")) }
            Section(L("On-screen gamepad", "Gamepad auf dem Bildschirm")) {
                Toggle(L("Show (for keyboard games)", "Zeigen (für Tastatur-Spiele)"), isOn: $look.gamePad)
                if look.gamePad { sliderRow(L("Visibility", "Sichtbarkeit"), value: $look.gamePadOpacity, range: 0.2...1, step: 0.05, percent: true) }
            }
        }
        .navigationTitle(L("Games", "Spiele"))
    }
}

private struct LoadSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                sliderRow(L("Connections per file", "Verbindungen pro Datei"), value: $look.dlParts, range: 1...16, step: 1)
                sliderRow(L("Files at once", "Dateien gleichzeitig"), value: $look.dlActive, range: 1...8, step: 1)
                Toggle(L("Ask for the name first", "Vorher nach dem Namen fragen"), isOn: $look.dlAsk)
                Toggle(L("Unpack ZIP files", "ZIP-Dateien entpacken"), isOn: $look.dlUnzip)
                Toggle(L("Go on in the background", "Im Hintergrund weiterladen"), isOn: $look.dlBackground)
            } header: { Text("Downloads") } footer: { Text(L("In the background a silent sound keeps the app awake while something loads. Uses some battery.", "Im Hintergrund hält ein lautloser Ton die App wach, solange etwas lädt. Braucht etwas Akku.")) }
            Section {
                sliderRow(L("Active at once", "Gleichzeitig aktiv"), value: $look.btActive, range: 1...10, step: 1)
                sliderRow(L("Download limit (0 = none)", "Download-Grenze (0 = keine)"), value: $look.btDownKB, range: 0...50_000, step: 500, unit: " KB/s")
                sliderRow(L("Upload limit (0 = none)", "Upload-Grenze (0 = keine)"), value: $look.btUpKB, range: 0...10_000, step: 100, unit: " KB/s")
                Toggle(L("Keep sharing when finished", "Nach dem Laden weiter teilen"), isOn: $look.btSeed)
                Toggle(L("Also on mobile data", "Auch über mobile Daten"), isOn: $look.btCellular)
            } header: { Text("Torrents") }
        }
        .navigationTitle("Downloads")
    }
}

private struct VaultSettings: View {
    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section { NavigationLink { PasswordsView() } label: { Label(L("Open passwords", "Passwörter öffnen"), systemImage: "key.fill") } }
            Section {
                Toggle(L("Save logins", "Logins speichern"), isOn: $look.pwSave)
                if look.pwSave { Toggle(L("Ask before saving", "Vor dem Speichern fragen"), isOn: $look.pwAsk) }
                Toggle(L("Fill in logins", "Logins ausfüllen"), isOn: $look.pwFill)
                Toggle("Passkeys", isOn: $look.passkeys)
            } footer: { Text(L("Passkeys are kept in BrowserA's own vault, not in iCloud Keychain. Passkeys you already have there can't be used here – create a new one for BrowserA on the website.", "Passkeys liegen in BrowserAs eigenem Tresor, nicht im iCloud-Schlüsselbund. Dort vorhandene Passkeys lassen sich hier nicht nutzen – lege auf der Website einen neuen für BrowserA an.")) }
            Section {
                Toggle(L("Face ID / code", "Face ID / Code"), isOn: $look.pwFaceID)
                sliderRow(L("Lock after leaving", "Sperren nach Verlassen"), value: $look.pwLockMinutes, range: 0...60, step: 1, unit: " min")
            }
        }
        .navigationTitle(L("Passwords", "Passwörter"))
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @State private var doc: SettingsDocument?
    @State private var export = false
    @State private var take = false
    @State private var note: String?
    @State private var reset = false

    var body: some View {
        @Bindable var look = Appearance.shared
        Form {
            Section {
                Picker(L("Language", "Sprache"), selection: $look.language) { ForEach(AppLanguage.allCases) { Text($0.title).tag($0) } }
                Toggle(L("Haptics", "Haptik"), isOn: $look.haptics)
            }
            Section {
                Button { if let d = SettingsBackup.snapshot() { doc = SettingsDocument(data: d); export = true } } label: { Label(L("Export settings", "Einstellungen exportieren"), systemImage: "square.and.arrow.up") }
                Button { take = true } label: { Label(L("Import settings", "Einstellungen importieren"), systemImage: "square.and.arrow.down") }
                if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                Button(L("Reset all settings", "Alle Einstellungen zurücksetzen"), role: .destructive) { reset = true }
            } header: { Text(L("Backup", "Sicherung")) } footer: { Text(L("Look, bar, bookmarks, favourites and site settings. Also saved automatically and kept through updates. Passwords have their own encrypted backup.", "Look, Leiste, Lesezeichen, Favoriten und Website-Einstellungen. Wird auch automatisch gesichert und bleibt bei Updates. Passwörter haben ein eigenes verschlüsseltes Backup.")) }
            Section { Text("libtorrent, Boost (BSD / BSL) · Dark Reader (MIT)").font(.footnote).foregroundStyle(.secondary) } header: { Text(L("Open source used", "Verwendete Open Source")) }
        }
        .navigationTitle(L("General", "Allgemein"))
        .fileExporter(isPresented: $export, document: doc, contentType: .json, defaultFilename: "BrowserA-Settings") { r in if case .success = r { note = L("Exported ✓", "Exportiert ✓") } }
        .fileImporter(isPresented: $take, allowedContentTypes: [.json]) { r in
            guard case .success(let u) = r else { return }
            let a = u.startAccessingSecurityScopedResource()
            defer { if a { u.stopAccessingSecurityScopedResource() } }
            do { let n = try SettingsBackup.importAndApply(try Data(contentsOf: u)); note = L("\(n) settings imported ✓", "\(n) Einstellungen importiert ✓") } catch { note = error.localizedDescription }
        }
        .confirmationDialog(L("Reset all settings?", "Alle Einstellungen zurücksetzen?"), isPresented: $reset, titleVisibility: .visible) { Button(L("Reset", "Zurücksetzen"), role: .destructive) { Appearance.shared.resetAll() } }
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
                     ? L("The update is downloaded and installed right here. Afterwards only a restart is needed – LiveContainer opens BrowserA again by itself, everything stays.",
                         "Das Update wird direkt hier geladen und installiert. Danach ist nur ein Neustart nötig – LiveContainer öffnet BrowserA von selbst wieder, alles bleibt erhalten.")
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

// MARK: - Shared

private struct FillEditor: View {
    @Binding var fill: FillStyle

    var body: some View {
        Picker(L("Fill", "Füllung"), selection: $fill.kind) {
            ForEach(FillStyle.Kind.allCases) { Text($0.title).tag($0) }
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
        if fill.kind == .gradient || fill.kind == .accent {
            sliderRow(L("Direction", "Richtung"), value: $fill.angle, range: 0...360, step: 15, unit: "°")
        }
        if let style = fill.style() {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(style).frame(height: 26)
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
