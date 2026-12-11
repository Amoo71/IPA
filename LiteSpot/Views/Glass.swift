import SwiftUI
import Observation

/// Liquid Glass on iOS 26+ (when built with the iOS 26 SDK), material fallback otherwise.
/// With `id` + `namespace`, glass shapes inside a `GlassContainer` morph into each other.
struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var tint: Color? = nil
    var id: String? = nil
    var namespace: Namespace.ID? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if let id, let namespace {
                content.glassEffect(glass, in: shape).glassEffectID(id, in: namespace)
            } else {
                content.glassEffect(glass, in: shape)
            }
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
        #else
        content.background(.ultraThinMaterial, in: shape)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var glass: Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }
    #endif
}

extension View {
    func glass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil,
                         id: String? = nil, in namespace: Namespace.ID? = nil) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive, tint: tint, id: id, namespace: namespace))
    }

    func glassCircle(interactive: Bool = true, tint: Color? = nil) -> some View {
        glass(Circle(), interactive: interactive, tint: tint)
    }

    /// Reports scrolling so the navigation bar can tuck itself away (iOS 18+).
    @ViewBuilder
    func reportsScroll() -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { old, new in
                ChromeState.shared.scrolled(from: old, to: new)
            }
        } else {
            self
        }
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
            .animation(.spring(duration: 0.3, bounce: 0.5), value: configuration.isPressed)
    }
}

/// Whether the navigation chrome is tucked away (auto-hide while scrolling down).
@Observable
final class ChromeState {
    static let shared = ChromeState()
    var collapsed = false

    static let spring = Animation.spring(duration: 0.5, bounce: 0.38)

    func scrolled(from old: CGFloat, to new: CGFloat) {
        guard Appearance.shared.autoHideBar else {
            if collapsed { set(false) }
            return
        }
        let delta = new - old
        if new < 40 { set(false) }
        else if delta > 7 { set(true) }
        else if delta < -12 { set(false) }
    }

    func set(_ value: Bool) {
        guard collapsed != value else { return }
        withAnimation(Self.spring) { collapsed = value }
    }
}
