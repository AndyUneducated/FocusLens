import CLibRaw
import Foundation

/// Reads the undemosaiced sensor data of a RAW file (via LibRaw) and reports which areas are
/// saturated or buried in noise. This is the ground truth behind "cannot be recovered".
public enum SensorAnalyzer {
    /// - Parameter block: photosites per map cell edge.
    /// - Returns: `nil` when the file holds no Bayer data LibRaw can unpack. Apple ProRAW is such
    ///   a file: it stores an already merged, demosaiced image, so there is no single sensor
    ///   exposure to judge and FocusLens makes no sensor-level claim for it.
    public static func clipMap(rawURL: URL, block: Int = 4) -> SensorClipMap? {
        var map = FLSensorMap()
        let status = rawURL.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return fl_sensor_map_create(path, Int32(block), &map)
        }
        guard status == 0, let hi = map.highlights, let lo = map.shadows else { return nil }
        defer { fl_sensor_map_free(&map) }
        let w = Int(map.width), h = Int(map.height)
        let sensor = SensorClipMap(
            width: w, height: h,
            highlights: Array(UnsafeBufferPointer(start: hi, count: w * h)),
            shadows: Array(UnsafeBufferPointer(start: lo, count: w * h))
        )
        return sensor.oriented(librawFlip: Int(map.flip))
    }
}

extension SensorClipMap {
    /// Rotates the map from sensor orientation to the orientation the photo is displayed in.
    /// LibRaw's `flip`: 0 = none, 3 = 180°, 5 = 90° counter-clockwise, 6 = 90° clockwise.
    public func oriented(librawFlip flip: Int) -> SensorClipMap {
        guard flip == 3 || flip == 5 || flip == 6 else { return self }
        let w = width, h = height
        let outW = flip == 3 ? w : h, outH = flip == 3 ? h : w
        var hi = [UInt8](repeating: 0, count: outW * outH), lo = hi
        for y in 0..<h {
            for x in 0..<w {
                let (ox, oy): (Int, Int)
                switch flip {
                case 3: (ox, oy) = (w - 1 - x, h - 1 - y)
                case 6: (ox, oy) = (h - 1 - y, x)       // 90° clockwise
                default: (ox, oy) = (y, w - 1 - x)      // 90° counter-clockwise
                }
                hi[oy * outW + ox] = highlights[y * w + x]
                lo[oy * outW + ox] = shadows[y * w + x]
            }
        }
        return SensorClipMap(width: outW, height: outH, highlights: hi, shadows: lo)
    }
}
