import SwiftUI
import UIKit
import WebKit

/// Edge-to-edge web view: bars and notch are handled by the app, so pages (and above all games) really get every pixel.
final class PageView: WKWebView {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}

/// Holds the web view of a tab. The same view moves between the page and the mini player, nothing is loaded again.
struct WebHost: UIViewRepresentable {
    let tab: Tab
    var insets = UIEdgeInsets.zero
    var touch = true
    var mini = false

    final class Box: UIView {
        weak var web: WKWebView?
        var insets = UIEdgeInsets.zero
        override var safeAreaInsets: UIEdgeInsets { .zero }

        func put(_ wv: WKWebView) {
            if web !== wv {
                if let web, web.superview === self { web.removeFromSuperview() }
                web = wv
            }
            if wv.superview !== self { addSubview(wv); setNeedsLayout() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let web, web.superview === self, bounds.width > 20, bounds.height > 20 else { return }
            if web.frame != bounds { web.frame = bounds }
        }
        func inset(_ i: UIEdgeInsets) {
            guard let web, web.superview === self else { return }
            let s = web.scrollView
            if s.contentInset != i {
                let atTop = s.contentOffset.y <= -s.contentInset.top + 1
                s.contentInset = i
                s.scrollIndicatorInsets = i
                if atTop { s.contentOffset.y = -i.top }
            }
            // tells the page which part is covered: fixed bars of websites sit above ours
            if #available(iOS 26.0, *) {
                if web.obscuredContentInsets != i { web.obscuredContentInsets = i }
            } else {
                let set = NSSelectorFromString("_setObscuredInsets:")
                if insets != i, web.responds(to: set), let imp = web.method(for: set) {
                    typealias Fn = @convention(c) (AnyObject, Selector, UIEdgeInsets) -> Void
                    unsafeBitCast(imp, to: Fn.self)(web, set, i)
                }
            }
            insets = i
        }
    }

    func makeUIView(context: Context) -> Box {
        let b = Box()
        b.clipsToBounds = true
        return b
    }
    func updateUIView(_ b: Box, context: Context) {
        // a view that is just fading out must not take the page back
        guard !tab.isStart, (Browser.shared.miniID == tab.id) == mini else { return }
        let wv = tab.wake()
        b.put(wv)
        b.inset(insets)
        wv.isUserInteractionEnabled = touch
    }
    static func dismantleUIView(_ b: Box, coordinator: ()) {
        if let w = b.web, w.superview === b { w.removeFromSuperview() }
    }
}
