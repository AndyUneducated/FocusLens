import Foundation

/// Tonal distribution of the rendered image.
public struct Histogram: Equatable, Sendable {
    public var luma = [Int](repeating: 0, count: 256)
    public var red = [Int](repeating: 0, count: 256)
    public var green = [Int](repeating: 0, count: 256)
    public var blue = [Int](repeating: 0, count: 256)
    public var pixelCount = 0

    public init() {}

    public init(buffer: RGBA8Buffer) {
        buffer.pixels.withUnsafeBufferPointer { p in
            var i = 0
            let end = buffer.width * buffer.height * 4
            while i < end {
                let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
                red[r] += 1
                green[g] += 1
                blue[b] += 1
                // Rec. 709 luma on the encoded values, as histograms in cameras do.
                luma[(r * 54 + g * 183 + b * 19) >> 8] += 1
                i += 4
            }
        }
        pixelCount = buffer.width * buffer.height
    }

    /// Bin counts scaled to 0...1 against a robust peak, so one spike does not flatten the rest.
    public func normalized(_ bins: [Int]) -> [Double] {
        let sorted = bins.sorted()
        let peak = max(1, sorted[250])
        return bins.map { min(1, Double($0) / Double(peak)) }
    }
}
