import SwiftUI
import UIKit
import ImageIO

/// Small in-memory + disk cached, downsampled image loader. AsyncImage re-downloads and decodes full-size
/// covers every time a row scrolls into view, which is what made the lists stutter.
@MainActor
final class ImageCache {
    static let shared = ImageCache()
    private let mem = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 200 << 20)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    func clear() { mem.removeAllObjects(); session.configuration.urlCache?.removeAllCachedResponses() }

    init() { mem.totalCostLimit = 60 << 20 }

    /// Same picture at different sizes (list row vs. big player) is cached per size.
    private func key(_ url: URL, _ maxPixel: CGFloat) -> String { url.absoluteString + "@" + String(Int(maxPixel)) }

    func cached(_ url: URL, maxPixel: CGFloat = 360) -> UIImage? { mem.object(forKey: key(url, maxPixel) as NSString) }

    func load(_ url: URL, maxPixel: CGFloat = 360) async -> UIImage? {
        let k = key(url, maxPixel)
        if let i = mem.object(forKey: k as NSString) { return i }
        if let t = inflight[k] { return await t.value }
        let s = session
        let t = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (data, _) = try? await s.data(from: url) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }
        inflight[k] = t
        let img = await t.value
        inflight[k] = nil
        if let img { mem.setObject(img, forKey: k as NSString, cost: Int(img.size.width * img.size.height * 4)) }
        return img
    }
}

/// Drop-in for AsyncImage(url:) { fill } placeholder.
struct CachedImage: View {
    let url: URL
    var maxPixel: CGFloat = 360
    /// Keeps the old picture until the new one is there and crossfades (player cover).
    var fade = false
    @State private var image: UIImage?

    init(url: URL, maxPixel: CGFloat = 360, fade: Bool = false) {
        self.url = url
        self.fade = fade
        self.maxPixel = maxPixel
        // already loaded once → shown in the very first frame (no grey flash while scrolling back)
        _image = State(initialValue: MainActor.assumeIsolated { ImageCache.shared.cached(url, maxPixel: maxPixel) })
    }

    /// Failed without a network → tried again when it is back.
    private struct Key: Equatable { let url: URL; let net: Int }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .id(fade ? ObjectIdentifier(image) : nil)
                    .transition(.opacity)
            } else {
                Color.white.opacity(0.08)
            }
        }
        .task(id: Key(url: url, net: image == nil ? Net.shared.generation : 0)) {
            if let c = ImageCache.shared.cached(url, maxPixel: maxPixel) {
                if image !== c { if fade { withAnimation(.smooth(duration: 0.35)) { image = c } } else { image = c } }
                return
            }
            // rows that only fly by while scrolling fast start no download at all
            if !url.isFileURL { try? await Task.sleep(nanoseconds: 50_000_000) }
            if Task.isCancelled { return }
            let loaded = await ImageCache.shared.load(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            if fade { withAnimation(.smooth(duration: 0.35)) { image = loaded } } else if let loaded { image = loaded }
        }
    }
}
