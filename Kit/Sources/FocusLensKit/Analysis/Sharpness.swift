import CoreGraphics
import Foundation

/// A coarse map of how sharp the picture is, computed from full-resolution pixels.
///
/// Every cell gets a score from 0 (blurred) to 1 (as sharp as the pixels allow), or no score at
/// all when the cell has no texture to judge (clear sky, a plain wall, deep shadow). "No score"
/// is deliberately different from "blurred": without texture nobody can tell.
public struct SharpnessMap: Sendable {
    public let columns: Int
    public let rows: Int
    /// Sharpness per cell, 0...1, row-major. `SharpnessMap.unknown` marks cells without texture.
    public var values: [Float]

    public static let unknown: Float = -1

    public init(columns: Int, rows: Int, values: [Float]) {
        self.columns = columns
        self.rows = rows
        self.values = values
    }

    /// Mean sharpness of the textured cells inside a normalised rectangle (top-left origin).
    /// `nil` when the rectangle holds no texture.
    public func mean(in rect: CGRect) -> Float? {
        let x0 = max(0, Int((rect.minX * Double(columns)).rounded(.down))), x1 = min(columns, Int((rect.maxX * Double(columns)).rounded(.up)))
        let y0 = max(0, Int((rect.minY * Double(rows)).rounded(.down))), y1 = min(rows, Int((rect.maxY * Double(rows)).rounded(.up)))
        guard x1 > x0, y1 > y0 else { return nil }
        var sum: Float = 0, n = 0
        for y in y0..<y1 {
            for x in x0..<x1 where values[y * columns + x] >= 0 {
                sum += values[y * columns + x]
                n += 1
            }
        }
        // A frame that is mostly textureless cannot be judged from a stray cell or two.
        let total = (x1 - x0) * (y1 - y0)
        return n * 5 >= total ? sum / Float(n) : nil
    }

    /// Sharpness of the best areas of the photo: the 90th percentile of the textured cells.
    /// Low values mean nothing in the frame is sharp (missed focus everywhere, or motion blur).
    public var peak: Float? {
        let textured = values.filter { $0 >= 0 }.sorted()
        guard textured.count >= 8 else { return nil }
        return textured[min(textured.count - 1, Int(Double(textured.count) * 0.9))]
    }

    /// Share of the frame that has texture to judge.
    public var texturedFraction: Double {
        Double(values.reduce(0) { $0 + ($1 >= 0 ? 1 : 0) }) / Double(max(1, values.count))
    }

    /// Normalised bounding box of the sharp cells, a rough "what is in focus" answer.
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

    /// Cells below this score count as soft: out of focus, or blurred by motion.
    public static let softThreshold: Float = 0.35

    /// Share of the textured cells that are soft. `nil` when there is too little texture to say.
    public var softFraction: Double? {
        let textured = values.filter { $0 >= 0 }
        guard textured.count >= 8 else { return nil }
        return Double(textured.filter { $0 < Self.softThreshold }.count) / Double(textured.count)
    }

    /// A magenta overlay over the soft cells, stronger the softer they are. Cells without
    /// texture stay clear: a blank wall cannot be told from a blurred one.
    public func softOverlayImage() -> CGImage? {
        var px = [UInt8](repeating: 0, count: columns * rows * 4)
        let limit = Self.softThreshold + 0.10
        for i in 0..<(columns * rows) where values[i] >= 0 && values[i] < limit {
            let a = min(1, (limit - values[i]) / limit * 1.5) * 0.46
            px[i * 4] = UInt8(255 * a)
            px[i * 4 + 1] = UInt8(50 * a)
            px[i * 4 + 2] = UInt8(170 * a)
            px[i * 4 + 3] = UInt8(255 * a)
        }
        return CGImage.fromRGBA(px, width: columns, height: rows)
    }

    /// A green overlay whose opacity follows the sharpness, to lay over the photo.
    public func overlayImage() -> CGImage? {
        var px = [UInt8](repeating: 0, count: columns * rows * 4)
        for i in 0..<(columns * rows) {
            // Only the sharp end of the scale is tinted, and lightly, so the photo stays readable.
            let v = max(0, (values[i] - 0.55) / 0.45)
            let a = min(1, v * 1.15) * 0.42
            px[i * 4] = UInt8(40 * a)
            px[i * 4 + 1] = UInt8(255 * a)
            px[i * 4 + 2] = UInt8(120 * a)
            px[i * 4 + 3] = UInt8(255 * a)
        }
        return CGImage.fromRGBA(px, width: columns, height: rows)
    }
}

public enum SharpnessAnalyzer {
    /// Edge length of a map cell in full-resolution pixels.
    public static let cell = 32

    /// Computes the map from full-resolution luminance.
    ///
    /// Blur removes the finest detail first. The analyser therefore measures detail energy (the
    /// mean squared response of a 3×3 Laplacian) at two scales, the original pixels and a 4×
    /// reduction, and scores each cell by the ratio of the two. A crisp edge keeps much of its
    /// energy at pixel scale; a blurred edge keeps almost none, whatever its contrast. Because it
    /// is a ratio, a bright sign and a dim fabric are judged alike, which a plain contrast
    /// measure cannot do.
    ///
    /// Sensor noise also lives at pixel scale and would read as "sharp", so the noise energy is
    /// estimated from the flattest cells of the frame and subtracted, and cells whose coarse
    /// energy does not rise clearly above it are reported as untextured.
    public static func analyze(_ gray: Gray8Buffer) -> SharpnessMap {
        let cell = Self.cell
        let cols = max(1, gray.width / cell), rows = max(1, gray.height / cell)
        guard gray.width >= cell * 2, gray.height >= cell * 2 else {
            return SharpnessMap(columns: cols, rows: rows, values: [Float](repeating: SharpnessMap.unknown, count: cols * rows))
        }
        let quarter = downsample(downsample(gray))
        let fine = energy(gray, cell: cell, columns: cols, rows: rows)
        let coarse = energy(quarter, cell: cell / 4, columns: cols, rows: rows)

        // Noise: the flattest tenth of the frame shows what pure noise contributes at pixel scale.
        // Averaging 4×4 pixels divides noise variance by 16, hence the coarse-scale share.
        let noiseFine = fine.sorted()[fine.count / 10]
        let noiseCoarse = noiseFine / 16
        let textureGate = max(18, noiseCoarse * 4)

        var ratios = [Float](repeating: SharpnessMap.unknown, count: cols * rows)
        for i in 0..<ratios.count {
            let c = coarse[i] - noiseCoarse
            guard c > textureGate else { continue }
            ratios[i] = max(0, fine[i] - noiseFine) / c
        }
        let scale = fullScaleRatio(ratios)
        let values = ratios.map { $0 < 0 ? SharpnessMap.unknown : score(ratio: $0, fullScale: scale) }
        return SharpnessMap(columns: cols, rows: rows, values: smooth(values, columns: cols, rows: rows))
    }

    /// The ratio that counts as "fully sharp" for this photo.
    ///
    /// Cameras differ in how crisp their output is (a 60 MP mirrorless file holds more pixel-level
    /// contrast than a phone's processed HEIC), so the top of the scale follows the best detail
    /// found in the frame. It is bounded on both sides: a photo with nothing sharp in it cannot
    /// lower the bar below 0.10 and promote its blur to "sharp".
    static func fullScaleRatio(_ ratios: [Float]) -> Float {
        let textured = ratios.filter { $0 >= 0 }.sorted()
        guard !textured.isEmpty else { return 0.10 }
        let best = textured[min(textured.count - 1, Int(Double(textured.count) * 0.95))]
        return min(0.40, max(0.10, best))
    }

    /// Maps the fine-to-coarse energy ratio onto 0...1 on a logarithmic scale that spans a factor
    /// of 8 below the full-scale ratio.
    ///
    /// Calibrated on real camera files blurred by known amounts: straight-from-camera detail sits
    /// around 0.08–0.3; a Gaussian blur of σ = 1 px divides the ratio by about 3.5 and σ = 2.5 px
    /// by about 8, which is where the score reaches 0.
    static func score(ratio: Float, fullScale: Float = 0.10) -> Float {
        let lo = fullScale / 8
        guard ratio > lo else { return 0 }
        return min(1, log10(ratio / lo) / log10(fullScale / lo))
    }

    /// 2×2 box reduction.
    static func downsample(_ g: Gray8Buffer) -> Gray8Buffer {
        let w = g.width / 2, h = g.height / 2, srcW = g.width
        var out = [UInt8](repeating: 0, count: w * h)
        g.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let a = y * 2 * srcW, b = a + srcW
                    for x in 0..<w {
                        let i = x * 2
                        // Spelled out step by step: one long expression is slow to type-check.
                        let top: Int = Int(src[a + i]) + Int(src[a + i + 1])
                        let bottom: Int = Int(src[b + i]) + Int(src[b + i + 1])
                        let mean: Int = (top + bottom + 2) >> 2
                        dst[y * w + x] = UInt8(mean)
                    }
                }
            }
        }
        return Gray8Buffer(width: w, height: h, pixels: out)
    }

    /// Mean squared Laplacian per cell.
    static func energy(_ g: Gray8Buffer, cell: Int, columns: Int, rows: Int) -> [Float] {
        let w = g.width, h = g.height
        var out = [Float](repeating: 0, count: columns * rows)
        g.pixels.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { e in
                DispatchQueue.concurrentPerform(iterations: rows) { row in
                    let yStart = max(1, row * cell), yEnd = min(h - 1, (row + 1) * cell)
                    for col in 0..<columns {
                        let xStart = max(1, col * cell), xEnd = min(w - 1, (col + 1) * cell)
                        var sum = 0
                        var y = yStart
                        while y < yEnd {
                            let line = y * w
                            var x = xStart
                            while x < xEnd {
                                let i = line + x
                                let horizontal: Int = Int(p[i - 1]) + Int(p[i + 1])
                                let vertical: Int = Int(p[i - w]) + Int(p[i + w])
                                let lap: Int = 4 * Int(p[i]) - horizontal - vertical
                                sum += lap * lap
                                x += 1
                            }
                            y += 1
                        }
                        e[row * columns + col] = Float(sum) / Float(max(1, (yEnd - yStart) * (xEnd - xStart)))
                    }
                }
            }
        }
        return out
    }

    /// 3×3 mean over the textured neighbours, so the overlay reads as regions and not as speckle.
    /// Untextured cells stay untextured.
    static func smooth(_ v: [Float], columns: Int, rows: Int) -> [Float] {
        var out = v
        for y in 0..<rows {
            for x in 0..<columns where v[y * columns + x] >= 0 {
                var sum: Float = 0, n: Float = 0
                for dy in -1...1 {
                    for dx in -1...1 {
                        let yy = y + dy, xx = x + dx
                        guard yy >= 0, yy < rows, xx >= 0, xx < columns else { continue }
                        let s = v[yy * columns + xx]
                        if s >= 0 { sum += s; n += 1 }
                    }
                }
                out[y * columns + x] = sum / n
            }
        }
        return out
    }
}
