import FocusLensKit
import SwiftUI

/// Thumbnails of the folder, with the current photo highlighted. Thumbnails are decoded lazily
/// and kept in memory only.
struct Filmstrip: View {
    @Environment(ViewerModel.self) private var model
    static let height: CGFloat = 64

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 5) {
                    ForEach(Array(model.photos.enumerated()), id: \.element.id) { i, photo in
                        Thumbnail(photo: photo, selected: i == model.index)
                            .id(photo.id)
                            .onTapGesture { model.select(i) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            .frame(height: Self.height)
            .background(Color(nsColor: NSColor(white: model.settings.photoBackground.stripWhite, alpha: 1)))
            .onChange(of: model.index, initial: true) { _, _ in
                guard let id = model.current?.id else { return }
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityIdentifier("filmstrip")
    }
}

private struct Thumbnail: View {
    let photo: PhotoItem
    let selected: Bool
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.06))
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: 76, height: Filmstrip.height - 12)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? Color.accentColor : .white.opacity(0.10), lineWidth: selected ? 2.5 : 1))
        .opacity(selected ? 1 : 0.72)
        .help(photo.allURLs.map(\.lastPathComponent).joined(separator: " + "))
        .task(id: photo.id) {
            if let cached = ThumbnailStore.shared.image(for: photo.displayURL) { image = cached; return }
            let url = photo.displayURL
            let loaded = await Task.detached(priority: .utility) { ThumbnailStore.shared.load(url) }.value
            if !Task.isCancelled { image = loaded }
        }
    }
}

/// Memory-only thumbnail cache shared by all filmstrip cells.
final class ThumbnailStore: @unchecked Sendable {
    static let shared = ThumbnailStore()
    private let cache = ImageCache(megabytes: 96)

    func image(for url: URL) -> CGImage? { cache.image(for: url.path) }

    func load(_ url: URL) -> CGImage? {
        if let hit = cache.image(for: url.path) { return hit }
        guard let image = ImageLoader.thumbnail(of: url, maxPixel: 240) else { return nil }
        cache.store(image, for: url.path)
        return image
    }
}
