import Foundation
import UniformTypeIdentifiers

/// One photo as the user thinks of it: a single file, or a RAW + rendered pair shot together.
public struct PhotoItem: Identifiable, Hashable, Sendable {
    /// The file shown on screen (the rendered file of a pair, otherwise the only file).
    public let displayURL: URL
    /// The RAW file that belongs to the same shot, when pairs are merged.
    public let rawCompanionURL: URL?

    public var id: URL { displayURL }
    public var allURLs: [URL] { rawCompanionURL.map { [$0, displayURL] } ?? [displayURL] }
    public var isPair: Bool { rawCompanionURL != nil }
    /// Name without extension, used as the window title.
    public var baseName: String { displayURL.deletingPathExtension().lastPathComponent }

    /// The file that holds real sensor data, for exposure analysis.
    public var rawURL: URL? {
        if let rawCompanionURL { return rawCompanionURL }
        return PhotoLibrary.isRAW(displayURL) ? displayURL : nil
    }

    public init(displayURL: URL, rawCompanionURL: URL? = nil) {
        self.displayURL = displayURL
        self.rawCompanionURL = rawCompanionURL
    }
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
    /// (the rendered file is displayed, the RAW feeds the analysis). Without it every file is its
    /// own photo.
    public static func photos(from files: [URL], mergePairs: Bool) -> [PhotoItem] {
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
                items.append(PhotoItem(displayURL: file, rawCompanionURL: raw))
            } else {
                items.append(PhotoItem(displayURL: file))
            }
        }
        return items
    }

    /// Convenience: the photos of the folder that contains `file`.
    public static func photos(inFolderOf file: URL, mergePairs: Bool) -> [PhotoItem] {
        photos(from: imageFiles(in: file.deletingLastPathComponent()), mergePairs: mergePairs)
    }

    /// Index of the photo that contains `file` (as display or RAW companion).
    public static func index(of file: URL, in items: [PhotoItem]) -> Int? {
        let target = file.standardizedFileURL
        return items.firstIndex { $0.allURLs.contains { $0.standardizedFileURL == target } }
    }
}
