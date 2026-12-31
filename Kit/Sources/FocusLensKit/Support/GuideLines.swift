import CoreGraphics

/// Composition guides drawn over the photo: where the lines run, as fractions of the photo's
/// width and height (top-left origin), so they stay on the same parts of the picture at any zoom.
public struct GuideLines: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        /// Two lines each way: the rule of thirds.
        case thirds
        /// Equal parts, with the number of columns and rows chosen by the user.
        case grid
        /// Corner to corner, both ways.
        case diagonals
        public var id: String { rawValue }
    }

    public struct Segment: Equatable, Sendable {
        public var from: CGPoint
        public var to: CGPoint
        public init(from: CGPoint, to: CGPoint) {
            self.from = from
            self.to = to
        }
    }

    /// How many equal parts a side can be cut into. Two is a centre line; past twenty the lines
    /// hide the photo.
    public static let divisions = 2...20

    public var kind: Kind
    public var columns: Int
    public var rows: Int

    public init(kind: Kind, columns: Int = 4, rows: Int = 4) {
        self.kind = kind
        self.columns = Self.clamp(columns)
        self.rows = Self.clamp(rows)
    }

    public static func clamp(_ count: Int) -> Int {
        min(divisions.upperBound, max(divisions.lowerBound, count))
    }

    public var segments: [Segment] {
        switch kind {
        case .thirds: return Self.grid(columns: 3, rows: 3)
        case .grid: return Self.grid(columns: columns, rows: rows)
        case .diagonals:
            return [Segment(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 1, y: 1)),
                    Segment(from: CGPoint(x: 0, y: 1), to: CGPoint(x: 1, y: 0))]
        }
    }

    /// The inner lines only: the photo's own edges are not guides.
    private static func grid(columns: Int, rows: Int) -> [Segment] {
        var lines: [Segment] = []
        for i in 1..<max(columns, 1) {
            let x = CGFloat(i) / CGFloat(columns)
            lines.append(Segment(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: 1)))
        }
        for i in 1..<max(rows, 1) {
            let y = CGFloat(i) / CGFloat(rows)
            lines.append(Segment(from: CGPoint(x: 0, y: y), to: CGPoint(x: 1, y: y)))
        }
        return lines
    }
}
