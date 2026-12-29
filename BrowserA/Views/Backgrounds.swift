import SwiftUI

// Animated theme backgrounds.
// Battery rules: one single background instance for the whole app, capped frame rates,
// heavy effects rendered at reduced resolution, and everything pauses when the app is
// inactive, the full-screen player covers it, or Low Power Mode is on.

/// Deterministic pseudo-random number in [0, 1) – no per-frame state needed.
@inline(__always)
func rand01(_ i: Int, _ salt: Int) -> Double {
    var x = UInt64(bitPattern: Int64(i &* 73_856_093 ^ salt &* 19_349_663)) &+ 0x9E37_79B9_7F4A_7C15
    x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
    x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
    x ^= x >> 31
    return Double(x >> 11) / Double(1 << 53)
}

struct ThemeBackground: View {
    var paused: Bool
    /// Wallpapers: Lock state normally, Unlock (home) state while the library is open.
    var unlocked = false
    @Environment(\.scenePhase) private var phase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue

    var body: some View {
        let look = Appearance.shared
        // also rests while the iPhone is hot, so it doesn't throttle and Spotify stays smooth
        let stop = paused || phase != .active || (lowPower && look.pauseInLowPower) || hot
        Group {
            if look.backgroundSource == .wallpaper, let w = WallpaperStore.shared.wallpaper(look.wallpaperID) {
                WallpaperView(wallpaper: w, unlocked: unlocked, paused: stop)
                    .overlay(Color.black.opacity(unlocked ? 0 : look.wallpaperDim))
            } else {
                animated(look, stop: stop)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        }
    }

    @ViewBuilder
    private func animated(_ look: Appearance, stop: Bool) -> some View {
            switch look.theme {
            case .oled: Color.black
            case .rain: RainBackground(paused: stop, intensity: look.intensity)
            case .lava: LavaBackground(paused: stop, intensity: look.intensity)
            case .aurora: AuroraBackground(paused: stop, intensity: look.intensity)
            case .stars: StarsBackground(paused: stop, intensity: look.intensity)
            }
    }
}

// MARK: - Rain (wind gusts + rare, short, thin lightning)

struct RainBackground: View {
    let paused: Bool
    let intensity: Double

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.07, blue: 0.11), Color(red: 0.09, green: 0.12, blue: 0.17), Color(red: 0.03, green: 0.04, blue: 0.07)],
                startPoint: .top, endPoint: .bottom
            )
            TimelineView(.animation(minimumInterval: 1.0 / Appearance.shared.frameRate, paused: paused)) { tl in
                Canvas(rendersAsynchronously: true) { ctx, size in
                    let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
                    Rain.draw(&ctx, size: size, t: t, intensity: intensity)
                    Lightning.draw(&ctx, size: size, t: t)
                }
            }
        }
    }
}

enum Rain {
    /// Lean of the rain in radians: slow drift plus gusts.
    static func wind(_ t: Double) -> Double {
        0.17 + 0.09 * sin(t * 0.11) + 0.06 * sin(t * 0.37 + 1.3) + 0.025 * sin(t * 1.9 + 0.4)
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double, intensity: Double) {
        let angle = wind(t)
        let dx = sin(angle), dy = cos(angle), lean = tan(angle)
        let total = Int(165 * max(0.3, intensity))
        let extra = size.height * 0.45
        // 3 depth layers: far (thin, slow, dim) → near (longer, faster, brighter); one stroke call each.
        let layers: [(speed: Double, len: Double, width: Double, alpha: Double, share: Double)] = [
            (620, 9, 0.5, 0.10, 0.45),
            (930, 15, 0.8, 0.16, 0.35),
            (1380, 25, 1.15, 0.24, 0.20),
        ]
        for (li, L) in layers.enumerated() {
            var path = Path()
            let n = Int(Double(total) * L.share)
            for i in 0..<n {
                let id = li * 10_000 + i
                let speed = L.speed * (0.85 + 0.3 * rand01(id, 3))
                let fall = size.height + L.len * 2
                let p = (t * speed / fall + rand01(id, 2)).truncatingRemainder(dividingBy: 1)
                let y = -L.len + p * fall
                let x = -extra + rand01(id, 1) * (size.width + extra * 2) + (y - size.height / 2) * lean
                guard x > -30, x < size.width + 30 else { continue }
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x - L.len * dx, y: y - L.len * dy))
            }
            ctx.stroke(path, with: .color(.white.opacity(L.alpha)), style: StrokeStyle(lineWidth: L.width, lineCap: .round))
        }
    }
}

enum Lightning {
    static let slot = 19.0

    /// Brightness envelope of one strike: flash, short gap, re-strike, quick afterglow.
    static func envelope(_ l: Double) -> Double {
        if l < 0 { return 0 }
        if l < 0.055 { return 1 }
        if l < 0.10 { return 0.12 }
        if l < 0.17 { return 0.8 }
        if l < 0.42 { return 0.3 * (1 - (l - 0.17) / 0.25) }
        return 0
    }

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let s = Int(floor(t / slot))
        guard rand01(s, 7) < 0.45 else { return } // most windows have no strike: it stays rare
        let start = Double(s) * slot + 2 + rand01(s, 8) * (slot - 5)
        let e = envelope(t - start)
        guard e > 0 else { return }

        // whole sky lights up a little
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.75, green: 0.82, blue: 1).opacity(0.07 * e)))
        guard e > 0.25 else { return }

        // thin, jagged bolt with one or two branches
        var bolt = Path()
        var p = CGPoint(x: size.width * (0.15 + 0.7 * rand01(s, 9)), y: -10)
        let end = size.height * (0.38 + 0.35 * rand01(s, 10))
        var drift = (rand01(s, 11) - 0.5) * 6
        var points: [CGPoint] = [p]
        bolt.move(to: p)
        var k = 0
        while p.y < end {
            k += 1
            drift = drift * 0.6 + (rand01(s * 97 + k, 12) - 0.5) * 10
            p = CGPoint(x: p.x + drift + (rand01(s * 31 + k, 13) - 0.5) * 16, y: p.y + 12 + rand01(s * 53 + k, 14) * 16)
            bolt.addLine(to: p)
            points.append(p)
        }
        let branches = 1 + Int(rand01(s, 15) * 2)
        for b in 0..<branches where points.count > 6 {
            var q = points[2 + Int(rand01(s * 7 + b, 16) * Double(points.count - 5))]
            let dir: CGFloat = rand01(s * 5 + b, 17) < 0.5 ? -1 : 1
            bolt.move(to: q)
            for j in 0..<(4 + Int(rand01(s * 3 + b, 18) * 5)) {
                q = CGPoint(x: q.x + dir * (6 + rand01(s * 11 + j + b * 40, 19) * 12), y: q.y + 8 + rand01(s * 13 + j + b * 40, 20) * 12)
                bolt.addLine(to: q)
            }
        }
        ctx.drawLayer { glow in
            glow.addFilter(.blur(radius: 5))
            glow.stroke(bolt, with: .color(Color(red: 0.7, green: 0.8, blue: 1).opacity(0.55 * e)), lineWidth: 4)
        }
        ctx.stroke(bolt, with: .color(.white.opacity(0.95 * e)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
    }
}

// MARK: - Lava lamp (metaballs) + floating liquid-glass bubbles

struct LavaBackground: View {
    let paused: Bool
    let intensity: Double

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.13, green: 0.02, blue: 0.14), Color(red: 0.24, green: 0.03, blue: 0.20), Color(red: 0.06, green: 0.01, blue: 0.08)],
                startPoint: .top, endPoint: .bottom
            )
            TimelineView(.animation(minimumInterval: 1.0 / Appearance.shared.frameRate, paused: paused)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * 0.33 * max(0.4, intensity)
                ZStack {
                    // Metaballs are rendered at 1/4 resolution and scaled up: soft glow, 16× fewer pixels.
                    GeometryReader { geo in
                        let scale: CGFloat = 0.25
                        Canvas(rendersAsynchronously: true) { ctx, size in
                            Lava.draw(&ctx, size: size, t: t)
                        }
                        .frame(width: geo.size.width * scale, height: geo.size.height * scale)
                        .scaleEffect(1 / scale, anchor: .topLeading)
                    }
                    GlassBubbles(t: t)
                }
            }
        }
    }
}

enum Lava {
    static let orange = Color(red: 1.0, green: 0.45, blue: 0.16)
    static let pink = Color(red: 0.92, green: 0.18, blue: 0.55)

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let groups: [(Color, ClosedRange<Int>)] = [(orange, 0...3), (pink, 4...6)]
        for (color, ids) in groups {
            ctx.drawLayer { layer in
                layer.addFilter(.alphaThreshold(min: 0.5, color: color))
                layer.addFilter(.blur(radius: size.width * 0.07))
                layer.drawLayer { blobs in
                    for id in ids {
                        let r = size.width * (0.15 + 0.11 * rand01(id, 1))
                        let x = size.width * (0.18 + 0.64 * rand01(id, 2)) + size.width * 0.12 * sin(t * 0.6 + Double(id) * 1.7)
                        let phase = t * (0.16 + 0.10 * rand01(id, 3)) + rand01(id, 4) * 6.28
                        let y = size.height * (0.5 + 0.43 * sin(phase))
                        let stretch = 1.0 + 0.25 * cos(phase) // blobs stretch while rising/falling
                        blobs.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * stretch, width: r * 2, height: r * 2 * stretch)), with: .color(.white))
                    }
                }
            }
        }
    }
}

/// A few slowly rising Liquid Glass bubbles (iOS 26+), they merge when they touch.
struct GlassBubbles: View {
    let t: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            bubbles(w: w, h: h)
        }
    }

    @ViewBuilder
    private func bubbles(w: CGFloat, h: CGFloat) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 36) {
                ZStack {
                    ForEach(0..<4, id: \.self) { i in
                        let f = bubbleFrame(i, w: w, h: h)
                        Circle().fill(.clear)
                            .frame(width: f.d, height: f.d)
                            .glassEffect(.regular, in: Circle())
                            .position(x: f.x, y: f.y)
                    }
                }
            }
        } else {
            plainBubbles(w: w, h: h)
        }
        #else
        plainBubbles(w: w, h: h)
        #endif
    }

    private func plainBubbles(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                let f = bubbleFrame(i, w: w, h: h)
                fallbackBubble(f.d).position(x: f.x, y: f.y)
            }
        }
    }

    private func bubbleFrame(_ i: Int, w: CGFloat, h: CGFloat) -> (x: CGFloat, y: CGFloat, d: CGFloat) {
        let W = Double(w), H = Double(h)
        let d: Double = 34 + 46 * rand01(i, 21)
        let speed: Double = 0.035 + 0.03 * rand01(i, 22)
        let p: Double = (t * speed + rand01(i, 23)).truncatingRemainder(dividingBy: 1)
        let y: Double = H + d - p * (H + d * 2)
        let x: Double = W * (0.15 + 0.7 * rand01(i, 24)) + 26 * sin(t * 0.9 + Double(i) * 2)
        return (CGFloat(x), CGFloat(y), CGFloat(d))
    }

    private func fallbackBubble(_ d: CGFloat) -> some View {
        Circle()
            .fill(.white.opacity(0.05))
            .overlay(Circle().stroke(.white.opacity(0.28), lineWidth: 0.8))
            .frame(width: d, height: d)
    }
}

// MARK: - Aurora

struct AuroraBackground: View {
    let paused: Bool
    let intensity: Double

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.01, green: 0.03, blue: 0.07), Color(red: 0.02, green: 0.05, blue: 0.10)], startPoint: .top, endPoint: .bottom)
            TimelineView(.animation(minimumInterval: 1.0 / min(Appearance.shared.frameRate, 60), paused: paused)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000) * 0.12 * max(0.4, intensity)
                GeometryReader { geo in
                    let scale: CGFloat = 0.2
                    Canvas(rendersAsynchronously: true) { ctx, size in
                        ctx.addFilter(.blur(radius: size.width * 0.12))
                        let colors: [Color] = [
                            Color(red: 0.10, green: 0.85, blue: 0.55),
                            Color(red: 0.10, green: 0.65, blue: 0.80),
                            Color(red: 0.50, green: 0.30, blue: 0.90),
                            Color(red: 0.15, green: 0.90, blue: 0.70),
                            Color(red: 0.85, green: 0.30, blue: 0.70),
                        ]
                        for (i, c) in colors.enumerated() {
                            let x = size.width * (0.5 + 0.38 * sin(t * (0.7 + 0.2 * Double(i)) + Double(i) * 1.3))
                            let y = size.height * (0.22 + 0.16 * Double(i % 3) + 0.08 * cos(t * 0.9 + Double(i)))
                            let rw = size.width * (0.55 + 0.2 * sin(t + Double(i)))
                            let rh = size.height * 0.10
                            ctx.fill(Path(ellipseIn: CGRect(x: x - rw / 2, y: y - rh / 2, width: rw, height: rh)), with: .color(c.opacity(0.55)))
                        }
                    }
                    .frame(width: geo.size.width * scale, height: geo.size.height * scale)
                    .scaleEffect(1 / scale, anchor: .topLeading)
                }
            }
        }
    }
}

// MARK: - Stars (twinkle + rare shooting star)

struct StarsBackground: View {
    let paused: Bool
    let intensity: Double

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.01, green: 0.02, blue: 0.06), Color(red: 0.04, green: 0.04, blue: 0.13), Color(red: 0.07, green: 0.05, blue: 0.16)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.35, green: 0.30, blue: 0.60).opacity(0.18), .clear], center: .init(x: 0.7, y: 0.3), startRadius: 10, endRadius: 420)
            TimelineView(.animation(minimumInterval: 1.0 / Appearance.shared.frameRate, paused: paused)) { tl in
                Canvas(rendersAsynchronously: true) { ctx, size in
                    let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
                    let n = Int(170 * max(0.4, intensity))
                    for i in 0..<n {
                        let x = rand01(i, 31) * size.width
                        let y = rand01(i, 32) * size.height
                        let r = 0.4 + 1.3 * pow(rand01(i, 33), 3)
                        let tw = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * (0.6 + 2.2 * rand01(i, 34)) + rand01(i, 35) * 6.28))
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(tw * (0.4 + 0.6 * rand01(i, 36)))))
                    }
                    // shooting star
                    let slot = 13.0
                    let s = Int(floor(t / slot))
                    if rand01(s, 40) < 0.55 {
                        let start = Double(s) * slot + 1 + rand01(s, 41) * (slot - 3)
                        let l = (t - start) / 0.9
                        if l >= 0, l <= 1 {
                            let x0 = size.width * (0.2 + 0.7 * rand01(s, 42)), y0 = size.height * (0.05 + 0.3 * rand01(s, 43))
                            let head = CGPoint(x: x0 - 260 * l, y: y0 + 120 * l)
                            let tail = CGPoint(x: head.x + 70, y: head.y - 32)
                            var p = Path(); p.move(to: tail); p.addLine(to: head)
                            let fade = sin(l * .pi)
                            ctx.stroke(p, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.9 * fade)]), startPoint: tail, endPoint: head), lineWidth: 1.3)
                        }
                    }
                }
            }
        }
    }
}
