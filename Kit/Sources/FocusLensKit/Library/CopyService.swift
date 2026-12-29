import Foundation

/// Copies a photo's files into a destination folder. The only code in FocusLens that writes
/// files, and it only ever writes new files inside the destination the user chose.
public enum CopyService {
    public enum CopyError: Error, Equatable {
        case destinationIsSourceFolder
        case destinationUnavailable
    }

    /// Copies every file of `photo` into `destination` and returns the new locations.
    ///
    /// Existing files are never overwritten: a clash gets " 2", " 3", … appended. Files of one
    /// photo keep a common base name, so a RAW + rendered pair still pairs up after the copy.
    @discardableResult
    public static func copy(_ photo: PhotoItem, to destination: URL, fileManager: FileManager = .default) throws -> [URL] {
        let sources = photo.allURLs
        guard let first = sources.first else { return [] }
        if destination.standardizedFileURL == first.deletingLastPathComponent().standardizedFileURL {
            throw CopyError.destinationIsSourceFolder
        }
        do {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            throw CopyError.destinationUnavailable
        }
        let base = first.deletingPathExtension().lastPathComponent
        var suffix = 1
        func candidate(_ url: URL) -> URL {
            let name = suffix == 1 ? base : "\(base) \(suffix)"
            return destination.appendingPathComponent(name).appendingPathExtension(url.pathExtension)
        }
        while sources.contains(where: { fileManager.fileExists(atPath: candidate($0).path) }) {
            suffix += 1
        }
        var copied: [URL] = []
        for source in sources {
            let target = candidate(source)
            try fileManager.copyItem(at: source, to: target)
            copied.append(target)
        }
        return copied
    }
}
