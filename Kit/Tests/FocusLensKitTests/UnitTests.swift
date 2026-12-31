import CoreGraphics
import ImageIO
import XCTest
@testable import FocusLensKit

final class ExifDateTests: XCTestCase {
    func testParsesExifDate() {
        let c = ExifDate.components(from: "2026:12:22 22:43:56")
        XCTAssertEqual(c?.year, 2026)
        XCTAssertEqual(c?.month, 12)
        XCTAssertEqual(c?.day, 22)
        XCTAssertEqual(c?.hour, 22)
        XCTAssertEqual(c?.second, 56)
        XCTAssertNil(ExifDate.components(from: "0000:00:00 00:00:00"))
        XCTAssertNil(ExifDate.components(from: "garbage"))
    }

    func testParsesOffsets() {
        XCTAssertEqual(ExifDate.offsetSeconds(from: "-08:00"), -28800)
        XCTAssertEqual(ExifDate.offsetSeconds(from: "+05:30"), 19800)
        XCTAssertNil(ExifDate.offsetSeconds(from: "08:00"))
        XCTAssertNil(ExifDate.offsetSeconds(from: "+99:00"))
    }

    func testAbsoluteDateUsesOffset() {
        var t = CaptureTime()
        t.local = ExifDate.components(from: "2026:12:22 22:43:56")
        XCTAssertNil(t.date)
        t.utcOffsetSeconds = -28800
        XCTAssertEqual(t.date, ISO8601DateFormatter().date(from: "2026-12-23T06:43:56Z"))
    }
}

final class OrientationTests: XCTestCase {
    func testRotations() {
        let r = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
        XCTAssertEqual(orientRect(r, exifOrientation: 1), r)
        let r3 = orientRect(r, exifOrientation: 3)
        XCTAssertEqual(r3.minX, 0.6, accuracy: 1e-9)
        XCTAssertEqual(r3.minY, 0.7, accuracy: 1e-9)
        // Orientation 6: the sensor's left edge becomes the top, its top edge becomes the right.
        let r6 = orientRect(r, exifOrientation: 6)
        XCTAssertEqual(r6.minX, 0.7, accuracy: 1e-9)
        XCTAssertEqual(r6.minY, 0.1, accuracy: 1e-9)
        XCTAssertEqual(r6.width, 0.1, accuracy: 1e-9)
        XCTAssertEqual(r6.height, 0.3, accuracy: 1e-9)
        let r8 = orientRect(r, exifOrientation: 8)
        XCTAssertEqual(r8.minX, 0.2, accuracy: 1e-9)
        XCTAssertEqual(r8.minY, 0.6, accuracy: 1e-9)
    }
}

final class FocusFrameClampTests: XCTestCase {
    func testFramesOutsideThePictureAreRejected() {
        XCTAssertNil(clampedToImage(CGRect(x: 1.4, y: 0.2, width: 0.1, height: 0.1)), "fully outside")
        XCTAssertNil(clampedToImage(CGRect(x: 0.2, y: -0.5, width: 0.1, height: 0.1)))
        XCTAssertNil(clampedToImage(CGRect(x: Double.nan, y: 0, width: 0.1, height: 0.1)))
        XCTAssertNil(clampedToImage(CGRect(x: 0.2, y: 0.2, width: 0, height: 0.1)), "empty")
        let partly = clampedToImage(CGRect(x: 0.9, y: 0.9, width: 0.3, height: 0.3))
        XCTAssertEqual(partly?.maxX ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(partly?.width ?? 0, 0.1, accuracy: 1e-9)
    }

    func testSubjectAreaOutsideACroppedImageGivesNoFocus() throws {
        // A 200x100 picture whose EXIF still points at (4000, 3000) from the uncropped original.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fl-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        let exif: [CFString: Any] = [kCGImagePropertyExifSubjectArea: [4000, 3000, 500, 500],
                                     kCGImagePropertyExifPixelXDimension: 200, kCGImagePropertyExifPixelYDimension: 100]
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let m = MetadataRegistry.standard.read(url)
        XCTAssertNil(m.focus?.frame)
    }
}

final class MemoryPolicyTests: XCTestCase {
    func gb(_ n: Double) -> UInt64 { UInt64(n * 1_073_741_824) }

    func testSmallerMachinesGetSmallerBudgets() {
        let small = MemoryPolicy(physicalBytes: gb(8)), mid = MemoryPolicy(physicalBytes: gb(16))
        let large = MemoryPolicy(physicalBytes: gb(36)), huge = MemoryPolicy(physicalBytes: gb(128))
        XCTAssertEqual(small.previewWindow, 3)
        XCTAssertLessThan(small.displayCacheMB, mid.displayCacheMB)
        XCTAssertLessThan(mid.displayCacheMB, large.displayCacheMB)
        XCTAssertLessThan(large.previewWindow, huge.previewWindow)
        XCTAssertLessThanOrEqual(huge.previewWindow, 10)
        // Even the largest budget is a small share of the machine.
        for p in [small, mid, large, huge] { XCTAssertLessThanOrEqual(p.displayCacheMB + p.previewCacheMB, 1280) }
        XCTAssertLessThanOrEqual(Double(small.footprintLimitMB), 8 * 1024 * 0.16)
    }

    func testPrefetchStopsWhenMemoryIsShort() {
        let p = MemoryPolicy(physicalBytes: gb(16))
        let mb: UInt64 = 1_048_576
        XCTAssertTrue(p.allowsPrefetch(availableBytes: 6000 * mb, footprintBytes: 500 * mb))
        XCTAssertFalse(p.allowsPrefetch(availableBytes: 800 * mb, footprintBytes: 500 * mb), "system short of memory")
        XCTAssertFalse(p.allowsPrefetch(availableBytes: 6000 * mb, footprintBytes: 2000 * mb), "this process already holds too much")
    }

    func testLookAheadFavoursTheDirectionOfTravel() {
        let p = MemoryPolicy(displayCacheMB: 1, previewCacheMB: 1, previewWindow: 5, reserveMB: 1, footprintLimitMB: 1)
        XCTAssertEqual(p.previewWindowBehind, 2)
        XCTAssertEqual(p.previewOrder(around: 10, direction: 1, count: 100), [11, 12, 9, 13, 14, 8, 15])
        XCTAssertEqual(p.previewOrder(around: 10, direction: -1, count: 100), [9, 8, 11, 7, 6, 12, 5])
        XCTAssertEqual(p.previewOrder(around: 0, direction: 1, count: 3), [1, 2], "clipped to the folder")
        XCTAssertTrue(p.isInPreviewWindow(15, around: 10, direction: 1))
        XCTAssertFalse(p.isInPreviewWindow(16, around: 10, direction: 1))
        XCTAssertTrue(p.isInPreviewWindow(8, around: 10, direction: 1))
        XCTAssertFalse(p.isInPreviewWindow(7, around: 10, direction: 1))
        XCTAssertFalse(p.isInPreviewWindow(11, around: 30, direction: 1), "left far behind: not worth decoding any more")
    }

    func testSystemMemoryReadsSomethingPlausible() {
        XCTAssertGreaterThan(SystemMemory.processFootprintBytes(), 1_000_000)
        XCTAssertGreaterThan(SystemMemory.availableBytes(), 0)
        XCTAssertLessThanOrEqual(SystemMemory.availableBytes(), SystemMemory.physicalBytes)
        XCTAssertNotNil(SystemMemory.processStartDate())
    }
}

final class ExposureTests: XCTestCase {
    func testSafeShutter() {
        var e = Exposure()
        e.focalLength35mm = 24
        e.shutterSeconds = 1.0 / 25
        XCTAssertEqual(e.safeShutterSeconds!, 1.0 / 24, accuracy: 1e-9)
        XCTAssertEqual(e.isShutterBelowSafe, true, "1/25 s at 24 mm sits on the limit")
        e.shutterSeconds = 1.0 / 200
        XCTAssertEqual(e.isShutterBelowSafe, false)
        e.focalLength35mm = nil
        XCTAssertNil(e.isShutterBelowSafe)
    }

    func testDialLetters() {
        XCTAssertEqual(Exposure.Program.manual.dialLetter, "M")
        XCTAssertEqual(Exposure.Program.aperturePriority.dialLetter, "A")
        XCTAssertEqual(Exposure.Program.shutterPriority.dialLetter, "S")
        XCTAssertEqual(Exposure.Program.program.dialLetter, "P")
    }

    func testCameraDisplayName() {
        var c = Camera()
        c.make = "SONY"; c.model = "ILCE-7RM5"
        XCTAssertEqual(c.displayName, "Sony ILCE-7RM5")
        c.make = "Apple"; c.model = "iPhone 17 Pro Max"
        XCTAssertEqual(c.displayName, "iPhone 17 Pro Max")
        c.make = "Canon"; c.model = "Canon EOS R5"
        XCTAssertEqual(c.displayName, "Canon EOS R5")
    }
}

final class TIFFReaderTests: XCTestCase {
    /// Builds a little-endian TIFF: IFD0 -> ExifIFD -> MakerNote(Sony IFD with FocusLocation).
    static func syntheticSonyTIFF(prefix: [UInt8] = []) -> Data {
        var d = [UInt8]()
        func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24 & 0xFF)] }
        func entry(_ tag: Int, _ type: Int, _ count: Int, _ value: [UInt8]) -> [UInt8] {
            u16(tag) + u16(type) + u32(count) + (value + [0, 0, 0, 0]).prefix(4)
        }
        d += [0x49, 0x49] + u16(42) + u32(8)
        // IFD0 @8: 1 entry (ExifIFD pointer -> 26)
        d += u16(1) + entry(0x8769, 4, 1, u32(26)) + u32(0)
        // ExifIFD @26: 2 entries: OffsetTimeOriginal (ASCII 7 @ 56), MakerNote (undef, @ 64)
        d += u16(2) + entry(0x9011, 2, 7, u32(56)) + entry(0x927C, 7, 60, u32(64)) + u32(0)
        XCTAssertEqual(d.count, 56)
        d += Array("-08:00".utf8) + [0, 0]
        // Sony IFD @64: FocusLocation (4 shorts @ 106), FocusFrameSize (6 bytes @ 114), FocusMode
        d += u16(3)
        d += entry(0x2027, 3, 4, u32(106))
        d += entry(0x2037, 7, 6, u32(114))
        d += entry(0x201B, 1, 1, [3])
        d += u32(0)
        XCTAssertEqual(d.count, 106)
        d += u16(1000) + u16(500) + u16(250) + u16(400)
        d += u16(100) + u16(50) + [1, 1]
        d += [UInt8](repeating: 0, count: 16)
        return Data(prefix + d)
    }

    func testWalksToMakerNote() throws {
        let data = Self.syntheticSonyTIFF()
        let exif = try XCTUnwrap(ExifStructure(data: data))
        XCTAssertEqual(exif.reader.string(try XCTUnwrap(exif.exif[0x9011])), "-08:00")
        let note = try XCTUnwrap(exif.makerNote)
        let tags = exif.reader.ifd(at: note.valueOffset)
        XCTAssertEqual(exif.reader.uints(try XCTUnwrap(tags[0x2027])), [1000, 500, 250, 400])
    }

    func testFindsTIFFEmbeddedInHEIFStyleContainer() throws {
        let prefix: [UInt8] = Array("....ftypheix....".utf8) + [0, 0, 0, 6] + Array("Exif".utf8) + [0, 0]
        let exif = try XCTUnwrap(ExifStructure(data: Self.syntheticSonyTIFF(prefix: prefix)))
        XCTAssertNotNil(exif.makerNote)
    }

    func testTruncatedDataDoesNotCrash() {
        let full = Self.syntheticSonyTIFF()
        for cut in stride(from: 0, to: full.count, by: 3) {
            let exif = ExifStructure(data: full.prefix(cut))
            if let exif, let note = exif.makerNote { _ = exif.reader.ifd(at: note.valueOffset) }
        }
        XCTAssertNil(ExifStructure(data: Data([1, 2, 3])))
    }
}

final class PhotoLibraryTests: XCTestCase {
    func url(_ name: String) -> URL { URL(fileURLWithPath: "/photos/\(name)") }

    func testPairsMergeAndSplit() {
        let files = ["A.ARW", "A.HIF", "B.HEIC", "C.DNG", "D.ARW", "E.jpg", "E.dng"].map(url)
        let merged = PhotoLibrary.photos(from: files, mergePairs: true)
        XCTAssertEqual(merged.map(\.displayURL.lastPathComponent), ["A.HIF", "B.HEIC", "C.DNG", "D.ARW", "E.jpg"])
        XCTAssertEqual(merged[0].rawCompanionURL?.lastPathComponent, "A.ARW")
        XCTAssertEqual(merged[4].rawCompanionURL?.lastPathComponent, "E.dng")
        XCTAssertNil(merged[3].rawCompanionURL)
        XCTAssertEqual(merged[3].rawURL?.lastPathComponent, "D.ARW")
        XCTAssertNil(merged[1].rawURL)

        let split = PhotoLibrary.photos(from: files, mergePairs: false)
        XCTAssertEqual(split.count, 7)
        XCTAssertTrue(split.allSatisfy { !$0.isPair })
    }

    func testIndexFindsEitherFileOfAPair() {
        let items = PhotoLibrary.photos(from: ["A.ARW", "A.HIF", "B.HEIC"].map(url), mergePairs: true)
        XCTAssertEqual(PhotoLibrary.index(of: url("A.ARW"), in: items), 0)
        XCTAssertEqual(PhotoLibrary.index(of: url("A.HIF"), in: items), 0)
        XCTAssertEqual(PhotoLibrary.index(of: url("B.HEIC"), in: items), 1)
        XCTAssertNil(PhotoLibrary.index(of: url("Z.HEIC"), in: items))
    }

    func testListsOnlySupportedFilesInNameOrder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["IMG_10.HEIC", "IMG_2.HEIC", "notes.txt", ".hidden.jpg", "IMG_1.dng"] {
            try Data([0]).write(to: dir.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub.jpg"), withIntermediateDirectories: true)
        XCTAssertEqual(PhotoLibrary.imageFiles(in: dir).map(\.lastPathComponent), ["IMG_1.dng", "IMG_2.HEIC", "IMG_10.HEIC"])
    }
}

final class CopyServiceTests: XCTestCase {
    func testCopiesPairWithoutOverwriting() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("fl-\(UUID().uuidString)")
        let src = root.appendingPathComponent("src"), dst = root.appendingPathComponent("dst")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let raw = src.appendingPathComponent("A.ARW"), hif = src.appendingPathComponent("A.HIF")
        try Data("raw".utf8).write(to: raw)
        try Data("hif".utf8).write(to: hif)
        let photo = PhotoItem(displayURL: hif, rawCompanionURL: raw)

        let first = try CopyService.copy(photo, to: dst)
        XCTAssertEqual(Set(first.map(\.lastPathComponent)), ["A.ARW", "A.HIF"])
        // Pretend the user edited the first copy; a second copy must not touch it.
        try Data("edited".utf8).write(to: dst.appendingPathComponent("A.HIF"))
        let second = try CopyService.copy(photo, to: dst)
        XCTAssertEqual(Set(second.map(\.lastPathComponent)), ["A 2.ARW", "A 2.HIF"])
        XCTAssertEqual(try String(contentsOf: dst.appendingPathComponent("A.HIF"), encoding: .utf8), "edited")
        XCTAssertEqual(try String(contentsOf: dst.appendingPathComponent("A 2.ARW"), encoding: .utf8), "raw")
        // Sources are untouched.
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: src.path).sorted(), ["A.ARW", "A.HIF"])
        XCTAssertEqual(try String(contentsOf: raw, encoding: .utf8), "raw")
    }

    func testRefusesTheSourceFolderReachedThroughASymlink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("fl-\(UUID().uuidString)")
        let src = root.appendingPathComponent("src"), link = root.appendingPathComponent("alias")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createSymbolicLink(at: link, withDestinationURL: src)
        let file = src.appendingPathComponent("A.HEIC")
        try Data([1]).write(to: file)
        XCTAssertThrowsError(try CopyService.copy(PhotoItem(displayURL: file), to: link)) {
            XCTAssertEqual($0 as? CopyService.CopyError, .destinationIsSourceFolder)
        }
        // Same folder spelled with different letter case (APFS is case-insensitive by default).
        let shouted = root.appendingPathComponent("SRC")
        if fm.fileExists(atPath: shouted.path) {
            XCTAssertThrowsError(try CopyService.copy(PhotoItem(displayURL: file), to: shouted))
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: src.path), ["A.HEIC"])
    }

    func testRefusesToCopyIntoTheSourceFolder() throws {
        let fm = FileManager.default
        let src = fm.temporaryDirectory.appendingPathComponent("fl-\(UUID().uuidString)")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: src) }
        let file = src.appendingPathComponent("A.HEIC")
        try Data([1]).write(to: file)
        XCTAssertThrowsError(try CopyService.copy(PhotoItem(displayURL: file), to: src)) {
            XCTAssertEqual($0 as? CopyService.CopyError, .destinationIsSourceFolder)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: src.path), ["A.HEIC"])
    }
}

final class AnalysisTests: XCTestCase {
    func testHistogramCountsEveryPixel() {
        var px = [UInt8]()
        for i in 0..<100 { let v: UInt8 = i < 25 ? 0 : (i < 50 ? 255 : 128); px += [v, v, v, 255] }
        let h = Histogram(buffer: RGBA8Buffer(width: 10, height: 10, pixels: px))
        XCTAssertEqual(h.pixelCount, 100)
        XCTAssertEqual(h.luma[0], 25)
        XCTAssertEqual(h.luma[255], 25)
        XCTAssertEqual(h.luma[128], 50)
        XCTAssertEqual(h.luma.reduce(0, +), 100)
    }

    func testClippingFractionsAndSensorSplit() {
        var px = [UInt8]()
        for i in 0..<100 { let v: UInt8 = i < 10 ? 255 : (i < 30 ? 0 : 120); px += [v, v, v, 255] }
        let buffer = RGBA8Buffer(width: 10, height: 10, pixels: px)
        let plain = ClippingAnalyzer.analyze(buffer)
        XCTAssertEqual(plain.highlightFraction, 0.10, accuracy: 1e-9)
        XCTAssertEqual(plain.shadowFraction, 0.20, accuracy: 1e-9)
        XCTAssertNil(plain.sensorHighlightFraction)
        XCTAssertNotNil(plain.highlightMask)

        var hi = [UInt8](repeating: 0, count: 100)
        for i in 0..<4 { hi[i] = 1 }
        let sensor = SensorClipMap(width: 10, height: 10, highlights: hi, shadows: [UInt8](repeating: 0, count: 100))
        let split = ClippingAnalyzer.analyze(buffer, sensor: sensor)
        XCTAssertEqual(split.sensorHighlightFraction!, 0.04, accuracy: 1e-9, "only 4 of the 10 white pixels are lost on the sensor")
        XCTAssertEqual(split.sensorShadowFraction!, 0, accuracy: 1e-9)
    }

    func testSensorMapRotation() {
        // 3 x 2 map with one marked cell at the top-left corner.
        var hi = [UInt8](repeating: 0, count: 6)
        hi[0] = 1
        let map = SensorClipMap(width: 3, height: 2, highlights: hi, shadows: [UInt8](repeating: 0, count: 6))
        let cw = map.oriented(librawFlip: 6)
        XCTAssertEqual([cw.width, cw.height], [2, 3])
        XCTAssertEqual(cw.highlights[0 * 2 + 1], 1, "clockwise: top-left moves to top-right")
        let ccw = map.oriented(librawFlip: 5)
        XCTAssertEqual(ccw.highlights[2 * 2 + 0], 1, "counter-clockwise: top-left moves to bottom-left")
        let half = map.oriented(librawFlip: 3)
        XCTAssertEqual(half.highlights[1 * 3 + 2], 1, "180 degrees: top-left moves to bottom-right")
        XCTAssertEqual(map.oriented(librawFlip: 0).highlights, hi)
    }

    /// Builds a test image: random texture, optionally blurred by repeated 3x3 box filters.
    static func texture(width: Int, height: Int, blurPasses: Int, contrast: Int = 255) -> [UInt8] {
        var seed: UInt32 = 12345
        // Texture with detail at several scales, like a real scene.
        var px = [Float](repeating: 0, count: width * height)
        for scale in [1, 4, 12] {
            let gw = width / scale + 2, gh = height / scale + 2
            var grid = [Float](repeating: 0, count: gw * gh)
            for i in 0..<grid.count {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                grid[i] = Float(seed >> 24) / 255
            }
            for y in 0..<height { for x in 0..<width { px[y * width + x] += grid[(y / scale) * gw + x / scale] / 3 } }
        }
        for _ in 0..<blurPasses {
            var out = px
            for y in 1..<height - 1 {
                for x in 1..<width - 1 {
                    var s: Float = 0
                    for dy in -1...1 { for dx in -1...1 { s += px[(y + dy) * width + x + dx] } }
                    out[y * width + x] = s / 9
                }
            }
            px = out
        }
        return px.map { UInt8(max(0, min(255, 128 + ($0 - 0.5) * Float(contrast)))) }
    }

    func testSharpnessFallsWithBlurAndIgnoresContrast() {
        let w = 384, h = 256
        func peak(_ blur: Int, contrast: Int = 255) -> Float {
            let map = SharpnessAnalyzer.analyze(Gray8Buffer(width: w, height: h, pixels: Self.texture(width: w, height: h, blurPasses: blur, contrast: contrast)))
            return map.peak ?? -1
        }
        let sharp = peak(0), slightlySoft = peak(1), soft = peak(3), blurred = peak(8)
        // Uniform synthetic texture is the hardest case for the noise estimate (there is no flat
        // area to learn the noise from), so the bounds are looser than for real photos.
        XCTAssertGreaterThan(sharp, 0.6)
        XCTAssertLessThan(slightlySoft, sharp - 0.1)
        XCTAssertLessThanOrEqual(soft, slightlySoft)
        XCTAssertLessThan(blurred, 0.3, "a heavily blurred frame must not read as sharp")
        // The same sharp texture at half the contrast scores the same: it is a ratio. (Much
        // fainter than that, a texture of random pixels with no flat area beside it cannot be
        // told from sensor noise, and rightly gets no verdict.)
        XCTAssertEqual(peak(0, contrast: 128), sharp, accuracy: 0.06)
    }

    func testFlatAreasAreUnknownNotBlurred() {
        let w = 384, h = 256
        var px = Self.texture(width: w, height: h, blurPasses: 0)
        for y in 0..<h { for x in 0..<w / 2 { px[y * w + x] = 90 } } // left half: a plain wall
        let map = SharpnessAnalyzer.analyze(Gray8Buffer(width: w, height: h, pixels: px))
        XCTAssertNil(map.mean(in: CGRect(x: 0.05, y: 0.1, width: 0.3, height: 0.8)), "no texture, no verdict")
        XCTAssertGreaterThan(map.mean(in: CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.8)) ?? 0, 0.8)
        XCTAssertEqual(map.texturedFraction, 0.5, accuracy: 0.1)
        let region = map.sharpestRegion()!
        XCTAssertGreaterThanOrEqual(region.minX, 0.4)
        XCTAssertNotNil(map.overlayImage())
    }

    func testBlurredBackgroundWithSensorNoiseIsNotSharp() {
        // A portrait in miniature: a crisp subject on the left, an out-of-focus background on
        // the right, and sensor noise over all of it that grows with brightness. The noise is as
        // fine as real detail; it once made such a background read as sharp.
        let w = 768, h = 512
        let sharp = Self.texture(width: w, height: h, blurPasses: 0, contrast: 200)
        let blurred = Self.texture(width: w, height: h, blurPasses: 12, contrast: 255)
        var seed: UInt32 = 7
        func noise(_ level: UInt8) -> Int {
            // About ±3 levels in the dark, ±6 in the bright.
            let amplitude = 3 + Int(level) / 80
            var sum = 0
            for _ in 0..<4 { seed = seed &* 1_664_525 &+ 1_013_904_223; sum += Int(seed >> 24) }
            return (sum - 510) * amplitude / 255
        }
        var px = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let base = x < w / 2 ? sharp[y * w + x] : blurred[y * w + x]
            px[y * w + x] = UInt8(max(0, min(255, Int(base) + noise(base))))
        } }
        let map = SharpnessAnalyzer.analyze(Gray8Buffer(width: w, height: h, pixels: px))
        let subject = map.mean(in: CGRect(x: 0.05, y: 0.1, width: 0.38, height: 0.8))
        XCTAssertGreaterThan(subject ?? 0, 0.6, "the subject reads as sharp")
        let background = map.mean(in: CGRect(x: 0.57, y: 0.1, width: 0.38, height: 0.8))
        XCTAssertLessThan(background ?? 0, SharpnessMap.softThreshold, "a blurred background is soft (or has no verdict), noise or not")
        var sharpCells = 0
        for row in 0..<map.rows { for col in (map.columns / 2 + 1)..<map.columns where map.values[row * map.columns + col] >= 0.55 { sharpCells += 1 } }
        XCTAssertEqual(sharpCells, 0, "no cell of the background is marked sharp")
    }

    func testNoiseAloneIsNotSharp() {
        // A flat grey frame with mild sensor-like noise has nothing in focus.
        let w = 384, h = 256
        var seed: UInt32 = 99
        let px = (0..<w * h).map { _ -> UInt8 in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(120 + Int(seed >> 29))
        }
        let map = SharpnessAnalyzer.analyze(Gray8Buffer(width: w, height: h, pixels: px))
        XCTAssertLessThan(map.texturedFraction, 0.05)
    }

    // MARK: Resampling

    private func stripes(width: Int, height: Int, period: Int) -> CGImage {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width where (x / period) % 2 == 0 {
            let i = (y * width + x) * 4
            px[i] = 0; px[i + 1] = 0; px[i + 2] = 0
        } }
        let ctx = CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return ctx.makeImage()!
    }

    func testResampledGivesTheExactSizeAndKeepsDetail() throws {
        let source = stripes(width: 1200, height: 800, period: 6)
        let copy = try XCTUnwrap(ImageLoader.resampled(source, width: 600, height: 400))
        XCTAssertEqual(copy.width, 600)
        XCTAssertEqual(copy.height, 400)
        // 6 px stripes become 3 px stripes: they must still be clearly black and white.
        let gray = try XCTUnwrap(Gray8Buffer(image: copy))
        let row = (0..<600).map { gray.pixels[200 * 600 + $0] }
        XCTAssertLessThan(row.min()!, 40)
        XCTAssertGreaterThan(row.max()!, 215)
    }

    func testResampledToMaxPixelLeavesSmallImagesAlone() {
        let source = stripes(width: 300, height: 200, period: 5)
        XCTAssertTrue(ImageLoader.resampled(source, maxPixel: 400) === source)
        let reduced = ImageLoader.resampled(source, maxPixel: 150)
        XCTAssertEqual(reduced.width, 150)
        XCTAssertEqual(reduced.height, 100)
    }

    // MARK: Soft areas

    func testSoftOverlayMarksOnlySoftTexturedCells() throws {
        // sharp, soft, very soft, untextured
        let map = SharpnessMap(columns: 4, rows: 1, values: [0.9, 0.30, 0.02, SharpnessMap.unknown])
        let overlay = try XCTUnwrap(map.softOverlayImage())
        // Read the overlay's own bytes: drawing it into an opaque bitmap would drop the alpha.
        let data = try XCTUnwrap(overlay.dataProvider?.data) as Data
        let alpha = (0..<4).map { data[$0 * overlay.bitsPerPixel / 8 + 3] }
        XCTAssertEqual(alpha[0], 0, "a sharp cell is left clear")
        XCTAssertGreaterThan(alpha[1], 0, "a soft cell is tinted")
        XCTAssertGreaterThan(alpha[2], alpha[1], "a softer cell is tinted more strongly")
        XCTAssertEqual(alpha[3], 0, "a cell without texture is never called soft")
    }

    func testSoftFractionCountsTexturedCellsOnly() {
        var values = [Float](repeating: 0.8, count: 6) + [Float](repeating: 0.1, count: 2) + [Float](repeating: SharpnessMap.unknown, count: 8)
        XCTAssertEqual(SharpnessMap(columns: 4, rows: 4, values: values).softFraction ?? -1, 0.25, accuracy: 0.0001)
        values = [0.1, 0.1, SharpnessMap.unknown, SharpnessMap.unknown]
        XCTAssertNil(SharpnessMap(columns: 2, rows: 2, values: values).softFraction, "too little texture to say")
    }

    // MARK: Which file of a pair is shown

    func testAPairCanShowItsRAWOrItsRenderedFile() {
        let files = ["A.ARW", "A.HIF", "B.HEIC", "C.DNG"].map { URL(fileURLWithPath: "/photos/\($0)") }
        let rendered = PhotoLibrary.photos(from: files, mergePairs: true, showRAW: false)
        let raw = PhotoLibrary.photos(from: files, mergePairs: true, showRAW: true)
        XCTAssertEqual(rendered.map(\.displayURL.lastPathComponent), ["A.HIF", "B.HEIC", "C.DNG"])
        XCTAssertEqual(raw.map(\.displayURL.lastPathComponent), ["A.ARW", "B.HEIC", "C.DNG"])
        // Either way it is one photo made of the same two files, RAW first, analysed from the RAW.
        for items in [rendered, raw] {
            XCTAssertTrue(items[0].isPair)
            XCTAssertEqual(items[0].allURLs.map(\.lastPathComponent), ["A.ARW", "A.HIF"])
            XCTAssertEqual(items[0].rawURL?.lastPathComponent, "A.ARW")
            XCTAssertFalse(items[1].isPair)
            XCTAssertEqual(PhotoLibrary.index(of: files[0], in: items), 0)
            XCTAssertEqual(PhotoLibrary.index(of: files[1], in: items), 0)
        }
    }

    // MARK: Audit regressions

    func testExifDateRejectsImpossibleDates() {
        XCTAssertNil(ExifDate.components(from: "0000:00:00 00:00:00"), "the camera's way of writing 'not set'")
        XCTAssertNil(ExifDate.components(from: "2026:00:00 00:00:00"))
        XCTAssertNil(ExifDate.components(from: "2026:13:01 10:00:00"))
        XCTAssertNil(ExifDate.components(from: "2026:12:32 10:00:00"))
        XCTAssertNil(ExifDate.components(from: "2026:12:22 25:00:00"))
        XCTAssertEqual(ExifDate.components(from: "2026:12:22 22:43:56")?.day, 22)
        XCTAssertEqual(ExifDate.components(from: "2026-12-22")?.month, 12)
    }

    func testTIFFReaderRefusesAbsurdValueCounts() throws {
        var data = Data(count: 1_000_000)
        data.replaceSubrange(0..<4, with: [0x49, 0x49, 0x2A, 0x00]) // little-endian TIFF header
        let reader = try XCTUnwrap(TIFFReader(data: data))
        let huge = TIFFReader.Entry(tag: 0x2027, type: 1, count: 900_000, valueOffset: 0)
        XCTAssertTrue(reader.uints(huge).isEmpty)
        XCTAssertTrue(reader.bytes(huge).isEmpty)
        let sane = TIFFReader.Entry(tag: 0x2027, type: 3, count: 4, valueOffset: 16)
        XCTAssertEqual(reader.uints(sane), [0, 0, 0, 0])
    }

    func testFailedPairCopyLeavesNothingBehind() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("focuslens-copy-\(UUID().uuidString)")
        let source = root.appendingPathComponent("src"), dest = root.appendingPathComponent("dest")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let raw = source.appendingPathComponent("A.ARW"), missing = source.appendingPathComponent("A.HIF")
        try Data("raw".utf8).write(to: raw)
        // The second file of the pair does not exist, so its copy fails after the first succeeded.
        XCTAssertThrowsError(try CopyService.copy(PhotoItem(displayURL: missing, rawCompanionURL: raw), to: dest))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dest.path), [], "no half pair is left in the destination")
        XCTAssertTrue(fm.fileExists(atPath: raw.path), "the source is untouched")
    }

    func testCopyTakesOnlyTheChosenFileOfAPair() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("focuslens-copy-\(UUID().uuidString)")
        let source = root.appendingPathComponent("src")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let raw = source.appendingPathComponent("A.ARW"), hif = source.appendingPathComponent("A.HIF"), single = source.appendingPathComponent("B.HEIC")
        for url in [raw, hif, single] { try Data(url.lastPathComponent.utf8).write(to: url) }
        func names(_ files: PairFiles, _ photo: PhotoItem) throws -> [String] {
            let dest = root.appendingPathComponent(files.rawValue + photo.baseName + (photo.displayURL == raw ? "r" : "h"))
            return try CopyService.copy(photo, files: files, to: dest).map(\.lastPathComponent).sorted()
        }
        // The same choice whichever file of the pair is on screen.
        for pair in [PhotoItem(displayURL: hif, rawCompanionURL: raw), PhotoItem(displayURL: raw, renderedCompanionURL: hif)] {
            XCTAssertEqual(try names(.both, pair), ["A.ARW", "A.HIF"])
            XCTAssertEqual(try names(.rendered, pair), ["A.HIF"])
            XCTAssertEqual(try names(.raw, pair), ["A.ARW"])
        }
        // A photo that is one file is copied whatever the choice.
        XCTAssertEqual(try names(.raw, PhotoItem(displayURL: single)), ["B.HEIC"])
        XCTAssertEqual(try names(.rendered, PhotoItem(displayURL: raw)), ["A.ARW"])
    }

    /// A stand-in for the Trash: moves files into a folder of the test's own.
    private func mover(into trash: URL, failingOn bad: String? = nil) -> (URL) throws -> URL {
        { url in
            if url.lastPathComponent == bad { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let target = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    func testTrashMovesEveryFileOfThePhotoAndRestoreBringsThemBack() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("focuslens-trash-\(UUID().uuidString)")
        let source = root.appendingPathComponent("src"), trash = root.appendingPathComponent("trash")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let raw = source.appendingPathComponent("A.ARW"), hif = source.appendingPathComponent("A.HIF"), other = source.appendingPathComponent("B.HIF")
        for url in [raw, hif, other] { try Data(url.lastPathComponent.utf8).write(to: url) }

        // A merged pair: both files go.
        let moved = try TrashService.trash(PhotoItem(displayURL: raw, renderedCompanionURL: hif), mover: mover(into: trash))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: source.path), ["B.HIF"], "only the pair is gone")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: trash.path).sorted(), ["A.ARW", "A.HIF"])
        try TrashService.restore(moved)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: source.path).sorted(), ["A.ARW", "A.HIF", "B.HIF"])
        XCTAssertEqual(try Data(contentsOf: raw), Data("A.ARW".utf8), "the file comes back unchanged")

        // Not merged: only the file on screen goes.
        let single = try TrashService.trash(PhotoItem(displayURL: hif), mover: mover(into: trash))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: source.path).sorted(), ["A.ARW", "B.HIF"])
        // Something took its place meanwhile: putting it back must not overwrite that.
        try Data("new".utf8).write(to: hif)
        XCTAssertThrowsError(try TrashService.restore(single))
        XCTAssertEqual(try Data(contentsOf: hif), Data("new".utf8))
    }

    func testTrashPutsTheFirstFileBackWhenTheSecondFails() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("focuslens-trash-\(UUID().uuidString)")
        let source = root.appendingPathComponent("src"), trash = root.appendingPathComponent("trash")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let raw = source.appendingPathComponent("A.ARW"), hif = source.appendingPathComponent("A.HIF")
        for url in [raw, hif] { try Data(url.lastPathComponent.utf8).write(to: url) }
        XCTAssertThrowsError(try TrashService.trash(PhotoItem(displayURL: raw, renderedCompanionURL: hif), mover: mover(into: trash, failingOn: "A.HIF")))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: source.path).sorted(), ["A.ARW", "A.HIF"], "half a pair is not left in the Trash")
    }

    func testResamplingKeepsTransparency() throws {
        var px = [UInt8](repeating: 0, count: 64 * 64 * 4)
        for i in 0..<(64 * 32) { px[i * 4] = 255; px[i * 4 + 3] = 255 } // top half opaque red, bottom half clear
        let ctx = CGContext(data: &px, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let copy = try XCTUnwrap(ImageLoader.resampled(ctx.makeImage()!, width: 32, height: 32))
        let data = try XCTUnwrap(copy.dataProvider?.data) as Data
        let bytesPerPixel = copy.bitsPerPixel / 8
        let alphas = (0..<32).map { data[$0 * copy.bytesPerRow + 16 * bytesPerPixel + 3] }
        XCTAssertEqual(alphas.max(), 255)
        XCTAssertEqual(alphas.min(), 0, "the clear half stays clear instead of turning black")
    }

    func testGuideLinesCutThePhotoIntoEqualParts() {
        let thirds = GuideLines(kind: .thirds, columns: 9, rows: 9).segments
        XCTAssertEqual(thirds.count, 4, "thirds ignore the grid's own numbers")
        let uprights: [CGFloat] = thirds.filter { $0.from.x == $0.to.x }.map(\.from.x).sorted()
        XCTAssertEqual(uprights.count, 2)
        XCTAssertEqual(uprights[0], 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(uprights[1], 2.0 / 3, accuracy: 1e-9)
        let grid = GuideLines(kind: .grid, columns: 6, rows: 4).segments
        XCTAssertEqual(grid.count, 5 + 3)
        XCTAssertEqual(grid.filter { $0.from.x == $0.to.x }.count, 5, "five upright lines make six columns")
        for line in grid {
            let upright = line.from.x == line.to.x
            let start: CGFloat = upright ? line.from.y : line.from.x
            let end: CGFloat = upright ? line.to.y : line.to.x
            XCTAssertEqual(start, 0, "every line runs edge to edge")
            XCTAssertEqual(end, 1, "every line runs edge to edge")
        }
        let cross = GuideLines(kind: .grid, columns: 2, rows: 2).segments
        XCTAssertEqual(cross, [GuideLines.Segment(from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1)),
                               GuideLines.Segment(from: CGPoint(x: 0, y: 0.5), to: CGPoint(x: 1, y: 0.5))])
        XCTAssertEqual(GuideLines(kind: .diagonals).segments.count, 2)
    }

    func testGuideLinePartsStayInRange() {
        let wild = GuideLines(kind: .grid, columns: 500, rows: -3)
        XCTAssertEqual(wild.columns, 20)
        XCTAssertEqual(wild.rows, 2)
        XCTAssertEqual(wild.segments.count, 19 + 1)
    }

    func testEditingSoftwareIsNotCalledFirmware() {
        var camera = Camera()
        for firmware in ["ILCE-7RM5 v4.00", "27.3", "Ver.1.00", "Digital Camera X-T2 Ver2.00"] {
            camera.software = firmware
            XCTAssertFalse(camera.softwareIsEditor, firmware)
        }
        for editor in ["Adobe Photoshop 25.7 (Macintosh)", "Adobe Photoshop Lightroom 6.0 (Macintosh)", "Capture One 23 Macintosh", "GIMP 2.10.34"] {
            camera.software = editor
            XCTAssertTrue(camera.softwareIsEditor, editor)
        }
        camera.software = nil
        XCTAssertFalse(camera.softwareIsEditor)
    }
}
