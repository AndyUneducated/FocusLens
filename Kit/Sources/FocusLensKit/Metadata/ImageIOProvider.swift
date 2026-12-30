import CoreGraphics
import Foundation
import ImageIO

/// The generic provider: everything ImageIO understands, for every format macOS can open.
public struct ImageIOProvider: MetadataProvider {
    public let id = "imageio"
    public init() {}

    public func canHandle(_ context: MetadataContext) -> Bool { context.imageSource != nil }

    public func contribute(to metadata: inout PhotoMetadata, context: MetadataContext) {
        let props = context.properties
        let exif = context.dictionary(kCGImagePropertyExifDictionary)
        let tiff = context.dictionary(kCGImagePropertyTIFFDictionary)
        let aux = context.dictionary(kCGImagePropertyExifAuxDictionary)
        let gps = context.dictionary(kCGImagePropertyGPSDictionary)

        // Capture time
        let rawDate = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
            ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String)
            ?? (tiff[kCGImagePropertyTIFFDateTime as String] as? String)
        metadata.capture.local = rawDate.flatMap(ExifDate.components(from:))
        metadata.capture.subsecond = string(exif[kCGImagePropertyExifSubsecTimeOriginal as String])
        if let offset = (exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)
            ?? (exif[kCGImagePropertyExifOffsetTime as String] as? String),
            let seconds = ExifDate.offsetSeconds(from: offset) {
            metadata.capture.utcOffsetSeconds = seconds
            metadata.capture.offsetSource = .exif
        }

        // Exposure
        metadata.exposure.shutterSeconds = double(exif[kCGImagePropertyExifExposureTime as String])
        metadata.exposure.fNumber = double(exif[kCGImagePropertyExifFNumber as String])
        if let isos = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Any], let first = isos.first {
            metadata.exposure.iso = int(first)
        }
        metadata.exposure.focalLength = double(exif[kCGImagePropertyExifFocalLength as String])
        metadata.exposure.focalLength35mm = double(exif[kCGImagePropertyExifFocalLenIn35mmFilm as String])
        metadata.exposure.biasEV = double(exif[kCGImagePropertyExifExposureBiasValue as String])
        if let program = int(exif[kCGImagePropertyExifExposureProgram as String]) {
            metadata.exposure.program = Self.program(program)
        }
        if let metering = int(exif[kCGImagePropertyExifMeteringMode as String]) {
            metadata.exposure.metering = Self.metering(metering)
        }
        if let flash = int(exif[kCGImagePropertyExifFlash as String]) {
            metadata.exposure.flashFired = flash & 1 == 1
        }

        // Camera
        metadata.camera.make = string(tiff[kCGImagePropertyTIFFMake as String])
        metadata.camera.model = string(tiff[kCGImagePropertyTIFFModel as String])
        metadata.camera.software = string(tiff[kCGImagePropertyTIFFSoftware as String])
        metadata.camera.lens = string(exif[kCGImagePropertyExifLensModel as String])
            ?? string(aux[kCGImagePropertyExifAuxLensModel as String])

        // Image facts
        let orientation = int(props[kCGImagePropertyOrientation as String]) ?? 1
        metadata.image.orientation = orientation
        if let w = int(props[kCGImagePropertyPixelWidth as String]), let h = int(props[kCGImagePropertyPixelHeight as String]) {
            let swaps = orientation >= 5
            metadata.image.pixelWidth = swaps ? h : w
            metadata.image.pixelHeight = swaps ? w : h
        }
        metadata.image.bitDepth = int(props[kCGImagePropertyDepth as String])
        metadata.image.colorProfile = string(props[kCGImagePropertyProfileName as String])
        metadata.image.isRAW = context.isRAW
        metadata.image.format = context.url.pathExtension.uppercased()
        if let source = context.imageSource {
            metadata.image.hasHDRGainMap =
                CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        }

        // GPS
        if let lat = double(gps[kCGImagePropertyGPSLatitude as String]),
           let lon = double(gps[kCGImagePropertyGPSLongitude as String]) {
            let latRef = string(gps[kCGImagePropertyGPSLatitudeRef as String]) ?? "N"
            let lonRef = string(gps[kCGImagePropertyGPSLongitudeRef as String]) ?? "E"
            var info = GPSInfo(latitude: latRef == "S" ? -lat : lat, longitude: lonRef == "W" ? -lon : lon)
            if let alt = double(gps[kCGImagePropertyGPSAltitude as String]) {
                let below = int(gps[kCGImagePropertyGPSAltitudeRef as String]) == 1
                info.altitude = below ? -alt : alt
            }
            info.direction = double(gps[kCGImagePropertyGPSImgDirection as String])
            metadata.gps = info

            // No EXIF offset? The GPS clock is UTC, so the difference to the local time gives it.
            if metadata.capture.utcOffsetSeconds == nil,
               let local = metadata.capture.localAsDate,
               let stamp = string(gps[kCGImagePropertyGPSDateStamp as String]),
               let time = string(gps[kCGImagePropertyGPSTimeStamp as String]),
               let utc = ExifDate.components(from: "\(stamp) \(time)").flatMap({ comps -> Date? in
                   var cal = Calendar(identifier: .gregorian)
                   cal.timeZone = TimeZone(secondsFromGMT: 0)!
                   return cal.date(from: comps)
               }) {
                // Time zones sit on 15-minute steps; the GPS fix may lag the shutter by seconds.
                let raw = local.timeIntervalSince(utc)
                let rounded = (raw / 900).rounded() * 900
                if abs(raw - rounded) < 120, abs(rounded) <= 14 * 3600 {
                    metadata.capture.utcOffsetSeconds = Int(rounded)
                    metadata.capture.offsetSource = .gps
                }
            }
        }
    }

    static func program(_ value: Int) -> Exposure.Program? {
        switch value {
        case 1: return .manual
        case 2: return .program
        case 3: return .aperturePriority
        case 4: return .shutterPriority
        case 5: return .creative
        case 6: return .action
        case 7: return .portrait
        case 8: return .landscape
        case 9: return .bulb
        default: return nil
        }
    }

    static func metering(_ value: Int) -> Exposure.Metering? {
        switch value {
        case 1: return .average
        case 2: return .centerWeighted
        case 3: return .spot
        case 4: return .multiSpot
        case 5: return .pattern
        case 6: return .partial
        case 0: return nil
        default: return .other
        }
    }
}

func double(_ value: Any?) -> Double? {
    if let n = value as? NSNumber { return n.doubleValue }
    if let s = value as? String { return Double(s) }
    return nil
}

func int(_ value: Any?) -> Int? {
    if let n = value as? NSNumber { return n.intValue }
    if let s = value as? String { return Int(s) }
    return nil
}

func string(_ value: Any?) -> String? {
    if let s = value as? String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    if let n = value as? NSNumber { return n.stringValue }
    return nil
}

/// EXIF date helpers. EXIF dates carry no zone, so they are kept as components.
public enum ExifDate {
    /// Parses "2026:12:22 22:43:56" (also tolerates "-" separators and a missing time).
    public static func components(from text: String) -> DateComponents? {
        let numbers = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        // "0000:00:00 00:00:00" is how cameras write "not set"; never turn it into a date.
        guard numbers.count >= 3, numbers[0] > 0, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]) else { return nil }
        if numbers.count > 3, !(0...23).contains(numbers[3]) { return nil }
        if numbers.count > 4, !(0...59).contains(numbers[4]) { return nil }
        if numbers.count > 5, !(0...60).contains(numbers[5]) { return nil }
        var c = DateComponents()
        c.year = numbers[0]
        c.month = numbers[1]
        c.day = numbers[2]
        c.hour = numbers.count > 3 ? numbers[3] : 0
        c.minute = numbers.count > 4 ? numbers[4] : 0
        c.second = numbers.count > 5 ? numbers[5] : 0
        return c
    }

    /// Parses "+08:00" / "-08:00" into seconds east of UTC.
    public static func offsetSeconds(from text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let sign = t.first, sign == "+" || sign == "-" else { return nil }
        let parts = t.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, parts[0] <= 14, parts[1] < 60 else { return nil }
        let seconds = parts[0] * 3600 + parts[1] * 60
        return sign == "-" ? -seconds : seconds
    }
}
