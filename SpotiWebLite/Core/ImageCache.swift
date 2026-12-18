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
        c.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: c)
    }()

    init() { mem.totalCostLimit = 60 << 20 }

    func cached(_ url: URL) -> UIImage? { mem.object(forKey: url.absoluteString as NSString) }

    func load(_ url: URL, maxPixel: CGFloat = 360) async -> UIImage? {
        let key = url.absoluteString
        if let i = mem.object(forKey: key as NSString) { return i }
        if let t = inflight[key] { return await t.value }
        let s = session
        let t = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (data, _) = try? await s.data(from: url) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }
        inflight[key] = t
        let img = await t.value
        inflight[key] = nil
        if let img { mem.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * 4)) }
        return img
    }
}

/// Drop-in for AsyncImage(url:) { fill } placeholder.
struct CachedImage: View {
    let url: URL
    var maxPixel: CGFloat = 360
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08)
            }
        }
        .task(id: url) {
            if let c = ImageCache.shared.cached(url) { image = c; return }
            image = await ImageCache.shared.load(url, maxPixel: maxPixel)
        }
    }
}
