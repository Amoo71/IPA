import SwiftUI
import Observation

// MARK: - Language

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", german = "de"
    var id: String { rawValue }
    var title: String { self == .english ? "English" : "Deutsch" }
    static var system: AppLanguage { Locale.preferredLanguages.first?.hasPrefix("de") == true ? .german : .english }
}

/// Localized text. Views that call this re-render when the language changes.
func L(_ en: String, _ de: String) -> String {
    Appearance.shared.language == .german ? de : en
}

// MARK: - Options

enum ThemeKind: String, CaseIterable, Identifiable {
    case oled, rain, lava, aurora, stars
    var id: String { rawValue }

    var title: String {
        switch self {
        case .oled: return L("OLED black", "OLED Schwarz")
        case .rain: return L("Rain", "Regen")
        case .lava: return L("Lava lamp", "Lavalampe")
        case .aurora: return L("Aurora", "Polarlicht")
        case .stars: return L("Starry sky", "Sternenhimmel")
        }
    }

    var subtitle: String {
        switch self {
        case .oled: return L("Most efficient", "Maximal sparsam")
        case .rain: return L("Wind & rare lightning", "Wind & seltene Blitze")
        case .lava: return L("Liquid glass bubbles", "Flüssige Glasblasen")
        case .aurora: return L("Calm colour veils", "Ruhige Farbschleier")
        case .stars: return L("Twinkles & shooting stars", "Funkeln & Sternschnuppen")
        }
    }

    var icon: String {
        switch self {
        case .oled: return "moon.fill"
        case .rain: return "cloud.bolt.rain.fill"
        case .lava: return "drop.fill"
        case .aurora: return "sparkles"
        case .stars: return "star.fill"
        }
    }

    /// Colours for the static preview swatch in settings (no animation there).
    var swatch: [Color] {
        switch self {
        case .oled: return [.black, Color(white: 0.08)]
        case .rain: return [Color(red: 0.05, green: 0.08, blue: 0.12), Color(red: 0.16, green: 0.21, blue: 0.28)]
        case .lava: return [Color(red: 0.98, green: 0.42, blue: 0.16), Color(red: 0.85, green: 0.15, blue: 0.55)]
        case .aurora: return [Color(red: 0.1, green: 0.8, blue: 0.6), Color(red: 0.45, green: 0.25, blue: 0.85)]
        case .stars: return [Color(red: 0.02, green: 0.03, blue: 0.10), Color(red: 0.18, green: 0.16, blue: 0.40)]
        }
    }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case mint, ocean, rose, sunset, violet, mono
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .mint: return Color(red: 0.40, green: 0.86, blue: 0.62)
        case .ocean: return Color(red: 0.32, green: 0.66, blue: 1.0)
        case .rose: return Color(red: 1.0, green: 0.42, blue: 0.62)
        case .sunset: return Color(red: 1.0, green: 0.62, blue: 0.28)
        case .violet: return Color(red: 0.66, green: 0.50, blue: 1.0)
        case .mono: return Color(white: 0.92)
        }
    }
    /// Same colour as CSS hex, for theming the web page.
    var hex: String {
        switch self {
        case .mint: return "#66DB9E"
        case .ocean: return "#52A8FF"
        case .rose: return "#FF6B9E"
        case .sunset: return "#FF9E47"
        case .violet: return "#A880FF"
        case .mono: return "#EBEBEB"
        }
    }
}

enum GlassStyle: String, CaseIterable, Identifiable {
    case regular, clear, tinted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .regular: return L("Regular", "Normal")
        case .clear: return L("Clear", "Klar")
        case .tinted: return L("Tinted", "Getönt")
        }
    }
}

enum BackgroundSource: String, CaseIterable, Identifiable {
    case animated, wallpaper
    var id: String { rawValue }
}

enum GlassTintSource: String, CaseIterable, Identifiable {
    case accent, custom, white, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .accent: return L("Accent", "Akzent")
        case .custom: return L("Own", "Eigene")
        case .white: return L("White", "Weiß")
        case .black: return L("Black", "Schwarz")
        }
    }
}

enum GlassMaterial: String, CaseIterable, Identifiable {
    case ultraThin, thin, regular, thick
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ultraThin: return L("Airy", "Luftig")
        case .thin: return L("Thin", "Dünn")
        case .regular: return L("Normal", "Normal")
        case .thick: return L("Thick", "Dick")
        }
    }
    var material: Material {
        switch self {
        case .ultraThin: return .ultraThinMaterial
        case .thin: return .thinMaterial
        case .regular: return .regularMaterial
        case .thick: return .thickMaterial
        }
    }
    /// CSS blur radius for glass inside pages.
    var blur: Int {
        switch self { case .ultraThin: return 14; case .thin: return 22; case .regular: return 30; case .thick: return 42 }
    }
}

/// How websites themselves look.
enum PageLook: String, CaseIterable, Identifiable, Codable {
    case original, dark, glass
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .dark: return L("Dark", "Dunkel")
        case .glass: return "Glass"
        }
    }
}

/// When pages turn dark by themselves.
enum DarkWhen: String, CaseIterable, Identifiable {
    case off, always, system, night
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return L("Off", "Aus")
        case .always: return L("Always", "Immer")
        case .system: return L("With iOS", "Wie iOS")
        case .night: return L("At night", "Nachts")
        }
    }
}

enum BarStyle: String, CaseIterable, Identifiable {
    case floatingBottom, dockedBottom, floatingTop, dockedTop
    var id: String { rawValue }
    var title: String {
        switch self {
        case .floatingBottom: return L("Floating, bottom", "Schwebend, unten")
        case .dockedBottom: return L("Docked, bottom", "Fest, unten")
        case .floatingTop: return L("Floating, top", "Schwebend, oben")
        case .dockedTop: return L("Docked, top", "Fest, oben")
        }
    }
    var icon: String {
        switch self {
        case .floatingBottom: return "capsule.bottomhalf.filled"
        case .dockedBottom: return "rectangle.bottomhalf.filled"
        case .floatingTop: return "capsule.tophalf.filled"
        case .dockedTop: return "rectangle.tophalf.filled"
        }
    }
    var top: Bool { self == .floatingTop || self == .dockedTop }
    var floating: Bool { self == .floatingBottom || self == .floatingTop }
}

/// Buttons that can sit next to the address.
enum BarButton: String, CaseIterable, Identifiable, Codable {
    case back, forward, reload, home, tabs, newTab, menu, share, bookmark, desktop, dark, player, downloads, passwords, game, nuke
    var id: String { rawValue }
    var title: String {
        switch self {
        case .back: return L("Back", "Zurück")
        case .forward: return L("Forward", "Vor")
        case .reload: return L("Reload", "Neu laden")
        case .home: return L("Start page", "Startseite")
        case .tabs: return "Tabs"
        case .newTab: return L("New tab", "Neuer Tab")
        case .menu: return L("Menu", "Menü")
        case .share: return L("Share", "Teilen")
        case .bookmark: return L("Bookmark", "Lesezeichen")
        case .desktop: return L("Desktop mode", "Desktop-Modus")
        case .dark: return "Dark Mode"
        case .player: return "Player"
        case .downloads: return "Downloads"
        case .passwords: return L("Passwords", "Passwörter")
        case .game: return L("Game mode", "Spiele-Modus")
        case .nuke: return "Nuke"
        }
    }
    var icon: String {
        switch self {
        case .back: return "chevron.left"
        case .forward: return "chevron.right"
        case .reload: return "arrow.clockwise"
        case .home: return "house.fill"
        case .tabs: return "square.on.square"
        case .newTab: return "plus"
        case .menu: return "ellipsis"
        case .share: return "square.and.arrow.up"
        case .bookmark: return "bookmark.fill"
        case .desktop: return "desktopcomputer"
        case .dark: return "moon.fill"
        case .player: return "play.rectangle.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .passwords: return "key.fill"
        case .game: return "gamecontroller.fill"
        case .nuke: return "flame.fill"
        }
    }
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case google, duckduckgo, bing, brave, startpage, ecosia, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .google: return "Google"
        case .duckduckgo: return "DuckDuckGo"
        case .bing: return "Bing"
        case .brave: return "Brave Search"
        case .startpage: return "Startpage"
        case .ecosia: return "Ecosia"
        case .custom: return L("Own", "Eigene")
        }
    }
    func url(_ q: String) -> URL? {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        let e = q.addingPercentEncoding(withAllowedCharacters: ok) ?? q
        let base: String
        switch self {
        case .google: base = "https://www.google.com/search?q=%s"
        case .duckduckgo: base = "https://duckduckgo.com/?q=%s"
        case .bing: base = "https://www.bing.com/search?q=%s"
        case .brave: base = "https://search.brave.com/search?q=%s"
        case .startpage: base = "https://www.startpage.com/sp/search?query=%s"
        case .ecosia: base = "https://www.ecosia.org/search?q=%s"
        case .custom: base = Appearance.shared.customSearch
        }
        return URL(string: base.contains("%s") ? base.replacingOccurrences(of: "%s", with: e) : base + e)
    }
}

enum TabLayout: String, CaseIterable, Identifiable {
    case grid, list
    var id: String { rawValue }
    var title: String { self == .grid ? L("Grid", "Raster") : L("List", "Liste") }
}

enum StripMode: String, CaseIterable, Identifiable {
    case auto, theme, black
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return L("Match page", "Wie die Seite")
        case .theme: return L("Background", "Hintergrund")
        case .black: return L("Black", "Schwarz")
        }
    }
}

enum ClockFont: String, CaseIterable, Identifiable {
    case rounded, standard, serif, mono
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rounded: return L("Round", "Rund")
        case .standard: return L("Classic", "Klassisch")
        case .serif: return "Serif"
        case .mono: return "Mono"
        }
    }
    var design: Font.Design {
        switch self { case .rounded: return .rounded; case .standard: return .default; case .serif: return .serif; case .mono: return .monospaced }
    }
}

/// Upper limit for a page's pixel density in game mode (three.js & co. render at this resolution).
enum GameRes: String, CaseIterable, Identifiable, Codable {
    case auto, native, high, fast, turbo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .native: return L("Full", "Voll")
        case .high: return "2×"
        case .fast: return "1.5×"
        case .turbo: return "1×"
        }
    }
    /// nil = untouched
    var cap: Double? {
        switch self { case .auto: return 2; case .native: return nil; case .high: return 2; case .fast: return 1.5; case .turbo: return 1 }
    }
}

/// Places that can use glass or a solid surface.
enum GlassSurface: String, CaseIterable, Identifiable {
    case bar, buttons, panels, player, banners, general
    var id: String { rawValue }
    static var configurable: [GlassSurface] { [.bar, .buttons, .panels, .player, .banners] }
    var title: String {
        switch self {
        case .bar: return L("Address bar", "Adressleiste")
        case .buttons: return L("Round buttons", "Runde Knöpfe")
        case .panels: return L("Panels & cards", "Panels & Karten")
        case .player: return "Player"
        case .banners: return L("Banners", "Hinweise")
        case .general: return L("Other", "Sonstiges")
        }
    }
    var icon: String {
        switch self {
        case .bar: return "dock.rectangle"
        case .buttons: return "circle.circle"
        case .panels: return "rectangle.stack"
        case .player: return "play.circle"
        case .banners: return "bell"
        case .general: return "square"
        }
    }
}

extension Color {
    static var brand: Color { Appearance.shared.brandColor }
}

// MARK: - Fills

struct FillStyle: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, solid, gradient, accent
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return L("Off", "Aus")
            case .solid: return L("Colour", "Farbe")
            case .gradient: return L("Gradient", "Verlauf")
            case .accent: return L("Accent", "Akzent")
            }
        }
    }
    var kind: Kind
    var c1 = "#1E1E2A"
    var c2 = "#000000"
    var angle: Double = 120

    private var points: (UnitPoint, UnitPoint) {
        let r = angle * .pi / 180
        let dx = cos(r) * 0.5, dy = sin(r) * 0.5
        return (UnitPoint(x: 0.5 - dx, y: 0.5 - dy), UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    func style() -> AnyShapeStyle? {
        let (a, b) = points
        func grad(_ cs: [Color]) -> AnyShapeStyle { AnyShapeStyle(LinearGradient(colors: cs, startPoint: a, endPoint: b)) }
        let look = Appearance.shared
        switch kind {
        case .none: return nil
        case .solid: return AnyShapeStyle(Color(cssHex: c1) ?? .black)
        case .gradient: return grad([Color(cssHex: c1) ?? .black, Color(cssHex: c2) ?? .black])
        case .accent: return grad(look.accentColors)
        }
    }
}

// MARK: - Settings store (every option saves itself)

private enum Store {
    static let d = UserDefaults.standard
    static func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: "ap." + k) as? Bool ?? def }
    static func double(_ k: String, _ def: Double) -> Double { d.object(forKey: "ap." + k) as? Double ?? def }
    static func pick<T: RawRepresentable>(_ k: String, _ def: T) -> T where T.RawValue == String {
        T(rawValue: d.string(forKey: "ap." + k) ?? "") ?? def
    }
    static func list(_ k: String) -> [String]? { d.stringArray(forKey: "ap." + k) }
    static func string(_ k: String) -> String? { d.string(forKey: "ap." + k) }
    static func fill(_ k: String, _ def: FillStyle) -> FillStyle {
        guard let s = d.string(forKey: "ap." + k), let data = s.data(using: .utf8),
              let f = try? JSONDecoder().decode(FillStyle.self, from: data) else { return def }
        return f
    }
    static func setFill(_ f: FillStyle, _ k: String) {
        if let data = try? JSONEncoder().encode(f) { d.set(String(data: data, encoding: .utf8), forKey: "ap." + k) }
    }
    static func set(_ v: Any?, _ k: String) { d.set(v, forKey: "ap." + k) }
}

@Observable
final class Appearance {
    static let shared = Appearance()

    // General
    var language: AppLanguage = Store.pick("language", AppLanguage.system) { didSet { Store.set(language.rawValue, "language") } }
    var haptics: Bool = Store.bool("haptics", true) { didSet { Store.set(haptics, "haptics") } }
    var autoUpdate: Bool = Store.bool("autoupdate", true) { didSet { Store.set(autoUpdate, "autoupdate") } }
    var autoInstallUpdates: Bool = Store.bool("autoinstallupdates", true) { didSet { Store.set(autoInstallUpdates, "autoinstallupdates") } }
    var bounce: Double = Store.double("bounce", 0.3) { didSet { Store.set(bounce, "bounce") } }
    // Browsing
    var searchEngine: SearchEngine = Store.pick("searchengine", SearchEngine.google) { didSet { Store.set(searchEngine.rawValue, "searchengine") } }
    var customSearch: String = Store.string("customsearch") ?? "https://www.google.com/search?q=%s" { didSet { Store.set(customSearch, "customsearch") } }
    var suggest: Bool = Store.bool("suggest", true) { didSet { Store.set(suggest, "suggest") } }
    var restoreTabs: Bool = Store.bool("restoretabs", true) { didSet { Store.set(restoreTabs, "restoretabs") } }
    var homeURL: String = Store.string("homeurl") ?? "" { didSet { Store.set(homeURL, "homeurl") } }
    var blockPopups: Bool = Store.bool("blockpopups", true) { didSet { Store.set(blockPopups, "blockpopups") } }
    var javaScript: Bool = Store.bool("javascript", true) { didSet { Store.set(javaScript, "javascript") } }
    var swipeNav: Bool = Store.bool("swipenav", true) { didSet { Store.set(swipeNav, "swipenav") } }
    var lockPrivate: Bool = Store.bool("lockprivate", false) { didSet { Store.set(lockPrivate, "lockprivate") } }
    var highRefresh: Bool = Store.bool("highrefresh", true) { didSet { Store.set(highRefresh, "highrefresh") } }
    // Pages
    var deviceMode: DeviceMode = Store.pick("devicemode", DeviceMode.mobile) { didSet { Store.set(deviceMode.rawValue, "devicemode") } }
    var customWidth: Double = Store.double("customwidth", 1280.0) { didSet { Store.set(customWidth, "customwidth") } }
    var customUA: String = Store.string("customua") ?? "" { didSet { Store.set(customUA, "customua") } }
    var pageZoom: Double = Store.double("pagezoom", 1.0) { didSet { Store.set(pageZoom, "pagezoom") } }
    var glassPages: Bool = Store.bool("glasspages", false) { didSet { Store.set(glassPages, "glasspages") } }
    var strip: StripMode = Store.pick("strip", StripMode.auto) { didSet { Store.set(strip.rawValue, "strip") } }
    // Dark mode for websites
    var darkWhen: DarkWhen = Store.pick("darkwhen", DarkWhen.always) { didSet { Store.set(darkWhen.rawValue, "darkwhen") } }
    var darkBrightness: Double = Store.double("darkbrightness", 100.0) { didSet { Store.set(darkBrightness, "darkbrightness") } }
    var darkContrast: Double = Store.double("darkcontrast", 95.0) { didSet { Store.set(darkContrast, "darkcontrast") } }
    var darkSepia: Double = Store.double("darksepia", 0.0) { didSet { Store.set(darkSepia, "darksepia") } }
    var darkBg: String = Store.string("darkbg") ?? "#121416" { didSet { Store.set(darkBg, "darkbg") } }
    var darkText: String = Store.string("darktext") ?? "#E8E6E3" { didSet { Store.set(darkText, "darktext") } }
    var darkSkipDark: Bool = Store.bool("darkskipdark", true) { didSet { Store.set(darkSkipDark, "darkskipdark") } }
    // Bar
    var barStyle: BarStyle = Store.pick("barstyle", BarStyle.floatingBottom) { didSet { Store.set(barStyle.rawValue, "barstyle") } }
    var barCollapse: Bool = Store.bool("barcollapse", true) { didSet { Store.set(barCollapse, "barcollapse") } }
    var barScale: Double = Store.double("barscale", 1.0) { didSet { Store.set(barScale, "barscale") } }
    var barOffset: Double = Store.double("baroffset", 0.0) { didSet { Store.set(barOffset, "baroffset") } }
    var barRounded: Bool = Store.bool("barrounded", false) { didSet { Store.set(barRounded, "barrounded") } }
    var barRadius: Double = Store.double("barradius", 22.0) { didSet { Store.set(barRadius, "barradius") } }
    var barFill: FillStyle = Store.fill("barfill", FillStyle(kind: .none)) { didSet { Store.setFill(barFill, "barfill") } }
    var barFillOpacity: Double = Store.double("barfillopacity", 0.35) { didSet { Store.set(barFillOpacity, "barfillopacity") } }
    var barFullURL: Bool = Store.bool("barfullurl", false) { didSet { Store.set(barFullURL, "barfullurl") } }
    var swipeTabs: Bool = Store.bool("swipetabs", true) { didSet { Store.set(swipeTabs, "swipetabs") } }
    // Glass
    var glassStyle: GlassStyle = Store.pick("glassstyle", GlassStyle.regular) { didSet { Store.set(glassStyle.rawValue, "glassstyle") } }
    var glassTint: Double = Store.double("glasstint", 0.0) { didSet { Store.set(glassTint, "glasstint") } }
    var glassTintSource: GlassTintSource = Store.pick("glasstintsource", GlassTintSource.accent) { didSet { Store.set(glassTintSource.rawValue, "glasstintsource") } }
    var glassTintHex: String = Store.string("glasstinthex") ?? "#FFFFFF" { didSet { Store.set(glassTintHex, "glasstinthex") } }
    var glassInteractive: Bool = Store.bool("glassinteractive", true) { didSet { Store.set(glassInteractive, "glassinteractive") } }
    var glassShadow: Bool = Store.bool("glassshadow", true) { didSet { Store.set(glassShadow, "glassshadow") } }
    var glassShadowStrength: Double = Store.double("glassshadowstrength", 0.28) { didSet { Store.set(glassShadowStrength, "glassshadowstrength") } }
    var glassShadowRadius: Double = Store.double("glassshadowradius", 14.0) { didSet { Store.set(glassShadowRadius, "glassshadowradius") } }
    var glassRim: Double = Store.double("glassrim", 0.0) { didSet { Store.set(glassRim, "glassrim") } }
    var glassRimWidth: Double = Store.double("glassrimwidth", 1.0) { didSet { Store.set(glassRimWidth, "glassrimwidth") } }
    var glassSheen: Bool = Store.bool("glasssheen", false) { didSet { Store.set(glassSheen, "glasssheen") } }
    var glassMaterial: GlassMaterial = Store.pick("glassmaterial", GlassMaterial.thin) { didSet { Store.set(glassMaterial.rawValue, "glassmaterial") } }
    var glassMorph: Double = Store.double("glassmorph", 14.0) { didSet { Store.set(glassMorph, "glassmorph") } }
    var glassSolidOpacity: Double = Store.double("glasssolidopacity", 0.92) { didSet { Store.set(glassSolidOpacity, "glasssolidopacity") } }
    // Background & accent
    var theme: ThemeKind = Store.pick("theme", ThemeKind.aurora) { didSet { Store.set(theme.rawValue, "theme") } }
    var intensity: Double = Store.double("intensity", 1.0) { didSet { Store.set(intensity, "intensity") } }
    var pauseInLowPower: Bool = Store.bool("pauseinlowpower", true) { didSet { Store.set(pauseInLowPower, "pauseinlowpower") } }
    var frameRate: Double = Store.double("framerate", 60.0) { didSet { Store.set(frameRate, "framerate") } }
    var backgroundSource: BackgroundSource = Store.pick("backgroundsource", BackgroundSource.animated) { didSet { Store.set(backgroundSource.rawValue, "backgroundsource") } }
    var wallpaperDim: Double = Store.double("wallpaperdim", 0.1) { didSet { Store.set(wallpaperDim, "wallpaperdim") } }
    var libraryWallpaperDim: Double = Store.double("librarywallpaperdim", 0.45) { didSet { Store.set(libraryWallpaperDim, "librarywallpaperdim") } }
    var accentGradient: Bool = Store.bool("accentgradient", false) { didSet { Store.set(accentGradient, "accentgradient") } }
    var autoTheme: Bool = Store.bool("autotheme", false) { didSet { Store.set(autoTheme, "autotheme") } }
    var useAccent: Bool = Store.bool("useaccent", false) { didSet { Store.set(useAccent, "useaccent") } }
    var panelOpacity: Double = Store.double("panelopacity", 0.35) { didSet { Store.set(panelOpacity, "panelopacity") } }
    // Start page
    var startClock: Bool = Store.bool("startclock", true) { didSet { Store.set(startClock, "startclock") } }
    var startDate: Bool = Store.bool("startdate", true) { didSet { Store.set(startDate, "startdate") } }
    var startText: String = Store.string("starttext") ?? "" { didSet { Store.set(startText, "starttext") } }
    var startSearch: Bool = Store.bool("startsearch", true) { didSet { Store.set(startSearch, "startsearch") } }
    var startFavs: Bool = Store.bool("startfavs", true) { didSet { Store.set(startFavs, "startfavs") } }
    var startRecent: Bool = Store.bool("startrecent", true) { didSet { Store.set(startRecent, "startrecent") } }
    var startStats: Bool = Store.bool("startstats", true) { didSet { Store.set(startStats, "startstats") } }
    var clockSize: Double = Store.double("clocksize", 72.0) { didSet { Store.set(clockSize, "clocksize") } }
    var clockFont: ClockFont = Store.pick("clockfont", ClockFont.rounded) { didSet { Store.set(clockFont.rawValue, "clockfont") } }
    var favColumns: Double = Store.double("favcolumns", 4.0) { didSet { Store.set(favColumns, "favcolumns") } }
    var favSize: Double = Store.double("favsize", 58.0) { didSet { Store.set(favSize, "favsize") } }
    var favRadius: Double = Store.double("favradius", 16.0) { didSet { Store.set(favRadius, "favradius") } }
    var favLabels: Bool = Store.bool("favlabels", true) { didSet { Store.set(favLabels, "favlabels") } }
    // Tabs
    var tabLayout: TabLayout = Store.pick("tablayout", TabLayout.grid) { didSet { Store.set(tabLayout.rawValue, "tablayout") } }
    var tabColumns: Double = Store.double("tabcolumns", 2.0) { didSet { Store.set(tabColumns, "tabcolumns") } }
    var tabRadius: Double = Store.double("tabradius", 20.0) { didSet { Store.set(tabRadius, "tabradius") } }
    // Video player
    var playerDetect: Bool = Store.bool("playerdetect", true) { didSet { Store.set(playerDetect, "playerdetect") } }
    var playerPill: Bool = Store.bool("playerpill", true) { didSet { Store.set(playerPill, "playerpill") } }
    var playerAutoOpen: Bool = Store.bool("playerautoopen", false) { didSet { Store.set(playerAutoOpen, "playerautoopen") } }
    var miniOnSwitch: Bool = Store.bool("minionswitch", true) { didSet { Store.set(miniOnSwitch, "minionswitch") } }
    var miniOnScroll: Bool = Store.bool("minionscroll", true) { didSet { Store.set(miniOnScroll, "minionscroll") } }
    var pipOnLeave: Bool = Store.bool("piponleave", true) { didSet { Store.set(pipOnLeave, "piponleave") } }
    var playerFill: FillStyle = Store.fill("playerfill", FillStyle(kind: .none)) { didSet { Store.setFill(playerFill, "playerfill") } }
    var playerAccent: Bool = Store.bool("playeraccent", true) { didSet { Store.set(playerAccent, "playeraccent") } }
    var skipSeconds: Double = Store.double("skipseconds", 10.0) { didSet { Store.set(skipSeconds, "skipseconds") } }
    var miniWidth: Double = Store.double("miniwidth", 230.0) { didSet { Store.set(miniWidth, "miniwidth") } }
    var miniRadius: Double = Store.double("miniradius", 20.0) { didSet { Store.set(miniRadius, "miniradius") } }
    var playerGestures: Bool = Store.bool("playergestures", true) { didSet { Store.set(playerGestures, "playergestures") } }
    // Games
    var gameDetect: Bool = Store.bool("gamedetect", true) { didSet { Store.set(gameDetect, "gamedetect") } }
    var gameAuto: Bool = Store.bool("gameauto", false) { didSet { Store.set(gameAuto, "gameauto") } }
    var gameRes: GameRes = Store.pick("gameres", GameRes.auto) { didSet { Store.set(gameRes.rawValue, "gameres") } }
    var gameNoAA: Bool = Store.bool("gamenoaa", false) { didSet { Store.set(gameNoAA, "gamenoaa") } }
    var gameFPS: Bool = Store.bool("gamefps", false) { didSet { Store.set(gameFPS, "gamefps") } }
    var gamePad: Bool = Store.bool("gamepad", false) { didSet { Store.set(gamePad, "gamepad") } }
    var gamePadOpacity: Double = Store.double("gamepadopacity", 0.55) { didSet { Store.set(gamePadOpacity, "gamepadopacity") } }
    // Downloads
    var dlParts: Double = Store.double("dlparts", 8.0) { didSet { Store.set(dlParts, "dlparts") } }
    var dlActive: Double = Store.double("dlactive", 3.0) { didSet { Store.set(dlActive, "dlactive") } }
    var dlAsk: Bool = Store.bool("dlask", false) { didSet { Store.set(dlAsk, "dlask") } }
    var dlBackground: Bool = Store.bool("dlbackground", true) { didSet { Store.set(dlBackground, "dlbackground") } }
    var btActive: Double = Store.double("btactive", 3.0) { didSet { Store.set(btActive, "btactive") } }
    var btUpKB: Double = Store.double("btupkb", 0.0) { didSet { Store.set(btUpKB, "btupkb") } }
    var btDownKB: Double = Store.double("btdownkb", 0.0) { didSet { Store.set(btDownKB, "btdownkb") } }
    var btSeed: Bool = Store.bool("btseed", false) { didSet { Store.set(btSeed, "btseed") } }
    var btCellular: Bool = Store.bool("btcellular", false) { didSet { Store.set(btCellular, "btcellular") } }
    var dlUnzip: Bool = Store.bool("dlunzip", false) { didSet { Store.set(dlUnzip, "dlunzip") } }
    // Passwords
    var pwSave: Bool = Store.bool("pwsave", true) { didSet { Store.set(pwSave, "pwsave") } }
    var pwAsk: Bool = Store.bool("pwask", false) { didSet { Store.set(pwAsk, "pwask") } }
    var pwFill: Bool = Store.bool("pwfill", true) { didSet { Store.set(pwFill, "pwfill") } }
    var passkeys: Bool = Store.bool("passkeys", true) { didSet { Store.set(passkeys, "passkeys") } }
    var pwLockMinutes: Double = Store.double("pwlockminutes", 5.0) { didSet { Store.set(pwLockMinutes, "pwlockminutes") } }
    var pwFaceID: Bool = Store.bool("pwfaceid", true) { didSet { Store.set(pwFaceID, "pwfaceid") } }
    // Cleaner
    var nukeKeepLogins: Bool = Store.bool("nukekeeplogins", true) { didSet { Store.set(nukeKeepLogins, "nukekeeplogins") } }
    var nukeFiles: Bool = Store.bool("nukefiles", false) { didSet { Store.set(nukeFiles, "nukefiles") } }
    var nukeConfirm: Bool = Store.bool("nukeconfirm", true) { didSet { Store.set(nukeConfirm, "nukeconfirm") } }
    var cleanAuto: Bool = Store.bool("cleanauto", true) { didSet { Store.set(cleanAuto, "cleanauto") } }

    var barLeft: [BarButton] = Appearance.buttons("barleft", [.back]) { didSet { Store.set(barLeft.map(\.rawValue), "barleft") } }
    var barRight: [BarButton] = Appearance.buttons("barright", [.tabs, .menu]) { didSet { Store.set(barRight.map(\.rawValue), "barright") } }
    private static func buttons(_ k: String, _ def: [BarButton]) -> [BarButton] {
        guard let l = Store.list(k) else { return def }
        return l.compactMap(BarButton.init(rawValue:))
    }

    var glassOff: [GlassSurface] = (Store.list("glassoff") ?? []).compactMap(GlassSurface.init(rawValue:)) {
        didSet { Store.set(glassOff.map(\.rawValue), "glassoff") }
    }
    func glassOn(_ s: GlassSurface) -> Bool { !glassOff.contains(s) }
    func setGlass(_ s: GlassSurface, _ on: Bool) {
        glassOff.removeAll { $0 == s }
        if !on { glassOff.append(s) }
    }
    /// Colour the glass is tinted with (strength comes from glassTint).
    var glassTintColor: Color {
        switch glassTintSource {
        case .accent: return brandColor
        case .custom: return Color(cssHex: glassTintHex) ?? .white
        case .white: return .white
        case .black: return .black
        }
    }

    var wallpaperID: String? = Store.string("wallpaper") { didSet { Store.set(wallpaperID, "wallpaper") } }
    var accentHex: String = Store.string("accenthex") ?? AccentChoice.ocean.hex {
        didSet { Store.set(accentHex, "accenthex"); brandColor = Color(cssHex: accentHex) ?? .blue }
    }
    var accent2Hex: String = Store.string("accent2hex") ?? "#A880FF" {
        didSet { Store.set(accent2Hex, "accent2hex"); brand2Color = Color(cssHex: accent2Hex) ?? .purple }
    }
    private(set) var brandColor: Color = Color(cssHex: Store.string("accenthex") ?? AccentChoice.ocean.hex) ?? .blue
    private(set) var brand2Color: Color = Color(cssHex: Store.string("accent2hex") ?? "#A880FF") ?? .purple

    /// One or two accent colours (for gradients).
    var accentColors: [Color] { accentGradient ? [brandColor, brand2Color] : [brandColor, brandColor.opacity(0.6)] }
    /// Accent as a shape style: plain colour or gradient.
    var brandStyle: AnyShapeStyle {
        accentGradient
            ? AnyShapeStyle(LinearGradient(colors: [brandColor, brand2Color], startPoint: .topLeading, endPoint: .bottomTrailing))
            : AnyShapeStyle(brandColor)
    }
    var spring: Animation { .spring(duration: 0.42, bounce: bounce) }

    /// Everything that changes scripts inside pages.
    var webSignature: String {
        "\(deviceMode.rawValue)|\(customWidth)|\(customUA)|\(glassPages)|\(darkWhen.rawValue)|\(darkBrightness)|\(darkContrast)|\(darkSepia)|\(darkBg)|\(darkText)|\(darkSkipDark)|"
            + "\(useAccent)|\(accentHex)|\(playerDetect)|\(miniOnScroll)|\(gameDetect)|\(gameRes.rawValue)|\(gameNoAA)|\(pwSave)|\(pwFill)|\(passkeys)|\(highRefresh)"
    }

    private init() {}

    /// Reads every setting again from storage (after importing a settings file) – the UI updates live.
    func reloadFromStore() {
        language = Store.pick("language", AppLanguage.system)
        haptics = Store.bool("haptics", true)
        autoUpdate = Store.bool("autoupdate", true)
        autoInstallUpdates = Store.bool("autoinstallupdates", true)
        bounce = Store.double("bounce", 0.3)
        searchEngine = Store.pick("searchengine", SearchEngine.google)
        customSearch = Store.string("customsearch") ?? "https://www.google.com/search?q=%s"
        suggest = Store.bool("suggest", true)
        restoreTabs = Store.bool("restoretabs", true)
        homeURL = Store.string("homeurl") ?? ""
        blockPopups = Store.bool("blockpopups", true)
        javaScript = Store.bool("javascript", true)
        swipeNav = Store.bool("swipenav", true)
        lockPrivate = Store.bool("lockprivate", false)
        highRefresh = Store.bool("highrefresh", true)
        deviceMode = Store.pick("devicemode", DeviceMode.mobile)
        customWidth = Store.double("customwidth", 1280.0)
        customUA = Store.string("customua") ?? ""
        pageZoom = Store.double("pagezoom", 1.0)
        glassPages = Store.bool("glasspages", false)
        strip = Store.pick("strip", StripMode.auto)
        darkWhen = Store.pick("darkwhen", DarkWhen.always)
        darkBrightness = Store.double("darkbrightness", 100.0)
        darkContrast = Store.double("darkcontrast", 95.0)
        darkSepia = Store.double("darksepia", 0.0)
        darkBg = Store.string("darkbg") ?? "#121416"
        darkText = Store.string("darktext") ?? "#E8E6E3"
        darkSkipDark = Store.bool("darkskipdark", true)
        barStyle = Store.pick("barstyle", BarStyle.floatingBottom)
        barCollapse = Store.bool("barcollapse", true)
        barScale = Store.double("barscale", 1.0)
        barOffset = Store.double("baroffset", 0.0)
        barRounded = Store.bool("barrounded", false)
        barRadius = Store.double("barradius", 22.0)
        barFill = Store.fill("barfill", FillStyle(kind: .none))
        barFillOpacity = Store.double("barfillopacity", 0.35)
        barFullURL = Store.bool("barfullurl", false)
        swipeTabs = Store.bool("swipetabs", true)
        glassStyle = Store.pick("glassstyle", GlassStyle.regular)
        glassTint = Store.double("glasstint", 0.0)
        glassTintSource = Store.pick("glasstintsource", GlassTintSource.accent)
        glassTintHex = Store.string("glasstinthex") ?? "#FFFFFF"
        glassInteractive = Store.bool("glassinteractive", true)
        glassShadow = Store.bool("glassshadow", true)
        glassShadowStrength = Store.double("glassshadowstrength", 0.28)
        glassShadowRadius = Store.double("glassshadowradius", 14.0)
        glassRim = Store.double("glassrim", 0.0)
        glassRimWidth = Store.double("glassrimwidth", 1.0)
        glassSheen = Store.bool("glasssheen", false)
        glassMaterial = Store.pick("glassmaterial", GlassMaterial.thin)
        glassMorph = Store.double("glassmorph", 14.0)
        glassSolidOpacity = Store.double("glasssolidopacity", 0.92)
        theme = Store.pick("theme", ThemeKind.aurora)
        intensity = Store.double("intensity", 1.0)
        pauseInLowPower = Store.bool("pauseinlowpower", true)
        frameRate = Store.double("framerate", 60.0)
        backgroundSource = Store.pick("backgroundsource", BackgroundSource.animated)
        wallpaperDim = Store.double("wallpaperdim", 0.1)
        libraryWallpaperDim = Store.double("librarywallpaperdim", 0.45)
        accentGradient = Store.bool("accentgradient", false)
        autoTheme = Store.bool("autotheme", false)
        useAccent = Store.bool("useaccent", false)
        panelOpacity = Store.double("panelopacity", 0.35)
        startClock = Store.bool("startclock", true)
        startDate = Store.bool("startdate", true)
        startText = Store.string("starttext") ?? ""
        startSearch = Store.bool("startsearch", true)
        startFavs = Store.bool("startfavs", true)
        startRecent = Store.bool("startrecent", true)
        startStats = Store.bool("startstats", true)
        clockSize = Store.double("clocksize", 72.0)
        clockFont = Store.pick("clockfont", ClockFont.rounded)
        favColumns = Store.double("favcolumns", 4.0)
        favSize = Store.double("favsize", 58.0)
        favRadius = Store.double("favradius", 16.0)
        favLabels = Store.bool("favlabels", true)
        tabLayout = Store.pick("tablayout", TabLayout.grid)
        tabColumns = Store.double("tabcolumns", 2.0)
        tabRadius = Store.double("tabradius", 20.0)
        playerDetect = Store.bool("playerdetect", true)
        playerPill = Store.bool("playerpill", true)
        playerAutoOpen = Store.bool("playerautoopen", false)
        miniOnSwitch = Store.bool("minionswitch", true)
        miniOnScroll = Store.bool("minionscroll", true)
        pipOnLeave = Store.bool("piponleave", true)
        playerFill = Store.fill("playerfill", FillStyle(kind: .none))
        playerAccent = Store.bool("playeraccent", true)
        skipSeconds = Store.double("skipseconds", 10.0)
        miniWidth = Store.double("miniwidth", 230.0)
        miniRadius = Store.double("miniradius", 20.0)
        playerGestures = Store.bool("playergestures", true)
        gameDetect = Store.bool("gamedetect", true)
        gameAuto = Store.bool("gameauto", false)
        gameRes = Store.pick("gameres", GameRes.auto)
        gameNoAA = Store.bool("gamenoaa", false)
        gameFPS = Store.bool("gamefps", false)
        gamePad = Store.bool("gamepad", false)
        gamePadOpacity = Store.double("gamepadopacity", 0.55)
        dlParts = Store.double("dlparts", 8.0)
        dlActive = Store.double("dlactive", 3.0)
        dlAsk = Store.bool("dlask", false)
        dlBackground = Store.bool("dlbackground", true)
        btActive = Store.double("btactive", 3.0)
        btUpKB = Store.double("btupkb", 0.0)
        btDownKB = Store.double("btdownkb", 0.0)
        btSeed = Store.bool("btseed", false)
        btCellular = Store.bool("btcellular", false)
        dlUnzip = Store.bool("dlunzip", false)
        pwSave = Store.bool("pwsave", true)
        pwAsk = Store.bool("pwask", false)
        pwFill = Store.bool("pwfill", true)
        passkeys = Store.bool("passkeys", true)
        pwLockMinutes = Store.double("pwlockminutes", 5.0)
        pwFaceID = Store.bool("pwfaceid", true)
        nukeKeepLogins = Store.bool("nukekeeplogins", true)
        nukeFiles = Store.bool("nukefiles", false)
        nukeConfirm = Store.bool("nukeconfirm", true)
        cleanAuto = Store.bool("cleanauto", true)
        barLeft = Appearance.buttons("barleft", [.back])
        barRight = Appearance.buttons("barright", [.tabs, .menu])
        glassOff = (Store.list("glassoff") ?? []).compactMap(GlassSurface.init(rawValue:))
        wallpaperID = Store.string("wallpaper")
        accentHex = Store.string("accenthex") ?? AccentChoice.ocean.hex
        accent2Hex = Store.string("accent2hex") ?? "#A880FF"
    }

    func resetAll() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("ap.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        reloadFromStore()
    }
}
