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
    ///
    /// With `hdr`, a file that carries HDR (an iPhone gain map, an HLG or PQ picture) is decoded
    /// with its highlights above SDR white; `isHDR` tells whether the result has any. Files
    /// without HDR decode exactly as before.
    public static func image(of url: URL, maxPixel: Int?, hdr: Bool = false) -> CGImage? {
        // Asked for a reduced size, the system RAW engine switches to a draft rendering that is
        // visibly softer. Develop the RAW in full and reduce that instead.
        if let maxPixel, PhotoLibrary.isRAW(url) {
            guard let full = image(of: url, maxPixel: nil, hdr: hdr) else { return nil }
            return resampled(full, maxPixel: maxPixel)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var limit = maxPixel
        if limit == nil, let size = displaySize(of: url) { limit = Int(max(size.width, size.height)) }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let limit { options[kCGImageSourceThumbnailMaxPixelSize] = limit }
        if hdr { options[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToHDR }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// True when the picture holds values brighter than SDR white.
    public static func isHDR(_ image: CGImage) -> Bool { image.contentHeadroom > 1.001 }

    /// Reduces `image` so its longer side is at most `maxPixel`, with high-quality resampling.
    /// Returns the image itself when it is already small enough.
    public static func resampled(_ image: CGImage, maxPixel: Int) -> CGImage {
        let longer = max(image.width, image.height)
        guard longer > maxPixel, maxPixel > 0 else { return image }
        let k = Double(maxPixel) / Double(longer)
        let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
        return resampled(image, width: w, height: h) ?? image
    }

    /// Redraws `image` at exactly `width` x `height` pixels with high-quality resampling, keeping
    /// its colour space and (for sources deeper than 8 bits) 16 bits per channel.
    ///
    /// The viewer uses this to show a photo at the exact pixel size of its place on screen: the
    /// graphics card's own reduction (blending between half-size copies) is noticeably softer.
    public static func resampled(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        // HDR needs the extra precision even when the source is 8-bit: its codes span far more range.
        let deep = image.bitsPerComponent > 8 || isHDR(image)
        var space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        if space.model != .rgb || !space.supportsOutput { space = CGColorSpace(name: CGColorSpace.displayP3)! }
        // Keep transparency when the picture has it, so a PNG looks the same at every size.
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        var info = (opaque ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue
        if deep { info |= CGBitmapInfo.byteOrder16Little.rawValue }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: deep ? 16 : 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: info) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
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
