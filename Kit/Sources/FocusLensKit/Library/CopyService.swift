import Foundation

/// Copies a photo's files into a destination folder. The only code in FocusLens that writes
/// files, and it only ever writes new files inside the destination the user chose. (The only
/// other code that touches the user's files is `TrashService`, which moves them to the Trash.)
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
    public static func copy(_ photo: PhotoItem, files: PairFiles = .both, to destination: URL, fileManager: FileManager = .default) throws -> [URL] {
        let sources = photo.urls(for: files)
        guard let first = sources.first else { return [] }
        let sourceFolder = first.deletingLastPathComponent()
        if isSameFolder(destination, sourceFolder) { throw CopyError.destinationIsSourceFolder }
        do {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            throw CopyError.destinationUnavailable
        }
        // Checked again now that the destination exists: a symlink or a differently-cased path
        // can name the photo's own folder without the two paths looking alike.
        if isSameFolder(destination, sourceFolder) { throw CopyError.destinationIsSourceFolder }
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
        do {
            for source in sources {
                let target = candidate(source)
                try fileManager.copyItem(at: source, to: target)
                copied.append(target)
            }
        } catch {
            // Half a pair is worse than nothing. Take back only what this call just created;
            // the sources and anything already in the destination are never touched.
            for url in copied { try? fileManager.removeItem(at: url) }
            throw error
        }
        return copied
    }

    /// `true` when both URLs name the same directory on disk, however they are spelled.
    static func isSameFolder(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL == b.standardizedFileURL { return true }
        let ra = a.resolvingSymlinksInPath(), rb = b.resolvingSymlinksInPath()
        if ra.path == rb.path { return true }
        if let ia = try? ra.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
           let ib = try? rb.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier {
            return ia.isEqual(ib)
        }
        return false
    }
}
