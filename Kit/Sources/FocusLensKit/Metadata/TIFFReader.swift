import Foundation

/// A minimal, read-only TIFF/EXIF structure reader.
///
/// ImageIO hides vendor maker notes, so FocusLens walks the TIFF structure itself to reach them.
/// The reader never loads the whole file: it works on a `Data` window (normally a memory-mapped
/// file) and bounds-checks every access, so a truncated or hostile file yields `nil`, not a crash.
public struct TIFFReader {
    public enum ByteOrder { case little, big }

    public struct Entry {
        public let tag: UInt16
        public let type: UInt16
        public let count: Int
        /// Absolute offset (inside `data`) of the entry's value bytes.
        public let valueOffset: Int
    }

    public let data: Data
    /// Offset of the TIFF header inside `data`. Offsets stored in the file are relative to it.
    public let base: Int
    public let order: ByteOrder

    /// Creates a reader for a TIFF header located at `base` in `data`.
    public init?(data: Data, base: Int = 0) {
        guard base >= 0, data.count >= base + 8 else { return nil }
        let b0 = data[data.startIndex + base], b1 = data[data.startIndex + base + 1]
        if b0 == 0x49, b1 == 0x49 { order = .little }
        else if b0 == 0x4D, b1 == 0x4D { order = .big }
        else { return nil }
        self.data = data
        self.base = base
        guard u16(base + 2) == 42 else { return nil }
    }

    // MARK: Primitive reads (absolute offsets)

    public func u8(_ offset: Int) -> UInt8? {
        guard offset >= 0, offset < data.count else { return nil }
        return data[data.startIndex + offset]
    }

    public func u16(_ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let a = UInt16(data[data.startIndex + offset]), b = UInt16(data[data.startIndex + offset + 1])
        return order == .little ? (b << 8 | a) : (a << 8 | b)
    }

    public func u32(_ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        var v: UInt32 = 0
        for i in 0..<4 {
            let byte = UInt32(data[data.startIndex + offset + i])
            v |= order == .little ? byte << (8 * UInt32(i)) : byte << (8 * UInt32(3 - i))
        }
        return v
    }

    // MARK: IFDs

    /// Offset (absolute) of the first IFD.
    public var firstIFDOffset: Int? {
        guard let rel = u32(base + 4) else { return nil }
        return base + Int(rel)
    }

    /// Reads the IFD at an absolute offset. `offsetBase` is what stored value offsets are relative to.
    public func ifd(at offset: Int, offsetBase: Int? = nil) -> [UInt16: Entry] {
        let relBase = offsetBase ?? base
        guard let n = u16(offset), n > 0, n < 2000 else { return [:] }
        var out: [UInt16: Entry] = [:]
        for i in 0..<Int(n) {
            let e = offset + 2 + i * 12
            guard let tag = u16(e), let type = u16(e + 2), let count = u32(e + 4) else { break }
            let size = TIFFReader.typeSize(type) * Int(count)
            let valueOffset: Int
            if size <= 4 {
                valueOffset = e + 8
            } else {
                guard let rel = u32(e + 8) else { continue }
                valueOffset = relBase + Int(rel)
            }
            guard valueOffset >= 0, valueOffset + size <= data.count else { continue }
            out[tag] = Entry(tag: tag, type: type, count: Int(count), valueOffset: valueOffset)
        }
        return out
    }

    /// Follows a pointer tag (for example ExifIFD 0x8769) to a sub-IFD.
    public func subIFD(_ entry: Entry?) -> [UInt16: Entry] {
        guard let entry, let rel = u32(entry.valueOffset) else { return [:] }
        return ifd(at: base + Int(rel))
    }

    // MARK: Value decoding

    public static func typeSize(_ type: UInt16) -> Int {
        switch type {
        case 1, 2, 6, 7: return 1
        case 3, 8: return 2
        case 4, 9, 11, 13: return 4
        case 5, 10, 12: return 8
        default: return 1
        }
    }

    /// No tag this app reads holds more than a few values; a count beyond this is a damaged or
    /// hostile file asking for a huge allocation.
    public static let maxValues = 65_536

    public func bytes(_ entry: Entry) -> [UInt8] {
        guard entry.count <= TIFFReader.maxValues else { return [] }
        let size = TIFFReader.typeSize(entry.type) * entry.count
        guard size > 0, entry.valueOffset + size <= data.count else { return [] }
        let start = data.startIndex + entry.valueOffset
        return [UInt8](data[start..<start + size])
    }

    public func uints(_ entry: Entry) -> [Int] {
        guard entry.count >= 0, entry.count <= TIFFReader.maxValues else { return [] }
        var out: [Int] = []
        out.reserveCapacity(entry.count)
        for i in 0..<entry.count {
            switch entry.type {
            case 1, 7: if let v = u8(entry.valueOffset + i) { out.append(Int(v)) }
            case 3: if let v = u16(entry.valueOffset + i * 2) { out.append(Int(v)) }
            case 4: if let v = u32(entry.valueOffset + i * 4) { out.append(Int(v)) }
            case 8: if let v = u16(entry.valueOffset + i * 2) { out.append(Int(Int16(bitPattern: v))) }
            case 9: if let v = u32(entry.valueOffset + i * 4) { out.append(Int(Int32(bitPattern: v))) }
            default: break
            }
        }
        return out
    }

    public func string(_ entry: Entry) -> String? {
        let raw = bytes(entry).prefix { $0 != 0 }
        guard !raw.isEmpty else { return nil }
        return String(bytes: raw, encoding: .ascii)?.trimmingCharacters(in: .whitespaces)
    }
}

/// Locates the EXIF TIFF block of a file and exposes the IFDs FocusLens needs.
public struct ExifStructure {
    public let reader: TIFFReader
    public let ifd0: [UInt16: TIFFReader.Entry]
    public let exif: [UInt16: TIFFReader.Entry]

    /// Finds the TIFF header. TIFF-based RAW (ARW, DNG) starts with it; HEIF stores it in an
    /// `Exif` item, which FocusLens finds by scanning for the item's `Exif\0\0` + TIFF signature.
    public init?(data: Data) {
        var reader = TIFFReader(data: data, base: 0)
        if reader == nil, let base = ExifStructure.findEmbeddedTIFF(in: data) {
            reader = TIFFReader(data: data, base: base)
        }
        guard let reader, let first = reader.firstIFDOffset else { return nil }
        self.reader = reader
        self.ifd0 = reader.ifd(at: first)
        self.exif = reader.subIFD(ifd0[0x8769])
    }

    public var makerNote: TIFFReader.Entry? { exif[0x927C] }

    static func findEmbeddedTIFF(in data: Data) -> Int? {
        let needleLE: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0, 0x49, 0x49, 0x2A, 0]
        let needleBE: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0, 0, 0x4D, 0x4D, 0, 0x2A]
        for needle in [needleLE, needleBE] {
            if let r = data.range(of: Data(needle)) {
                return data.distance(from: data.startIndex, to: r.lowerBound) + 6
            }
        }
        return nil
    }
}
