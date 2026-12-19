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

enum BackgroundSource: String, CaseIterable, Identifiable {
    case animated, wallpaper
    var id: String { rawValue }
}

enum PlayerButtons: String, CaseIterable, Identifiable {
    case glass, plain, filled
    var id: String { rawValue }
    var title: String {
        switch self {
        case .glass: return "Glass"
        case .plain: return L("Plain", "Schlicht")
        case .filled: return L("Filled", "Gefüllt")
        }
    }
}

enum PlayerTint: String, CaseIterable, Identifiable {
    case white, accent, cover
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: return L("White", "Weiß")
        case .accent: return L("Accent", "Akzent")
        case .cover: return L("Cover", "Cover")
        }
    }
}

/// Kinds of entries in our navigation bar (used for order and visibility).
/// How the native library comes in.
enum LibraryOpen: String, CaseIterable, Identifiable {
    case bottom, top, left, right, zoom, fade
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bottom: return L("From bottom", "Von unten")
        case .top: return L("From top", "Von oben")
        case .left: return L("From left", "Von links")
        case .right: return L("From right", "Von rechts")
        case .zoom: return "Zoom"
        case .fade: return L("Fade", "Einblenden")
        }
    }
    var icon: String {
        switch self {
        case .bottom: return "arrow.up"
        case .top: return "arrow.down"
        case .left: return "arrow.right"
        case .right: return "arrow.left"
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .fade: return "circle.lefthalf.filled"
        }
    }
    var transition: AnyTransition {
        switch self {
        case .bottom: return .move(edge: .bottom).combined(with: .opacity)
        case .top: return .move(edge: .top).combined(with: .opacity)
        case .left: return .move(edge: .leading).combined(with: .opacity)
        case .right: return .move(edge: .trailing).combined(with: .opacity)
        case .zoom: return .scale(scale: 0.9).combined(with: .opacity)
        case .fade: return .opacity
        }
    }
}

/// Divider lines in lists.
enum LineColor: String, CaseIterable, Identifiable {
    case white, accent, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: return L("White", "Weiß")
        case .accent: return L("Accent", "Akzent")
        case .custom: return L("Own", "Eigene")
        }
    }
}

enum LineStyle: String, CaseIterable, Identifiable {
    case solid, dashed, dotted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .solid: return L("Line", "Linie")
        case .dashed: return L("Dashed", "Gestrichelt")
        case .dotted: return L("Dotted", "Gepunktet")
        }
    }
    var dash: [CGFloat] {
        switch self { case .solid: return []; case .dashed: return [6, 4]; case .dotted: return [1.5, 3] }
    }
}

enum LibraryLayout: String, CaseIterable, Identifiable {
    case list, grid
    var id: String { rawValue }
    var title: String { self == .list ? L("List", "Liste") : L("Grid", "Raster") }
}

/// Where the glass tint comes from.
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

/// Frosted material (older iOS, and the strength of the mini player's glass).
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
    /// CSS blur radius for web glass (mini player).
    var blur: Int {
        switch self { case .ultraThin: return 14; case .thin: return 22; case .regular: return 30; case .thick: return 42 }
    }
}

/// Places that can use glass or a solid surface.
enum GlassSurface: String, CaseIterable, Identifiable {
    case bar, buttons, library, player, banners, general
    var id: String { rawValue }
    static var configurable: [GlassSurface] { [.bar, .buttons, .library, .player, .banners] }
    var title: String {
        switch self {
        case .bar: return L("Navigation bar", "Navigationsleiste")
        case .buttons: return L("Round buttons", "Runde Knöpfe")
        case .library: return L("Library", "Bibliothek")
        case .player: return "Player"
        case .banners: return L("Banners", "Hinweise")
        case .general: return L("Other", "Sonstiges")
        }
    }
    var icon: String {
        switch self {
        case .bar: return "dock.rectangle"
        case .buttons: return "circle.circle"
        case .library: return "books.vertical"
        case .player: return "play.circle"
        case .banners: return "bell"
        case .general: return "square"
        }
    }
}

/// Background of Spotify's mini player (above our bar).
enum MiniBackground: String, CaseIterable, Identifiable {
    case original, glass, dark, accent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Spotify"
        case .glass: return "Glass"
        case .dark: return L("Dark", "Dunkel")
        case .accent: return L("Accent", "Akzent")
        }
    }
}

enum NavKind: String, CaseIterable, Identifiable, Codable {
    case home, search, library, player, customize, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return L("Home", "Start")
        case .search: return L("Search", "Suche")
        case .library: return L("Library", "Bibliothek")
        case .player: return L("Player", "Player")
        case .customize: return L("Customize", "Anpassen")
        case .other: return L("Other Spotify items", "Weitere Spotify-Einträge")
        }
    }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "books.vertical.fill"
        case .player: return "play.circle.fill"
        case .customize: return "paintpalette.fill"
        case .other: return "circle.grid.2x2.fill"
        }
    }
}

extension Color {
    static var brand: Color { Appearance.shared.brandColor }
}

// MARK: - Fills (solid / gradient / accent / cover colours) used by bar, library and player

struct FillStyle: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case none, solid, gradient, accent, cover
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return L("Off", "Aus")
            case .solid: return L("Colour", "Farbe")
            case .gradient: return L("Gradient", "Verlauf")
            case .accent: return L("Accent", "Akzent")
            case .cover: return L("Cover", "Cover")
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

    /// The fill as a shape style; `cover` are colours taken from the current artwork.
    func style(cover: [Color]? = nil) -> AnyShapeStyle? {
        let (a, b) = points
        func grad(_ cs: [Color]) -> AnyShapeStyle { AnyShapeStyle(LinearGradient(colors: cs, startPoint: a, endPoint: b)) }
        let look = Appearance.shared
        switch kind {
        case .none: return nil
        case .solid: return AnyShapeStyle(Color(cssHex: c1) ?? .black)
        case .gradient: return grad([Color(cssHex: c1) ?? .black, Color(cssHex: c2) ?? .black])
        case .accent: return grad(look.accentColors)
        case .cover:
            if let cover, cover.count >= 2 { return grad(cover) }
            return grad(look.accentColors)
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
    var language: AppLanguage = Store.pick("language", .english) { didSet { Store.set(language.rawValue, "language") } }
    var startPage: StartPage = Store.pick("startpage", .home) { didSet { Store.set(startPage.rawValue, "startpage") } }
    var haptics: Bool = Store.bool("haptics", true) { didSet { Store.set(haptics, "haptics") } }
    var autoUpdate: Bool = Store.bool("autoupdate", true) { didSet { Store.set(autoUpdate, "autoupdate") } }
    /// Download + install new builds in the background; only a restart is asked for.
    var autoInstallUpdates: Bool = Store.bool("autoinstall", true) { didSet { Store.set(autoInstallUpdates, "autoinstall") } }

    // Page
    var desktopMode: Bool = Store.bool("desktop", false) { didSet { Store.set(desktopMode, "desktop") } }
    var desktopZoom: Double = Store.double("desktopzoom", 0.6) { didSet { Store.set(desktopZoom, "desktopzoom") } }
    var mobileZoom: Double = Store.double("mobilezoom", 1.0) { didSet { Store.set(mobileZoom, "mobilezoom") } }
    var webTheme: WebTheme = Store.pick("webtheme", .oled) { didSet { Store.set(webTheme.rawValue, "webtheme") } }
    var useAccent: Bool = Store.bool("useaccent", false) { didSet { Store.set(useAccent, "useaccent") } }
    var cleanPage: Bool = Store.bool("cleanpage", true) { didSet { Store.set(cleanPage, "cleanpage") } }
    var strip: StripMode = Store.pick("strip", .auto) { didSet { Store.set(strip.rawValue, "strip") } }
    var backSwipe: Bool = Store.bool("backswipe", true) { didSet { Store.set(backSwipe, "backswipe") } }

    // Background (Glass look)
    var theme: ThemeKind = Store.pick("theme", .oled) { didSet { Store.set(theme.rawValue, "theme") } }
    var intensity: Double = Store.double("intensity", 1.0) { didSet { Store.set(intensity, "intensity") } }
    var pauseInLowPower: Bool = Store.bool("lowpower", true) { didSet { Store.set(pauseInLowPower, "lowpower") } }
    var frameRate: Double = Store.double("fps", 60) { didSet { Store.set(frameRate, "fps") } }
    // Accent colours (free choice + optional gradient)
    var accentHex: String = Store.string("accenthex") ?? Store.pick("accent", AccentChoice.mint).hex {
        didSet { Store.set(accentHex, "accenthex"); brandColor = Color(cssHex: accentHex) ?? .green }
    }
    var accent2Hex: String = Store.string("accent2hex") ?? "#52A8FF" {
        didSet { Store.set(accent2Hex, "accent2hex"); brand2Color = Color(cssHex: accent2Hex) ?? .blue }
    }
    var accentGradient: Bool = Store.bool("accentgradient", false) { didSet { Store.set(accentGradient, "accentgradient") } }
    private(set) var brandColor: Color = Color(cssHex: Store.string("accenthex") ?? Store.pick("accent", AccentChoice.mint).hex) ?? .green
    private(set) var brand2Color: Color = Color(cssHex: Store.string("accent2hex") ?? "#52A8FF") ?? .blue

    // Background source: animated theme or a wallpaper from a repo
    var backgroundSource: BackgroundSource = Store.pick("bgsource", .animated) { didSet { Store.set(backgroundSource.rawValue, "bgsource") } }
    var wallpaperID: String? = Store.string("wallpaper") { didSet { Store.set(wallpaperID, "wallpaper") } }
    var wallpaperDim: Double = Store.double("wallpaperdim", 0.1) { didSet { Store.set(wallpaperDim, "wallpaperdim") } }
    var libraryWallpaperDim: Double = Store.double("libwallpaperdim", 0.45) { didSet { Store.set(libraryWallpaperDim, "libwallpaperdim") } }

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
    var hiddenKinds: [NavKind] = ((Store.list("navhidden") ?? ["other"])
        + ((Store.list("navorder") ?? []).contains("player") ? [] : ["player"])).compactMap(NavKind.init(rawValue:)) {
        didSet { Store.set(hiddenKinds.map(\.rawValue), "navhidden") }
    }

    // Liquid glass
    var glassStyle: GlassStyle = Store.pick("glassstyle", .regular) { didSet { Store.set(glassStyle.rawValue, "glassstyle") } }
    var glassTint: Double = Store.double("glasstint", 0.0) { didSet { Store.set(glassTint, "glasstint") } }
    var glassInteractive: Bool = Store.bool("glassinteractive", true) { didSet { Store.set(glassInteractive, "glassinteractive") } }
    var glassShadow: Bool = Store.bool("glassshadow", true) { didSet { Store.set(glassShadow, "glassshadow") } }
    var selection: SelectionStyle = Store.pick("selection", .tint) { didSet { Store.set(selection.rawValue, "selection") } }
    var bounce: Double = Store.double("bounce", 0.38) { didSet { Store.set(bounce, "bounce") } }

    // Fills
    var barFill: FillStyle = Store.fill("barfill", FillStyle(kind: .none)) { didSet { Store.setFill(barFill, "barfill") } }
    var barFillOpacity: Double = Store.double("barfillopacity", 0.35) { didSet { Store.set(barFillOpacity, "barfillopacity") } }
    var libraryFill: FillStyle = Store.fill("libfill", FillStyle(kind: .none)) { didSet { Store.setFill(libraryFill, "libfill") } }

    // Player
    var nativePlayer: Bool = Store.bool("nativeplayer", true) { didSet { Store.set(nativePlayer, "nativeplayer") } }
    var playerFill: FillStyle = Store.fill("playerfill", FillStyle(kind: .cover)) { didSet { Store.setFill(playerFill, "playerfill") } }
    var playerBlur: Bool = Store.bool("playerblur", true) { didSet { Store.set(playerBlur, "playerblur") } }
    var playerButtons: PlayerButtons = Store.pick("playerbuttons", .glass) { didSet { Store.set(playerButtons.rawValue, "playerbuttons") } }
    var playerTint: PlayerTint = Store.pick("playertint", .white) { didSet { Store.set(playerTint.rawValue, "playertint") } }
    var artworkScale: Double = Store.double("artscale", 0.86) { didSet { Store.set(artworkScale, "artscale") } }
    var artworkRadius: Double = Store.double("artradius", 20) { didSet { Store.set(artworkRadius, "artradius") } }
    var artworkShadow: Bool = Store.bool("artshadow", true) { didSet { Store.set(artworkShadow, "artshadow") } }
    var playerVolume: Bool = Store.bool("playervolume", true) { didSet { Store.set(playerVolume, "playervolume") } }

    /// Bar shrinks to one small button while scrolling down.
    var navAutoCollapse: Bool = Store.bool("navcollapse", false) { didSet { Store.set(navAutoCollapse, "navcollapse") } }

    // More glass
    var glassTintSource: GlassTintSource = Store.pick("glasstintsrc", .accent) { didSet { Store.set(glassTintSource.rawValue, "glasstintsrc") } }
    var glassTintHex: String = Store.string("glasstinthex") ?? "#FFFFFF" { didSet { Store.set(glassTintHex, "glasstinthex") } }
    var glassRim: Double = Store.double("glassrim", 0) { didSet { Store.set(glassRim, "glassrim") } }
    var glassRimWidth: Double = Store.double("glassrimw", 1) { didSet { Store.set(glassRimWidth, "glassrimw") } }
    var glassSheen: Bool = Store.bool("glasssheen", false) { didSet { Store.set(glassSheen, "glasssheen") } }
    var glassShadowStrength: Double = Store.double("glassshadowk", 0.28) { didSet { Store.set(glassShadowStrength, "glassshadowk") } }
    var glassShadowRadius: Double = Store.double("glassshadowr", 14) { didSet { Store.set(glassShadowRadius, "glassshadowr") } }
    var glassMaterial: GlassMaterial = Store.pick("glassmat", .thin) { didSet { Store.set(glassMaterial.rawValue, "glassmat") } }
    var glassMorph: Double = Store.double("glassmorph", 14) { didSet { Store.set(glassMorph, "glassmorph") } }
    var glassSolidOpacity: Double = Store.double("glasssolid", 0.92) { didSet { Store.set(glassSolidOpacity, "glasssolid") } }
    var glassOff: [GlassSurface] = (Store.list("glassoff") ?? []).compactMap(GlassSurface.init(rawValue:)) {
        didSet { Store.set(glassOff.map(\.rawValue), "glassoff") }
    }
    var barRounded: Bool = Store.bool("barrounded", false) { didSet { Store.set(barRounded, "barrounded") } }
    var barRadius: Double = Store.double("barradius", 22) { didSet { Store.set(barRadius, "barradius") } }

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

    // Lists: dividers, spacing, size (library + Spotify's lists)
    var sepOn: Bool = Store.bool("sepon", false) { didSet { Store.set(sepOn, "sepon") } }
    var sepThickness: Double = Store.double("septhick", 0.5) { didSet { Store.set(sepThickness, "septhick") } }
    var sepColor: LineColor = Store.pick("sepcolor", .white) { didSet { Store.set(sepColor.rawValue, "sepcolor") } }
    var sepHex: String = Store.string("sephex") ?? "#FFFFFF" { didSet { Store.set(sepHex, "sephex") } }
    var sepOpacity: Double = Store.double("sepopacity", 0.16) { didSet { Store.set(sepOpacity, "sepopacity") } }
    var sepInset: Double = Store.double("sepinset", 0) { didSet { Store.set(sepInset, "sepinset") } }
    var sepStyle: LineStyle = Store.pick("sepstyle", .solid) { didSet { Store.set(sepStyle.rawValue, "sepstyle") } }
    var sepLibrary: Bool = Store.bool("seplib", true) { didSet { Store.set(sepLibrary, "seplib") } }
    var sepSpotify: Bool = Store.bool("sepspot", true) { didSet { Store.set(sepSpotify, "sepspot") } }
    var listSpacing: Double = Store.double("listspacing", 0) { didSet { Store.set(listSpacing, "listspacing") } }
    var listSpacingSpotify: Bool = Store.bool("listspacingweb", false) { didSet { Store.set(listSpacingSpotify, "listspacingweb") } }
    var listScale: Double = Store.double("listscale", 1.0) { didSet { Store.set(listScale, "listscale") } }
    var libCover: Double = Store.double("libcover", 52) { didSet { Store.set(libCover, "libcover") } }
    var libCoverRadius: Double = Store.double("libcoverr", 8) { didSet { Store.set(libCoverRadius, "libcoverr") } }
    var libLayout: LibraryLayout = Store.pick("liblayout", .list) { didSet { Store.set(libLayout.rawValue, "liblayout") } }
    var libSubtitles: Bool = Store.bool("libsub", true) { didSet { Store.set(libSubtitles, "libsub") } }
    var libPlayIcon: Bool = Store.bool("libplay", true) { didSet { Store.set(libPlayIcon, "libplay") } }

    /// Divider colour as hex (for CSS) and as SwiftUI colour.
    var sepColorHex: String {
        switch sepColor {
        case .white: return "#FFFFFF"
        case .accent: return accentHex
        case .custom: return sepHex
        }
    }
    var sepSwiftColor: Color { (Color(cssHex: sepColorHex) ?? .white).opacity(sepOpacity) }

    // Mini player (Spotify's, above our bar)
    var miniCustom: Bool = Store.bool("minicustom", false) { didSet { Store.set(miniCustom, "minicustom") } }
    var miniRadius: Double = Store.double("miniradius", 14) { didSet { Store.set(miniRadius, "miniradius") } }
    var miniScale: Double = Store.double("miniscale", 1.0) { didSet { Store.set(miniScale, "miniscale") } }
    var miniGap: Double = Store.double("minigap", 8) { didSet { Store.set(miniGap, "minigap") } }
    var miniInset: Double = Store.double("miniinset", 8) { didSet { Store.set(miniInset, "miniinset") } }
    var miniBackground: MiniBackground = Store.pick("minibg", .original) { didSet { Store.set(miniBackground.rawValue, "minibg") } }
    var miniShadow: Bool = Store.bool("minishadow", true) { didSet { Store.set(miniShadow, "minishadow") } }
    /// Separate from the player's own corners: the cover picture, its size, and the text size.
    var miniCoverRadius: Double = Store.double("minicoverr", 4) { didSet { Store.set(miniCoverRadius, "minicoverr") } }
    var miniCoverScale: Double = Store.double("minicovers", 1.0) { didSet { Store.set(miniCoverScale, "minicovers") } }
    var miniTextScale: Double = Store.double("minitexts", 1.0) { didSet { Store.set(miniTextScale, "minitexts") } }

    // Auto theme: accents follow the background (wallpaper or animated theme)
    var autoTheme: Bool = Store.bool("autotheme", false) { didSet { Store.set(autoTheme, "autotheme") } }

    // Library & playback
    var libraryOpen: LibraryOpen = Store.pick("libopen", .bottom) { didSet { Store.set(libraryOpen.rawValue, "libopen") } }
    var libraryTabs: [LibrarySection] = Appearance.completed((Store.list("libtabs") ?? []).compactMap(LibrarySection.init(rawValue:))) {
        didSet { Store.set(libraryTabs.map(\.rawValue), "libtabs") }
    }
    var libraryHiddenTabs: [LibrarySection] = (Store.list("libhidden") ?? []).compactMap(LibrarySection.init(rawValue:)) {
        didSet { Store.set(libraryHiddenTabs.map(\.rawValue), "libhidden") }
    }
    var panelOpacity: Double = Store.double("panelopacity", 0.96) { didSet { Store.set(panelOpacity, "panelopacity") } }
    var lockScreen: Bool = Store.bool("lockscreen", true) { didSet { Store.set(lockScreen, "lockscreen") } }

    private init() {}

    private static func completed(_ tabs: [LibrarySection]) -> [LibrarySection] {
        var out = tabs
        for t in LibrarySection.allCases where !out.contains(t) { out.append(t) }
        return out
    }

    /// Library tabs in the user's order, hidden ones left out (never empty).
    var visibleLibraryTabs: [LibrarySection] {
        let v = libraryTabs.filter { !libraryHiddenTabs.contains($0) }
        return v.isEmpty ? LibrarySection.allCases : v
    }

    /// Everything that changes the web page itself.
    var webSignature: String {
        "\(desktopMode)|\(desktopZoom)|\(mobileZoom)|\(webTheme.rawValue)|\(useAccent)|\(accentHex)|\(accent2Hex)|\(cleanPage)|\(nav.rawValue)|\(nativePlayer)|"
            + "\(miniCustom)|\(miniRadius)|\(miniScale)|\(miniInset)|\(miniBackground.rawValue)|\(miniShadow)|\(miniCoverRadius)|\(miniCoverScale)|\(miniTextScale)|\(glassMaterial.rawValue)|\(glassTint)|\(glassTintSource.rawValue)|\(glassTintHex)|"
            + "\(sepOn)|\(sepSpotify)|\(sepThickness)|\(sepColorHex)|\(sepOpacity)|\(sepInset)|\(sepStyle.rawValue)|\(listSpacing)|\(listSpacingSpotify)|"
            + "\(glassRim)|\(glassRimWidth)|\(accentGradient)"     // used by the mini player's glass/accent look too
    }

    /// One or two accent colours (for gradients).
    var accentColors: [Color] { accentGradient ? [brandColor, brand2Color] : [brandColor, brandColor.opacity(0.6)] }

    /// Accent as a shape style: plain colour or gradient.
    var brandStyle: AnyShapeStyle {
        accentGradient
            ? AnyShapeStyle(LinearGradient(colors: [brandColor, brand2Color], startPoint: .topLeading, endPoint: .bottomTrailing))
            : AnyShapeStyle(brandColor)
    }

    var spring: Animation { .spring(duration: 0.5, bounce: bounce) }

    func isHidden(_ k: NavKind) -> Bool { hiddenKinds.contains(k) }

    func setHidden(_ k: NavKind, _ hidden: Bool) {
        hiddenKinds.removeAll { $0 == k }
        if hidden { hiddenKinds.append(k) }
    }

    /// Reads every setting again from storage (after importing a settings file) – the UI updates live.
    /// Generated from the declarations above: one line per setting.
    func reloadFromStore() {
        navAutoCollapse = Store.bool("navcollapse", false)
        language = Store.pick("language", .english)
        startPage = Store.pick("startpage", .home)
        haptics = Store.bool("haptics", true)
        autoUpdate = Store.bool("autoupdate", true)
        autoInstallUpdates = Store.bool("autoinstall", true)
        desktopMode = Store.bool("desktop", false)
        desktopZoom = Store.double("desktopzoom", 0.6)
        mobileZoom = Store.double("mobilezoom", 1.0)
        webTheme = Store.pick("webtheme", .oled)
        useAccent = Store.bool("useaccent", false)
        cleanPage = Store.bool("cleanpage", true)
        strip = Store.pick("strip", .auto)
        backSwipe = Store.bool("backswipe", true)
        theme = Store.pick("theme", .oled)
        intensity = Store.double("intensity", 1.0)
        pauseInLowPower = Store.bool("lowpower", true)
        frameRate = Store.double("fps", 60)
        accentHex = Store.string("accenthex") ?? Store.pick("accent", AccentChoice.mint).hex
        accent2Hex = Store.string("accent2hex") ?? "#52A8FF"
        accentGradient = Store.bool("accentgradient", false)
        backgroundSource = Store.pick("bgsource", .animated)
        wallpaperID = Store.string("wallpaper")
        wallpaperDim = Store.double("wallpaperdim", 0.1)
        libraryWallpaperDim = Store.double("libwallpaperdim", 0.45)
        nav = Store.pick("nav", .floating)
        showLabels = Store.bool("labels", true)
        barScale = Store.double("barscale", 1.0)
        barOffset = Store.double("baroffset", 0)
        swipeSelect = Store.bool("swipeselect", true)
        searchCircle = Store.bool("searchcircle", true)
        customizeCircle = Store.bool("customizecircle", true)
        drawerLeft = Store.bool("drawerleft", false)
        navOrder = (Store.list("navorder") ?? []).compactMap(NavKind.init(rawValue:)).completedOrder
        glassStyle = Store.pick("glassstyle", .regular)
        glassTint = Store.double("glasstint", 0.0)
        glassInteractive = Store.bool("glassinteractive", true)
        glassShadow = Store.bool("glassshadow", true)
        selection = Store.pick("selection", .tint)
        bounce = Store.double("bounce", 0.38)
        barFill = Store.fill("barfill", FillStyle(kind: .none))
        barFillOpacity = Store.double("barfillopacity", 0.35)
        libraryFill = Store.fill("libfill", FillStyle(kind: .none))
        nativePlayer = Store.bool("nativeplayer", true)
        playerFill = Store.fill("playerfill", FillStyle(kind: .cover))
        playerBlur = Store.bool("playerblur", true)
        playerButtons = Store.pick("playerbuttons", .glass)
        playerTint = Store.pick("playertint", .white)
        artworkScale = Store.double("artscale", 0.86)
        artworkRadius = Store.double("artradius", 20)
        artworkShadow = Store.bool("artshadow", true)
        playerVolume = Store.bool("playervolume", true)
        glassTintSource = Store.pick("glasstintsrc", .accent)
        glassTintHex = Store.string("glasstinthex") ?? "#FFFFFF"
        glassRim = Store.double("glassrim", 0)
        glassRimWidth = Store.double("glassrimw", 1)
        glassSheen = Store.bool("glasssheen", false)
        glassShadowStrength = Store.double("glassshadowk", 0.28)
        glassShadowRadius = Store.double("glassshadowr", 14)
        glassMaterial = Store.pick("glassmat", .thin)
        glassMorph = Store.double("glassmorph", 14)
        glassSolidOpacity = Store.double("glasssolid", 0.92)
        glassOff = (Store.list("glassoff") ?? []).compactMap(GlassSurface.init(rawValue:))
        barRounded = Store.bool("barrounded", false)
        barRadius = Store.double("barradius", 22)
        sepOn = Store.bool("sepon", false)
        sepThickness = Store.double("septhick", 0.5)
        sepColor = Store.pick("sepcolor", .white)
        sepHex = Store.string("sephex") ?? "#FFFFFF"
        sepOpacity = Store.double("sepopacity", 0.16)
        sepInset = Store.double("sepinset", 0)
        sepStyle = Store.pick("sepstyle", .solid)
        sepLibrary = Store.bool("seplib", true)
        sepSpotify = Store.bool("sepspot", true)
        listSpacing = Store.double("listspacing", 0)
        listSpacingSpotify = Store.bool("listspacingweb", false)
        listScale = Store.double("listscale", 1.0)
        libCover = Store.double("libcover", 52)
        libCoverRadius = Store.double("libcoverr", 8)
        libLayout = Store.pick("liblayout", .list)
        libSubtitles = Store.bool("libsub", true)
        libPlayIcon = Store.bool("libplay", true)
        miniCustom = Store.bool("minicustom", false)
        miniRadius = Store.double("miniradius", 14)
        miniScale = Store.double("miniscale", 1.0)
        miniGap = Store.double("minigap", 8)
        miniInset = Store.double("miniinset", 8)
        miniBackground = Store.pick("minibg", .original)
        miniShadow = Store.bool("minishadow", true)
        miniCoverRadius = Store.double("minicoverr", 4)
        miniCoverScale = Store.double("minicovers", 1.0)
        miniTextScale = Store.double("minitexts", 1.0)
        autoTheme = Store.bool("autotheme", false)
        libraryOpen = Store.pick("libopen", .bottom)
        libraryTabs = Appearance.completed((Store.list("libtabs") ?? []).compactMap(LibrarySection.init(rawValue:)))
        libraryHiddenTabs = (Store.list("libhidden") ?? []).compactMap(LibrarySection.init(rawValue:))
        panelOpacity = Store.double("panelopacity", 0.96)
        lockScreen = Store.bool("lockscreen", true)
        hiddenKinds = ((Store.list("navhidden") ?? ["other"])
            + ((Store.list("navorder") ?? []).contains("player") ? [] : ["player"])).compactMap(NavKind.init(rawValue:))
    }

    func resetAll() {
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("ap.") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        language = .english; startPage = .home; haptics = true; autoUpdate = true
        desktopMode = false; desktopZoom = 0.6; mobileZoom = 1.0; webTheme = .oled; useAccent = false
        cleanPage = true; strip = .auto; backSwipe = true
        theme = .oled; intensity = 1.0; pauseInLowPower = true; frameRate = 60
        accentHex = AccentChoice.mint.hex; accent2Hex = "#52A8FF"; accentGradient = false
        backgroundSource = .animated; wallpaperDim = 0.1; libraryWallpaperDim = 0.45
        barFill = FillStyle(kind: .none); barFillOpacity = 0.35; libraryFill = FillStyle(kind: .none)
        nativePlayer = true; playerFill = FillStyle(kind: .cover); playerBlur = true; playerButtons = .glass; playerTint = .white
        artworkScale = 0.86; artworkRadius = 20; artworkShadow = true; playerVolume = true
        nav = .floating; showLabels = true; barScale = 1.0; barOffset = 0; swipeSelect = true
        searchCircle = true; customizeCircle = true; drawerLeft = false
        navOrder = NavKind.allCases; hiddenKinds = [.other, .player]
        glassStyle = .regular; glassTint = 0; glassInteractive = true; glassShadow = true; selection = .tint; bounce = 0.38
        panelOpacity = 0.96; lockScreen = true
        glassTintSource = .accent; glassTintHex = "#FFFFFF"; glassRim = 0; glassRimWidth = 1; glassSheen = false
        glassShadowStrength = 0.28; glassShadowRadius = 14; glassMaterial = .thin; glassMorph = 14; glassSolidOpacity = 0.92
        glassOff = []; barRounded = false; barRadius = 22
        sepOn = false; sepThickness = 0.5; sepColor = .white; sepHex = "#FFFFFF"; sepOpacity = 0.16; sepInset = 0; sepStyle = .solid
        sepLibrary = true; sepSpotify = true; listSpacing = 0; listSpacingSpotify = false; listScale = 1.0
        libCover = 52; libCoverRadius = 8; libLayout = .list; libSubtitles = true; libPlayIcon = true
        miniCustom = false; miniRadius = 14; miniScale = 1.0; miniGap = 8; miniInset = 8; miniBackground = .original; miniShadow = true
        miniCoverRadius = 4; miniCoverScale = 1.0; miniTextScale = 1.0
        autoTheme = false; libraryOpen = .bottom; libraryTabs = LibrarySection.allCases; libraryHiddenTabs = []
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
