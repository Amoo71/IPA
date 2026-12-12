import SwiftUI
import Observation

// MARK: - Language (English by default, German optional)

enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", german = "de"
    var id: String { rawValue }
    var title: String { self == .english ? "English" : "Deutsch" }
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

/// How the Spotify web page itself is styled.
enum WebTheme: String, CaseIterable, Identifiable {
    case original, oled, glass
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .oled: return "OLED"
        case .glass: return "Glass"
        }
    }
}

enum NavStyle: String, CaseIterable, Identifiable {
    case floating, fixed, sideLeft, sideRight, gestures, spotify
    var id: String { rawValue }

    var title: String {
        switch self {
        case .floating: return L("Floating glass bar", "Schwebende Glasleiste")
        case .fixed: return L("Docked bar", "Feste Leiste unten")
        case .sideLeft: return L("Side rail left", "Seitenleiste links")
        case .sideRight: return L("Side rail right", "Seitenleiste rechts")
        case .gestures: return L("No bar – swipe only", "Keine Leiste – nur Wischen")
        case .spotify: return L("Spotify's own bar", "Original Spotify-Leiste")
        }
    }

    var detail: String {
        switch self {
        case .floating: return L("Liquid glass capsule above the content", "Liquid-Glass-Kapsel über dem Inhalt")
        case .fixed: return L("Classic, docked to the bottom edge", "Klassisch, am unteren Rand angedockt")
        case .sideLeft, .sideRight: return L("Slim glass rail floating over the page", "Schmale Glasleiste über der Seite")
        case .gestures: return L("Swipe in from the edge to open the menu", "Vom Rand hereinwischen öffnet das Menü")
        case .spotify: return L("Spotify's bar; customize via the screen edge", "Spotifys Leiste, Anpassen über den Bildschirmrand")
        }
    }

    var icon: String {
        switch self {
        case .floating: return "capsule.bottomhalf.filled"
        case .fixed: return "rectangle.bottomhalf.filled"
        case .sideLeft: return "sidebar.left"
        case .sideRight: return "sidebar.right"
        case .gestures: return "hand.draw"
        case .spotify: return "rectangle.on.rectangle"
        }
    }

    var hasBottomBar: Bool { self == .floating || self == .fixed }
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

enum SelectionStyle: String, CaseIterable, Identifiable {
    case tint, glass, dot
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tint: return L("Colour pill", "Farbkapsel")
        case .glass: return L("Glass lens", "Glaslinse")
        case .dot: return L("Dot", "Punkt")
        }
    }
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

enum StartPage: String, CaseIterable, Identifiable {
    case home, search, library, last
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return L("Home", "Start")
        case .search: return L("Search", "Suche")
        case .library: return L("Library", "Bibliothek")
        case .last: return L("Last page", "Zuletzt geöffnet")
        }
    }
}

/// Kinds of entries in our navigation bar (used for order and visibility).
enum NavKind: String, CaseIterable, Identifiable, Codable {
    case home, search, library, customize, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return L("Home", "Start")
        case .search: return L("Search", "Suche")
        case .library: return L("Library", "Bibliothek")
        case .customize: return L("Customize", "Anpassen")
        case .other: return L("Other Spotify items", "Weitere Spotify-Einträge")
        }
    }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "books.vertical.fill"
        case .customize: return "paintpalette.fill"
        case .other: return "circle.grid.2x2.fill"
        }
    }
}

extension Color {
    static var brand: Color { Appearance.shared.accent.color }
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
    static func set(_ v: Any?, _ k: String) { d.set(v, forKey: "ap." + k) }
}

@Observable
final class Appearance {
    static let shared = Appearance()

    // General
    var language: AppLanguage = Store.pick("language", .english) { didSet { Store.set(language.rawValue, "language") } }
    var startPage: StartPage = Store.pick("startpage", .home) { didSet { Store.set(startPage.rawValue, "startpage") } }
    var haptics: Bool = Store.bool("haptics", true) { didSet { Store.set(haptics, "haptics") } }
    var autoUpdate: Bool = Store.bool("autoupdate", true) { didSet { Store.set(autoUpdate, "autoupdate") } }

    // Page
    var desktopMode: Bool = Store.bool("desktop", true) { didSet { Store.set(desktopMode, "desktop") } }
    var desktopZoom: Double = Store.double("desktopzoom", 0.6) { didSet { Store.set(desktopZoom, "desktopzoom") } }
    var mobileZoom: Double = Store.double("mobilezoom", 1.0) { didSet { Store.set(mobileZoom, "mobilezoom") } }
    var webTheme: WebTheme = Store.pick("webtheme", .original) { didSet { Store.set(webTheme.rawValue, "webtheme") } }
    var useAccent: Bool = Store.bool("useaccent", false) { didSet { Store.set(useAccent, "useaccent") } }
    var cleanPage: Bool = Store.bool("cleanpage", true) { didSet { Store.set(cleanPage, "cleanpage") } }
    var strip: StripMode = Store.pick("strip", .auto) { didSet { Store.set(strip.rawValue, "strip") } }
    var backSwipe: Bool = Store.bool("backswipe", true) { didSet { Store.set(backSwipe, "backswipe") } }

    // Background (Glass look)
    var theme: ThemeKind = Store.pick("theme", .aurora) { didSet { Store.set(theme.rawValue, "theme") } }
    var intensity: Double = Store.double("intensity", 1.0) { didSet { Store.set(intensity, "intensity") } }
    var pauseInLowPower: Bool = Store.bool("lowpower", true) { didSet { Store.set(pauseInLowPower, "lowpower") } }
    var frameRate: Double = Store.double("fps", 60) { didSet { Store.set(frameRate, "fps") } }
    var accent: AccentChoice = Store.pick("accent", .mint) { didSet { Store.set(accent.rawValue, "accent") } }

    // Navigation bar
    var nav: NavStyle = Store.pick("nav", .floating) { didSet { Store.set(nav.rawValue, "nav") } }
    var showLabels: Bool = Store.bool("labels", true) { didSet { Store.set(showLabels, "labels") } }
    var barScale: Double = Store.double("barscale", 1.0) { didSet { Store.set(barScale, "barscale") } }
    var barOffset: Double = Store.double("baroffset", 0) { didSet { Store.set(barOffset, "baroffset") } }
    var swipeSelect: Bool = Store.bool("swipeselect", true) { didSet { Store.set(swipeSelect, "swipeselect") } }
    var searchCircle: Bool = Store.bool("searchcircle", true) { didSet { Store.set(searchCircle, "searchcircle") } }
    var customizeCircle: Bool = Store.bool("customizecircle", true) { didSet { Store.set(customizeCircle, "customizecircle") } }
    var drawerLeft: Bool = Store.bool("drawerleft", false) { didSet { Store.set(drawerLeft, "drawerleft") } }
    var navOrder: [NavKind] = (Store.list("navorder") ?? []).compactMap(NavKind.init(rawValue:)).completedOrder {
        didSet { Store.set(navOrder.map(\.rawValue), "navorder") }
    }
    var hiddenKinds: [NavKind] = (Store.list("navhidden") ?? ["other"]).compactMap(NavKind.init(rawValue:)) {
        didSet { Store.set(hiddenKinds.map(\.rawValue), "navhidden") }
    }

    // Liquid glass
    var glassStyle: GlassStyle = Store.pick("glassstyle", .regular) { didSet { Store.set(glassStyle.rawValue, "glassstyle") } }
    var glassTint: Double = Store.double("glasstint", 0.0) { didSet { Store.set(glassTint, "glasstint") } }
    var glassInteractive: Bool = Store.bool("glassinteractive", true) { didSet { Store.set(glassInteractive, "glassinteractive") } }
    var glassShadow: Bool = Store.bool("glassshadow", true) { didSet { Store.set(glassShadow, "glassshadow") } }
    var selection: SelectionStyle = Store.pick("selection", .tint) { didSet { Store.set(selection.rawValue, "selection") } }
    var bounce: Double = Store.double("bounce", 0.38) { didSet { Store.set(bounce, "bounce") } }

    // Library & playback
    var panelOpacity: Double = Store.double("panelopacity", 0.96) { didSet { Store.set(panelOpacity, "panelopacity") } }
    var lockScreen: Bool = Store.bool("lockscreen", true) { didSet { Store.set(lockScreen, "lockscreen") } }

    private init() {}

    /// Everything that changes the web page itself.
    var webSignature: String {
        "\(desktopMode)|\(desktopZoom)|\(mobileZoom)|\(webTheme.rawValue)|\(useAccent)|\(accent.rawValue)|\(cleanPage)|\(nav.rawValue)"
    }

    var spring: Animation { .spring(duration: 0.5, bounce: bounce) }

    func isHidden(_ k: NavKind) -> Bool { hiddenKinds.contains(k) }

    func setHidden(_ k: NavKind, _ hidden: Bool) {
        hiddenKinds.removeAll { $0 == k }
        if hidden { hiddenKinds.append(k) }
    }

    func resetAll() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("ap.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        language = .english; startPage = .home; haptics = true; autoUpdate = true
        desktopMode = true; desktopZoom = 0.6; mobileZoom = 1.0; webTheme = .original; useAccent = false
        cleanPage = true; strip = .auto; backSwipe = true
        theme = .aurora; intensity = 1.0; pauseInLowPower = true; frameRate = 60; accent = .mint
        nav = .floating; showLabels = true; barScale = 1.0; barOffset = 0; swipeSelect = true
        searchCircle = true; customizeCircle = true; drawerLeft = false
        navOrder = NavKind.allCases; hiddenKinds = [.other]
        glassStyle = .regular; glassTint = 0; glassInteractive = true; glassShadow = true; selection = .tint; bounce = 0.38
        panelOpacity = 0.96; lockScreen = true
    }
}

private extension Array where Element == NavKind {
    /// Keeps the saved order and appends kinds that are missing.
    var completedOrder: [NavKind] {
        var out = self
        for k in NavKind.allCases where !out.contains(k) { out.append(k) }
        return out
    }
}
