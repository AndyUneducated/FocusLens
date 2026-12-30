import Foundation
import UniformTypeIdentifiers

/// One photo as the user thinks of it: a single file, or a RAW + rendered pair shot together.
public struct PhotoItem: Identifiable, Hashable, Sendable {
    /// The file shown on screen: the only file, or whichever file of a pair was chosen.
    public let displayURL: URL
    /// The RAW file of the same shot, when pairs are merged and the rendered file is shown.
    public let rawCompanionURL: URL?
    /// The rendered file (HEIF, JPEG) of the same shot, when pairs are merged and the RAW is shown.
    public let renderedCompanionURL: URL?

    public var id: URL { displayURL }
    /// Every file of the shot, RAW first.
    public var allURLs: [URL] {
        if let rawCompanionURL { return [rawCompanionURL, displayURL] }
        if let renderedCompanionURL { return [displayURL, renderedCompanionURL] }
        return [displayURL]
    }
    public var isPair: Bool { rawCompanionURL != nil || renderedCompanionURL != nil }

    /// The files of the shot that a copy should take. A single file is always itself; the
    /// choice only applies to a merged pair.
    public func urls(for files: PairFiles) -> [URL] {
        guard isPair else { return [displayURL] }
        switch files {
        case .both: return allURLs
        case .raw: return [rawCompanionURL ?? displayURL]
        case .rendered: return [renderedCompanionURL ?? displayURL]
        }
    }
    /// Name without extension, used as the window title.
    public var baseName: String { displayURL.deletingPathExtension().lastPathComponent }

    /// The file that holds real sensor data, for exposure analysis.
    public var rawURL: URL? {
        if let rawCompanionURL { return rawCompanionURL }
        return PhotoLibrary.isRAW(displayURL) ? displayURL : nil
    }

    public init(displayURL: URL, rawCompanionURL: URL? = nil, renderedCompanionURL: URL? = nil) {
        self.displayURL = displayURL
        self.rawCompanionURL = rawCompanionURL
        self.renderedCompanionURL = renderedCompanionURL
    }
}

/// Which files of a merged RAW + rendered pair an action takes.
public enum PairFiles: String, CaseIterable, Identifiable, Sendable {
    case both
    /// Only the camera's own HEIF or JPEG.
    case rendered
    /// Only the RAW file.
    case raw
    public var id: String { rawValue }
}

/// Lists the photos of a folder. Strictly read-only: it never creates, changes or deletes anything.
public enum PhotoLibrary {
    public static let renderedExtensions: Set<String> = ["heic", "heif", "hif", "jpg", "jpeg", "png", "tif", "tiff", "avif", "webp"]
    public static let rawExtensions: Set<String> = [
        "arw", "dng", "cr2", "cr3", "nef", "nrw", "raf", "orf", "rw2", "pef", "srw", "3fr", "iiq", "erf", "gpr",
    ]

    public static func isRAW(_ url: URL) -> Bool { rawExtensions.contains(url.pathExtension.lowercased()) }

    public static func isSupported(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return renderedExtensions.contains(ext) || rawExtensions.contains(ext)
    }

    /// The supported image files directly inside `folder`, in Finder-like name order.
    public static func imageFiles(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey]
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )) ?? []
        return contents
            .filter { isSupported($0) && ((try? $0.resourceValues(forKeys: Set(keys)).isRegularFile) ?? false) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Groups files into photos.
    ///
    /// With `mergePairs`, a RAW file and a rendered file that share a base name become one photo
    /// and the RAW always feeds the exposure analysis. `showRAW` picks which of the two is put on
    /// screen: the RAW (more detail, more highlight range) or the rendered file (the camera's own
    /// colours). Without `mergePairs` every file is its own photo.
    public static func photos(from files: [URL], mergePairs: Bool, showRAW: Bool = false) -> [PhotoItem] {
        guard mergePairs else { return files.map { PhotoItem(displayURL: $0) } }
        var rawByBase: [String: URL] = [:]
        var renderedBases: Set<String> = []
        for file in files {
            let base = file.deletingPathExtension().lastPathComponent.lowercased()
            if isRAW(file) {
                if rawByBase[base] == nil { rawByBase[base] = file }
            } else {
                renderedBases.insert(base)
            }
        }
        var claimed: Set<String> = []
        var items: [PhotoItem] = []
        for file in files {
            let base = file.deletingPathExtension().lastPathComponent.lowercased()
            if isRAW(file) {
                // A RAW with a rendered twin is represented by the twin.
                if renderedBases.contains(base), rawByBase[base] == file { continue }
                items.append(PhotoItem(displayURL: file))
            } else if let raw = rawByBase[base], !claimed.contains(base) {
                claimed.insert(base)
                items.append(showRAW ? PhotoItem(displayURL: raw, renderedCompanionURL: file)
                                     : PhotoItem(displayURL: file, rawCompanionURL: raw))
            } else {
                items.append(PhotoItem(displayURL: file))
            }
        }
        return items
    }

    /// Convenience: the photos of the folder that contains `file`.
    public static func photos(inFolderOf file: URL, mergePairs: Bool, showRAW: Bool = false) -> [PhotoItem] {
        photos(from: imageFiles(in: file.deletingLastPathComponent()), mergePairs: mergePairs, showRAW: showRAW)
    }

    /// Index of the photo that contains `file` (as display or RAW companion).
    public static func index(of file: URL, in items: [PhotoItem]) -> Int? {
        let target = file.standardizedFileURL
        return items.firstIndex { $0.allURLs.contains { $0.standardizedFileURL == target } }
    }
}
