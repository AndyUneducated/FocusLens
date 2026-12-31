import CoreGraphics
import Foundation

/// Everything FocusLens knows about one photo. Providers fill it in; the UI only reads it.
public struct PhotoMetadata: Equatable, Sendable {
    public var capture = CaptureTime()
    public var exposure = Exposure()
    public var camera = Camera()
    public var image = ImageFacts()
    public var focus: FocusInfo?
    public var gps: GPSInfo?
    public var files: [FileFacts] = []
    /// Free-form sections contributed by providers, keyed by section title. This is the extension
    /// point for "more information later": a provider can add rows without touching the model.
    public var extras: [ExtraSection] = []
    /// Identifiers of the providers that contributed, in order.
    public var sources: [String] = []

    public init() {}
}

public struct CaptureTime: Equatable, Sendable {
    /// Wall-clock time as the camera recorded it ("2026:12:22 22:43:56" parsed without a zone).
    public var local: DateComponents?
    /// Sub-second digits as written by the camera (for example "763").
    public var subsecond: String?
    /// Offset from UTC in seconds, when known.
    public var utcOffsetSeconds: Int?
    /// How the offset was obtained.
    public var offsetSource: OffsetSource = .none

    public enum OffsetSource: String, Sendable { case none, exif, pairedFile, gps }

    public init() {}

    /// The absolute instant, when both the local time and the offset are known.
    public var date: Date? {
        guard let local, let offset = utcOffsetSeconds, let zone = TimeZone(secondsFromGMT: offset) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal.date(from: local)
    }

    /// The local time interpreted in a fixed zone, for formatting and weekday lookup.
    public var localAsDate: Date? {
        guard let local else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal.date(from: local)
    }
}

public struct Exposure: Equatable, Sendable {
    public var shutterSeconds: Double?
    public var fNumber: Double?
    public var iso: Int?
    public var focalLength: Double?
    public var focalLength35mm: Double?
    public var program: Program?
    public var biasEV: Double?
    public var metering: Metering?
    public var flashFired: Bool?
    public var stabilization: Bool?

    public enum Program: String, Sendable, CaseIterable {
        case manual, program, aperturePriority, shutterPriority, creative, action, portrait, landscape, bulb

        /// The mode-dial letter photographers know.
        public var dialLetter: String {
            switch self {
            case .manual: return "M"
            case .program: return "P"
            case .aperturePriority: return "A"
            case .shutterPriority: return "S"
            case .bulb: return "B"
            default: return "•"
            }
        }
    }

    public enum Metering: String, Sendable { case average, centerWeighted, spot, multiSpot, pattern, partial, other }

    public init() {}

    /// The classic hand-holding rule: do not go slower than 1 / (35 mm equivalent focal length).
    public var safeShutterSeconds: Double? {
        guard let f = focalLength35mm ?? focalLength, f > 0 else { return nil }
        return 1.0 / f
    }

    /// `true` when the shutter is at or slower than the hand-holding rule suggests.
    public var isShutterBelowSafe: Bool? {
        guard let s = shutterSeconds, let safe = safeShutterSeconds else { return nil }
        return s >= safe * 0.95
    }
}

public struct Camera: Equatable, Sendable {
    public var make: String?
    public var model: String?
    public var lens: String?
    public var software: String?
    public init() {}

    /// True when `software` names a program the photo went through after the camera, not the
    /// camera's own firmware. A file saved by an editor records the editor there.
    public var softwareIsEditor: Bool {
        guard let software = software?.lowercased() else { return false }
        let editors = ["adobe", "photoshop", "lightroom", "capture one", "gimp", "affinity", "darktable", "rawtherapee", "dxo",
                       "luminar", "pixelmator", "snapseed", "vsco", "on1", "acdsee", "paint", "photos ", "preview", "imagemagick"]
        return editors.contains { software.contains($0) }
    }

    /// "Sony ILCE-7RM5" style name without the brand repeated.
    public var displayName: String? {
        guard let model else { return make }
        guard let make else { return model }
        let brand = make.split(separator: " ").first.map(String.init) ?? make
        // "iPhone 17 Pro Max" already says who made it.
        if brand == "Apple" { return model }
        if model.lowercased().hasPrefix(brand.lowercased()) { return model }
        return "\(brand.capitalized) \(model)"
    }
}

public struct ImageFacts: Equatable, Sendable {
    /// Pixel size as displayed (orientation applied).
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// EXIF orientation, 1...8.
    public var orientation: Int = 1
    public var bitDepth: Int?
    public var colorProfile: String?
    public var isRAW = false
    public var hasHDRGainMap = false
    public var format: String?
    public init() {}

    public var megapixels: Double? {
        guard let w = pixelWidth, let h = pixelHeight else { return nil }
        return Double(w * h) / 1_000_000
    }
}

public struct FocusInfo: Equatable, Sendable {
    public enum Precision: String, Sendable {
        /// The camera recorded the focus frame itself (Sony).
        case exact
        /// Only a coarse subject or metering area is known (iPhone).
        case approximate
    }

    public enum Mode: String, Sendable { case manual, single, continuous, automatic, directManual }
    public enum AreaMode: String, Sendable { case wide, center, flexibleSpot, zone, expandedFlexibleSpot, tracking }

    /// Focus frame in normalised, displayed-image coordinates (origin top-left, 0...1).
    public var frame: CGRect?
    public var precision: Precision = .approximate
    public var mode: Mode?
    public var areaMode: AreaMode?
    public var tracking: Bool?

    public init() {}
}

public struct GPSInfo: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double?
    /// Compass direction the camera was pointing, degrees from true north.
    public var direction: Double?

    public init(latitude: Double, longitude: Double, altitude: Double? = nil, direction: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.direction = direction
    }
}

public struct FileFacts: Equatable, Sendable {
    public var name: String
    public var byteSize: Int64
    public var format: String
    public init(name: String, byteSize: Int64, format: String) {
        self.name = name
        self.byteSize = byteSize
        self.format = format
    }
}

public struct ExtraSection: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var rows: [Row]

    public struct Row: Equatable, Sendable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { label }
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public init(id: String, title: String, rows: [Row]) {
        self.id = id
        self.title = title
        self.rows = rows
    }
}
