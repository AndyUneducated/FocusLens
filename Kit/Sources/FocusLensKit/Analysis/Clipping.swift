import CoreGraphics
import Foundation

/// Where the picture has lost tonal information.
public struct ClippingResult: Sendable {
    /// Share of pixels (0...1) that are clipped white in the rendered image.
    public var highlightFraction: Double
    /// Share of pixels that are pure black in the rendered image.
    public var shadowFraction: Double
    /// Share of pixels whose sensor data is saturated. `nil` when no RAW data was analysed.
    /// These are the highlights that cannot be recovered in editing.
    public var sensorHighlightFraction: Double?
    /// Share of pixels whose sensor signal is buried in the noise floor. `nil` without RAW data.
    public var sensorShadowFraction: Double?
    /// Overlay for highlights (transparent elsewhere), sized like the analysis buffer.
    public var highlightMask: CGImage?
    /// Overlay for shadows.
    public var shadowMask: CGImage?

    public init(highlightFraction: Double, shadowFraction: Double, sensorHighlightFraction: Double? = nil,
                sensorShadowFraction: Double? = nil, highlightMask: CGImage? = nil, shadowMask: CGImage? = nil) {
        self.highlightFraction = highlightFraction
        self.shadowFraction = shadowFraction
        self.sensorHighlightFraction = sensorHighlightFraction
        self.sensorShadowFraction = sensorShadowFraction
        self.highlightMask = highlightMask
        self.shadowMask = shadowMask
    }
}

/// A per-pixel verdict from RAW sensor data, aligned with the displayed image.
public struct SensorClipMap: Sendable {
    public let width: Int
    public let height: Int
    /// 1 = at least one colour channel saturated on the sensor.
    public var highlights: [UInt8]
    /// 1 = signal within the noise floor.
    public var shadows: [UInt8]

    public init(width: Int, height: Int, highlights: [UInt8], shadows: [UInt8]) {
        self.width = width
        self.height = height
        self.highlights = highlights
        self.shadows = shadows
    }
}

public enum ClippingAnalyzer {
    /// 8-bit level at or above which a channel counts as clipped white in the rendered image.
    public static let highlightLevel: UInt8 = 253
    /// 8-bit level at or below which all channels count as clipped black.
    public static let shadowLevel: UInt8 = 2

    /// Overlay colours (premultiplied RGBA).
    /// Red: lost on the sensor, unrecoverable. Amber: clipped only in this rendering.
    static let unrecoverableHighlight: (UInt8, UInt8, UInt8, UInt8) = (235, 30, 45, 235)
    static let renderedHighlight: (UInt8, UInt8, UInt8, UInt8) = (160, 105, 14, 160)
    /// Violet: lost in noise. Translucent cyan: black only in this rendering.
    /// The recoverable colours are deliberately lighter, so what is really lost stands out.
    static let unrecoverableShadow: (UInt8, UInt8, UInt8, UInt8) = (150, 45, 245, 240)
    static let renderedShadow: (UInt8, UInt8, UInt8, UInt8) = (30, 90, 125, 125)

    /// Analyses the rendered pixels and, when a sensor map is supplied, splits every clipped
    /// area into "really lost" and "only clipped in this rendering".
    public static func analyze(_ buffer: RGBA8Buffer, sensor: SensorClipMap? = nil) -> ClippingResult {
        let w = buffer.width, h = buffer.height, count = w * h
        var hi = [UInt8](repeating: 0, count: count * 4)
        var lo = [UInt8](repeating: 0, count: count * 4)
        var hiCount = 0, loCount = 0, sensorHi = 0, sensorLo = 0

        func sensorSample(_ plane: [UInt8], _ x: Int, _ y: Int, _ s: SensorClipMap) -> Bool {
            let sx = min(s.width - 1, x * s.width / w), sy = min(s.height - 1, y * s.height / h)
            return plane[sy * s.width + sx] != 0
        }

        buffer.pixels.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    let r = p[i], g = p[i + 1], b = p[i + 2]
                    let renderedHi = r >= highlightLevel || g >= highlightLevel || b >= highlightLevel
                    let renderedLo = r <= shadowLevel && g <= shadowLevel && b <= shadowLevel
                    let lostHi = sensor.map { sensorSample($0.highlights, x, y, $0) } ?? false
                    let lostLo = sensor.map { sensorSample($0.shadows, x, y, $0) } ?? false
                    if renderedHi { hiCount += 1 }
                    if renderedLo { loCount += 1 }
                    if lostHi { sensorHi += 1 }
                    if lostLo { sensorLo += 1 }
                    if lostHi || renderedHi {
                        let c = lostHi ? unrecoverableHighlight : renderedHighlight
                        hi[i] = c.0; hi[i + 1] = c.1; hi[i + 2] = c.2; hi[i + 3] = c.3
                    }
                    if lostLo || renderedLo {
                        let c = lostLo ? unrecoverableShadow : renderedShadow
                        lo[i] = c.0; lo[i + 1] = c.1; lo[i + 2] = c.2; lo[i + 3] = c.3
                    }
                }
            }
        }
        let total = Double(max(1, count))
        return ClippingResult(
            highlightFraction: Double(hiCount) / total,
            shadowFraction: Double(loCount) / total,
            sensorHighlightFraction: sensor == nil ? nil : Double(sensorHi) / total,
            sensorShadowFraction: sensor == nil ? nil : Double(sensorLo) / total,
            highlightMask: CGImage.fromRGBA(hi, width: w, height: h),
            shadowMask: CGImage.fromRGBA(lo, width: w, height: h)
        )
    }
}
