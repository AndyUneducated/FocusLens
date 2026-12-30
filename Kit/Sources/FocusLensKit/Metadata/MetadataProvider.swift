import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Read-only view of one file that providers share, so the file is opened and parsed once.
public final class MetadataContext {
    public let url: URL
    public let contentType: UTType?

    public init(url: URL) {
        self.url = url
        self.contentType = UTType(filenameExtension: url.pathExtension)
    }

    /// ImageIO's property dictionary for the primary image.
    public private(set) lazy var imageSource: CGImageSource? =
        CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)

    public private(set) lazy var properties: [String: Any] = {
        guard let imageSource else { return [:] }
        return CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] ?? [:]
    }()

    /// The file, memory-mapped where that is safe. Pages are only read when a provider touches
    /// them. On removable and network volumes the system reads the file instead, because a
    /// mapped page that disappears (a card pulled out mid-read) would crash the app.
    public private(set) lazy var mappedData: Data? = try? Data(contentsOf: url, options: [.mappedIfSafe])

    /// The EXIF TIFF structure, for providers that need tags ImageIO does not expose.
    public private(set) lazy var exifStructure: ExifStructure? = mappedData.flatMap(ExifStructure.init(data:))

    public func dictionary(_ key: CFString) -> [String: Any] {
        properties[key as String] as? [String: Any] ?? [:]
    }

    public var isRAW: Bool {
        guard let contentType else { return false }
        return contentType.conforms(to: .rawImage)
    }
}

/// A pluggable source of photo information.
///
/// Providers run in registration order and each one refines the same `PhotoMetadata` value.
/// Adding support for another camera brand, or an external tool such as ExifTool, means adding a
/// provider; nothing else in the app changes.
public protocol MetadataProvider: Sendable {
    /// Stable identifier, recorded in `PhotoMetadata.sources`.
    var id: String { get }
    /// Cheap check so providers can skip files that are not theirs.
    func canHandle(_ context: MetadataContext) -> Bool
    /// Adds or refines fields. Must not throw for merely missing data.
    func contribute(to metadata: inout PhotoMetadata, context: MetadataContext)
}

/// Runs the registered providers over a file.
public struct MetadataRegistry: Sendable {
    public var providers: [any MetadataProvider]

    public init(providers: [any MetadataProvider]) {
        self.providers = providers
    }

    /// The built-in pipeline: generic EXIF first, then vendor refinements.
    public static let standard = MetadataRegistry(providers: [
        ImageIOProvider(),
        ExifOffsetProvider(),
        SonyMakerNoteProvider(),
        SubjectAreaProvider(),
    ])

    public func read(_ url: URL) -> PhotoMetadata {
        let context = MetadataContext(url: url)
        var metadata = PhotoMetadata()
        for provider in providers where provider.canHandle(context) {
            provider.contribute(to: &metadata, context: context)
            metadata.sources.append(provider.id)
        }
        return metadata
    }

    /// Reads a photo that may consist of a display file plus a RAW companion and merges them.
    ///
    /// The display file (HIF/HEIC/JPEG) supplies what it knows best (time zone, rendered colour
    /// facts); the RAW file fills the gaps and marks the photo as RAW-backed.
    public func read(_ photo: PhotoItem) -> PhotoMetadata {
        // The facts are the same whichever file of a pair is on screen: the rendered file leads
        // and the RAW fills the gaps.
        var merged = read(photo.renderedCompanionURL ?? photo.displayURL)
        if let rawURL = photo.rawCompanionURL ?? (photo.renderedCompanionURL != nil ? photo.displayURL : nil) {
            let raw = read(rawURL)
            merged.merge(fallback: raw)
            merged.image.isRAW = true
            // Except what describes the picture being looked at.
            if photo.renderedCompanionURL != nil {
                merged.image.bitDepth = raw.image.bitDepth ?? merged.image.bitDepth
                merged.image.colorProfile = raw.image.colorProfile ?? merged.image.colorProfile
                merged.image.hasHDRGainMap = raw.image.hasHDRGainMap
                // The camera's file can be a smaller size or another crop than the RAW.
                if let w = raw.image.pixelWidth, let h = raw.image.pixelHeight {
                    merged.image.pixelWidth = w
                    merged.image.pixelHeight = h
                    merged.image.orientation = raw.image.orientation
                }
                merged.image.format = raw.image.format ?? merged.image.format
            }
        }
        merged.files = photo.allURLs.map { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
            return FileFacts(name: url.lastPathComponent, byteSize: size, format: url.pathExtension.uppercased())
        }
        return merged
    }
}

extension PhotoMetadata {
    /// Fills fields that are still empty from another reading of the same shot.
    mutating func merge(fallback other: PhotoMetadata) {
        if capture.local == nil { capture.local = other.capture.local }
        if capture.subsecond == nil { capture.subsecond = other.capture.subsecond }
        if capture.utcOffsetSeconds == nil, let offset = other.capture.utcOffsetSeconds {
            capture.utcOffsetSeconds = offset
            capture.offsetSource = .pairedFile
        }
        if exposure.shutterSeconds == nil { exposure.shutterSeconds = other.exposure.shutterSeconds }
        if exposure.fNumber == nil { exposure.fNumber = other.exposure.fNumber }
        if exposure.iso == nil { exposure.iso = other.exposure.iso }
        if exposure.focalLength == nil { exposure.focalLength = other.exposure.focalLength }
        if exposure.focalLength35mm == nil { exposure.focalLength35mm = other.exposure.focalLength35mm }
        if exposure.program == nil { exposure.program = other.exposure.program }
        if exposure.biasEV == nil { exposure.biasEV = other.exposure.biasEV }
        if exposure.metering == nil { exposure.metering = other.exposure.metering }
        if exposure.flashFired == nil { exposure.flashFired = other.exposure.flashFired }
        if exposure.stabilization == nil { exposure.stabilization = other.exposure.stabilization }
        if camera.make == nil { camera.make = other.camera.make }
        if camera.model == nil { camera.model = other.camera.model }
        if camera.lens == nil { camera.lens = other.camera.lens }
        if camera.software == nil { camera.software = other.camera.software }
        if focus == nil || (focus?.precision == .approximate && other.focus?.precision == .exact) { focus = other.focus }
        if gps == nil { gps = other.gps }
        for section in other.extras where !extras.contains(where: { $0.id == section.id }) {
            extras.append(section)
        }
        for source in other.sources where !sources.contains(source) { sources.append(source) }
    }
}
