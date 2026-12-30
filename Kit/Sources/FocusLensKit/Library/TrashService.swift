import Foundation

/// Moves a photo's files to the Trash, and puts them back.
///
/// FocusLens never changes the contents of a photo and never deletes one for good. This is the
/// one place where it moves the user's files, and only on an explicit command: into the system
/// Trash, from where they can be put back.
public enum TrashService {
    /// A file that was moved to the Trash: where it was, and where it is now.
    public struct Trashed: Sendable, Equatable {
        public let original: URL
        public let inTrash: URL
    }

    public enum TrashError: Error, Equatable {
        /// Something else now sits where the file used to be; putting it back would overwrite it.
        case originalLocationTaken
    }

    /// The system Trash.
    public static let systemTrash: @Sendable (URL) throws -> URL = { url in
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        guard let moved = result as URL? else { throw CocoaError(.fileNoSuchFile) }
        return moved
    }

    /// Moves every file of `photo` to the Trash: both files of a merged pair, the one file
    /// otherwise. If one file of a pair cannot be moved, the other is put back: half a pair in
    /// the Trash is worse than nothing.
    @discardableResult
    public static func trash(_ photo: PhotoItem, mover: (URL) throws -> URL = systemTrash) throws -> [Trashed] {
        var moved: [Trashed] = []
        do {
            for url in photo.allURLs {
                moved.append(Trashed(original: url, inTrash: try mover(url)))
            }
        } catch {
            try? restore(moved)
            throw error
        }
        return moved
    }

    /// Puts files back where they were. Never overwrites: if something took a file's place in
    /// the meantime, nothing is moved.
    public static func restore(_ items: [Trashed], fileManager: FileManager = .default) throws {
        if items.contains(where: { fileManager.fileExists(atPath: $0.original.path) }) {
            throw TrashError.originalLocationTaken
        }
        for item in items {
            try fileManager.moveItem(at: item.inTrash, to: item.original)
        }
    }
}
