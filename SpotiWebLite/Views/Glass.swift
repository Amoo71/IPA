import SwiftUI
import Observation

/// Liquid Glass on iOS 26+ (when built with the iOS 26 SDK), material fallback otherwise.
/// Follows the user's glass settings (style, tint, interactivity, shadow).
/// With `id` + `namespace`, glass shapes inside a `GlassContainer` morph into each other.
struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var tint: Color? = nil
    var id: String? = nil
    var namespace: Namespace.ID? = nil
    var shadow = false

    func body(content: Content) -> some View {
        let look = Appearance.shared
        glassed(content)
            .shadow(color: .black.opacity(shadow && look.glassShadow ? 0.28 : 0), radius: 14, y: 5)
    }

    @ViewBuilder
    private func glassed(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let id, let namespace {
                content.glassEffect(glass, in: shape).glassEffectID(id, in: namespace)
            } else {
                content.glassEffect(glass, in: shape)
            }
        } else {
            content.background(material, in: shape)
        }
        #else
        content.background(material, in: shape)
        #endif
    }

    private var material: Material {
        Appearance.shared.glassStyle == .clear ? .ultraThinMaterial : .thinMaterial
    }

    private var tintColor: Color? {
        if let tint { return tint }
        let look = Appearance.shared
        if look.glassStyle == .tinted { return Color.brand.opacity(max(0.25, look.glassTint)) }
        return look.glassTint > 0.01 ? Color.brand.opacity(look.glassTint) : nil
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
                         id: String? = nil, in namespace: Namespace.ID? = nil, shadow: Bool = false) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive, tint: tint, id: id, namespace: namespace, shadow: shadow))
    }

    func glassCircle(interactive: Bool = true, tint: Color? = nil) -> some View {
        glass(Circle(), interactive: interactive, tint: tint)
    }
}

/// Groups glass shapes so they blend and morph like liquid (iOS 26+).
struct GlassContainer<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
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
