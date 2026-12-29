import CoreGraphics
import Foundation

/// A coarse map of where the picture holds fine detail, computed at full resolution.
///
/// The map measures local contrast at the pixel level. Sharp, textured areas score high; blurred
/// areas score low. Areas without texture (clear sky, a plain wall) also score low because there
/// is nothing to resolve, so "low" means "no visible detail", not necessarily "out of focus".
public struct SharpnessMap: Sendable {
    public let columns: Int
    public let rows: Int
    /// Relative detail per cell, 0...1, row-major.
    public var values: [Float]
    /// The raw energy that maps to 1.0, kept so two photos can be compared.
    public var referenceEnergy: Float

    public init(columns: Int, rows: Int, values: [Float], referenceEnergy: Float) {
        self.columns = columns
        self.rows = rows
        self.values = values
        self.referenceEnergy = referenceEnergy
    }

    /// Mean relative detail inside a normalised rectangle (top-left origin).
    public func mean(in rect: CGRect) -> Float? {
        let x0 = max(0, Int((rect.minX * Double(columns)).rounded(.down))), x1 = min(columns, Int((rect.maxX * Double(columns)).rounded(.up)))
        let y0 = max(0, Int((rect.minY * Double(rows)).rounded(.down))), y1 = min(rows, Int((rect.maxY * Double(rows)).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        var sum: Float = 0
        for y in y0..<y1 { for x in x0..<x1 { sum += values[y * columns + x] } }
        return sum / Float((x1 - x0) * (y1 - y0))
    }

    /// Normalised bounding box of the sharpest cells, a rough "what is in focus" answer.
    public func sharpestRegion(threshold: Float = 0.6) -> CGRect? {
        var minX = columns, minY = rows, maxX = -1, maxY = -1
        for y in 0..<rows {
            for x in 0..<columns where values[y * columns + x] >= threshold {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: Double(minX) / Double(columns), y: Double(minY) / Double(rows),
                      width: Double(maxX - minX + 1) / Double(columns), height: Double(maxY - minY + 1) / Double(rows))
    }

    /// A green overlay whose opacity follows the detail level, to lay over the photo.
    public func overlayImage() -> CGImage? {
        var px = [UInt8](repeating: 0, count: columns * rows * 4)
        for i in 0..<(columns * rows) {
            // Fade in from 0.25 so faint texture does not tint the whole frame.
            let v = max(0, (values[i] - 0.25) / 0.75)
            let a = min(1, v * 1.15) * 0.72
            px[i * 4] = UInt8(40 * a)
            px[i * 4 + 1] = UInt8(255 * a)
            px[i * 4 + 2] = UInt8(120 * a)
            px[i * 4 + 3] = UInt8(255 * a)
        }
        return CGImage.fromRGBA(px, width: columns, height: rows)
    }
}

public enum SharpnessAnalyzer {
    /// Computes the map from full-resolution luminance.
    ///
    /// Each cell holds the mean squared response of a 3×3 Laplacian, which reacts to detail one
    /// pixel wide: exactly what focus blur and camera shake remove first. Cell energies are then
    /// scaled between the frame's median (treated as "no detail") and its 99.5th percentile.
    ///
    /// - Parameter cell: cell edge in pixels.
    public static func analyze(_ gray: Gray8Buffer, cell: Int = 16) -> SharpnessMap {
        let w = gray.width, h = gray.height
        let cols = max(1, w / cell), rows = max(1, h / cell)
        var energy = [Float](repeating: 0, count: cols * rows)
        guard w >= 3, h >= 3 else { return SharpnessMap(columns: cols, rows: rows, values: energy, referenceEnergy: 0) }

        gray.pixels.withUnsafeBufferPointer { p in
            energy.withUnsafeMutableBufferPointer { e in
                DispatchQueue.concurrentPerform(iterations: rows) { row in
                    let yStart = max(1, row * cell), yEnd = min(h - 1, (row + 1) * cell)
                    for col in 0..<cols {
                        let xStart = max(1, col * cell), xEnd = min(w - 1, (col + 1) * cell)
                        var sum: Int = 0
                        var y = yStart
                        while y < yEnd {
                            let line = y * w
                            var x = xStart
                            while x < xEnd {
                                let c = Int(p[line + x])
                                let lap = 4 * c - Int(p[line + x - 1]) - Int(p[line + x + 1]) - Int(p[line - w + x]) - Int(p[line + w + x])
                                sum += lap * lap
                                x += 1
                            }
                            y += 1
                        }
                        let n = max(1, (yEnd - yStart) * (xEnd - xStart))
                        e[row * cols + col] = Float(sum) / Float(n)
                    }
                }
            }
        }

        let sorted = energy.sorted()
        let floor = sorted[sorted.count / 2]
        let top = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.995))]
        let span = max(top - floor, 1e-3)
        var values = energy.map { min(1, max(0, ($0 - floor) / span)) }
        values = boxBlur(values, columns: cols, rows: rows)
        return SharpnessMap(columns: cols, rows: rows, values: values, referenceEnergy: top)
    }

    /// 3×3 mean, so the overlay reads as regions and not as speckle.
    static func boxBlur(_ v: [Float], columns: Int, rows: Int) -> [Float] {
        var out = v
        for y in 0..<rows {
            for x in 0..<columns {
                var sum: Float = 0, n: Float = 0
                for dy in -1...1 {
                    for dx in -1...1 {
                        let yy = y + dy, xx = x + dx
                        if yy >= 0, yy < rows, xx >= 0, xx < columns { sum += v[yy * columns + xx]; n += 1 }
                    }
                }
                out[y * columns + x] = sum / n
            }
        }
        return out
    }
}
