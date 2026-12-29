import SwiftUI
import Observation

/// Liquid Glass on iOS 26+ (when built with the iOS 26 SDK), material fallback otherwise.
/// Follows the user's glass settings: style, tint colour/strength, touch reaction, rim light,
/// sheen, shadow, and per place glass or a solid surface.
/// With `id` + `namespace`, glass shapes inside a `GlassContainer` morph into each other.
struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var tint: Color? = nil
    var id: String? = nil
    var namespace: Namespace.ID? = nil
    var shadow = false
    var surface: GlassSurface = .general

    func body(content: Content) -> some View {
        let look = Appearance.shared
        surfaced(content, look)
            .overlay {
                if look.glassSheen {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.03), .clear],
                                              startPoint: .top, endPoint: .center))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if look.glassRim > 0.01 {
                    shape.stroke(LinearGradient(colors: [.white.opacity(look.glassRim), .white.opacity(look.glassRim * 0.12),
                                                         .white.opacity(look.glassRim * 0.55)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing),
                                 lineWidth: look.glassRimWidth)
                        .allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(shadow && look.glassShadow ? look.glassShadowStrength : 0),
                    radius: look.glassShadowRadius, y: look.glassShadowRadius * 0.36)
    }

    @ViewBuilder
    private func surfaced(_ content: Content, _ look: Appearance) -> some View {
        if surface == .general || look.glassOn(surface) {
            glassed(content)
        } else {
            // solid instead of glass for this place
            content.background {
                ZStack {
                    shape.fill(Color(white: 0.11).opacity(look.glassSolidOpacity))
                    if let tintColor { shape.fill(tintColor) }
                }
            }
        }
    }

    @ViewBuilder
    private func glassed(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !Note.x("d") {
            if let id, let namespace {
                content.glassEffect(glass, in: shape).glassEffectID(id, in: namespace)
            } else {
                content.glassEffect(glass, in: shape)
            }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.background {
            ZStack {
                shape.fill(Appearance.shared.glassMaterial.material)
                if let tintColor { shape.fill(tintColor) }
            }
        }
    }

    private var tintColor: Color? {
        if let tint { return tint }
        let look = Appearance.shared
        let c = look.glassTintColor
        if look.glassStyle == .tinted { return c.opacity(max(0.25, look.glassTint)) }
        return look.glassTint > 0.01 ? c.opacity(look.glassTint) : nil
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var glass: Glass {
        let look = Appearance.shared
        var g: Glass = look.glassStyle == .clear ? .clear : .regular
        if let tintColor { g = g.tint(tintColor) }
        if interactive && look.glassInteractive { g = g.interactive() }
        return g
    }
    #endif
}

extension View {
    func glass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil,
                         id: String? = nil, in namespace: Namespace.ID? = nil, shadow: Bool = false,
                         surface: GlassSurface = .general) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive, tint: tint, id: id, namespace: namespace,
                                 shadow: shadow, surface: surface))
    }

    func glassCircle(interactive: Bool = true, tint: Color? = nil) -> some View {
        glass(Circle(), interactive: interactive, tint: tint, surface: .buttons)
    }
}

/// Groups glass shapes so they blend and morph like liquid (iOS 26+).
struct GlassContainer<Content: View>: View {
    /// nil → the user's "melt together" distance.
    var spacing: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !Note.x("d") {
            GlassEffectContainer(spacing: spacing ?? CGFloat(Appearance.shared.glassMorph)) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Bouncy "bubble" press feedback.
struct BubbleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(duration: 0.28, bounce: 0.5), value: configuration.isPressed)
    }
}

/// Full-width rows: a soft highlight instead of the whole row shrinking.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.smooth(duration: configuration.isPressed ? 0.08 : 0.25), value: configuration.isPressed)
    }
}

/// Bubble press that also reports touch-down, so tabs light up before the finger lifts.
struct PressReportingStyle: ButtonStyle {
    var onPress: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(duration: 0.28, bounce: 0.5), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, p in onPress(p) }
    }
}

extension Animation {
    /// Show/hide of bars: quick and without overshoot.
    static let lsHide = Animation.smooth(duration: 0.26)
    static let lsSpring = Animation.spring(duration: 0.5, bounce: 0.38)
}
