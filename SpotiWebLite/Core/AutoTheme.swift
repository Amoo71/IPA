import SwiftUI
import UIKit

/// Auto theme: accent colour, gradient and Spotify's accent follow the background –
/// the chosen repo wallpaper or the animated theme.
@MainActor
enum AutoTheme {
    private static var look: Appearance { .shared }
    private static let backupKey = "ap.manualaccent"

    /// Changes whenever the colours have to be worked out again.
    static var signature: String {
        "\(look.autoTheme)|\(look.backgroundSource.rawValue)|\(look.wallpaperID ?? "")|\(look.theme.rawValue)"
    }

    /// Turning it on remembers the own colours; turning it off brings them back.
    static func setEnabled(_ on: Bool) {
        guard on != look.autoTheme else { return }
        if on {
            UserDefaults.standard.set([look.accentHex, look.accent2Hex, look.accentGradient ? "1" : "0", look.useAccent ? "1" : "0"], forKey: backupKey)
            look.autoTheme = true
            apply()
        } else {
            look.autoTheme = false
            if let b = UserDefaults.standard.stringArray(forKey: backupKey), b.count == 4 {
                look.accentHex = b[0]; look.accent2Hex = b[1]
                look.accentGradient = b[2] == "1"; look.useAccent = b[3] == "1"
            }
        }
    }

    static func apply() {
        guard look.autoTheme else { return }
        let a: String, b: String
        if look.backgroundSource == .wallpaper, let w = WallpaperStore.shared.wallpaper(look.wallpaperID) {
            // worked out once per wallpaper (rendering it costs a moment)
            var cache = UserDefaults.standard.dictionary(forKey: "autotheme.cache") as? [String: [String]] ?? [:]
            if let c = cache[w.id], c.count == 2 {
                a = c[0]; b = c[1]
            } else if let img = WallpaperStore.shared.snapshot(w), let p = palette(img) {
                a = hex(p.0); b = hex(p.1)
                cache[w.id] = [a, b]
                UserDefaults.standard.set(cache, forKey: "autotheme.cache")
            } else { return }
        } else {
            let sw = look.theme.swatch.map { UIColor($0) }
            a = hex(vivid(sw.first ?? .systemGreen)); b = hex(vivid(sw.dropFirst().first ?? sw.first ?? .systemBlue))
        }
        if look.accentHex != a { look.accentHex = a }
        if look.accent2Hex != b { look.accent2Hex = b }
        if !look.accentGradient { look.accentGradient = true }
        if !look.useAccent { look.useAccent = true }
    }

    /// Two accent colours from a picture: the strongest hue, and a second, clearly different one.
    static func palette(_ img: UIImage) -> (UIColor, UIColor)? {
        guard let cg = img.cgImage else { return nil }
        let w = 24, h = 52
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }

        struct Bin { var weight = 0.0, r = 0.0, g = 0.0, b = 0.0 }
        var bins = [Bin](repeating: Bin(), count: 12)
        var sum = (r: 0.0, g: 0.0, b: 0.0)
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            sum.r += r; sum.g += g; sum.b += b
            let mx = max(r, g, b), mn = min(r, g, b), v = mx, s = mx > 0 ? (mx - mn) / mx : 0
            guard v > 0.18, s > 0.2 else { continue }
            var hue: Double
            let d = mx - mn
            if mx == r { hue = (g - b) / d } else if mx == g { hue = 2 + (b - r) / d } else { hue = 4 + (r - g) / d }
            hue = (hue / 6).truncatingRemainder(dividingBy: 1); if hue < 0 { hue += 1 }
            let weight = s * v * (v > 0.35 ? 1 : 0.5)
            let k = min(11, Int(hue * 12))
            bins[k].weight += weight; bins[k].r += r * weight; bins[k].g += g * weight; bins[k].b += b * weight
        }
        let order = bins.indices.sorted { bins[$0].weight > bins[$1].weight }
        let top = order[0]
        func color(_ k: Int) -> UIColor {
            let bn = bins[k]
            return UIColor(red: bn.r / bn.weight, green: bn.g / bn.weight, blue: bn.b / bn.weight, alpha: 1)
        }
        // nearly no colour in the picture: soft silver
        guard bins[top].weight > 1.5 else {
            let n = Double(w * h)
            let avg = UIColor(red: sum.r / n, green: sum.g / n, blue: sum.b / n, alpha: 1)
            return (UIColor(white: 0.9, alpha: 1), vivid(avg, minSat: 0.15))
        }
        let first = vivid(color(top))
        let second = order.dropFirst().first { k in
            let dist = min(abs(k - top), 12 - abs(k - top))
            return dist >= 2 && bins[k].weight >= bins[top].weight * 0.12
        }
        return (first, second.map { vivid(color($0)) } ?? shifted(first))
    }

    /// Bright and colourful enough to work as an accent on dark glass.
    private static func vivid(_ c: UIColor, minSat: CGFloat = 0.45) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: h, saturation: min(0.95, max(s, minSat)), brightness: max(b, 0.82), alpha: 1)
    }

    private static func shifted(_ c: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return UIColor(hue: (h + 0.09).truncatingRemainder(dividingBy: 1), saturation: s, brightness: max(0.7, b * 0.92), alpha: 1)
    }

    static func hex(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        func x(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", x(r), x(g), x(b))
    }
}
