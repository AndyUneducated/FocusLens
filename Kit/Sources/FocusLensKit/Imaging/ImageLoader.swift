import CoreGraphics
import Foundation
import ImageIO

/// Decodes photos with ImageIO. Every call opens the file read-only and leaves nothing behind.
public enum ImageLoader {
    /// Pixel size of the image as displayed (orientation applied), without decoding it.
    public static func displaySize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let w = int(props[kCGImagePropertyPixelWidth as String]),
              let h = int(props[kCGImagePropertyPixelHeight as String]) else { return nil }
        let orientation = int(props[kCGImagePropertyOrientation as String]) ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// The preview the camera embedded in the file, if any. This is the fastest picture to get on
    /// screen (tens of milliseconds even for a 60 MP RAW) but can be much smaller than the photo.
    public static func embeddedPreview(of url: URL, maxPixel: Int = 4096) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Decodes the real image data, scaled so its longer side is at most `maxPixel`.
    /// Pass `nil` for the full resolution.
    public static func image(of url: URL, maxPixel: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var limit = maxPixel
        if limit == nil, let size = displaySize(of: url) { limit = Int(max(size.width, size.height)) }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let limit { options[kCGImageSourceThumbnailMaxPixelSize] = limit }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// A small stand-in picture for look-ahead: the preview the camera embedded in the file.
    ///
    /// Reading it costs tens of milliseconds and a few megabytes, which is what makes it safe to
    /// do speculatively. A file without an embedded preview gets none: producing one would mean
    /// decoding the whole photo, which is exactly the work look-ahead is meant to avoid.
    public static func lookAheadPreview(of url: URL, maxPixel: Int = 1600) -> CGImage? {
        guard let embedded = embeddedPreview(of: url, maxPixel: maxPixel), max(embedded.width, embedded.height) >= 240 else { return nil }
        return embedded
    }

    /// A small picture for the filmstrip: the embedded preview when there is one, else a decode.
    public static func thumbnail(of url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// An in-memory, cost-bounded image cache. FocusLens keeps no cache on disk at all.
public final class ImageCache: @unchecked Sendable {
    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private let cache = NSCache<NSString, Box>()

    /// - Parameter megabytes: upper bound for decoded pixels kept in memory.
    public init(megabytes: Int) {
        cache.totalCostLimit = megabytes * 1_048_576
    }

    public func image(for key: String) -> CGImage? { cache.object(forKey: key as NSString)?.image }

    public func store(_ image: CGImage, for key: String) {
        cache.setObject(Box(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
    }

    public func removeAll() { cache.removeAllObjects() }
}
