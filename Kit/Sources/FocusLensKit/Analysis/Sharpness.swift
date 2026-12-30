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
    /// Blur widens edges. For every cell the analyser takes the steepest brightness steps it
    /// holds (the 97th percentile of the gradient) and divides them by the cell's own contrast
    /// (its brightness range). A crisp edge crosses its whole contrast within a pixel or two and
    /// scores near 1; an edge spread over ten pixels scores a fifth of that, however strong it
    /// is. Because it is a ratio, a bright sign and a dim fabric are judged alike.
    ///
    /// Sensor noise is the trap. It is as fine as real detail, and a smooth out-of-focus
    /// background has little else in it. An earlier version compared detail energy at two
    /// scales and subtracted one noise level for the whole frame; on a developed RAW the noise
    /// left over in the brighter areas read as detail and a blurred background came out sharp.
    /// Three things keep noise out here: large photos are measured at half size, where noise is
    /// a quarter as strong and real edges are still one or two pixels wide; the noise level is
    /// estimated per brightness (noise grows with light) and taken out of the gradient; and a
    /// cell whose contrast does not stand clear of its noise gets no verdict at all.
    public static func analyze(_ gray: Gray8Buffer) -> SharpnessMap {
        let cell = Self.cell
        let cols = max(1, gray.width / cell), rows = max(1, gray.height / cell)
        guard gray.width >= cell * 2, gray.height >= cell * 2 else {
            return SharpnessMap(columns: cols, rows: rows, values: [Float](repeating: SharpnessMap.unknown, count: cols * rows))
        }
        let halve = max(gray.width, gray.height) >= halfSizeFrom
        let g = halve ? downsample(gray) : gray
        let c = halve ? cell / 2 : cell
        let measured = measure(g, cell: c, columns: cols, rows: rows)
        let sigma = noiseSigma(energy(g, cell: c, columns: cols, rows: rows), brightness: measured.brightness)

        var steepness = [Float](repeating: SharpnessMap.unknown, count: cols * rows)
        for i in 0..<steepness.count {
            let contrast = measured.contrast[i]
            // Contrast must stand clear of the noise, or the "edges" are noise.
            guard contrast > max(12, 10 * sigma[i]) else { continue }
            // The 97th percentile of the gradient of pure noise is about 3.7 sigma.
            let noise = 3.7 * sigma[i], gradient = measured.gradient[i]
            steepness[i] = max(0, gradient * gradient - noise * noise).squareRoot() / contrast
        }
        let top = fullScale(steepness)
        let values = steepness.map { $0 < 0 ? SharpnessMap.unknown : score(steepness: $0, fullScale: top) }
        return SharpnessMap(columns: cols, rows: rows, values: smooth(values, columns: cols, rows: rows))
    }

    /// Photos at least this long on a side are measured at half size.
    static let halfSizeFrom = 6000

    /// The steepness that counts as "fully sharp" for this photo.
    ///
    /// Cameras and lenses differ in how crisp their best detail is, so the top of the scale
    /// follows the best detail found in the frame. It is bounded below: a photo with nothing
    /// sharp in it cannot lower the bar and promote its blur to "sharp".
    static func fullScale(_ steepness: [Float]) -> Float {
        let textured = steepness.filter { $0 >= 0 }.sorted()
        guard !textured.isEmpty else { return 0.6 }
        let best = textured[min(textured.count - 1, Int(Double(textured.count) * 0.95))]
        return min(1.0, max(0.6, best))
    }

    /// Steepness below this is plain blur: an edge spread over eight pixels or more.
    static let blurSteepness: Float = 0.25

    /// Maps steepness onto 0...1 between plain blur and the photo's best detail.
    static func score(steepness: Float, fullScale: Float = 0.6) -> Float {
        min(1, max(0, (steepness - blurSteepness) / (fullScale - blurSteepness)))
    }

    /// Per cell: the 97th percentile of the gradient magnitude, the brightness range (2nd to
    /// 98th percentile) and the mean brightness.
    static func measure(_ g: Gray8Buffer, cell: Int, columns: Int, rows: Int) -> (gradient: [Float], contrast: [Float], brightness: [Float]) {
        let w = g.width, h = g.height
        var gradient = [Float](repeating: 0, count: columns * rows)
        var contrast = [Float](repeating: 0, count: columns * rows)
        var brightness = [Float](repeating: 0, count: columns * rows)
        g.pixels.withUnsafeBufferPointer { p in
            gradient.withUnsafeMutableBufferPointer { outG in
                contrast.withUnsafeMutableBufferPointer { outC in
                    brightness.withUnsafeMutableBufferPointer { outB in
                        DispatchQueue.concurrentPerform(iterations: rows) { row in
                            var steps = [Int](repeating: 0, count: 362), levels = [Int](repeating: 0, count: 256)
                            let yStart = max(1, row * cell), yEnd = min(h - 1, (row + 1) * cell)
                            for col in 0..<columns {
                                let xStart = max(1, col * cell), xEnd = min(w - 1, (col + 1) * cell)
                                for k in 0..<steps.count { steps[k] = 0 }
                                for k in 0..<levels.count { levels[k] = 0 }
                                var count = 0, sum = 0
                                var y = yStart
                                while y < yEnd {
                                    let line = y * w
                                    var x = xStart
                                    while x < xEnd {
                                        let i = line + x
                                        let dx: Int = Int(p[i + 1]) - Int(p[i - 1])
                                        let dy: Int = Int(p[i + w]) - Int(p[i - w])
                                        let magnitude = Int(Double(dx * dx + dy * dy).squareRoot())
                                        steps[min(steps.count - 1, magnitude)] += 1
                                        levels[Int(p[i])] += 1
                                        sum += Int(p[i])
                                        count += 1
                                        x += 1
                                    }
                                    y += 1
                                }
                                guard count > 0 else { continue }
                                func percentile(_ histogram: [Int], _ share: Double) -> Int {
                                    let target = Int(Double(count) * share)
                                    var seen = 0
                                    for (value, n) in histogram.enumerated() {
                                        seen += n
                                        if seen > target { return value }
                                    }
                                    return histogram.count - 1
                                }
                                let i = row * columns + col
                                // A central difference spans two pixels, so a one-pixel step reads as its full height.
                                outG[i] = Float(percentile(steps, 0.97))
                                outC[i] = Float(percentile(levels, 0.98) - percentile(levels, 0.02))
                                outB[i] = Float(sum) / Float(count)
                            }
                        }
                    }
                }
            }
        }
        return (gradient, contrast, brightness)
    }

    /// Noise per cell, in brightness levels, from the flattest cells of similar brightness.
    ///
    /// The mean squared Laplacian of pure noise is 20 sigma². The flattest tenth of the cells at
    /// a given brightness shows what noise alone contributes there. A frame with no flat area
    /// at all would pass its texture off as noise, so the estimate is capped at what a camera
    /// file plausibly holds.
    static func noiseSigma(_ energy: [Float], brightness: [Float]) -> [Float] {
        let bins = 16
        var byBin = [[Float]](repeating: [], count: bins)
        for i in 0..<energy.count { byBin[min(bins - 1, Int(brightness[i]) / (256 / bins))].append(energy[i]) }
        let sortedAll = energy.sorted()
        let overall = sortedAll[sortedAll.count / 10]
        let table: [Float] = byBin.map { cells in
            guard cells.count >= 40 else { return overall }
            return cells.sorted()[cells.count / 10]
        }
        return brightness.map { min(6, (table[min(bins - 1, Int($0) / (256 / bins))] / 20).squareRoot()) }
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
