import CoreGraphics
import Foundation
import ImageIO

/// Maps a rectangle from sensor (stored) orientation into displayed orientation.
/// Both rectangles are normalised with a top-left origin.
public func orientRect(_ r: CGRect, exifOrientation: Int) -> CGRect {
    let x = r.minX, y = r.minY, w = r.width, h = r.height
    switch exifOrientation {
    case 2: return CGRect(x: 1 - x - w, y: y, width: w, height: h)
    case 3: return CGRect(x: 1 - x - w, y: 1 - y - h, width: w, height: h)
    case 4: return CGRect(x: x, y: 1 - y - h, width: w, height: h)
    case 5: return CGRect(x: y, y: x, width: h, height: w)
    case 6: return CGRect(x: 1 - y - h, y: x, width: h, height: w)
    case 7: return CGRect(x: 1 - y - h, y: 1 - x - w, width: h, height: w)
    case 8: return CGRect(x: y, y: 1 - x - w, width: h, height: w)
    default: return r
    }
}

/// Clips a normalised rectangle to the picture. Returns `nil` when nothing of it is inside, or
/// when it is not a finite rectangle (file data is untrusted).
public func clampedToImage(_ rect: CGRect) -> CGRect? {
    guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite else { return nil }
    let clipped = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    guard !clipped.isNull, !clipped.isEmpty, clipped.width > 0, clipped.height > 0 else { return nil }
    return clipped
}

/// Reads the EXIF time-zone tags straight from the TIFF structure.
/// ImageIO drops them for some RAW formats (Sony ARW among them) although the camera wrote them.
public struct ExifOffsetProvider: MetadataProvider {
    public let id = "exif-offset"
    public init() {}

    public func canHandle(_ context: MetadataContext) -> Bool { true }

    public func contribute(to metadata: inout PhotoMetadata, context: MetadataContext) {
        guard metadata.capture.utcOffsetSeconds == nil || metadata.capture.offsetSource == .gps,
              let exif = context.exifStructure else { return }
        // 0x9011 OffsetTimeOriginal, 0x9010 OffsetTime
        for tag: UInt16 in [0x9011, 0x9010] {
            if let entry = exif.exif[tag], let text = exif.reader.string(entry),
               let seconds = ExifDate.offsetSeconds(from: text) {
                metadata.capture.utcOffsetSeconds = seconds
                metadata.capture.offsetSource = .exif
                return
            }
        }
    }
}

/// Sony maker note: the focus frame the camera actually used, plus focus and stabiliser settings.
///
/// Tag numbers follow the publicly documented Sony maker-note layout. Only plain (unencrypted)
/// tags are read.
public struct SonyMakerNoteProvider: MetadataProvider {
    public let id = "sony-makernote"
    public init() {}

    public func canHandle(_ context: MetadataContext) -> Bool {
        let make = context.dictionary(kCGImagePropertyTIFFDictionary)[kCGImagePropertyTIFFMake as String] as? String
        return make?.uppercased().hasPrefix("SONY") == true
    }

    public func contribute(to metadata: inout PhotoMetadata, context: MetadataContext) {
        guard let exif = context.exifStructure, let note = exif.makerNote else { return }
        let reader = exif.reader
        // The note is either a bare IFD or an IFD behind a 12-byte "SONY DSC \0\0\0" header.
        var start = note.valueOffset
        if reader.bytes(TIFFReader.Entry(tag: 0, type: 1, count: 4, valueOffset: start)) == [0x53, 0x4F, 0x4E, 0x59] {
            start += 12
        }
        let tags = reader.ifd(at: start)
        guard !tags.isEmpty else { return }

        var focus = metadata.focus ?? FocusInfo()
        var found = false

        // 0x2027 FocusLocation: image width, image height, focus centre x, y (sensor pixels).
        if let location = tags[0x2027].map(reader.uints), location.count == 4,
           location[0] > 0, location[1] > 0, !(location[2] == 0 && location[3] == 0) {
            let imageW = Double(location[0]), imageH = Double(location[1])
            var frameW = imageW * 0.04, frameH = imageH * 0.06
            // 0x2037 FocusFrameSize: width, height (16-bit each) and a validity byte.
            if let size = tags[0x2037].map(reader.bytes), size.count >= 4 {
                let w = Double(Int(size[0]) | Int(size[1]) << 8), h = Double(Int(size[2]) | Int(size[3]) << 8)
                if w > 0, h > 0, w <= imageW, h <= imageH { frameW = w; frameH = h }
            }
            let sensorRect = CGRect(
                x: (Double(location[2]) - frameW / 2) / imageW,
                y: (Double(location[3]) - frameH / 2) / imageH,
                width: frameW / imageW,
                height: frameH / imageH
            )
            // A frame that lies outside the picture (possible in a cropped export that kept the
            // original maker note) is no frame at all.
            if let frame = clampedToImage(orientRect(sensorRect, exifOrientation: metadata.image.orientation)) {
                focus.frame = frame
                focus.precision = .exact
                found = true
            }
        }

        // 0x201B FocusMode
        if let mode = tags[0x201B].map(reader.uints)?.first {
            switch mode {
            case 0: focus.mode = .manual
            case 2: focus.mode = .single
            case 3: focus.mode = .continuous
            case 4: focus.mode = .automatic
            case 6: focus.mode = .directManual
            default: break
            }
            found = found || focus.mode != nil
        }
        // 0x201C AFAreaModeSetting (E-mount values)
        if let area = tags[0x201C].map(reader.uints)?.first {
            switch area {
            case 0: focus.areaMode = .wide
            case 1: focus.areaMode = .center
            case 3: focus.areaMode = .flexibleSpot
            case 11: focus.areaMode = .zone
            case 12: focus.areaMode = .expandedFlexibleSpot
            default: break
            }
        }
        // 0x2021 AFTracking: 0 off, non-zero = a tracking mode was active
        if let tracking = tags[0x2021].map(reader.uints)?.first { focus.tracking = tracking != 0 }

        if found { metadata.focus = focus }

        // 0xB026 ImageStabilization: 0 off, 1 on
        if let stabilization = tags[0xB026].map(reader.uints)?.first, stabilization <= 1 {
            metadata.exposure.stabilization = stabilization == 1
        }
    }
}

/// EXIF SubjectArea: the area the camera focused and metered on. iPhones write it; so do some
/// other cameras. It is a region, not a focus point, so it is reported as approximate and drawn
/// differently in the UI. A vendor provider that knows the exact frame takes precedence.
public struct SubjectAreaProvider: MetadataProvider {
    public let id = "exif-subject-area"
    public init() {}

    public func canHandle(_ context: MetadataContext) -> Bool {
        context.dictionary(kCGImagePropertyExifDictionary)[kCGImagePropertyExifSubjectArea as String] != nil
    }

    public func contribute(to metadata: inout PhotoMetadata, context: MetadataContext) {
        guard metadata.focus?.frame == nil else { return }
        let exif = context.dictionary(kCGImagePropertyExifDictionary)
        guard let area = exif[kCGImagePropertyExifSubjectArea as String] as? [NSNumber], area.count >= 2,
              let sensorW = double(exif[kCGImagePropertyExifPixelXDimension as String])
                ?? double(context.properties[kCGImagePropertyPixelWidth as String]),
              let sensorH = double(exif[kCGImagePropertyExifPixelYDimension as String])
                ?? double(context.properties[kCGImagePropertyPixelHeight as String]),
              sensorW > 0, sensorH > 0 else { return }
        let cx = area[0].doubleValue, cy = area[1].doubleValue
        var w = sensorW * 0.1, h = sensorH * 0.1
        if area.count == 3 { w = area[2].doubleValue; h = w }            // circle: diameter
        if area.count >= 4 { w = area[2].doubleValue; h = area[3].doubleValue }
        let rect = CGRect(x: (cx - w / 2) / sensorW, y: (cy - h / 2) / sensorH, width: w / sensorW, height: h / sensorH)
        guard let frame = clampedToImage(orientRect(rect, exifOrientation: metadata.image.orientation)) else { return }
        var focus = metadata.focus ?? FocusInfo()
        focus.frame = frame
        focus.precision = .approximate
        metadata.focus = focus
    }
}
