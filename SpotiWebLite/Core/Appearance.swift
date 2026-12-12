import SwiftUI
import Observation

enum ThemeKind: String, CaseIterable, Identifiable {
    case oled, rain, lava, aurora, stars
    var id: String { rawValue }

    var title: String {
        switch self {
        case .oled: return "OLED Schwarz"
        case .rain: return "Regen"
        case .lava: return "Lavalampe"
        case .aurora: return "Polarlicht"
        case .stars: return "Sternenhimmel"
        }
    }

    var subtitle: String {
        switch self {
        case .oled: return "Maximal sparsam"
        case .rain: return "Wind & seltene Blitze"
        case .lava: return "Flüssige Glasblasen"
        case .aurora: return "Ruhige Farbschleier"
        case .stars: return "Funkeln & Sternschnuppen"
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
        case .floating: return "Schwebende Glasleiste"
        case .fixed: return "Feste Leiste unten"
        case .sideLeft: return "Seitenleiste links"
        case .sideRight: return "Seitenleiste rechts"
        case .gestures: return "Keine Leiste – nur Wischen"
        case .spotify: return "Original Spotify-Leiste"
        }
    }

    var detail: String {
        switch self {
        case .floating: return "Liquid-Glass-Kapsel über dem Inhalt"
        case .fixed: return "Klassisch, am unteren Rand angedockt"
        case .sideLeft, .sideRight: return "Schmale Glasleiste am Rand"
        case .gestures: return "Vom rechten Rand nach links wischen öffnet das Menü"
        case .spotify: return "Spotifys eigene Leiste, Anpassen über den rechten Rand"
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

extension Color {
    static var brand: Color { Appearance.shared.accent.color }
}

/// Look & feel settings (persisted in UserDefaults).
@Observable
final class Appearance {
    static let shared = Appearance()

    var theme: ThemeKind
    var nav: NavStyle
    var accent: AccentChoice
    var showLabels: Bool
    var webTheme: WebTheme
    var useAccent: Bool
    var lockScreen: Bool
    var desktopMode: Bool
    var desktopZoom: Double
    var intensity: Double
    var pauseInLowPower: Bool

    private init() {
        let d = UserDefaults.standard
        theme = ThemeKind(rawValue: d.string(forKey: "ap.theme") ?? "") ?? .aurora
        nav = NavStyle(rawValue: d.string(forKey: "ap.nav") ?? "") ?? .floating
        accent = AccentChoice(rawValue: d.string(forKey: "ap.accent") ?? "") ?? .mint
        showLabels = d.object(forKey: "ap.labels") as? Bool ?? true
        webTheme = WebTheme(rawValue: d.string(forKey: "ap.webtheme") ?? "") ?? .original
        useAccent = d.object(forKey: "ap.useaccent") as? Bool ?? false
        lockScreen = d.object(forKey: "ap.lockscreen") as? Bool ?? true
        desktopMode = d.object(forKey: "ap.desktop") as? Bool ?? true
        desktopZoom = d.object(forKey: "ap.desktopzoom") as? Double ?? 0.6
        intensity = d.object(forKey: "ap.intensity") as? Double ?? 1.0
        pauseInLowPower = d.object(forKey: "ap.lowpower") as? Bool ?? true
    }

    /// Changes whenever any setting changes (used to trigger saving).
    var signature: String { "\(theme.rawValue)|\(nav.rawValue)|\(accent.rawValue)|\(showLabels)|\(webTheme.rawValue)|\(useAccent)|\(lockScreen)|\(desktopMode)|\(desktopZoom)|\(intensity)|\(pauseInLowPower)" }

    func save() {
        let d = UserDefaults.standard
        d.set(theme.rawValue, forKey: "ap.theme")
        d.set(nav.rawValue, forKey: "ap.nav")
        d.set(accent.rawValue, forKey: "ap.accent")
        d.set(showLabels, forKey: "ap.labels")
        d.set(webTheme.rawValue, forKey: "ap.webtheme")
        d.set(useAccent, forKey: "ap.useaccent")
        d.set(lockScreen, forKey: "ap.lockscreen")
        d.set(desktopMode, forKey: "ap.desktop")
        d.set(desktopZoom, forKey: "ap.desktopzoom")
        d.set(intensity, forKey: "ap.intensity")
        d.set(pauseInLowPower, forKey: "ap.lowpower")
    }
}
