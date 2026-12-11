import SwiftUI

/// Liquid Glass on iOS 26+ (when built with the iOS 26 SDK), material fallback otherwise.
struct GlassBackground<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    var tint: Color? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(glass, in: shape)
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
    func glass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive, tint: tint))
    }

    func glassCircle(interactive: Bool = true, tint: Color? = nil) -> some View {
        glass(Circle(), interactive: interactive, tint: tint)
    }

    /// Hides the tab bar into a compact pill while scrolling down (iOS 26+).
    @ViewBuilder
    func minimizingTabBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
