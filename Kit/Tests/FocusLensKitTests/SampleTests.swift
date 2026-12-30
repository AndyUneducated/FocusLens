import CoreGraphics
import XCTest
@testable import FocusLensKit

/// End-to-end checks against real camera files.
///
/// The files are private photos and are not part of the repository. Point `FOCUSLENS_SAMPLES` at
/// a folder that holds them (default: ~/Downloads); every test skips when its file is missing.
final class SampleTests: XCTestCase {
    static var folder: URL {
        if let custom = ProcessInfo.processInfo.environment["FOCUSLENS_SAMPLES"] { return URL(fileURLWithPath: custom) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    func sample(_ name: String) throws -> URL {
        let url = Self.folder.appendingPathComponent(name)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "sample \(name) not present")
        return url
    }

    func testSonyARW() throws {
        let m = MetadataRegistry.standard.read(try sample("DSC01502.ARW"))
        XCTAssertEqual(m.camera.displayName, "Sony ILCE-7RM5")
        XCTAssertEqual(m.exposure.shutterSeconds!, 0.04, accuracy: 1e-6)
        XCTAssertEqual(m.exposure.fNumber, 5)
        XCTAssertEqual(m.exposure.iso, 400)
        XCTAssertEqual(m.exposure.focalLength, 24)
        XCTAssertEqual(m.exposure.program, .manual)
        XCTAssertEqual(m.image.pixelWidth, 9504)
        XCTAssertEqual(m.image.pixelHeight, 6336)
        XCTAssertTrue(m.image.isRAW)
        XCTAssertEqual(m.capture.local?.hour, 22)
        XCTAssertEqual(m.capture.utcOffsetSeconds, -28800, "read from the TIFF structure; ImageIO omits it")
        let focus = try XCTUnwrap(m.focus)
        XCTAssertEqual(focus.precision, .exact)
        XCTAssertEqual(focus.mode, .single)
        let frame = try XCTUnwrap(focus.frame)
        XCTAssertEqual(frame.midX, 2405.0 / 9504, accuracy: 0.001)
        XCTAssertEqual(frame.midY, 5781.0 / 6336, accuracy: 0.03, "frame is clamped at the bottom edge")
        XCTAssertNil(m.gps)
    }

    func testSonyHIFReadsMakerNoteInsideHEIF() throws {
        let m = MetadataRegistry.standard.read(try sample("DSC01502.HIF"))
        XCTAssertEqual(m.image.bitDepth, 10)
        XCTAssertEqual(m.capture.utcOffsetSeconds, -28800)
        XCTAssertEqual(m.focus?.precision, .exact)
        XCTAssertEqual(try XCTUnwrap(m.focus?.frame).midX, 2405.0 / 9504, accuracy: 0.001)
    }

    func testIPhoneHEIC() throws {
        let m = MetadataRegistry.standard.read(try sample("IMG_4536.HEIC"))
        XCTAssertEqual(m.camera.model, "iPhone 17 Pro Max")
        XCTAssertEqual(m.image.orientation, 6)
        XCTAssertEqual(m.image.pixelWidth, 4284, "portrait once the orientation is applied")
        XCTAssertEqual(m.image.pixelHeight, 5712)
        XCTAssertEqual(m.exposure.program, .program)
        XCTAssertEqual(m.capture.utcOffsetSeconds, -28800)
        XCTAssertTrue(m.image.hasHDRGainMap)
        XCTAssertEqual(m.focus?.precision, .approximate)
        let frame = try XCTUnwrap(m.focus?.frame)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(frame))
        XCTAssertNotNil(m.gps)
    }

    func testIPhoneProRAWHasTimeZone() throws {
        let m = MetadataRegistry.standard.read(try sample("IMG_4460.DNG"))
        XCTAssertTrue(m.image.isRAW)
        XCTAssertEqual(m.image.pixelWidth, 8064)
        // ImageIO drops the offset tag for DNG; the TIFF walk recovers it, and the GPS clock agrees.
        XCTAssertEqual(m.capture.offsetSource, .exif)
        XCTAssertEqual(m.capture.utcOffsetSeconds, -25200)
        let gpsOnly = MetadataRegistry(providers: [ImageIOProvider()]).read(try sample("IMG_4460.DNG"))
        XCTAssertEqual(gpsOnly.capture.offsetSource, .gps)
        XCTAssertEqual(gpsOnly.capture.utcOffsetSeconds, -25200)
    }

    func testPairMergesIntoOnePhoto() throws {
        let hif = try sample("DSC01502.HIF"), raw = try sample("DSC01502.ARW")
        let m = MetadataRegistry.standard.read(PhotoItem(displayURL: hif, rawCompanionURL: raw))
        XCTAssertTrue(m.image.isRAW)
        XCTAssertEqual(m.files.map(\.format), ["ARW", "HIF"])
        XCTAssertEqual(m.image.bitDepth, 10)
    }

    /// The default: the RAW of a pair is on screen. Same shot, same two files, same facts, but
    /// bit depth and profile describe the RAW being looked at.
    func testPairShowingItsRAWKeepsTheFactsAndDescribesTheRAW() throws {
        let hif = try sample("DSC01502.HIF"), raw = try sample("DSC01502.ARW")
        let rendered = MetadataRegistry.standard.read(PhotoItem(displayURL: hif, rawCompanionURL: raw))
        let m = MetadataRegistry.standard.read(PhotoItem(displayURL: raw, renderedCompanionURL: hif))
        XCTAssertTrue(m.image.isRAW)
        XCTAssertEqual(m.files.map(\.format), ["ARW", "HIF"])
        XCTAssertEqual(m.image.bitDepth, 16)
        XCTAssertEqual(m.capture.utcOffsetSeconds, rendered.capture.utcOffsetSeconds)
        XCTAssertEqual(m.capture.local, rendered.capture.local)
        XCTAssertEqual(m.exposure.shutterSeconds, rendered.exposure.shutterSeconds)
        XCTAssertEqual(m.focus?.frame, rendered.focus?.frame)
    }

    func testPortraitBackgroundIsNotSharp() throws {
        // A portrait at f/2.8 in a mall: the person is in focus, the hall behind and the carpet
        // in front are not. From the developed RAW, noise once made 97 % of it read as sharp.
        for name in ["DSC01505.ARW", "DSC01505.HIF"] {
            // Resolved on its own line: inside XCTUnwrap, a missing sample would count as a
            // failure, not as a skipped test.
            let url = try sample(name)
            let full = try XCTUnwrap(ImageLoader.image(of: url, maxPixel: nil))
            let map = SharpnessAnalyzer.analyze(try XCTUnwrap(Gray8Buffer(image: full)))
            let scored = map.values.filter { $0 >= 0 }
            let sharpShare = Double(scored.filter { $0 >= 0.55 }.count) / Double(max(1, scored.count))
            print("\(name): sharp share \(sharpShare), soft \(map.softFraction ?? -1)")
            XCTAssertLessThan(sharpShare, 0.4, "\(name): most of the frame is out of focus")
            XCTAssertGreaterThan(map.mean(in: CGRect(x: 0.40, y: 0.36, width: 0.22, height: 0.10)) ?? 0, 0.6, "\(name): the person's coat is sharp")
            XCTAssertLessThan(map.mean(in: CGRect(x: 0.03, y: 0.70, width: 0.30, height: 0.14)) ?? 1, 0.35, "\(name): the carpet in front is soft")
            XCTAssertLessThan(map.mean(in: CGRect(x: 0.05, y: 0.05, width: 0.55, height: 0.15)) ?? 0, 0.35, "\(name): the ceiling behind is soft")
        }
    }

    func testDecodingAndAnalysisOnRealFile() throws {
        let url = try sample("DSC01502.HIF")
        XCTAssertNotNil(ImageLoader.embeddedPreview(of: url))
        let image = try XCTUnwrap(ImageLoader.image(of: url, maxPixel: 2048))
        XCTAssertEqual(max(image.width, image.height), 2048)
        let buffer = try XCTUnwrap(RGBA8Buffer(image: image, maxPixel: 1024))
        let histogram = Histogram(buffer: buffer)
        XCTAssertEqual(histogram.luma.reduce(0, +), buffer.width * buffer.height)
        let clipping = ClippingAnalyzer.analyze(buffer)
        // A night street: both ends are clipped somewhere, neither end is most of the frame.
        XCTAssertGreaterThan(clipping.highlightFraction, 0.005)
        XCTAssertLessThan(clipping.highlightFraction, 0.3)
        XCTAssertGreaterThan(clipping.shadowFraction, 0.01)
        XCTAssertLessThan(clipping.shadowFraction, 0.8)
        let full = try XCTUnwrap(ImageLoader.image(of: url, maxPixel: nil))
        let started = Date()
        let map = SharpnessAnalyzer.analyze(try XCTUnwrap(Gray8Buffer(image: full)))
        print("sharpness \(map.columns)x\(map.rows) in \(Int(Date().timeIntervalSince(started) * 1000)) ms, peak \(map.peak ?? -1), textured \(map.texturedFraction)")
        XCTAssertEqual(map.columns, 9504 / 32)
        XCTAssertGreaterThan(map.peak ?? 0, 0.7, "a tripod-sharp f/5 frame has sharp areas")
    }

    func testSensorClippingFromSonyRAW() throws {
        // Resolve the sample first: a skip thrown inside an assertion's argument counts as an error.
        let url = try sample("DSC01502.ARW")
        let started = Date()
        let map = try XCTUnwrap(SensorAnalyzer.clipMap(rawURL: url))
        print("sensor map \(map.width)x\(map.height) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        XCTAssertEqual(map.width, 9504 / 4)
        XCTAssertEqual(map.height, 6336 / 4)
        let saturated = Double(map.highlights.reduce(0) { $0 + Int($1) }) / Double(map.highlights.count)
        let dark = Double(map.shadows.reduce(0) { $0 + Int($1) }) / Double(map.shadows.count)
        print("saturated \(saturated * 100) %  lost in noise \(dark * 100) %")
        // A night scene with lit signs: a little is blown, only the very darkest corners are pure noise.
        XCTAssertGreaterThan(saturated, 0.005)
        XCTAssertLessThan(saturated, 0.06)
        XCTAssertGreaterThan(dark, 0.0005)
        XCTAssertLessThan(dark, 0.3)
    }

    func testProRAWMakesNoSensorClaim() throws {
        let url = try sample("IMG_4460.DNG")
        XCTAssertNil(SensorAnalyzer.clipMap(rawURL: url), "a demosaiced linear DNG has no Bayer data")
    }

    func testNonRawFileMakesNoSensorClaim() throws {
        let url = try sample("IMG_4536.HEIC")
        XCTAssertNil(SensorAnalyzer.clipMap(rawURL: url))
    }

    /// The core promise: looking at photos changes nothing on disk.
    func testReadingLeavesTheFolderUntouched() throws {
        let names = ["DSC01502.ARW", "DSC01502.HIF", "IMG_4536.HEIC", "IMG_4460.DNG"]
        let urls = try names.map(sample)
        func snapshot() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: Self.folder.path).sorted()
        }
        func stamps() throws -> [Date?] {
            try urls.map { try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        }
        let before = try snapshot(), stampsBefore = try stamps()
        for url in urls {
            _ = MetadataRegistry.standard.read(url)
            _ = ImageLoader.thumbnail(of: url, maxPixel: 256)
            _ = ImageLoader.embeddedPreview(of: url)
        }
        _ = PhotoLibrary.photos(inFolderOf: urls[0], mergePairs: true)
        XCTAssertEqual(try snapshot(), before, "no file may appear or disappear next to the photos")
        XCTAssertEqual(try stamps(), stampsBefore)
    }

    // MARK: HDR

    func testIPhoneHEICDecodesToHDROnlyWhenAsked() throws {
        let url = try sample("IMG_4536.HEIC")
        let sdr = try XCTUnwrap(ImageLoader.image(of: url, maxPixel: 1024))
        let hdr = try XCTUnwrap(ImageLoader.image(of: url, maxPixel: 1024, hdr: true))
        XCTAssertFalse(ImageLoader.isHDR(sdr))
        XCTAssertTrue(ImageLoader.isHDR(hdr))
        XCTAssertEqual(hdr.width, sdr.width)
        XCTAssertEqual(hdr.height, sdr.height)
        // Resampling for the screen must not flatten the highlights.
        let copy = try XCTUnwrap(ImageLoader.resampled(hdr, width: hdr.width / 2, height: hdr.height / 2))
        XCTAssertTrue(ImageLoader.isHDR(copy))
        XCTAssertEqual(copy.contentHeadroom, hdr.contentHeadroom, accuracy: 0.01)
        XCTAssertGreaterThan(copy.bitsPerComponent, 8)
    }

    func testAFileWithoutHDRDataIsNeverHDR() throws {
        let url = try sample("DSC01502.HIF")
        let image = try XCTUnwrap(ImageLoader.image(of: url, maxPixel: 1024, hdr: true))
        XCTAssertFalse(ImageLoader.isHDR(image))
    }
}
